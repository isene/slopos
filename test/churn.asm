; churn: makes a file of 4 MiB in /tmp, closes it and deletes it, 300 times over:
; 2.4 GiB of files that come and go, more than the 1 GiB the files have. Each one must
; take the room the last one left; a game that draws each frame as a new file does
; the same. Then a new file gets a byte written 64 KiB past its end: the 64 KiB before
; it must read as zeros, never as what the deleted files left in that room. Then
; ftruncate cuts that file to 4 bytes and grows it to 100: a byte written at 50 before
; must be gone (SQLite sizes its files this way), and F_GETLK must find no lock.
; Build: nasm -f elf64 churn.asm -o churn.o && ld churn.o -o churn
SIZE    equ 4 << 20
COUNT   equ 300
GAP     equ 65536

default rel
section .text
global _start
_start:
        cld
        lea rdi, [buf]                  ; the files hold 0xAA, so leftovers show
        mov al, 0xAA
        mov ecx, SIZE
        rep stosb
        mov r12d, COUNT
.one:   call make
        mov edi, eax
        mov eax, 1                      ; write(fd, buf, SIZE)
        lea rsi, [buf]
        mov edx, SIZE
        syscall
        cmp rax, SIZE
        jne full
        mov eax, 3                      ; close
        syscall
        mov eax, 87                     ; unlink
        lea rdi, [path]
        syscall
        test rax, rax
        jnz fail
        dec r12d
        jnz .one
        call make                       ; a write past the end
        mov r13d, eax
        mov edi, eax
        mov eax, 8                      ; lseek(fd, GAP, SEEK_SET)
        mov esi, GAP
        xor edx, edx
        syscall
        mov edi, r13d
        mov eax, 1                      ; write(fd, "x", 1)
        lea rsi, [x]
        mov edx, 1
        syscall
        cmp rax, 1
        jne fail
        mov edi, r13d
        mov eax, 8                      ; lseek(fd, 0, SEEK_SET)
        xor esi, esi
        xor edx, edx
        syscall
        mov edi, r13d
        xor eax, eax                    ; read(fd, buf, GAP + 1)
        lea rsi, [buf]
        mov edx, GAP + 1
        syscall
        cmp rax, GAP + 1
        jne fail
        lea rdi, [buf]
        xor eax, eax
        mov ecx, GAP
        repe scasb
        jne stale
        cmp byte [buf + GAP], 'x'
        jne fail
        mov edi, r13d
        mov eax, 18                     ; pwrite(fd, "x", 1, 50)
        lea rsi, [x]
        mov edx, 1
        mov r10d, 50
        syscall
        cmp rax, 1
        jne fail
        mov edi, r13d
        mov eax, 77                     ; ftruncate(fd, 4)
        mov esi, 4
        syscall
        test rax, rax
        jnz trunc
        mov edi, r13d
        mov eax, 5                      ; fstat: 4 bytes now
        lea rsi, [st]
        syscall
        cmp qword [st + 48], 4
        jne trunc
        mov edi, r13d
        mov eax, 77                     ; ftruncate(fd, 100)
        mov esi, 100
        syscall
        test rax, rax
        jnz trunc
        mov edi, r13d
        mov eax, 17                     ; pread(fd, buf, 100, 0): 4 zeros from the gap,
        lea rsi, [buf]                  ; then 96 the growth made, the x among them
        mov edx, 200
        xor r10d, r10d
        syscall
        cmp rax, 100
        jne trunc
        lea rdi, [buf]
        xor eax, eax
        mov ecx, 100
        repe scasb
        jne trunc
        mov word [lk], 1                ; fcntl(fd, F_GETLK, {F_WRLCK})
        mov edi, r13d
        mov eax, 72
        mov esi, 5
        lea rdx, [lk]
        syscall
        test rax, rax
        jnz trunc
        cmp word [lk], 2                ; F_UNLCK: nobody holds it
        jne trunc
        mov eax, 87                     ; unlink
        lea rdi, [path]
        syscall
        lea rsi, [ok]
        mov edx, ok_len
        xor ebx, ebx
        jmp say

; make: eax = /tmp/churn, made anew for reading and writing.
make:   mov eax, 2                      ; open(path, O_RDWR | O_CREAT | O_TRUNC, 0644)
        lea rdi, [path]
        mov esi, 0x242
        mov edx, 0o644
        syscall
        test rax, rax
        js fail
        ret

full:   lea rsi, [nofit]
        mov edx, nofit_len
        jmp out
stale:  lea rsi, [left]
        mov edx, left_len
        jmp out
trunc:  lea rsi, [cut]
        mov edx, cut_len
        jmp out
fail:   lea rsi, [no]
        mov edx, no_len
out:    mov ebx, 1
say:    mov edi, 1
        mov eax, 1                      ; write
        syscall
        mov edi, ebx
        mov eax, 231                    ; exit_group
        syscall

section .rodata
path:   db "/tmp/churn", 0
x:      db "x"
ok:     db "churn: 300 files of 4 MiB came and went, a write past the end left zeros, ftruncate cut and grew a file, and F_GETLK found no lock", 10
ok_len  equ $ - ok
nofit:  db "churn: a file no longer fit: deleted files kept their room", 10
nofit_len equ $ - nofit
left:   db "churn: a write past the end showed what a deleted file left", 10
left_len equ $ - left
cut:    db "churn: ftruncate or F_GETLK went wrong", 10
cut_len equ $ - cut
no:     db "churn: a system call failed", 10
no_len  equ $ - no

section .bss
buf:    resb SIZE
st:     resb 144
lk:     resb 32
