; wall: a test of the wall around programs. Three children each try one thing a program
; must not do: read memory through the base's own map, read a port, and turn interrupts
; off. The linux brick must end each one, as if by SIGSEGV. Then a thread looks for
; what the main thread's system call saved (where it goes back to) on the main thread's
; stack, and changes it; a system call runs on a kernel stack, so it must find nothing.
; A touch of the files' memory must not take memory, and a system call handed one of
; the base's addresses, as an argument or inside an iovec, must answer EFAULT.
; Build: nasm -f elf64 wall.asm -o wall.o && ld wall.o -o wall
PHYS    equ 0xFFFF800000000000              ; where the base sees all memory
LX_TOP  equ 64 << 30                        ; the end of a program's room

default rel
section .text
global _start
_start:
        xor r12d, r12d                  ; which try: 0, 1, 2
.try:   mov eax, 57                     ; fork
        syscall
        test rax, rax
        js fail
        jz child
        mov edi, -1
        lea rsi, [status]
        xor edx, edx
        xor r10d, r10d
        mov eax, 61                     ; wait4
        syscall
        test rax, rax
        js fail
        mov eax, [status]
        and eax, 0x7F
        cmp eax, 11                     ; ended, as by SIGSEGV
        jne fail
        inc r12d
        cmp r12d, 3
        jb .try

        mov r12d, 3                     ; the files' memory: a touch takes none of it.
.mem:   lea rdi, [mem1]                 ; Three tries, since another program may take
        call meminfo                    ; some meanwhile
        mov r13, rax
        mov eax, 57                     ; fork
        syscall
        test rax, rax
        js fail
        jz toucher
        mov edi, -1
        lea rsi, [status]
        xor edx, edx
        xor r10d, r10d
        mov eax, 61                     ; wait4
        syscall
        mov eax, [status]
        and eax, 0x7F
        cmp eax, 11
        jne fail
        lea rdi, [mem2]
        call meminfo
        cmp rax, r13
        jne .again
        lea rsi, [mem1]
        lea rdi, [mem2]
        mov rcx, r13
        repe cmpsb
        je .memok
.again: dec r12d
        jnz .mem
        jmp fail
.memok:
        mov eax, 22                     ; pipe
        lea rdi, [fds]
        syscall
        test rax, rax
        jnz fail
        mov eax, 56                     ; clone: a thread, on a stack of its own
        mov edi, 0x10F00                ; CLONE_VM, FS, FILES, SIGHAND, THREAD
        lea rsi, [tstack_top]
        xor edx, edx
        xor r10d, r10d
        xor r8d, r8d
        syscall
        test rax, rax
        js fail
        jz thread
        mov [main_rsp], rsp
        mov edi, [fds]
        lea rsi, [byte1]
        mov edx, 1
        xor eax, eax                    ; read: wait for the thread's byte
        syscall
back:   cmp rax, 1                      ; where the read goes back to
        jne fail
        mov edi, [fds + 4]              ; the base's addresses handed to system calls
        mov rsi, PHYS
        mov edx, 8
        mov eax, 1                      ; write, from the base's memory
        syscall
        cmp rax, -14                    ; EFAULT
        jne fail
        mov edi, [fds + 4]
        lea rsi, [iov]
        mov edx, 1
        mov eax, 20                     ; writev, the base's memory in an iovec
        syscall
        cmp rax, -14
        jne fail
        mov edi, [fds + 4]
        mov rsi, LX_TOP
        mov edx, 8
        mov eax, 1                      ; write, from past the program's room
        syscall
        cmp rax, -14
        jne fail
        mov edi, [fds + 4]
        mov esi, 0x5401                 ; TCGETS writes to its argument
        mov rdx, PHYS
        mov eax, 16                     ; ioctl
        syscall
        cmp rax, -14
        jne fail
        lea rdi, [byte1]                ; a wake has no timeout, so r10 may be anything
        mov esi, 1                      ; FUTEX_WAKE
        mov edx, 1
        mov r10, PHYS
        mov eax, 202                    ; futex
        syscall
        test rax, rax
        js fail
        lea rsi, [ok]
        mov edx, ok_len
        xor ebx, ebx
        jmp say

thread: lea rdi, [nap]                  ; let the main thread start waiting
        xor esi, esi
        mov eax, 35                     ; nanosleep
        syscall
        mov rdi, [main_rsp]             ; below its stack pointer: a saved "back"?
        lea rcx, [rdi - 1024]
        lea rax, [back]
        lea rdx, [gotcha]
.s:     cmp [rcx], rax
        jne .n
        mov [rcx], rdx
.n:     add rcx, 8
        cmp rcx, rdi
        jb .s
        mov edi, [fds + 4]
        lea rsi, [byte1]
        mov edx, 1
        mov eax, 1                      ; write: wake the main thread
        syscall
        xor edi, edi
        mov eax, 60                     ; exit: this thread
        syscall

gotcha: jmp fail                        ; the main thread came here: the change worked

toucher: imul rax, r12, -0x200000       ; one of the files' top pieces, a new one each try
        mov al, [rax]
        jmp child.lived

; meminfo: rdi = a buffer of 256 bytes; rax = the bytes /proc/meminfo put there.
meminfo:
        push rdi
        lea rdi, [mpath]
        xor esi, esi
        mov eax, 2                      ; open
        syscall
        pop rsi
        test rax, rax
        js fail
        push rax
        mov edi, eax
        mov edx, 256
        xor eax, eax                    ; read
        syscall
        pop rdi
        push rax
        mov eax, 3                      ; close
        syscall
        pop rax
        ret

child:  cmp r12d, 1
        je .port
        ja .cli
        mov rax, PHYS
        mov al, [rax]                   ; the first byte of memory
        jmp .lived
.port:  in al, 0x80                     ; a port nothing listens to
        jmp .lived
.cli:   cli
        sti
.lived: xor edi, edi                    ; it got through: wall sees a plain exit
        mov eax, 60
        syscall

fail:   lea rsi, [no]
        mov edx, no_len
        mov ebx, 1
say:    mov edi, 1
        mov eax, 1                      ; write
        syscall
        mov edi, ebx
        mov eax, 231                    ; exit_group
        syscall

section .rodata
ok:     db "wall: the base's memory, the ports, the interrupt flag and a thread's saved registers are out of reach, also through system calls", 10
ok_len  equ $ - ok
no:     db "wall: a program got through", 10
no_len  equ $ - no
nap:    dq 0, 100000000                 ; 100 ms
iov:    dq PHYS, 8
mpath:  db "/proc/meminfo", 0

section .bss
status: resd 1
fds:    resd 2
byte1:  resb 1
        alignb 16
main_rsp: resq 1
tstack: resb 4096
mem1:   resb 256
mem2:   resb 256
tstack_top:
