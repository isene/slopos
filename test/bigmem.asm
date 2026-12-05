; bigmem: a test program for the linux brick's memory. It sets aside 8 GiB, more than
; the test machine has, and writes to both ends. Then 64 times over it touches 32 MiB
; and hands it back, 2 GiB in all, which fits only if handed-back memory is reused.
; Build: nasm -f elf64 bigmem.asm -o bigmem.o && ld bigmem.o -o bigmem
BIG     equ 8 << 30
ROUND   equ 32 << 20

default rel
section .text
global _start
_start:
        mov rsi, BIG
        call room
        mov byte [rax], 1               ; both ends of 8 GiB
        mov rcx, BIG - 1
        mov byte [rax + rcx], 2
        cmp byte [rax], 1
        jne fail
        mov rdi, rax
        mov rsi, BIG
        mov eax, 11                     ; munmap
        syscall
        test rax, rax
        jnz fail
        mov r12d, 64
.round: mov esi, ROUND
        call room
        mov rbx, rax
        xor ecx, ecx
.touch: mov byte [rbx + rcx], 7         ; one byte in each 2 MiB
        add rcx, 0x200000
        cmp rcx, ROUND
        jb .touch
        mov rdi, rbx
        mov esi, ROUND
        mov eax, 11
        syscall
        test rax, rax
        jnz fail
        dec r12d
        jnz .round
        lea rsi, [ok]
        mov edx, ok_len
        xor ebx, ebx
        jmp say

; room: rsi = how much. rax = that much fresh room, or it fails.
room:   xor edi, edi
        mov edx, 3                      ; read, write
        mov r10d, 0x4022                ; private, anonymous, no reserve
        mov r8, -1
        xor r9d, r9d
        mov eax, 9                      ; mmap
        syscall
        cmp rax, -4096
        ja fail
        ret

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
ok:     db "bigmem: 8 GiB set aside, 2 GiB used and given back", 10
ok_len  equ $ - ok
no:     db "bigmem: no room", 10
no_len  equ $ - no
