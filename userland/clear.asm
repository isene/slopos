; clear: empties the terminal and puts the cursor at the top left, and drops what the
; terminal kept above the screen.
; Build: nasm -f elf64 clear.asm -o clear.o && ld clear.o -o clear
default rel
section .text
global _start
_start: mov eax, 1
        mov edi, 1
        lea rsi, [seq]
        mov edx, seq_len
        syscall
        mov eax, 60
        xor edi, edi
        syscall

section .rodata
seq:    db 27, "[H", 27, "[2J", 27, "[3J"       ; home, erase the screen, erase what scrolled off
seq_len equ $ - seq
