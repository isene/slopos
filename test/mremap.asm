; mremap: a test of mremap, which Bun (and so Claude Code) uses to move its compiled
; code to a new place before it runs it. 3 MiB of memory get a mark in the first and
; the last byte. Check 1 grows the room to 5 MiB: it may move, and the marks come along.
; Check 2 moves it to a place reserved with mmap (MREMAP_FIXED): it lands there, with
; the marks. Check 3 shrinks it where it may not move: it stays where it is.
; It prints "mremap: " and one letter a check, y when right and n when not.
; The right answer is "mremap: yyy".
; Build: nasm -f elf64 mremap.asm -o mremap.o && ld mremap.o -o mremap
default rel
N       equ 3 << 20
section .text
global _start
_start:
        lea r15, [msg + 8]              ; where the next letter goes
        mov eax, 9                      ; mmap(0, N, read | write, private | anonymous)
        xor edi, edi
        mov esi, N
        mov edx, 3
        mov r10d, 0x22
        mov r8, -1
        xor r9d, r9d
        syscall
        cmp rax, -4096
        ja .out
        mov r12, rax
        mov byte [r12], 0x5A
        mov byte [r12 + N - 1], 0xA5
        mov eax, 25                     ; 1: mremap(a, N, 5 MiB, MREMAP_MAYMOVE)
        mov rdi, r12
        mov esi, N
        mov edx, 5 << 20
        mov r10d, 1
        xor r8d, r8d
        syscall
        cmp rax, -4096
        ja .out
        mov r12, rax
        call marks
        jne .n1
        cmp byte [r12 + (5 << 20) - 1], 0       ; the new part is empty
        jne .n1
        mov byte [r15], 'y'
.n1:    inc r15
        mov eax, 9                      ; a place of 4 MiB that nothing may touch yet
        xor edi, edi
        mov esi, 4 << 20
        xor edx, edx
        mov r10d, 0x22
        mov r8, -1
        xor r9d, r9d
        syscall
        cmp rax, -4096
        ja .out
        mov r13, rax
        mov eax, 25                     ; 2: mremap(b, N, N, MAYMOVE | FIXED, place)
        mov rdi, r12
        mov esi, N
        mov edx, N
        mov r10d, 3
        mov r8, r13
        syscall
        cmp rax, r13
        jne .out
        mov r12, rax
        call marks
        jne .n2
        mov byte [r15], 'y'
.n2:    inc r15
        mov eax, 25                     ; 3: mremap(place, N, 1 MiB, 0) stays
        mov rdi, r12
        mov esi, N
        mov edx, 1 << 20
        xor r10d, r10d
        xor r8d, r8d
        syscall
        cmp rax, r12
        jne .out
        cmp byte [r12], 0x5A
        jne .out
        mov byte [r15], 'y'
.out:   mov eax, 1
        mov edi, 1
        lea rsi, [msg]
        mov edx, msg_n
        syscall
        mov eax, 60
        xor edi, edi
        syscall

; marks: ZF set when the room at r12 has both marks.
marks:  cmp byte [r12], 0x5A
        jne .r
        cmp byte [r12 + N - 1], 0xA5
.r:     ret

section .data
msg:    db "mremap: nnn", 10
msg_n   equ $ - msg
