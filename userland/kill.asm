; kill: sends a signal to each program named by its number (ps shows them):
; kill [-N] pid ... The signal is 15 (TERM) when not given; -9 ends a program that
; will not stop. A pid below 0 names a whole group. Simpler has no call that sends
; a signal, so this tool is asm.
; Build: nasm -f elf64 kill.asm -o kill.o && ld kill.o -o kill
default rel
section .text
global _start
_start:
        mov rbx, [rsp]                  ; argc
        lea rbp, [rsp + 16]             ; argv[1]
        mov r12d, 15                    ; r12 = the signal
        xor r13d, r13d                  ; r13 = the exit status
        dec rbx
        jle usage
        mov rsi, [rbp]
        cmp byte [rsi], '-'
        jne .each
        cmp rbx, 1
        je usage                        ; a signal and no program
        inc rsi
        call num
        jc usage
        cmp eax, 64
        ja usage
        mov r12d, eax
        add rbp, 8
        dec rbx
.each:  mov r14, [rbp]                  ; r14 = the pid as typed
        add rbp, 8
        mov rsi, r14
        xor r15d, r15d                  ; r15 = 1 for a group
        cmp byte [rsi], '-'
        jne .p
        inc rsi
        inc r15d
.p:     call num
        jc .bad
        test r15d, r15d
        jz .k
        neg eax
.k:     movsxd rdi, eax
        mov esi, r12d
        mov eax, 62                     ; kill(pid, signal)
        syscall
        test rax, rax
        jz .next
.bad:   lea rsi, [no]
        mov edx, no_len
        call say
        mov rsi, r14
        xor edx, edx
.l:     cmp byte [rsi + rdx], 0
        je .w
        inc edx
        jmp .l
.w:     call say
        lea rsi, [nl]
        mov edx, 1
        call say
        mov r13d, 1
.next:  dec rbx
        jnz .each
        mov eax, 60
        mov edi, r13d
        syscall

num:                                    ; eax = the number at rsi; CF when it is none
        xor eax, eax
        cmp byte [rsi], 0
        je .no
.d:     movzx ecx, byte [rsi]
        test ecx, ecx
        jz .ok
        sub ecx, '0'
        cmp ecx, 9
        ja .no
        cmp eax, 100000000
        jae .no                         ; too big for a pid
        imul eax, eax, 10
        add eax, ecx
        inc rsi
        jmp .d
.ok:    clc
        ret
.no:    stc
        ret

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
no:     db "kill: no such program: "
no_len  equ $ - no
use:    db "usage: kill [-signal] pid ...", 10
use_len equ $ - use
nl:     db 10
