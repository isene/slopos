; mktemp: makes a new empty file with a name nobody has, and prints the name, as Linux's
; mktemp. The X's at the end of the name (3 or more) become random letters, and open's
; O_EXCL makes sure two at once never get the same file. With no name: /tmp/tmp.XXXXXXXXXX.
; -d makes a folder. -p DIR, or -t, puts a name with no / in DIR, or in /tmp. -q says nothing
; when it fails.
; Build: nasm -f elf64 mktemp.asm -o mktemp.o && ld mktemp.o -o mktemp
default rel
section .text
global _start

TRIES   equ 100

_start:
        mov rbx, [rsp]                  ; argc
        lea rbp, [rsp + 16]             ; argv[1]
.arg:   dec rbx
        jz .name
        mov rsi, [rbp]
        add rbp, 8
        cmp byte [rsi], '-'
        jne .tmpl
        inc rsi
.flag:  lodsb
        test al, al
        jz .arg
        cmp al, 'd'
        je .d
        cmp al, 'q'
        je .q
        cmp al, 't'
        je .t
        cmp al, 'p'
        jne usage
        dec rbx                         ; -p DIR
        jz usage
        mov rax, [rbp]
        add rbp, 8
        mov [dir], rax
        jmp .arg
.d:     mov byte [isdir], 1
        jmp .flag
.q:     mov byte [quiet], 1
        jmp .flag
.t:     mov byte [intmp], 1
        jmp .flag
.tmpl:  cmp qword [tmpl], 0
        jne usage
        mov [tmpl], rsi
        jmp .arg

.name:  lea rdi, [name]                 ; the whole name: DIR/, then the template
        mov rsi, [tmpl]
        test rsi, rsi
        jnz .has
        lea rsi, [deftmpl]              ; no name: tmp.XXXXXXXXXX in /tmp
        mov [tmpl], rsi
        mov byte [intmp], 1
.has:   mov al, '/'
        call has
        jc .copy                        ; a name with a / goes as it is
        mov rsi, [dir]
        test rsi, rsi
        jnz .dir
        cmp byte [intmp], 0
        je .copy
        lea rsi, [tmpdir]
.dir:   call cpy
        mov byte [rdi], '/'
        inc rdi
.copy:  mov rsi, [tmpl]
        call cpy
        mov byte [rdi], 0
        lea rcx, [name]                 ; count the X's at the end
        mov r12, rdi                    ; r12 = the end of the name
.x:     cmp rdi, rcx
        je .counted
        cmp byte [rdi - 1], 'X'
        jne .counted
        dec rdi
        jmp .x
.counted:
        mov r13, rdi                    ; r13 = the first X
        mov rax, r12
        sub rax, r13
        cmp rax, 3
        jb fewx
        mov r14d, TRIES
.try:   mov eax, 318                    ; getrandom(the X's, how many, 0)
        mov rdi, r13
        mov rsi, r12
        sub rsi, r13
        xor edx, edx
        syscall
        mov rdi, r13                    ; each random byte becomes a letter or digit
.l:     cmp rdi, r12
        je .made
        movzx eax, byte [rdi]
        xor edx, edx
        mov ecx, 62
        div ecx
        lea rcx, [letters]
        mov al, [rcx + rdx]
        stosb
        jmp .l
.made:  lea rdi, [name]
        cmp byte [isdir], 0
        jne .mkdir
        mov eax, 2                      ; open(name, O_RDWR | O_CREAT | O_EXCL, 0600)
        mov esi, 0xC2
        mov edx, 0o600
        syscall
        test eax, eax
        js .fail
        mov edi, eax
        mov eax, 3                      ; close it
        syscall
        jmp .ok
.mkdir: mov eax, 83                     ; mkdir(name, 0700)
        mov esi, 0o700
        syscall
        test eax, eax
        js .fail
.ok:    mov byte [r12], 10              ; print the name
        mov eax, 1
        mov edi, 1
        lea rsi, [name]
        lea rdx, [r12 + 1]
        sub rdx, rsi
        syscall
        mov eax, 60
        xor edi, edi
        syscall
.fail:  cmp eax, -17                    ; EEXIST: someone has that name, try another
        jne cannot
        dec r14d
        jnz .try
        jmp cannot

fewx:   lea rsi, [m_few]
        mov edx, m_few_n
        jmp die
cannot: lea rsi, [m_fail]
        mov edx, m_fail_n
        jmp die
usage:  lea rsi, [m_use]
        mov edx, m_use_n
die:    cmp byte [quiet], 0
        jne .q
        mov eax, 1
        mov edi, 2
        syscall
.q:     mov eax, 60
        mov edi, 1
        syscall

has:    push rsi                        ; CF when the text at rsi has the byte al
.l:     mov cl, [rsi]
        test cl, cl
        jz .no
        cmp cl, al
        je .yes
        inc rsi
        jmp .l
.yes:   pop rsi
        stc
        ret
.no:    pop rsi
        clc
        ret

cpy:    lea rcx, [name + 4000]          ; the 0-ended text at rsi to rdi; a name longer
.l:     lodsb                           ; than that is cut
        test al, al
        jz .r
        cmp rdi, rcx
        jae .l
        stosb
        jmp .l
.r:     ret

section .rodata
deftmpl: db "tmp.XXXXXXXXXX", 0
tmpdir:  db "/tmp", 0
letters: db "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
m_few:   db "mktemp: too few X's in the name", 10
m_few_n  equ $ - m_few
m_fail:  db "mktemp: cannot make a file by that name", 10
m_fail_n equ $ - m_fail
m_use:   db "usage: mktemp [-d] [-q] [-t] [-p DIR] [NAME.XXX]", 10
m_use_n  equ $ - m_use

section .bss
tmpl:   resq 1
dir:    resq 1
isdir:  resb 1
quiet:  resb 1
intmp:  resb 1
name:   resb 4096
