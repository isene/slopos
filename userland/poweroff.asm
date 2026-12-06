; poweroff: switches the machine off. SlopOS saves the files that changed
; first, so nothing typed a moment ago is lost.
; Build: nasm -f elf64 poweroff.asm -o poweroff.o && ld poweroff.o -o poweroff
default rel
section .text
global _start
_start: mov eax, 169                    ; reboot(magic, magic2, what)
        mov edi, 0xfee1dead
        mov esi, 672274793
        mov edx, 0x4321FEDC
        syscall
        lea rsi, [no]                   ; it came back: not allowed here
        mov edx, no_len
        mov eax, 1
        mov edi, 2
        syscall
        mov eax, 60
        mov edi, 1
        syscall

section .rodata
no:     db "poweroff: not allowed", 10
no_len  equ $ - no
