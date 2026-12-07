; segv: a test of a CPU fault reaching the program's own SIGSEGV handler, as Go needs
; for its nil pointer panics. It reads address 0x18, and its handler (on its own
; stack, from sigaltstack) checks what it was told, then sends the program on past
; the read. It prints "segv: " and one letter a check, y when right and n when not.
; The right answer is "segv: yyyyyy".
; Build: nasm -f elf64 segv.asm -o segv.o && ld segv.o -o segv
default rel
SA_SIGINFO  equ 4
SA_RESTORER equ 0x04000000
SA_ONSTACK  equ 0x08000000
UC_RAX      equ 40 + 104        ; in the ucontext: its saved registers
UC_RCX      equ 40 + 112
UC_RIP      equ 40 + 128
section .text
global _start
_start:
        mov eax, 131                    ; sigaltstack(&alt, 0)
        lea rdi, [alt]
        xor esi, esi
        syscall
        mov eax, 13                     ; rt_sigaction(SIGSEGV, &act, 0, 8)
        mov edi, 11
        lea rsi, [act]
        xor edx, edx
        mov r10d, 8
        syscall
        mov eax, 0x5555                 ; marks, to find in the handler's ucontext
        mov ecx, 0x7777
fault:  mov rdx, [abs 0x18]             ; nothing is there
        jmp done                        ; the handler skips this
back:   lea rsi, [msg]
        mov edx, 13
        mov eax, 1
        mov edi, 1
        syscall
done:   mov eax, 60
        xor edi, edi
        syscall

handler:                                ; rdi = the signal, rsi = siginfo, rdx = ucontext
        lea r8, [msg + 6]
        cmp edi, 11                     ; SIGSEGV
        call put
        cmp dword [rsi + 8], 1          ; si_code: SEGV_MAPERR
        call put
        cmp qword [rsi + 16], 0x18      ; si_addr: what it read
        call put
        lea rax, [fault]
        cmp [rdx + UC_RIP], rax         ; where it was
        call put
        cmp qword [rdx + UC_RAX], 0x5555
        jne .no
        cmp qword [rdx + UC_RCX], 0x7777
.no:    call put
        lea rax, [altstk]               ; and it runs on its own stack
        cmp rsp, rax
        jb .off
        lea rax, [altstk + 16384]
        cmp rsp, rax
        jae .off
        cmp eax, eax
        jmp .on
.off:   test rsp, rsp
.on:    call put
        mov byte [r8], 10
        lea rax, [back]                 ; go on past the read
        mov [rdx + UC_RIP], rax
        ret

put:    mov al, 'y'                     ; the next letter: y when ZF is set
        je .p
        mov al, 'n'
.p:     mov [r8], al
        inc r8
        ret

restorer:
        mov eax, 15                     ; rt_sigreturn
        syscall

section .data
act:    dq handler, SA_SIGINFO | SA_RESTORER | SA_ONSTACK, restorer, 0
alt:    dq altstk, 0, 16384
msg:    db "segv: nnnnnn", 10

section .bss
alignb 16
altstk: resb 16384
