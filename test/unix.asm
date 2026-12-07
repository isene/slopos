; unix: a test of Unix socket names, as ssh-agent, X11 and Syncthing's tools use them.
; A name is a path like any other: one with no leading / starts in the program's
; folder, and a program chroot shut in a folder reaches only names inside it. The
; parent listens on /tmp/u.sock and on /nowhere/z.sock, and from /tmp it connects to
; u.sock. A child shut in /tmp connects to /u.sock, which is /tmp/u.sock outside, and
; is refused at /nowhere/z.sock, which is outside its jail. Then the abstract name
; "\0/tmp/u.sock" must still meet the path, as X11 clients need. It prints "unix: "
; and one letter a check, y when right and n when not. The right answer is
; "unix: yyyy". An alarm ends it after 20 s, should a connect hang.
; Build: nasm -f elf64 unix.asm -o unix.o && ld unix.o -o unix
default rel
section .text
global _start
_start:
        mov eax, 37                     ; alarm(20)
        mov edi, 20
        syscall
        lea r15, [msg + 6]              ; where the next letter goes
        lea rsi, [u_abs]                ; listen on /tmp/u.sock and /nowhere/z.sock
        mov edx, U_ABS
        call listen_on
        lea rsi, [z_abs]
        mov edx, Z_ABS
        call listen_on
        mov eax, 80                     ; chdir(/tmp)
        lea rdi, [tmp]
        syscall
        lea rsi, [u_rel]                ; 1: u.sock from /tmp is /tmp/u.sock
        mov edx, U_REL
        call conn
        test rax, rax
        call put
        mov eax, 57                     ; fork: the child goes to jail in /tmp
        syscall
        test eax, eax
        jz child
        mov edi, eax                    ; wait4(child, &status, 0, 0)
        mov eax, 61
        lea rsi, [status]
        xor edx, edx
        xor r10d, r10d
        syscall
        mov ebx, [status]               ; its exit code: bit 0 when check 2 failed,
        test ebx, 0x7F                  ; bit 1 when check 3 did; a child killed
        jz .ex                          ; failed both
        mov ebx, 0x300
.ex:    test ebx, 0x100
        call put
        test ebx, 0x200
        call put
        lea rsi, [u_ab0]                ; 4: the abstract name meets the path
        mov edx, U_AB0
        call conn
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

child:  xor ebx, ebx                    ; ebx = a bit for each check that failed
        mov eax, 161                    ; chroot(/tmp)
        lea rdi, [tmp]
        syscall
        lea rsi, [u_jail]               ; 2: /u.sock in the jail is /tmp/u.sock
        mov edx, U_JAIL
        call conn
        test rax, rax
        jz .c3
        or ebx, 1
.c3:    lea rsi, [z_abs]                ; 3: /nowhere/z.sock is outside the jail:
        mov edx, Z_ABS                  ; refused, or ENOENT as on Linux
        call conn
        cmp rax, -111
        je .out
        cmp rax, -2
        je .out
        or ebx, 2
.out:   mov eax, 60
        mov edi, ebx
        syscall

; listen_on: rsi = a sockaddr_un, edx = its length. A new socket listens there.
listen_on:
        call sock
        mov eax, 49                     ; bind(fd, addr, len)
        syscall
        mov eax, 50                     ; listen(fd, 8)
        mov esi, 8
        syscall
        ret

; conn: rsi = a sockaddr_un, edx = its length. rax = what connect said.
conn:   call sock
        mov eax, 42                     ; connect(fd, addr, len)
        syscall
        ret

; sock: edi = a new AF_UNIX stream socket. Keeps rsi and rdx.
sock:   push rsi
        push rdx
        mov eax, 41                     ; socket(AF_UNIX, SOCK_STREAM, 0)
        mov edi, 1
        mov esi, 1
        xor edx, edx
        syscall
        mov edi, eax
        pop rdx
        pop rsi
        ret

put:    mov cl, 'y'                     ; the next letter: y when ZF is set
        je .p
        mov cl, 'n'
.p:     mov [r15], cl
        inc r15
        ret

section .data
msg:    db "unix: nnnn", 10
tmp:    db "/tmp", 0
u_abs:  dw 1
        db "/tmp/u.sock", 0
U_ABS   equ $ - u_abs
z_abs:  dw 1
        db "/nowhere/z.sock", 0
Z_ABS   equ $ - z_abs
u_rel:  dw 1
        db "u.sock", 0
U_REL   equ $ - u_rel
u_jail: dw 1
        db "/u.sock", 0
U_JAIL  equ $ - u_jail
u_ab0:  dw 1                            ; abstract: a 0, then the name, no 0 after
        db 0, "/tmp/u.sock"
U_AB0   equ $ - u_ab0

section .bss
status: resd 1
