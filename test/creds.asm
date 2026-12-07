; creds: a test of user ids and chroot, as sshd's pre-login part needs them: it shuts
; itself in an empty folder and gives root up before it reads what the network sends.
; A child goes into /tmp/jail and becomes user 100; it must find no file outside, make
; its /f in the jail, make its /g with openat from a folder fd of its /, and fail to take
; root back, chroot again or signal its parent. It prints "creds: " and one letter a
; check, y when right and n when not. The right answer is "creds: yyyyyyyyyyyy".
; Build: nasm -f elf64 creds.asm -o creds.o && ld creds.o -o creds
default rel
section .text
global _start
_start:
        lea r15, [msg + 7]              ; where the next letter goes
        mov eax, 102                    ; getuid: 0
        syscall
        test eax, eax
        call put
        mov eax, 83                     ; mkdir /tmp/jail, with no f in it
        lea rdi, [jail]
        mov esi, 0o755
        syscall
        mov eax, 87
        lea rdi, [jailf]
        syscall
        mov eax, 87
        lea rdi, [jailg]
        syscall
        mov eax, 57                     ; fork: the child goes to jail
        syscall
        test eax, eax
        jz child
        mov edi, eax                    ; wait4(child, &status, 0, 0)
        mov eax, 61
        lea rsi, [status]
        xor edx, edx
        xor r10d, r10d
        syscall
        mov ebx, [status]               ; its exit code has a bit for each check that
        test ebx, 0x7F                  ; failed; a child killed failed them all
        jz .ex
        mov ebx, 0xFF00
.ex:    shr ebx, 8
        mov ebp, 8
.bits:  test bl, 1
        call put
        shr ebx, 1
        dec ebp
        jnz .bits
        mov eax, 4                      ; stat /tmp/jail/f: the child's /f is there
        lea rdi, [jailf]
        lea rsi, [st]
        syscall
        test rax, rax
        call put
        mov eax, 4                      ; and no /f outside
        lea rdi, [slashf]
        lea rsi, [st]
        syscall
        cmp rax, -2
        call put
        mov eax, 4                      ; stat /tmp/jail/g: openat made it in the jail
        lea rdi, [jailg]
        lea rsi, [st]
        syscall
        test rax, rax
        call put
        mov eax, 87                     ; unlink /tmp/jail/f and g, rmdir /tmp/jail
        lea rdi, [jailf]
        syscall
        mov eax, 87
        lea rdi, [jailg]
        syscall
        mov eax, 84
        lea rdi, [jail]
        syscall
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

child:  xor r14d, r14d                  ; r14 = a bit for each check that failed
        mov r13d, 1                     ; r13 = this check's bit
        mov eax, 161                    ; chroot(/tmp/jail)
        lea rdi, [jail]
        syscall
        test eax, eax
        call bit
        mov eax, 2                      ; open(/etc/passwd): not in the jail
        lea rdi, [passwd]
        xor esi, esi
        syscall
        cmp rax, -2
        call bit
        mov eax, 2                      ; open(/, O_DIRECTORY): its folder fd
        lea rdi, [root]
        mov esi, 0x10000
        syscall
        mov r12d, eax
        mov eax, 2                      ; nor up and out of it, by path or by openat
        lea rdi, [uppasswd]
        xor esi, esi
        syscall
        mov rbx, rax
        mov eax, 257
        mov edi, r12d
        lea rsi, [uppasswd + 1]
        xor edx, edx
        syscall
        cmp rax, rbx
        jne .up
        cmp rax, -2
.up:    call bit
        mov eax, 2                      ; open(/f, O_CREAT | O_WRONLY, 0600): made
        lea rdi, [slashf]               ; in the jail
        mov esi, 0x41
        mov edx, 0o600
        syscall
        shr rax, 63
        call bit
        mov eax, 257                    ; openat(/'s fd, "g", O_CREAT | O_WRONLY, 0600);
        mov edi, r12d                   ; the parent looks for it
        lea rsi, [gname]
        mov edx, 0x41
        mov r10d, 0o600
        syscall
        mov eax, 79                     ; getcwd: /
        lea rdi, [cwd]
        mov esi, 64
        syscall
        cmp word [cwd], "/"
        call bit
        mov eax, 105                    ; setuid(100); getuid says 100
        mov edi, 100
        syscall
        mov eax, 102
        syscall
        cmp eax, 100
        call bit
        mov eax, 105                    ; setuid(0) and chroot(/): EPERM, both
        xor edi, edi
        syscall
        mov ebx, eax
        mov eax, 161
        lea rdi, [root]
        syscall
        and eax, ebx
        cmp eax, -1
        call bit
        mov eax, 110                    ; kill(parent, 0): EPERM, not its to signal
        syscall
        mov edi, eax
        mov eax, 62
        xor esi, esi
        syscall
        cmp rax, -1
        call bit
        mov eax, 60
        mov edi, r14d
        syscall

bit:    je .ok                          ; ZF clear: this check failed
        or r14d, r13d
.ok:    shl r13d, 1
        ret

put:    mov cl, 'y'                     ; the next letter: y when ZF is set
        je .p
        mov cl, 'n'
.p:     mov [r15], cl
        inc r15
        ret

section .data
msg:    db "creds: nnnnnnnnnnnn", 10
jail:   db "/tmp/jail", 0
jailf:  db "/tmp/jail/f", 0
jailg:  db "/tmp/jail/g", 0
gname:  db "g", 0
slashf: db "/f", 0
passwd: db "/etc/passwd", 0
uppasswd: db "/../../etc/passwd", 0
root:   db "/", 0

section .bss
st:     resb 144
status: resd 1
cwd:    resb 64
