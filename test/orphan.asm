; orphan: a test of a vfork child whose parent is killed. The child runs on in its
; parent's memory, so the programs it starts next must not take the parent's place
; and wipe that memory from under it. It kills its parent, waits for the parent to be
; collected, starts 40 children (one is sure to land on a free place), and says so if
; it still runs.
; Build: nasm -f elf64 orphan.asm -o orphan.o && ld orphan.o -o orphan
default rel
section .text
global _start
_start:
        mov eax, 56                     ; clone(CLONE_VM | CLONE_VFORK | SIGCHLD, stack)
        mov edi, 0x4111
        lea rsi, [vstack + 4096]
        xor edx, edx
        xor r10d, r10d
        xor r8d, r8d
        syscall
        test rax, rax
        jz child
        mov eax, 60                     ; the parent never gets this far: it is killed
        mov edi, 1
        syscall

child:  mov eax, 110                    ; getppid
        syscall
        mov edi, eax
        mov eax, 62                     ; kill(parent, SIGKILL)
        mov esi, 9
        syscall
        mov eax, 35                     ; nanosleep: time for the shell to collect it
        lea rdi, [nap]
        xor esi, esi
        syscall
        mov ebx, 40
.fork:  mov eax, 57                     ; fork
        syscall
        test rax, rax
        jz kid
        dec ebx
        jnz .fork
        mov eax, 1                      ; still here, in its own memory
        mov edi, 1
        lea rsi, [msg]
        mov edx, msg_len
        syscall
.wait:  mov eax, 61                     ; wait4(-1, 0, 0, 0) until no child is left
        mov edi, -1
        xor esi, esi
        xor edx, edx
        xor r10d, r10d
        syscall
        test rax, rax
        jg .wait
        mov eax, 60
        xor edi, edi
        syscall

kid:    mov eax, 35                     ; each child holds its place half a second
        lea rdi, [nap2]
        xor esi, esi
        syscall
        mov eax, 60
        xor edi, edi
        syscall

section .rodata
nap:    dq 0, 300000000
nap2:   dq 0, 500000000
msg:    db "orphan: the vfork child ran on after its parent was killed", 10
msg_len equ $ - msg

section .bss
vstack: resb 4096
