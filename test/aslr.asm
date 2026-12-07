; aslr: a program that may go anywhere (a PIE) lands at a random place at each execve,
; and so do its stack and the memory mmap gives it, as on Linux. An attack on sshd then
; cannot know in advance where its code or data are. This program runs itself again 4
; times (fork, then execve of /proc/self/exe with a word), and each run sends back where
; its code, its stack and an mmap are. A 4th check: a child copies code onto its stack
; and calls it, which must end it with SIGSEGV, as the stack holds no code. It prints
; "aslr: " and one letter a check, y when right (for the first three: a later run had it
; somewhere else than the first run did), n when not. The right answer is "aslr: yyyy"
; (all three later runs land where the first did one time in 512^3).
; Build: nasm -f elf64 aslr.asm -o aslr.o && ld -pie --no-dynamic-linker aslr.o -o aslr
default rel
section .text
global _start
_start:
        lea r12, [_start]               ; where its code is
        mov r13, rsp                    ; where its stack is
        mov eax, 9                      ; mmap 4 KiB
        xor edi, edi
        mov esi, 4096
        mov edx, 3
        mov r10d, 0x22
        mov r8, -1
        xor r9d, r9d
        syscall
        mov r14, rax                    ; where the mmap is
        cmp qword [rsp], 1
        je .first
        mov [got], r12                  ; a run of its own: send the three back
        mov [got + 8], r13
        mov [got + 16], r14
        mov eax, 1
        mov edi, 9
        lea rsi, [got]
        mov edx, 24
        syscall
        mov eax, 60
        xor edi, edi
        syscall
.first: mov eax, 89                     ; readlink /proc/self/exe: its own path
        lea rdi, [self]
        lea rsi, [path]
        mov edx, 255
        syscall
        test rax, rax
        jle .say
        mov eax, 22                     ; a pipe for the runs' answers
        lea rdi, [fds]
        syscall
        mov r15d, 4                     ; runs to go
.run:   mov eax, 57                     ; fork
        syscall
        test eax, eax
        jnz .wait
        mov eax, 33                     ; the child: the pipe's write end as fd 9
        mov edi, [fds + 4]
        mov esi, 9
        syscall
        mov eax, 59                     ; execve(path, [path, "again"], [])
        lea rdi, [path]
        lea rsi, [argv]
        lea rcx, [path]
        mov [rsi], rcx
        lea rcx, [again]
        mov [rsi + 8], rcx
        lea rdx, [envp]
        syscall
        mov eax, 60
        mov edi, 1
        syscall
.wait:  mov eax, 61                     ; wait4(-1, 0, 0, 0)
        mov rdi, -1
        xor esi, esi
        xor edx, edx
        xor r10d, r10d
        syscall
        mov eax, 0                      ; read its 24 bytes
        mov edi, [fds]
        lea rsi, [got]
        mov edx, 24
        syscall
        cmp rax, 24
        jne .nx
        cmp r15d, 4                     ; the first run: the later ones are held against
        jne .cmp                        ; it, as their stacks have the same words
        mov r12, [got]
        mov r13, [got + 8]
        mov r14, [got + 16]
        jmp .nx
.cmp:   cmp [got], r12
        je .s
        mov byte [msg + 6], 'y'
.s:     cmp [got + 8], r13
        je .m
        mov byte [msg + 7], 'y'
.m:     cmp [got + 16], r14
        je .nx
        mov byte [msg + 8], 'y'
.nx:    dec r15d
        jnz .run
        mov eax, 57                     ; 4: a child runs code from its stack
        syscall
        test eax, eax
        jnz .w4
        sub rsp, 16
        mov rax, [stub]
        mov [rsp], rax
        mov eax, [stub + 8]
        mov [rsp + 8], eax
        call rsp                        ; SIGSEGV here; else the stub exits with 42
        mov eax, 60
        mov edi, 1
        syscall
.w4:    mov edi, eax                    ; wait4(child, &status, 0, 0)
        mov eax, 61
        lea rsi, [status]
        xor edx, edx
        xor r10d, r10d
        syscall
        mov eax, [status]
        and eax, 0x7f
        cmp eax, 11
        jne .say
        mov byte [msg + 9], 'y'
.say:   mov eax, 1
        mov edi, 1
        lea rsi, [msg]
        mov edx, msglen
        syscall
        mov eax, 60
        xor edi, edi
        syscall

section .data
msg:    db "aslr: nnnn", 10
msglen  equ $ - msg
self:   db "/proc/self/exe", 0
again:  db "again", 0
envp:   dq 0
stub:   db 0xB8, 60, 0, 0, 0            ; mov eax, 60
        db 0xBF, 42, 0, 0, 0            ; mov edi, 42
        db 0x0F, 0x05                   ; syscall
        db 0, 0, 0, 0

section .bss
fds:    resd 2
got:    resq 3
argv:   resq 3
path:   resb 256
status: resd 1

section .note.GNU-stack noalloc noexec nowrite progbits ; Linux too: a stack with no code
