; secc: a test of seccomp filters, as sshd puts one on the part that reads from the
; network before a login: a small BPF program sees each system call and says go on,
; fail with an errno, send SIGSYS, or kill. Two filters stack (the call does what the
; strictest says), children and execve keep them, and a filter that jumps past its end
; is refused. A child with no filter, which sleeps while its parent gets them, keeps
; the arguments of its calls (once, all of them lost their first argument then).
; It prints "secc: " and one letter a check, y when right and n when not. The right
; answer is "secc: yyyyyyyyyyyyyyy".
; Build: nasm -f elf64 secc.asm -o secc.o && ld secc.o -o secc
default rel
section .text
global _start
_start:
        cmp qword [rsp], 2              ; run again by execve: the filter must still be
        jne .main                       ; there, so getpid fails
        mov eax, 39
        syscall
        xor edi, edi
        cmp rax, -1
        setne dil
        mov eax, 60
        syscall
.main:  mov eax, 89                     ; readlink /proc/self/exe: its own path
        lea rdi, [selfp]
        lea rsi, [path]
        mov edx, 255
        syscall
        lea r15, [msg + 6]              ; where the next letter goes
        mov eax, 157                    ; 1: prctl(PR_SET_NO_NEW_PRIVS, 1)
        mov edi, 38
        mov esi, 1
        xor edx, edx
        xor r10d, r10d
        xor r8d, r8d
        syscall
        test rax, rax
        call yes_if_z
        mov eax, 157                    ; 2: a filter that jumps past its end: EINVAL
        mov edi, 22
        mov esi, 2
        lea rdx, [pbad]
        syscall
        cmp rax, -22
        call yes_if_z
        mov eax, 57                     ; for 15: a child with no filter sleeps 50 ms,
        syscall                         ; then calls uname with a pointer
        test eax, eax
        jnz .kid
        mov eax, 35
        lea rdi, [ms50]
        xor esi, esi
        syscall
        mov eax, 63
        lea rdi, [uts]
        syscall
        xor edi, edi
        test rax, rax
        setnz dil
        mov eax, 60
        syscall
.kid:   mov [kid], eax
        mov eax, 157                    ; 3: prctl(PR_SET_SECCOMP, FILTER, A)
        mov edi, 22
        mov esi, 2
        lea rdx, [pa]
        syscall
        test rax, rax
        call yes_if_z
        mov eax, 39                     ; 4: getpid fails with EPERM
        syscall
        cmp rax, -1
        call yes_if_z
        mov eax, 1                      ; 5: write to fd 42 fails with 77: A looks at
        mov edi, 42                     ; the first argument
        lea rsi, [msg]
        mov edx, 1
        syscall
        cmp rax, -77
        call yes_if_z
        mov eax, 157                    ; 6: PR_GET_SECCOMP says 2, a filter
        mov edi, 21
        syscall
        cmp rax, 2
        call yes_if_z
        mov eax, 317                    ; 7: seccomp(SET_MODE_FILTER, 0, B)
        mov edi, 1
        xor esi, esi
        lea rdx, [pb]
        syscall
        test rax, rax
        call yes_if_z
        mov eax, 110                    ; 8: B makes getppid fail with ENOENT
        syscall
        cmp rax, -2
        call yes_if_z
        mov eax, 39                     ; 9: B allows getpid, but A's EPERM wins
        syscall
        cmp rax, -1
        call yes_if_z
        mov eax, 13                     ; 10: uname sends SIGSYS, and returns its own
        mov edi, 31
        lea rsi, [sa]
        xor edx, edx
        mov r10d, 8
        syscall
        mov eax, 63
        lea rdi, [uts]
        syscall
        cmp rax, 63                     ; number, as on Linux (the handler sees the call)
        jne .t10
        cmp byte [trapped], 1
.t10:   call yes_if_z
        mov eax, 57                     ; 11: a child keeps the filters: getpid fails
        syscall
        test eax, eax
        jnz .w11
        mov eax, 39
        syscall
        xor edi, edi
        cmp rax, -1
        setne dil
        mov eax, 60
        syscall
.w11:   mov edi, eax
        call reap
        test eax, eax
        call yes_if_z
        mov eax, 57                     ; 12: gettimeofday kills the child with SIGSYS
        syscall
        test eax, eax
        jnz .w12
        mov eax, 96
        lea rdi, [uts]
        xor esi, esi
        syscall
        mov eax, 60
        xor edi, edi
        syscall
.w12:   mov edi, eax
        call reap
        and eax, 0x7F
        cmp eax, 31
        call yes_if_z
        mov eax, 317                    ; 13: seccomp(GET_ACTION_AVAIL, ALLOW) says 0
        mov edi, 2
        xor esi, esi
        lea rdx, [allow]
        syscall
        test rax, rax
        call yes_if_z
        mov eax, 57                     ; 14: execve keeps the filters: run again, the
        syscall                         ; new program finds getpid failing
        test eax, eax
        jnz .w14
        mov eax, 59
        lea rdi, [path]
        lea rsi, [argv]
        mov [rsi], rdi
        lea rcx, [again]
        mov [rsi + 8], rcx
        lea rdx, [envp]
        syscall
        mov eax, 60
        mov edi, 2
        syscall
.w14:   mov edi, eax
        call reap
        test eax, eax
        call yes_if_z
        mov edi, [kid]                  ; 15: the child with no filter ended well
        call reap
        test eax, eax
        call yes_if_z
        mov eax, 1
        mov edi, 1
        lea rsi, [msg]
        mov edx, msglen
        syscall
        mov eax, 60
        xor edi, edi
        syscall

; yes_if_z: ZF set: the next letter is y, else n.
yes_if_z:
        mov al, 'n'
        jnz .n
        mov al, 'y'
.n:     mov [r15], al
        inc r15
        ret

; reap: edi = a child. wait4 for it; eax = its status.
reap:   mov eax, 61
        lea rsi, [status]
        xor edx, edx
        xor r10d, r10d
        syscall
        mov eax, [status]
        ret

; the SIGSYS handler: it notes that it ran
trap:   mov byte [trapped], 1
        ret
restore:
        mov eax, 15                     ; rt_sigreturn
        syscall

section .data
msg:    db "secc: nnnnnnnnnnnnnnn", 10
msglen  equ $ - msg
again:  db "again", 0
selfp:  db "/proc/self/exe", 0
allow:  dd 0x7FFF0000
ms50:   dq 0, 50000000
envp:   dq 0
sa:     dq trap, 0x04000004, restore, 0 ; SA_RESTORER | SA_SIGINFO
pa:     dw 15                           ; filter A
        dw 0, 0, 0
        dq fa
fa:     db 0x20, 0, 0, 0                ; 0: A = arch
        dd 4
        db 0x15, 0, 1, 0                ; 1: x86-64: on to 3
        dd 0xC000003E
        db 0x06, 0, 0, 0                ; 2: else kill
        dd 0x80000000
        db 0x20, 0, 0, 0                ; 3: A = the call
        dd 0
        db 0x15, 0, 0, 1                ; 4: getpid
        dd 39
        db 0x06, 0, 0, 0                ; 5: EPERM
        dd 0x00050001
        db 0x15, 0, 0, 1                ; 6: uname
        dd 63
        db 0x06, 0, 0, 0                ; 7: SIGSYS
        dd 0x00030000
        db 0x15, 0, 0, 1                ; 8: gettimeofday
        dd 96
        db 0x06, 0, 0, 0                ; 9: kill
        dd 0x80000000
        db 0x15, 0, 0, 3                ; 10: write: on to 11, else 14
        dd 1
        db 0x20, 0, 0, 0                ; 11: A = its first argument
        dd 16
        db 0x15, 0, 0, 1                ; 12: fd 42
        dd 42
        db 0x06, 0, 0, 0                ; 13: errno 77
        dd 0x0005004D
        db 0x06, 0, 0, 0                ; 14: allow
        dd 0x7FFF0000
pb:     dw 5                            ; filter B
        dw 0, 0, 0
        dq fb
fb:     db 0x20, 0, 0, 0                ; 0: A = the call
        dd 0
        db 0x15, 0, 1, 0                ; 1: getpid: allow (3)
        dd 39
        db 0x15, 0, 1, 0                ; 2: getppid: ENOENT (4), else allow (3)
        dd 110
        db 0x06, 0, 0, 0                ; 3: allow
        dd 0x7FFF0000
        db 0x06, 0, 0, 0                ; 4: ENOENT
        dd 0x00050002
pbad:   dw 2                            ; a jump past the end
        dw 0, 0, 0
        dq fbad
fbad:   db 0x15, 0, 5, 0
        dd 0
        db 0x06, 0, 0, 0
        dd 0x7FFF0000

section .bss
status: resd 1
kid:    resd 1
trapped: resb 1
        alignb 8
argv:   resq 3
uts:    resb 512
path:   resb 256
