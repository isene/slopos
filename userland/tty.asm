; tty: prints the name of the terminal on stdin, or "not a tty" with exit status 1.
; -s prints nothing and only sets the exit status.
; Build: nasm -f elf64 tty.asm -o tty.o && ld tty.o -o tty
default rel
section .text
global _start

_start: xor ebx, ebx            ; 1: -s
        cmp qword [rsp], 2
        jb .q
        mov rsi, [rsp + 16]
        cmp word [rsi], "-s"
        jne .q
        cmp byte [rsi + 2], 0
        jne .q
        inc ebx
.q:     mov eax, 16             ; ioctl(0, TCGETS): a terminal answers
        xor edi, edi
        mov esi, 0x5401
        lea rdx, [st]
        syscall
        test rax, rax
        js .no
        test ebx, ebx
        jnz .end
        mov eax, 5              ; fstat(0): st_rdev says which terminal
        xor edi, edi
        lea rsi, [st]
        syscall
        mov rax, [st + 40]
        mov ecx, eax
        shr ecx, 8
        and ecx, 0xFFF          ; the major number
        mov edx, eax
        and edx, 0xFF
        shr rax, 12
        and eax, ~0xFF
        or edx, eax             ; the minor number
        lea rdi, [ob]
        lea rsi, [m_pts]
        sub ecx, 136            ; /dev/pts/N: majors 136 to 143
        cmp ecx, 7
        ja .tty
        shl ecx, 8
        add edx, ecx
        call puts
        jmp .num
.tty:   lea rsi, [m_tty]
        add ecx, 136
        cmp ecx, 4              ; /dev/ttyN
        je .ttyn
        cmp ecx, 5
        jne .say                ; anything else: /dev/tty
        cmp edx, 1
        jne .say
        lea rsi, [m_console]    ; 5, 1
.say:   call puts
        jmp .nl
.ttyn:  call puts
.num:   mov eax, edx            ; edx in decimal
        lea r8, [nb + 12]
        mov ecx, 10
.d:     xor edx, edx
        div ecx
        add dl, '0'
        dec r8
        mov [r8], dl
        test eax, eax
        jnz .d
        lea rcx, [nb + 12]
.c:     mov al, [r8]
        stosb
        inc r8
        cmp r8, rcx
        jb .c
.nl:    mov al, 10
        stosb
        lea rsi, [ob]
        mov rdx, rdi
        sub rdx, rsi
        mov eax, 1
        mov edi, 1
        syscall
.end:   mov eax, 60
        xor edi, edi
        syscall
.no:    test ebx, ebx
        jnz .exit1
        mov eax, 1
        mov edi, 1
        lea rsi, [m_not]
        mov edx, m_not_len
        syscall
.exit1: mov eax, 60
        mov edi, 1
        syscall

puts:   lodsb                   ; rsi = a string ending in 0, copied to rdi
        test al, al
        jz .r
        stosb
        jmp puts
.r:     ret

section .rodata
m_pts:  db "/dev/pts/", 0
m_tty:  db "/dev/tty", 0
m_console: db "/dev/console", 0
m_not:  db "not a tty", 10
m_not_len equ $ - m_not

section .bss
st:     resb 144                ; struct stat, and first struct termios
nb:     resb 12
ob:     resb 64
