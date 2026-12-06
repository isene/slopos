; alarm: a test of alarm, setitimer and getitimer. alarm(5) and then alarm(0) must give 5
; back. A setitimer that comes every 50 ms must run the SIGALRM handler while the program
; sleeps, and each sleep must end early with EINTR; getitimer must show the 50 ms. Then it
; prints "ALARM OK", sets alarm(1) with no handler, and sleeps 5 s: SIGALRM must end it
; after one, so the shell sees status 142.
; Build: nasm -f elf64 alarm.asm -o alarm.o && ld alarm.o -o alarm
SIGALRM     equ 14
SA_RESTORER equ 0x04000000

default rel
section .text
global _start
_start:
        mov eax, 37                     ; alarm(5): there was none, so 0
        mov edi, 5
        syscall
        test rax, rax
        jnz bad
        mov eax, 37                     ; alarm(0): 5 seconds were left
        xor edi, edi
        syscall
        cmp rax, 5
        jne bad
        mov eax, 37                     ; alarm(0) again: none left
        xor edi, edi
        syscall
        test rax, rax
        jnz bad
        mov eax, 13                     ; rt_sigaction(SIGALRM, act, 0, 8)
        mov edi, SIGALRM
        lea rsi, [act]
        xor edx, edx
        mov r10d, 8
        syscall
        test rax, rax
        jnz bad
        mov eax, 38                     ; setitimer(ITIMER_REAL, every 50 ms, 0)
        xor edi, edi
        lea rsi, [every]
        xor edx, edx
        syscall
        test rax, rax
        jnz bad
        mov eax, 36                     ; getitimer(ITIMER_REAL, now): every 50 ms
        xor edi, edi
        lea rsi, [now]
        syscall
        test rax, rax
        jnz bad
        cmp qword [now], 0
        jne bad
        cmp qword [now + 8], 50000
        jne bad
        xor ebx, ebx                    ; sleeps cut short
.s:     mov eax, 35                     ; nanosleep(1 s): SIGALRM ends it with EINTR
        lea rdi, [sec]
        xor esi, esi
        syscall
        cmp rax, -4
        jne bad
        inc ebx
        cmp ebx, 3
        jb .s
        cmp dword [count], 3            ; the handler ran for each
        jb bad
        mov eax, 38                     ; setitimer(ITIMER_REAL, off, old): old had 50 ms
        xor edi, edi
        lea rsi, [off]
        lea rdx, [now]
        syscall
        test rax, rax
        jnz bad
        cmp qword [now + 8], 50000
        jne bad
        mov eax, 1
        mov edi, 1
        lea rsi, [m_ok]
        mov edx, m_ok_n
        syscall
        mov eax, 13                     ; SIGALRM back to what it does by itself: end
        mov edi, SIGALRM
        lea rsi, [dfl]
        xor edx, edx
        mov r10d, 8
        syscall
        mov eax, 37                     ; alarm(1), then a 5 s sleep it must not finish
        mov edi, 1
        syscall
        mov eax, 35
        lea rdi, [five]
        xor esi, esi
        syscall
        lea rsi, [m_late]
        mov edx, m_late_n
        jmp say

handler:
        inc dword [count]
        ret
restorer:
        mov eax, 15                     ; rt_sigreturn
        syscall

bad:    lea rsi, [m_bad]
        mov edx, m_bad_n
say:    mov eax, 1
        mov edi, 1
        syscall
        mov eax, 60
        mov edi, 1
        syscall

section .rodata
act:    dq handler, SA_RESTORER, restorer, 0
dfl:    dq 0, 0, 0, 0
every:  dq 0, 50000, 0, 50000           ; it_interval, then it_value
off:    dq 0, 0, 0, 0
sec:    dq 1, 0
five:   dq 5, 0
m_ok:   db "ALARM OK", 10
m_ok_n  equ $ - m_ok
m_bad:  db "ALARM BAD", 10
m_bad_n equ $ - m_bad
m_late: db "ALARM LATE", 10
m_late_n equ $ - m_late

section .bss
count:  resd 1
        alignb 8
now:    resq 4
