; many: a test of many pipes and connections at once, as a desk with Syncthing,
; Claude Code and an ssh login keeps open. 50 pipes each carry their own byte; then
; 12 TCP connections by 127.0.0.1 stay open together, and each carries its own
; byte. It prints "many: " and one letter a check, y when right and n when not. The
; right answer is "many: yy". An alarm ends it after 10 s, should a connection hang.
; Build: nasm -f elf64 many.asm -o many.o && ld many.o -o many
PIPES   equ 50
CONNS   equ 12
PORT    equ 40011

default rel
section .text
global _start
_start:
        mov eax, 37                     ; alarm(10)
        mov edi, 10
        syscall
        lea r15, [msg + 6]              ; where the next letter goes
        xor ebx, ebx                    ; 1: PIPES pipes, each with its own byte
        xor r13d, r13d                  ; 1 once something went wrong
.mk:    mov eax, 22                     ; pipe(fds + 8 * i)
        lea rdi, [fds + rbx * 8]
        syscall
        test eax, eax
        jnz .bad1
        mov [byte1], bl
        mov eax, 1                      ; write the byte to its write end
        mov edi, [fds + rbx * 8 + 4]
        lea rsi, [byte1]
        mov edx, 1
        syscall
        cmp eax, 1
        jne .bad1
        inc ebx
        cmp ebx, PIPES
        jb .mk
        xor ebx, ebx
.rd:    xor eax, eax                    ; read each one back
        mov edi, [fds + rbx * 8]
        lea rsi, [byte1]
        mov edx, 1
        syscall
        cmp eax, 1
        jne .bad1
        cmp [byte1], bl
        jne .bad1
        inc ebx
        cmp ebx, PIPES
        jb .rd
        jmp .ok1
.bad1:  mov r13d, 1
.ok1:   xor ebx, ebx                    ; close them all
.cl:    mov eax, 3
        mov edi, [fds + rbx * 4]
        syscall
        inc ebx
        cmp ebx, PIPES * 2
        jb .cl
        test r13d, r13d
        call yes_if_z
        xor r13d, r13d                  ; 2: CONNS connections by 127.0.0.1 at once
        mov eax, 41
        mov edi, 2
        mov esi, 1
        xor edx, edx
        syscall
        test eax, eax
        js .bad2
        mov [lfd], eax
        mov edi, eax
        mov eax, 49                     ; bind
        lea rsi, [addr]
        mov edx, 16
        syscall
        test eax, eax
        jnz .bad2
        mov eax, 50                     ; listen
        mov edi, [lfd]
        mov esi, 8
        syscall
        test eax, eax
        jnz .bad2
        xor ebx, ebx
.co:    mov eax, 41                     ; connect one, and accept it
        mov edi, 2
        mov esi, 1
        xor edx, edx
        syscall
        test eax, eax
        js .bad2
        mov [fds + rbx * 8], eax
        mov edi, eax
        mov eax, 42
        lea rsi, [addr]
        mov edx, 16
        syscall
        test eax, eax
        jnz .bad2
        mov eax, 43
        mov edi, [lfd]
        xor esi, esi
        xor edx, edx
        syscall
        test eax, eax
        js .bad2
        mov [fds + rbx * 8 + 4], eax
        inc ebx
        cmp ebx, CONNS
        jb .co
        xor ebx, ebx
.cw:    mov [byte1], bl                 ; each client sends its own byte
        add byte [byte1], 100
        mov eax, 1
        mov edi, [fds + rbx * 8]
        lea rsi, [byte1]
        mov edx, 1
        syscall
        cmp eax, 1
        jne .bad2
        inc ebx
        cmp ebx, CONNS
        jb .cw
        xor ebx, ebx
.cr:    xor eax, eax                    ; and its own end gets it
        mov edi, [fds + rbx * 8 + 4]
        lea rsi, [byte1]
        mov edx, 1
        syscall
        cmp eax, 1
        jne .bad2
        lea eax, [rbx + 100]
        cmp [byte1], al
        jne .bad2
        inc ebx
        cmp ebx, CONNS
        jb .cr
        jmp .ok2
.bad2:  mov r13d, 1
.ok2:   test r13d, r13d
        call yes_if_z
        mov eax, 1
        mov edi, 1
        lea rsi, [msg]
        mov edx, msglen
        syscall
        mov eax, 60
        xor edi, edi
        syscall

; yes_if_z: ZF set: the next letter is y, else n.
yes_if_z:
        mov al, 'n'
        jnz .n
        mov al, 'y'
.n:     mov [r15], al
        inc r15
        ret

section .data
msg:    db "many: nn", 10
msglen  equ $ - msg
addr:   dw 2, (PORT >> 8) | ((PORT & 255) << 8)
        db 127, 0, 0, 1
        dq 0

section .bss
lfd:    resd 1
byte1:  resb 1
        alignb 8
fds:    resd PIPES * 2
