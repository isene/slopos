; flood: a test of forged SYNs. It listens on port 9 and says "flood: listening", then
; waits for a line; by then test/flood.py has sent 20 SYNs to port 9 from addresses
; that never answer. Then it connects to itself by 127.0.0.1 and sends a byte, and
; accept must hand out that connection, not a forged one. It prints "flood: y" when
; right and "flood: n" when not. An alarm ends it after 10 s, should anything hang.
; Build: nasm -f elf64 flood.asm -o flood.o && ld flood.o -o flood
default rel
section .text
global _start
_start:
        mov eax, 37                     ; alarm(10)
        mov edi, 10
        syscall
        mov eax, 41                     ; socket(AF_INET, SOCK_STREAM, 0)
        mov edi, 2
        mov esi, 1
        xor edx, edx
        syscall
        test eax, eax
        js .no
        mov [lfd], eax
        mov edi, eax
        mov eax, 49                     ; bind to port 9 of every address
        lea rsi, [any]
        mov edx, 16
        syscall
        test eax, eax
        jnz .no
        mov eax, 50                     ; listen
        mov edi, [lfd]
        mov esi, 8
        syscall
        test eax, eax
        jnz .no
        mov eax, 1
        mov edi, 1
        lea rsi, [ready]
        mov edx, readylen
        syscall
        xor eax, eax                    ; wait for the line
        xor edi, edi
        lea rsi, [buf]
        mov edx, 64
        syscall
        mov eax, 41                     ; then connect to itself
        mov edi, 2
        mov esi, 1
        xor edx, edx
        syscall
        test eax, eax
        js .no
        mov [cfd], eax
        mov edi, eax
        mov eax, 42
        lea rsi, [lo]
        mov edx, 16
        syscall
        test eax, eax
        jnz .no
        mov eax, 1                      ; and send a byte
        mov edi, [cfd]
        lea rsi, [zed]
        mov edx, 1
        syscall
        cmp eax, 1
        jne .no
        mov eax, 288                    ; accept4(lfd, 0, 0, SOCK_NONBLOCK)
        mov edi, [lfd]
        xor esi, esi
        xor edx, edx
        mov r10d, 0x800
        syscall
        test eax, eax
        js .no
        mov [pfd], eax                  ; the byte must come to it within 1 s
        mov word [pfd + 4], 1           ; POLLIN
        mov eax, 7
        lea rdi, [pfd]
        mov esi, 1
        mov edx, 1000
        syscall
        cmp eax, 1
        jne .no
        xor eax, eax
        mov edi, [pfd]
        lea rsi, [buf]
        mov edx, 1
        syscall
        cmp eax, 1
        jne .no
        cmp byte [buf], 'z'
        jne .no
        mov byte [msg + 7], 'y'
.no:    mov eax, 1
        mov edi, 1
        lea rsi, [msg]
        mov edx, msglen
        syscall
        mov eax, 60
        xor edi, edi
        syscall

section .data
ready:  db "flood: listening", 10
readylen equ $ - ready
msg:    db "flood: n", 10
msglen  equ $ - msg
zed:    db "z"
any:    dw 2, 9 << 8
        dd 0
        dq 0
lo:     dw 2, 9 << 8
        db 127, 0, 0, 1
        dq 0

section .bss
lfd:    resd 1
cfd:    resd 1
pfd:    resq 1
buf:    resb 64
