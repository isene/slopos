; timeout: runs a command and stops it with SIGTERM when it runs longer than the time given,
; as Linux's timeout: timeout 5 cmd, timeout 0.5 cmd, timeout 2m cmd (s, m, h or d). The exit
; status is 124 when the time ran out, else the command's own; 0 means no time limit. A second
; child sleeps the time and ends, and whichever child ends first decides, so nothing wakes
; up in between to look.
; Build: nasm -f elf64 timeout.asm -o timeout.o && ld timeout.o -o timeout
default rel
section .text
global _start
_start:
        mov rbx, [rsp]                  ; argc
        lea rbp, [rsp + 8]              ; argv
        lea r15, [rbp + rbx * 8 + 8]    ; the settings
        cmp rbx, 3
        jb usage
        mov rsi, [rbp + 8]
        call duration
        mov [ts], rax
        mov [ts + 8], rdx
        lea rax, [rbp + 16]
        mov [cmd], rax                  ; the command's own argv
        mov rax, [ts]
        or rax, [ts + 8]
        jz child                        ; 0: no limit, so be the command
        mov eax, 57                     ; fork: the command
        syscall
        test rax, rax
        js nofork
        jz child
        mov r12, rax                    ; r12 = the command
        mov eax, 57                     ; fork: the sleeper
        syscall
        test rax, rax
        jz sleeper
        js .nosl
        mov r13, rax                    ; r13 = the sleeper
.wait:  mov eax, 61                     ; wait4(-1, &how, 0, 0): the first child to end
        mov rdi, -1
        lea rsi, [how]
        xor edx, edx
        xor r10d, r10d
        syscall
        cmp rax, -4                     ; EINTR
        je .wait
        cmp rax, r12
        je .done
        cmp rax, r13
        jne .wait
        mov eax, 62                     ; the time ran out: kill(command, SIGTERM)
        mov rdi, r12
        mov esi, 15
        syscall
        mov rdi, r12
        call reap
        mov edi, 124
        jmp exit
.done:  mov eax, 62                     ; the command ended first: the sleeper goes
        mov rdi, r13
        mov esi, 9
        syscall
        mov eax, [how]
        push rax
        mov rdi, r13
        call reap
        pop rax
        mov edx, eax
        and edx, 0x7F
        jz .code
        lea edi, [rdx + 128]            ; a signal ended it: 128 + its number
        jmp exit
.code:  shr eax, 8
        movzx edi, al
        jmp exit
.nosl:  mov eax, 62                     ; no sleeper: the command cannot run without one
        mov rdi, r12
        mov esi, 9
        syscall
        mov rdi, r12
        call reap
nofork: lea rsi, [m_fork]
        mov edx, m_fork_n
        call say
        mov edi, 125
exit:   mov eax, 60
        syscall

reap:   mov eax, 61                     ; wait4(rdi, &how, 0, 0) until it has ended
        lea rsi, [how]
        xor edx, edx
        xor r10d, r10d
        push rdi
        syscall
        pop rdi
        cmp rax, -4
        je reap
        ret

sleeper:
        mov eax, 35                     ; nanosleep(&ts, 0), then end
        lea rdi, [ts]
        xor esi, esi
        syscall
        mov eax, 60
        xor edi, edi
        syscall

; child: runs the command, from PATH when its name has no /, as xargs does.
child:  mov rsi, [cmd]
        mov rsi, [rsi]
        mov al, '/'
        call has
        jnc .path
        mov rdi, rsi                    ; a path: run it as it is
        call exec
        jmp .no
.path:  lea rsi, [path_set]             ; PATH from the settings, else /bin:/usr/bin
        mov r8, r15
.e:     mov rdi, [r8]
        test rdi, rdi
        jz .dirs
        add r8, 8
        mov rax, 'PATH=' & 0xFFFFFFFFFF
        mov rcx, [rdi]
        shl rcx, 24
        shr rcx, 24
        cmp rax, rcx
        jne .e
        lea rsi, [rdi + 5]
.dirs:  lea rdi, [pathbuf]              ; the next folder, then /, then the command
.d:     lodsb
        cmp al, ':'
        je .try
        test al, al
        jz .try
        lea rcx, [pathbuf + 4096]
        cmp rdi, rcx
        jae .d                          ; a folder name longer than that is cut
        stosb
        jmp .d
.try:   push rsi
        push rax
        mov byte [rdi], '/'
        inc rdi
        mov rsi, [cmd]
        mov rsi, [rsi]
        mov ecx, 255
.c:     lodsb
        stosb
        test al, al
        jz .run
        dec ecx
        jnz .c
        mov byte [rdi], 0
.run:   lea rdi, [pathbuf]
        call exec
        pop rax
        pop rsi
        test al, al
        jnz .dirs
.no:    lea rsi, [m_run]
        mov edx, m_run_n
        call say
        mov rsi, [cmd]
        mov rsi, [rsi]
        xor edx, edx
.l:     cmp byte [rsi + rdx], 0
        je .s
        inc edx
        jmp .l
.s:     call say
        lea rsi, [nl]
        mov edx, 1
        call say
        mov eax, 60
        mov edi, 127
        syscall

exec:   mov eax, 59                     ; execve(rdi, argv, settings): back only if it failed
        mov rsi, [cmd]
        mov rdx, r15
        syscall
        ret

has:    push rsi                        ; CF when the text at rsi has the byte al
.l:     mov cl, [rsi]
        test cl, cl
        jz .no
        cmp cl, al
        je .yes
        inc rsi
        jmp .l
.yes:   pop rsi
        stc
        ret
.no:    pop rsi
        clc
        ret

say:    mov eax, 1                      ; write edx bytes at rsi to stderr
        mov edi, 2
        syscall
        ret

usage:  lea rsi, [m_use]
        mov edx, m_use_n
        call say
        mov eax, 60
        mov edi, 125
        syscall

; duration: the time in the text at rsi ("5", "0.5", "2m"), as rax seconds and rdx
; nanoseconds. Bad text ends timeout.
duration:
        xor eax, eax                    ; the whole seconds
        xor ecx, ecx                    ; digits seen
.w:     movzx edx, byte [rsi]
        sub edx, '0'
        cmp edx, 9
        ja .frac
        imul rax, rax, 10
        add rax, rdx
        inc rsi
        inc ecx
        jmp .w
.frac:  xor r8d, r8d                    ; the nanoseconds
        mov r9d, 100000000              ; what the next digit is worth
        cmp byte [rsi], '.'
        jne .suf
        inc rsi
.f:     movzx edx, byte [rsi]
        sub edx, '0'
        cmp edx, 9
        ja .suf
        inc ecx
        imul edx, r9d
        add r8d, edx
        push rax
        mov eax, r9d
        xor edx, edx
        mov r10d, 10
        div r10d
        mov r9d, eax
        pop rax
        inc rsi
        jmp .f
.suf:   test ecx, ecx
        jz usage
        movzx edx, byte [rsi]
        mov r10d, 1
        test edx, edx
        jz .mul
        cmp byte [rsi + 1], 0
        jne usage
        cmp dl, 's'
        je .mul
        mov r10d, 60
        cmp dl, 'm'
        je .mul
        mov r10d, 3600
        cmp dl, 'h'
        je .mul
        mov r10d, 86400
        cmp dl, 'd'
        jne usage
.mul:   imul rax, r10
        push rax
        mov eax, r8d                    ; the nanoseconds times the same, which may make
        imul rax, r10                   ; whole seconds too
        xor edx, edx
        mov r11d, 1000000000
        div r11
        pop r8
        add rax, r8
        ret

section .rodata
path_set: db "/bin:/usr/bin", 0
m_run:  db "timeout: cannot run "
m_run_n equ $ - m_run
m_fork: db "timeout: cannot start a process", 10
m_fork_n equ $ - m_fork
m_use:  db "usage: timeout DURATION COMMAND [ARG]...", 10
m_use_n equ $ - m_use
nl:     db 10

section .bss
ts:     resq 2
cmd:    resq 1
how:    resd 1
        alignb 8
pathbuf: resb 4096 + 256
