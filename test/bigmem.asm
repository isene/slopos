; bigmem: a test program for the linux brick's memory. It sets aside 8 GiB, more than
; the test machine has, and writes to both ends. Then 64 times over it touches 32 MiB
; and hands it back, 2 GiB in all, which fits only if handed-back memory is reused.
; Last, a child eats memory, a byte down a pipe for each 2 MiB, until SIGKILL ends it
; at its share: half the machine.
; Build: nasm -f elf64 bigmem.asm -o bigmem.o && ld bigmem.o -o bigmem
BIG     equ 8 << 30
ROUND   equ 32 << 20

default rel
section .text
global _start
_start:
        mov rsi, BIG
        call room
        mov byte [rax], 1               ; both ends of 8 GiB
        mov rcx, BIG - 1
        mov byte [rax + rcx], 2
        cmp byte [rax], 1
        jne fail
        mov rdi, rax
        mov rsi, BIG
        mov eax, 11                     ; munmap
        syscall
        test rax, rax
        jnz fail
        mov r12d, 64
.round: mov esi, ROUND
        call room
        mov rbx, rax
        xor ecx, ecx
.touch: mov byte [rbx + rcx], 7         ; one byte in each 2 MiB
        add rcx, 0x200000
        cmp rcx, ROUND
        jb .touch
        mov rdi, rbx
        mov esi, ROUND
        mov eax, 11
        syscall
        test rax, rax
        jnz fail
        dec r12d
        jnz .round
        lea rdi, [fds]
        mov eax, 22                     ; pipe
        syscall
        test rax, rax
        jnz fail
        mov eax, 57                     ; fork
        syscall
        test rax, rax
        js fail
        jz eat
        mov r13, rax                    ; the child
        mov edi, [fds + 4]
        mov eax, 3                      ; close the end it writes to
        syscall
        xor r12d, r12d                  ; its bytes: one per 2 MiB it got
.rd:    mov edi, [fds]
        lea rsi, [buf]
        mov edx, 256
        xor eax, eax                    ; read
        syscall
        test rax, rax
        jle .end
        add r12, rax
        jmp .rd
.end:   mov rdi, r13
        lea rsi, [status]
        xor edx, edx
        xor r10d, r10d
        mov eax, 61                     ; wait4
        syscall
        cmp rax, r13
        jne fail
        mov eax, [status]
        and eax, 0x7F
        cmp eax, 9                      ; SIGKILL
        jne greedy
        lea rdi, [info]
        mov eax, 99                     ; sysinfo
        syscall
        mov rax, [info + 32]            ; all the memory, in bytes
        shr rax, 22                     ; half of it, in 2 MiB pieces
        cmp r12, rax
        ja greedy
        sub rax, 8                      ; its code and stack are in its share too
        cmp r12, rax
        jb greedy
        lea rsi, [ok]
        mov edx, ok_len
        xor ebx, ebx
        jmp say

; eat: the child. Touch 2 MiB after 2 MiB of 8 GiB and say so for each.
eat:    mov edi, [fds]
        mov eax, 3                      ; close the end it reads
        syscall
        mov rsi, BIG
        call room
        mov rbx, rax
        xor r12d, r12d
.e:     mov byte [rbx + r12], 1
        mov edi, [fds + 4]
        lea rsi, [buf]
        mov edx, 1
        mov eax, 1                      ; write
        syscall
        add r12, 0x200000
        mov rax, BIG
        cmp r12, rax
        jb .e
        xor edi, edi                    ; never stopped: the parent says so
        mov eax, 60
        syscall

; room: rsi = how much. rax = that much fresh room, or it fails.
room:   xor edi, edi
        mov edx, 3                      ; read, write
        mov r10d, 0x4022                ; private, anonymous, no reserve
        mov r8, -1
        xor r9d, r9d
        mov eax, 9                      ; mmap
        syscall
        cmp rax, -4096
        ja fail
        ret

greedy: lea rsi, [much]
        mov edx, much_len
        mov ebx, 1
        jmp say
fail:   lea rsi, [no]
        mov edx, no_len
        mov ebx, 1
say:    mov edi, 1
        mov eax, 1                      ; write
        syscall
        mov edi, ebx
        mov eax, 60                     ; exit
        syscall

section .rodata
ok:     db "bigmem: 8 GiB set aside, 2 GiB used and given back, and a program that ate memory stopped at half", 10
ok_len  equ $ - ok
no:     db "bigmem: no room", 10
no_len  equ $ - no
much:   db "bigmem: a program that ate memory was not stopped at half", 10
much_len equ $ - much

section .bss
fds:    resd 2
status: resd 1
buf:    resb 256
info:   resb 112
