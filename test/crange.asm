; crange: a test of close_range, which glibc's posix_spawn (and so Python's subprocess)
; uses to close the files a new program should not get. Three copies of fd 1 are made.
; close_range(first, ~0, CLOSE_RANGE_CLOEXEC) marks the first to close on execve,
; close_range(first, ~0, 0) closes all three, and close_range(5, 3, 0) is refused with
; EINVAL. It prints "crange: " and one letter a check, y when right and n when not.
; The right answer is "crange: yyy".
; Build: nasm -f elf64 crange.asm -o crange.o && ld crange.o -o crange
default rel
section .text
global _start
_start:
        lea r15, [msg + 8]              ; where the next letter goes
        mov r12d, 3
.dup:   mov eax, 32                     ; dup(1), three times
        mov edi, 1
        syscall
        test eax, eax
        js .n1
        mov ebx, eax                    ; the last copy
        dec r12d
        jnz .dup
        lea r13d, [rbx - 2]             ; the first copy
        mov eax, 436                    ; 1: close_range(first, ~0, CLOEXEC)
        mov edi, r13d
        mov esi, -1
        mov edx, 4
        syscall
        test eax, eax
        jnz .n1
        mov eax, 72                     ; fcntl(first, F_GETFD) says FD_CLOEXEC
        mov edi, r13d
        mov esi, 1
        syscall
        cmp eax, 1
        jne .n1
        mov byte [r15], 'y'
.n1:    inc r15
        mov eax, 436                    ; 2: close_range(first, ~0, 0)
        mov edi, r13d
        mov esi, -1
        xor edx, edx
        syscall
        test eax, eax
        jnz .n2
        mov r12d, 3
.gone:  mov eax, 72                     ; each copy is closed: EBADF
        lea edi, [r13 + r12 - 1]
        mov esi, 1
        syscall
        cmp eax, -9
        jne .n2
        dec r12d
        jnz .gone
        mov byte [r15], 'y'
.n2:    inc r15
        mov eax, 436                    ; 3: close_range(5, 3, 0) is EINVAL
        mov edi, 5
        mov esi, 3
        xor edx, edx
        syscall
        cmp eax, -22
        jne .n3
        mov byte [r15], 'y'
.n3:    mov eax, 1                      ; and fd 1 still works
        mov edi, 1
        lea rsi, [msg]
        mov edx, msg_n
        syscall
        mov eax, 60
        xor edi, edi
        syscall

section .data
msg:    db "crange: nnn", 10
msg_n   equ $ - msg
