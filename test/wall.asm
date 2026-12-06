; wall: a test of the wall around programs. Three children each try one thing a program
; must not do: read memory through the base's own map, read a port, and turn interrupts
; off. The linux brick must end each one, as if by SIGSEGV; then wall says so.
; Build: nasm -f elf64 wall.asm -o wall.o && ld wall.o -o wall
PHYS    equ 0xFFFF800000000000              ; where the base sees all memory

default rel
section .text
global _start
_start:
        xor r12d, r12d                  ; which try: 0, 1, 2
.try:   mov eax, 57                     ; fork
        syscall
        test rax, rax
        js fail
        jz child
        mov edi, -1
        lea rsi, [status]
        xor edx, edx
        xor r10d, r10d
        mov eax, 61                     ; wait4
        syscall
        test rax, rax
        js fail
        mov eax, [status]
        and eax, 0x7F
        cmp eax, 11                     ; ended, as by SIGSEGV
        jne fail
        inc r12d
        cmp r12d, 3
        jb .try
        lea rsi, [ok]
        mov edx, ok_len
        xor ebx, ebx
        jmp say

child:  cmp r12d, 1
        je .port
        ja .cli
        mov rax, PHYS
        mov al, [rax]                   ; the first byte of memory
        jmp .lived
.port:  in al, 0x80                     ; a port nothing listens to
        jmp .lived
.cli:   cli
        sti
.lived: xor edi, edi                    ; it got through: wall sees a plain exit
        mov eax, 60
        syscall

fail:   lea rsi, [no]
        mov edx, no_len
        mov ebx, 1
say:    mov edi, 1
        mov eax, 1                      ; write
        syscall
        mov edi, ebx
        mov eax, 60                     ; exit
        syscall

section .rodata
ok:     db "wall: the base's memory, the ports and the interrupt flag are out of reach", 10
ok_len  equ $ - ok
no:     db "wall: a program got through", 10
no_len  equ $ - no

section .bss
status: resd 1
