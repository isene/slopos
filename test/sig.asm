; sig: signals with handlers, as astro and frame use them for the live wallpaper.
; It sets a handler for SIGUSR1 and sends itself the signal: the handler must run, and
; every register must come back as it was, though the handler wipes them. A blocked
; signal must wait until it is unblocked. A child signals it while it waits in poll:
; poll must end with EINTR. Then /proc/self/status must show the handler in SigCgt,
; and /proc must list this program as a folder named by its pid. Last, kill(-group)
; must end a child put in a group of its own, and closing a terminal's master side
; must wake a child asleep in a read of its slave side with SIGHUP, whose handler ends
; it, as bare's does when its glass closes. Last, a thread asleep on a futex: tgkill
; must end that wait with EINTR and run the handler in that thread, and rt_sigsuspend
; must wait for the next signal and give back the mask from before it. Bun's garbage
; collector pauses its threads so.
; Build: nasm -f elf64 sig.asm -o sig.o && ld sig.o -o sig
SIGUSR1     equ 10
SIGUSR2     equ 12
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
        je groups
.next:  movzx eax, word [r14 + 16]
        add r14, rax
        sub r13, rax
        jg .rec
        jmp .batch

groups: mov eax, 57                     ; fork a child that sleeps 3 s
        syscall
        test eax, eax
        js fail
        jz sleeper
        mov r12d, eax
        mov eax, 109                    ; setpgid(child, 0): a group of its own,
        mov edi, r12d                   ; as a shell makes for a job
        xor esi, esi
        syscall
        test rax, rax
        jnz grp
        mov eax, 62                     ; kill(-child, SIGTERM)
        mov edi, r12d
        neg edi
        mov esi, 15
        syscall
        test rax, rax
        jnz grp
        call reap
        cmp eax, 15                     ; ended by SIGTERM, not after its sleep
        jne grp

        mov eax, 2                      ; a terminal: open /dev/ptmx
        lea rdi, [ptmx]
        mov esi, 2                      ; O_RDWR
        syscall
        test eax, eax
        js fail
        mov r13d, eax
        mov eax, 16                     ; ioctl(TIOCGPTN): its number
        mov edi, r13d
        mov esi, 0x80045430
        lea rdx, [ptn]
        syscall
        test rax, rax
        jnz fail
        mov eax, [ptn]
        add al, '0'
        mov [pts + 9], al
        mov eax, 57                     ; fork a child that opens the slave side
        syscall
        test eax, eax
        js fail
        jz hupkid
        mov r12d, eax
        mov eax, 35                     ; give it 200 ms to open it
        lea rdi, [naptime]
        xor esi, esi
        syscall
        mov eax, 3                      ; close the master side, as a glass that ends
        mov edi, r13d
        syscall
        mov r15d, 20                    ; up to 2 s for the child to end
.hw:    mov eax, 61                     ; wait4(child, &status, WNOHANG, 0)
        mov edi, r12d
        lea rsi, [wst]
        mov edx, 1
        xor r10d, r10d
        syscall
        cmp eax, r12d
        je .hd
        mov eax, 35
        lea rdi, [nap100]
        xor esi, esi
        syscall
        dec r15d
        jnz .hw
        mov eax, 62                     ; still asleep in its read: SIGKILL
        mov edi, r12d
        mov esi, 9
        syscall
        call reap
        jmp hup
.hd:    cmp dword [wst], 7 << 8         ; its SIGHUP handler ended it with 7
        jne hup

        mov eax, 13                     ; rt_sigaction(SIGUSR2, tact)
        mov edi, SIGUSR2
        lea rsi, [tact]
        xor edx, edx
        mov r10d, 8
        syscall
        test rax, rax
        jnz fail
        mov eax, 56                     ; clone(VM, FS, FILES, SIGHAND, THREAD, stack)
        mov edi, 0x10f00
        lea rsi, [tstack + 8192]
        xor edx, edx
        xor r10d, r10d
        xor r8d, r8d
        syscall
        test rax, rax
        jz tbody
        js fail
        mov r12d, eax                   ; the thread
        call tnap                       ; asleep in its futex wait by now
        call tkill
        mov r15d, 30                    ; 3 s at most
.w1:    cmp dword [tstep], 1
        jae .s1
        call tnap
        dec r15d
        jnz .w1
        jmp tgk
.s1:    cmp dword [tres1], -4           ; EINTR
        jne tgk
        cmp [htid], r12d                ; its handler ran in the thread
        jne tgk
        call tnap                       ; in rt_sigsuspend by now
        cmp dword [tstep], 2            ; or past it with no signal: it did not wait
        je susp
        call tkill
        mov r15d, 30
.w2:    cmp dword [tstep], 2
        je .s2
        call tnap
        dec r15d
        jnz .w2
        jmp susp
.s2:    cmp dword [tres2], -4
        jne susp
        cmp dword [hcount], 2
        jne susp
        mov rax, [tmask]
        cmp rax, [usr12]
        jne susp
        jmp good

tnap:   mov eax, 35                     ; nanosleep 100 ms
        lea rdi, [nap100]
        xor esi, esi
        syscall
        ret
tkill:  mov eax, 234                    ; tgkill(pid, the thread, SIGUSR2)
        mov edi, [pid]
        mov esi, r12d
        mov edx, SIGUSR2
        syscall
        test rax, rax
        jnz fail
        ret

; tbody: the thread. A futex wait nobody ends, then rt_sigsuspend with SIGUSR1 and
; SIGUSR2 blocked before it, so a signal that comes early waits for it.
tbody:  mov eax, 202                    ; futex(&fword, FUTEX_WAIT, 0, NULL)
        lea rdi, [fword]
        xor esi, esi
        xor edx, edx
        xor r10d, r10d
        syscall
        mov [tres1], eax
        mov dword [tstep], 1
        mov eax, 14                     ; rt_sigprocmask(SIG_SETMASK, &usr12, 0, 8)
        mov edi, 2
        lea rsi, [usr12]
        xor edx, edx
        mov r10d, 8
        syscall
        mov eax, 130                    ; rt_sigsuspend(all but SIGUSR2, 8)
        lea rdi, [allbut2]
        mov esi, 8
        syscall
        mov [tres2], eax
        mov eax, 14                     ; rt_sigprocmask(SIG_SETMASK, 0, &tmask, 8)
        mov edi, 2
        xor esi, esi
        lea rdx, [tmask]
        mov r10d, 8
        syscall
        mov dword [tstep], 2
        mov eax, 60                     ; the thread ends
        xor edi, edi
        syscall
thand:  inc dword [hcount]              ; SIGUSR2: count, and keep which thread ran it
        mov eax, 186                    ; gettid
        syscall
        mov [htid], eax
        ret

; reap: wait for the child in r12; eax = the signal that ended it (0: it exited)
reap:   mov eax, 61                     ; wait4(child, &status, 0, 0)
        mov edi, r12d
        lea rsi, [wst]
        xor edx, edx
        xor r10d, r10d
        syscall
        mov eax, [wst]
        and eax, 0x7f
        ret

hupkid: mov eax, 3                      ; its copy of the master side goes
        mov edi, r13d
        syscall
        mov eax, 13                     ; rt_sigaction(SIGHUP, hupper)
        mov edi, 1
        lea rsi, [acthup]
        xor edx, edx
        mov r10d, 8
        syscall
        mov eax, 2                      ; open the slave side
        lea rdi, [pts]
        mov esi, 2
        syscall
        mov edi, eax                    ; and wait in a read of it
        xor eax, eax
        lea rsi, [buf]
        mov edx, 1
        syscall
        mov eax, 60                     ; the read ended, but no handler ran
        mov edi, 3
        syscall
hupper: mov eax, 60
        mov edi, 7
        syscall
sleeper: mov eax, 35                    ; sleep 3 s, then end as if nothing came
        lea rdi, [nap3]
        xor esi, esi
        syscall
        mov eax, 60
        xor edi, edi
        syscall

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
grp:    lea rsi, [m_grp]
        mov edx, m_grp_len
        jmp say
hup:    lea rsi, [m_hup]
        mov edx, m_hup_len
        jmp say
tgk:    lea rsi, [m_tgk]
        mov edx, m_tgk_len
        jmp say
susp:   lea rsi, [m_susp]
        mov edx, m_susp_len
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
acthup: dq hupper, SA_RESTORER, restorer, 0
tact:   dq thand, SA_RESTORER, restorer, 0
usr1:   dq 1 << (SIGUSR1 - 1)
usr12:  dq (1 << (SIGUSR1 - 1)) | (1 << (SIGUSR2 - 1))
allbut2: dq ~(1 << (SIGUSR2 - 1))
naptime: dq 0, 200000000
nap3:   dq 3, 0
nap100: dq 0, 100000000
ptmx:   db "/dev/ptmx", 0
pts:    db "/dev/pts/0", 0
status: db "/proc/self/status", 0
proc:   db "/proc", 0
want:   db "SigCgt:", 9, "0000000000000200", 10
WANT    equ $ - want
m_ok:   db "sig: a handler ran and kept every register, a blocked signal waited, poll ended with EINTR, /proc lists this program, kill reached a group, a closed terminal hung up its program, and tgkill woke a thread from a futex wait and from rt_sigsuspend", 10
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
m_grp:  db "sig: kill(-group) did not end the program in the group", 10
m_grp_len equ $ - m_grp
m_hup:  db "sig: closing a terminal did not hang up the program on its slave side", 10
m_hup_len equ $ - m_hup
m_tgk:  db "sig: tgkill did not end a thread's futex wait, or its handler ran in another thread", 10
m_tgk_len equ $ - m_tgk
m_susp: db "sig: rt_sigsuspend did not wait for the signal, or did not give the old mask back", 10
m_susp_len equ $ - m_susp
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
wst:    resd 1
ptn:    resd 1
name:   resb 16
buf:    resb BUF
fword:  resd 1
tres1:  resd 1
tres2:  resd 1
tstep:  resd 1
htid:   resd 1
hcount: resd 1
tmask:  resq 1
alignb 16
tstack: resb 8192
