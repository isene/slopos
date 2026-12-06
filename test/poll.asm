; poll: a test of poll() on a /proc file. It opens /proc/uptime, asks poll whether it can
; be read, and prints "POLL" and what poll said (1 when it can be read).
; Build: nasm -f elf64 poll.asm -o poll.o && ld poll.o -o poll
default rel
section .text
global _start
_start:
        mov eax, 2                      ; open("/proc/uptime", O_RDONLY)
        lea rdi, [path]
        xor esi, esi
        syscall
        test eax, eax
        js .bad
        mov [pfd], eax
        mov word [pfd + 4], 1           ; POLLIN
        mov eax, 7                      ; poll(&pfd, 1, 0)
        lea rdi, [pfd]
        mov esi, 1
        xor edx, edx
        syscall
        movzx eax, word [pfd + 6]       ; revents, one digit is enough here
        and eax, 7
        add al, '0'
        mov [msg + 5], al
        mov eax, 1
        mov edi, 1
        lea rsi, [msg]
        mov edx, msg_len
        syscall
        xor edi, edi
        jmp .end
.bad:   mov edi, 1
.end:   mov eax, 60
        syscall

section .data
path:   db "/proc/uptime", 0
msg:    db "POLL ?", 10
msg_len equ $ - msg

section .bss
pfd:    resd 2
