; net: a test program for TCP. It connects to 10.0.2.100 port 80, where the test has
; QEMU start cat for each connection, sends 256 KiB through it and checks that every
; byte comes back in order. The rings on the way hold 64 KiB, so this only works when
; each end tells the other how much room it has left.
; Build: nasm -f elf64 net.asm -o net.o && ld net.o -o net
SIZE    equ 256 << 10

default rel
section .text
global _start
_start:
        mov r15b, 's'
        mov eax, 41                     ; socket(AF_INET, SOCK_STREAM | SOCK_NONBLOCK, 0)
        mov edi, 2
        mov esi, 1 | 0x800
        xor edx, edx
        syscall
        test rax, rax
        js fail
        mov [pfd], eax
        mov r15b, 'c'
        mov edi, eax
        mov eax, 42                     ; connect: on its way
        lea rsi, [addr]
        mov edx, 16
        syscall
        cmp rax, -115                   ; EINPROGRESS
        jne fail
        mov word [pfd + 4], 4           ; POLLOUT, once it is connected
        call ready
        test byte [pfd + 6], 0x18       ; and not an error or a hangup
        jnz fail
        mov r15b, 'e'
        mov eax, 55                     ; getsockopt(fd, SOL_SOCKET, SO_ERROR): none
        mov edi, [pfd]
        mov esi, 1
        mov edx, 4
        lea r10, [err]
        lea r8, [len]
        syscall
        test rax, rax
        jnz fail
        cmp dword [err], 0
        jne fail
        mov r15b, 'n'
        mov eax, 52                     ; getpeername: 10.0.2.100 port 80
        mov edi, [pfd]
        lea rsi, [peer]
        lea rdx, [len]
        syscall
        test rax, rax
        jnz fail
        mov rax, [addr]
        cmp [peer], rax
        jne fail
        xor ecx, ecx                    ; the bytes to send: 0 to 250, again and again
        mov ebx, 251
.fill:  mov eax, ecx
        xor edx, edx
        div ebx
        mov [out + rcx], dl
        inc ecx
        cmp ecx, SIZE
        jb .fill
        mov r15b, 'x'
        xor r12d, r12d                  ; sent
        xor r13d, r13d                  ; come back
.loop:  cmp r13d, SIZE
        jae .check
        mov word [pfd + 4], 1           ; POLLIN, and POLLOUT while bytes are left to send
        cmp r12d, SIZE
        jae .w
        mov word [pfd + 4], 5
.w:     call ready
        test byte [pfd + 6], 0x18
        jnz fail
        test byte [pfd + 6], 4
        jz .rd
        mov eax, 1                      ; write what it takes
        mov edi, [pfd]
        lea rsi, [out + r12]
        mov edx, SIZE
        sub edx, r12d
        syscall
        test rax, rax
        jle .rd
        add r12d, eax
.rd:    test byte [pfd + 6], 1
        jz .loop
        xor eax, eax                    ; read what came
        mov edi, [pfd]
        lea rsi, [in + r13]
        mov edx, SIZE
        sub edx, r13d
        syscall
        test rax, rax
        jle fail
        add r13d, eax
        jmp .loop
.check: mov r15b, 'd'
        lea rsi, [out]
        lea rdi, [in]
        mov ecx, SIZE
        repe cmpsb
        jne fail
        mov eax, 3                      ; close
        mov edi, [pfd]
        syscall
        lea rsi, [ok]
        mov edx, ok_len
        xor ebx, ebx
        jmp say

; ready: poll pfd for 5 s at most; it fails unless the fd is ready.
ready:  mov eax, 7
        lea rdi, [pfd]
        mov esi, 1
        mov edx, 5000
        syscall
        cmp rax, 1
        jne fail
        ret

fail:   mov [no + no_len - 2], r15b
        lea rsi, [no]
        mov edx, no_len
        mov ebx, 1
say:    mov edi, 1
        mov eax, 1                      ; write
        syscall
        mov edi, ebx
        mov eax, 60                     ; exit
        syscall

section .data
addr:   dw 2, 0x5000                    ; AF_INET, port 80 as the wire has it
        db 10, 0, 2, 100
        dq 0
len:    dd 16
pfd:    dd 0
        dw 0, 0
ok:     db "net: 256 KiB went to cat and came back in order", 10
ok_len  equ $ - ok
no:     db "net: failed at ?", 10
no_len  equ $ - no

section .bss
err:    resd 1
peer:   resb 16
out:    resb SIZE
in:     resb SIZE
