; excl: a test of open() with O_CREAT and O_EXCL. It makes /tmp/excl, a file that must not be
; there yet, twice, and prints "EXCL" and how each try went: 0 when it opened, E when open
; said EEXIST, ? for anything else. Then it opens the file and asks readlink for the name of
; /proc/self/fd/N, as Bun's realpath does: L when that is "/tmp/excl". The right answer is
; "EXCL 0 E L".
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
        call link
        mov [msg + 9], al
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

link:   mov eax, 2                      ; open(path, O_RDONLY)
        lea rdi, [path]
        xor esi, esi
        syscall
        test eax, eax
        js .bad
        add al, '0'                     ; the fd is one digit here
        mov [fdp + 14], al
        mov eax, 89                     ; readlink("/proc/self/fd/N", buf, 64)
        lea rdi, [fdp]
        lea rsi, [buf]
        mov edx, 64
        syscall
        cmp eax, path_len
        jne .bad
        cld
        lea rsi, [buf]
        lea rdi, [path]
        mov ecx, path_len
        repe cmpsb
        jne .bad
        mov al, 'L'
        ret
.bad:   mov al, '?'
        ret

section .data
path:   db "/tmp/excl"
path_len equ $ - path
        db 0
fdp:    db "/proc/self/fd/0", 0
msg:    db "EXCL ? ? ?", 10
msg_len equ $ - msg

section .bss
buf:    resb 64
