; sig: signals with handlers, as astro and frame use them for the live wallpaper.
; It sets a handler for SIGUSR1 and sends itself the signal: the handler must run, and
; every register must come back as it was, though the handler wipes them. A blocked
; signal must wait until it is unblocked. A child signals it while it waits in poll:
; poll must end with EINTR. Then /proc/self/status must show the handler in SigCgt,
; and /proc must list this program as a folder named by its pid.
; Build: nasm -f elf64 sig.asm -o sig.o && ld sig.o -o sig
SIGUSR1     equ 10
SA_RESTORER equ 0x04000000
SA_SIGINFO  equ 4                       ; Linux fills the siginfo only with this

%macro KEPT 2                           ; register, the value it had
        mov rax, %2
        cmp %1, rax
        jne regs
%endmacro

default rel
section .text
global _start
_start:
        cld
        mov eax, 39                     ; getpid
        syscall
        mov [pid], eax
        mov eax, 13                     ; rt_sigaction(SIGUSR1, act, 0, 8)
        mov edi, SIGUSR1
        lea rsi, [act]
        xor edx, edx
        mov r10d, 8
        syscall
        test rax, rax
        jnz fail

        mov rbx, 0x1111111111111111     ; a signal to itself, every register set
        mov rbp, 0x2222222222222222
        mov r12, 0x3333333333333333
        mov r13, 0x4444444444444444
        mov r14, 0x5555555555555555
        mov r15, 0x6666666666666666
        mov rdx, 0x7777777777777777
        mov r8, 0x0888888888888888
        mov r9, 0x0999999999999999
        mov r10, 0x0AAAAAAAAAAAAAAA
        mov rax, 0x0BBBBBBBBBBBBBBB
        movq xmm1, rax
        mov eax, 62                     ; kill(pid, SIGUSR1)
        mov edi, [pid]
        mov esi, SIGUSR1
        syscall
        test rax, rax
        jnz ran
        cmp dword [count], 1
        jne ran
        cmp dword [gotsig], SIGUSR1
        jne ran
        cmp dword [gotinfo], SIGUSR1
        jne ran
        KEPT rbx, 0x1111111111111111
        KEPT rbp, 0x2222222222222222
        KEPT r12, 0x3333333333333333
        KEPT r13, 0x4444444444444444
        KEPT r14, 0x5555555555555555
        KEPT r15, 0x6666666666666666
        KEPT rdx, 0x7777777777777777
        KEPT r8, 0x0888888888888888
        KEPT r9, 0x0999999999999999
        KEPT r10, 0x0AAAAAAAAAAAAAAA
        KEPT rsi, SIGUSR1
        mov eax, [pid]
        cmp rdi, rax
        jne regs
        movq rcx, xmm1
        KEPT rcx, 0x0BBBBBBBBBBBBBBB

        mov eax, 14                     ; rt_sigprocmask(SIG_BLOCK, SIGUSR1)
        xor edi, edi
        lea rsi, [usr1]
        xor edx, edx
        mov r10d, 8
        syscall
        mov eax, 62
        mov edi, [pid]
        mov esi, SIGUSR1
        syscall
        cmp dword [count], 1
        jne blocked                     ; it ran while blocked
        mov eax, 14                     ; SIG_UNBLOCK: now it runs
        mov edi, 1
        lea rsi, [usr1]
        xor edx, edx
        mov r10d, 8
        syscall
        cmp dword [count], 2
        jne blocked

        mov eax, 22                     ; pipe: a read end nobody writes to
        lea rdi, [fds]
        syscall
        test rax, rax
        jnz fail
        mov eax, 57                     ; fork
        syscall
        test eax, eax
        js fail
        jz child
        mov r12d, eax
        mov eax, [fds]
        mov [pfd], eax
        mov word [pfd + 4], 1           ; POLLIN
        mov eax, 7                      ; poll(pfd, 1, 5000)
        lea rdi, [pfd]
        mov esi, 1
        mov edx, 5000
        syscall
        cmp rax, -4
        jne intr
        cmp dword [count], 3
        jne intr
        mov eax, 61                     ; wait4(child, 0, 0, 0)
        mov edi, r12d
        xor esi, esi
        xor edx, edx
        xor r10d, r10d
        syscall

        mov eax, 2                      ; open /proc/self/status
        lea rdi, [status]
        xor esi, esi
        syscall
        test eax, eax
        js cgt
        mov edi, eax
        xor eax, eax                    ; read
        lea rsi, [buf]
        mov edx, 4096
        syscall
        mov r13, rax
        lea r14, [buf]
.s:     cmp r13, WANT
        jl cgt
        mov rsi, r14
        lea rdi, [want]
        mov ecx, WANT
        repe cmpsb
        je list
        inc r14
        dec r13
        jmp .s

list:   mov eax, [pid]                  ; the pid as a name
        lea rdi, [name + 15]
        mov byte [rdi], 0
        mov ecx, 10
.d:     xor edx, edx
        div ecx
        add dl, '0'
        dec rdi
        mov [rdi], dl
        test eax, eax
        jnz .d
        mov r15, rdi
        mov eax, 2                      ; open /proc as a folder
        lea rdi, [proc]
        mov esi, 0x10000                ; O_DIRECTORY
        syscall
        test eax, eax
        js nolist
        mov r12d, eax
.batch: mov eax, 217                    ; getdents64
        mov edi, r12d
        lea rsi, [buf]
        mov edx, BUF
        syscall
        test rax, rax
        jle nolist
        mov r13, rax
        lea r14, [buf]
.rec:   lea rsi, [r14 + 19]             ; its name
        mov rdi, r15
.c:     mov al, [rsi]
        cmp al, [rdi]
        jne .next
        inc rsi
        inc rdi
        test al, al
        jnz .c
        cmp byte [r14 + 18], 4          ; DT_DIR
        je good
.next:  movzx eax, word [r14 + 16]
        add r14, rax
        sub r13, rax
        jg .rec
        jmp .batch

child:  mov eax, 35                     ; nanosleep 200 ms, then signal the parent
        lea rdi, [naptime]
        xor esi, esi
        syscall
        mov eax, 62
        mov edi, [pid]
        mov esi, SIGUSR1
        syscall
        mov eax, 60
        xor edi, edi
        syscall

handler:                                ; counts, keeps what it got, wipes the rest
        inc dword [count]
        mov [gotsig], edi
        mov eax, [rsi]                  ; si_signo
        mov [gotinfo], eax
        xor ebx, ebx
        xor ebp, ebp
        xor r12d, r12d
        xor r13d, r13d
        xor r14d, r14d
        xor r15d, r15d
        xor edx, edx
        xor r8d, r8d
        xor r9d, r9d
        xor r10d, r10d
        xor esi, esi
        xor edi, edi
        pxor xmm1, xmm1
        ret
restorer:
        mov eax, 15                     ; rt_sigreturn
        syscall

good:   lea rsi, [m_ok]
        mov edx, m_ok_len
        jmp say
ran:    lea rsi, [m_ran]
        mov edx, m_ran_len
        jmp say
regs:   lea rsi, [m_regs]
        mov edx, m_regs_len
        jmp say
blocked: lea rsi, [m_blk]
        mov edx, m_blk_len
        jmp say
intr:   lea rsi, [m_intr]
        mov edx, m_intr_len
        jmp say
cgt:    lea rsi, [m_cgt]
        mov edx, m_cgt_len
        jmp say
nolist: lea rsi, [m_list]
        mov edx, m_list_len
        jmp say
fail:   lea rsi, [m_fail]
        mov edx, m_fail_len
say:    mov eax, 1
        mov edi, 1
        syscall
        mov eax, 60
        xor edi, edi
        syscall

section .data
act:    dq handler, SA_RESTORER | SA_SIGINFO, restorer, 0
usr1:   dq 1 << (SIGUSR1 - 1)
naptime: dq 0, 200000000
status: db "/proc/self/status", 0
proc:   db "/proc", 0
want:   db "SigCgt:", 9, "0000000000000200", 10
WANT    equ $ - want
m_ok:   db "sig: a handler ran and kept every register, a blocked signal waited, poll ended with EINTR, and /proc lists this program", 10
m_ok_len equ $ - m_ok
m_ran:  db "sig: kill did not run the handler", 10
m_ran_len equ $ - m_ran
m_regs: db "sig: a register changed across the handler", 10
m_regs_len equ $ - m_regs
m_blk:  db "sig: a blocked signal ran, or never ran once unblocked", 10
m_blk_len equ $ - m_blk
m_intr: db "sig: poll did not end with EINTR when a signal came", 10
m_intr_len equ $ - m_intr
m_cgt:  db "sig: /proc/self/status does not show the handler in SigCgt", 10
m_cgt_len equ $ - m_cgt
m_list: db "sig: /proc does not list this program", 10
m_list_len equ $ - m_list
m_fail: db "sig: a system call failed", 10
m_fail_len equ $ - m_fail

section .bss
BUF     equ 65536
pid:    resd 1
count:  resd 1
gotsig: resd 1
gotinfo: resd 1
fds:    resd 2
pfd:    resq 1
name:   resb 16
buf:    resb BUF
