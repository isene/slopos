; modes: a test of file modes, as ssh-keygen needs them: it saves a private key under
; umask 077, and ssh refuses a key that others can read. umask, open's mode, chmod,
; fchmod, O_TRUNC keeping a file's mode, a child getting its parent's umask, and
; lseek on /dev/null saying 0, as ssh needs with UserKnownHostsFile=/dev/null. It
; prints "modes: " and one letter a check, y when right and n when not. The right
; answer is "modes: yyyyyyyy".
; Build: nasm -f elf64 modes.asm -o modes.o && ld modes.o -o modes
default rel
section .text
global _start
_start:
        lea r15, [msg + 7]              ; where the next letter goes
        mov eax, 87                     ; unlink(path): start with none
        lea rdi, [path]
        syscall
        mov eax, 95                     ; umask(077): the old one was 022
        mov edi, 0o77
        syscall
        cmp eax, 0o22
        call put
        mov eax, 2                      ; open(path, O_CREAT | O_WRONLY, 0644)
        lea rdi, [path]
        mov esi, 0x41
        mov edx, 0o644
        syscall
        mov r12d, eax                   ; r12 = its fd
        call mode                       ; 0600: the umask took the rest
        cmp eax, 0o600
        call put
        mov eax, 90                     ; chmod(path, 0640)
        lea rdi, [path]
        mov esi, 0o640
        syscall
        call mode
        cmp eax, 0o640
        call put
        mov eax, 91                     ; fchmod(fd, 0604)
        mov edi, r12d
        mov esi, 0o604
        syscall
        call mode
        cmp eax, 0o604
        call put
        mov eax, 95                     ; umask(027): the old one was 077
        mov edi, 0o27
        syscall
        cmp eax, 0o77
        call put
        mov eax, 3                      ; close it, then open it again with O_TRUNC:
        mov edi, r12d                   ; it keeps 0604
        syscall
        mov eax, 2
        lea rdi, [path]
        mov esi, 0x241
        mov edx, 0o666
        syscall
        mov r12d, eax
        call mode
        cmp eax, 0o604
        call put
        mov eax, 57                     ; fork: the child's umask is 027 too
        syscall
        test eax, eax
        jnz .parent
        mov eax, 95
        xor edi, edi
        syscall
        xor edi, edi
        cmp eax, 0o27
        setne dil
        mov eax, 60
        syscall
.parent:
        mov edi, eax                    ; wait4(child, &status, 0, 0)
        mov eax, 61
        lea rsi, [status]
        xor edx, edx
        xor r10d, r10d
        syscall
        cmp dword [status], 0
        call put
        mov eax, 87                     ; unlink(path)
        lea rdi, [path]
        syscall
        mov eax, 2                      ; open /dev/null to write: lseek says 0
        lea rdi, [null]
        mov esi, 1
        syscall
        mov edi, eax
        mov eax, 8                      ; lseek(fd, 0, SEEK_END)
        xor esi, esi
        mov edx, 2
        syscall
        test rax, rax
        call put
        mov byte [r15], 10
        lea rdx, [r15 + 1]
        lea rsi, [msg]
        sub rdx, rsi
        mov eax, 1
        mov edi, 1
        syscall
        mov eax, 60
        xor edi, edi
        syscall

mode:   mov eax, 5                      ; fstat(r12, st): eax = its mode bits
        mov edi, r12d
        lea rsi, [st]
        syscall
        mov eax, [st + 24]
        and eax, 0o7777
        ret

put:    mov cl, 'y'                     ; the next letter: y when ZF is set
        je .p
        mov cl, 'n'
.p:     mov [r15], cl
        inc r15
        ret

section .data
msg:    db "modes: nnnnnnnn", 10
path:   db "/tmp/modes-test", 0
null:   db "/dev/null", 0

section .bss
st:     resb 144
status: resd 1
