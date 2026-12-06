; mkdir: makes each folder named. -p first makes each folder above it that is
; missing, and says nothing when the folder is there already. Simpler has no call
; that makes a folder, so this tool is asm.
; Build: nasm -f elf64 mkdir.asm -o mkdir.o && ld mkdir.o -o mkdir
default rel
section .text
global _start
_start:
        mov rbx, [rsp]                  ; argc
        lea rbp, [rsp + 16]             ; argv[1]
        xor r12d, r12d                  ; r12 = 1 with -p
        xor r13d, r13d                  ; r13 = the exit status
        dec rbx
        jle usage
        mov rsi, [rbp]
        cmp word [rsi], "-p"
        jne .each
        cmp byte [rsi + 2], 0
        jne .each
        inc r12d
        add rbp, 8
        dec rbx
        jle usage
.each:  mov r14, [rbp]                  ; r14 = the folder's name
        add rbp, 8
        test r12d, r12d
        jz .one
        lea r15, [r14 + 1]              ; each folder above it, from the top down
.up:    cmp byte [r15], 0
        je .one
        cmp byte [r15], '/'
        jne .nx
        mov byte [r15], 0
        call make
        mov byte [r15], '/'
.nx:    inc r15
        jmp .up
.one:   call make
        test rax, rax
        jz .next
        cmp rax, -17                    ; EEXIST
        jne .bad
        test r12d, r12d
        jnz .next
.bad:   lea rsi, [no]
        mov edx, no_len
        call say
        mov rsi, r14
        call slen
        call say
        lea rsi, [nl]
        mov edx, 1
        call say
        mov r13d, 1
.next:  dec rbx
        jnz .each
        mov eax, 60
        mov edi, r13d
        syscall

make:                                   ; mkdir(r14, 0755)
        mov eax, 83
        mov rdi, r14
        mov esi, 0o755
        syscall
        ret

slen:                                   ; edx = the length of the text at rsi
        xor edx, edx
.l:     cmp byte [rsi + rdx], 0
        je .r
        inc edx
        jmp .l
.r:     ret

say:                                    ; write edx bytes at rsi to stderr
        mov eax, 1
        mov edi, 2
        syscall
        ret

usage:  lea rsi, [use]
        mov edx, use_len
        call say
        mov eax, 60
        mov edi, 1
        syscall

section .rodata
no:     db "mkdir: cannot make "
no_len  equ $ - no
use:    db "usage: mkdir [-p] folder ...", 10
use_len equ $ - use
nl:     db 10
