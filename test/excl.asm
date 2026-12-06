; excl: a test of open() with O_CREAT and O_EXCL. It makes /tmp/excl, a file that must not be
; there yet, twice, and prints "EXCL" and how each try went: 0 when it opened, E when open
; said EEXIST, ? for anything else. The right answer is "EXCL 0 E".
; Build: nasm -f elf64 excl.asm -o excl.o && ld excl.o -o excl
default rel
section .text
global _start
_start:
        mov eax, 87                     ; unlink("/tmp/excl"), left from a run before
        lea rdi, [path]
        syscall
        call try
        mov [msg + 5], al
        call try
        mov [msg + 7], al
        mov eax, 1
        mov edi, 1
        lea rsi, [msg]
        mov edx, msg_len
        syscall
        mov eax, 60
        xor edi, edi
        syscall

try:    mov eax, 2                      ; open(path, O_WRONLY | O_CREAT | O_EXCL, 0600)
        lea rdi, [path]
        mov esi, 0xC1
        mov edx, 0o600
        syscall
        test eax, eax
        js .err
        mov edi, eax
        mov eax, 3                      ; close it
        syscall
        mov al, '0'
        ret
.err:   cmp eax, -17                    ; EEXIST
        mov al, 'E'
        je .r
        mov al, '?'
.r:     ret

section .data
path:   db "/tmp/excl", 0
msg:    db "EXCL ? ?", 10
msg_len equ $ - msg
