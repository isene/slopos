; env: prints each setting a program gets (NAME=value), one a line. Simpler can ask
; for one setting by name but cannot list them, so this tool is asm.
; Build: nasm -f elf64 env.asm -o env.o && ld env.o -o env
default rel
section .text
global _start
_start:
        mov rax, [rsp]                  ; argc
        lea rbx, [rsp + 16 + rax * 8]   ; past argv and its 0: the settings
        lea rdi, [buf]                  ; rdi = where the next byte goes
.e:     mov rsi, [rbx]
        test rsi, rsi
        jz .done
        add rbx, 8
.c:     lodsb
        test al, al
        jz .nl
        stosb
        call room
        jmp .c
.nl:    mov byte [rdi], 10
        inc rdi
        call room
        jmp .e
.done:  call flush
        mov eax, 60
        xor edi, edi
        syscall

room:                                   ; write the buffer out when it is full
        lea rax, [buf + 4096]
        cmp rdi, rax
        jb .r
        call flush
.r:     ret

flush:                                  ; write what the buffer has to stdout
        push rsi
        lea rsi, [buf]
        mov rdx, rdi
        sub rdx, rsi
        jz .r
        mov eax, 1
        mov edi, 1
        syscall
.r:     lea rdi, [buf]
        pop rsi
        ret

section .bss
buf:    resb 4096
