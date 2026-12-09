; dd: copies bytes from if= (or what comes in) to of= (or the screen), bs= bytes at a time
; (512 when not given, at most 1M), count= blocks, after skipping skip= blocks of the input,
; as Linux's dd. With iflag=skip_bytes, skip= counts bytes. Then it says on stderr how many
; blocks went in and out, unless status=none.
; Numbers may end in c (1), w (2), b (512), k or K (1024), M or G.
; Build: nasm -f elf64 dd.asm -o dd.o && ld dd.o -o dd
default rel
section .text
global _start

MAXBS   equ 1 << 20

_start:
        mov qword [bs], 512
        mov qword [count], -1
        mov dword [outfd], 1
        mov r12, [rsp]                  ; argc
        lea r13, [rsp + 16]             ; argv[1]
.arg:   dec r12
        jz .open
        mov rsi, [r13]
        add r13, 8
        call option
        jmp .arg

.open:  mov rdi, [inname]
        test rdi, rdi
        jz .out
        mov eax, 2                      ; open(name, O_RDONLY)
        xor esi, esi
        syscall
        test rax, rax
        js .noin
        mov [infd], eax
.out:   mov rdi, [outname]
        test rdi, rdi
        jz .skip
        mov eax, 2                      ; open(name, O_WRONLY | O_CREAT | O_TRUNC, 0644)
        mov esi, 0x241
        mov edx, 0o644
        syscall
        test rax, rax
        js .noout
        mov [outfd], eax

.skip:  mov r14, [skip]
        cmp byte [sbytes], 0
        jne .sb
        imul r14, [bs]                  ; bytes to skip
.sb:
        test r14, r14
        jz .copy
        mov eax, 8                      ; lseek(fd, n, SEEK_CUR) on a file
        mov edi, [infd]
        mov rsi, r14
        mov edx, 1
        syscall
        test rax, rax
        jns .copy
.drop:  xor eax, eax                    ; a pipe cannot seek: read and drop
        mov edi, [infd]
        lea rsi, [buf]
        mov rdx, [bs]
        cmp rdx, r14
        jbe .dr
        mov rdx, r14
.dr:    syscall
        cmp rax, -4                     ; EINTR
        je .drop
        test rax, rax
        jle .copy
        sub r14, rax
        jnz .drop

.copy:  mov r15, [count]                ; blocks left; -1 never ends
.blk:   test r15, r15
        jz .end
        xor eax, eax                    ; read one block
        mov edi, [infd]
        lea rsi, [buf]
        mov rdx, [bs]
        syscall
        cmp rax, -4
        je .blk
        test rax, rax
        jz .end
        js .rerr
        mov r14, rax                    ; the bytes of this block
        lea rbx, [buf]
        mov rbp, rax
.w:     mov eax, 1                      ; write it all
        mov edi, [outfd]
        mov rsi, rbx
        mov rdx, rbp
        syscall
        cmp rax, -4
        je .w
        test rax, rax
        jle .werr
        add rbx, rax
        sub rbp, rax
        jnz .w
        add [total], r14
        lea rax, [full]                 ; a whole block, or the part one at the end
        cmp r14, [bs]
        je .n
        lea rax, [part]
.n:     inc qword [rax]
        dec r15
        jmp .blk

.noin:  mov rbx, [inname]
        jmp nofile
.noout: mov rbx, [outname]
        jmp nofile
.rerr:  lea rsi, [m_read]
        mov edx, m_read_n
        jmp .err
.werr:  lea rsi, [m_write]
        mov edx, m_write_n
.err:   mov eax, 1
        mov edi, 2
        syscall
        mov ebx, 1                      ; exit status
        jmp .rep
.end:   xor ebx, ebx
.rep:   cmp byte [quiet], 0
        jne .exit
        lea rdi, [line]
        lea rsi, [m_in]
        call records
        lea rsi, [m_outr]
        call records
        mov rax, [total]
        call dec
        lea rsi, [m_bytes]
        call cpy
        mov rdx, rdi
        lea rsi, [line]
        sub rdx, rsi
        mov eax, 1
        mov edi, 2
        syscall
.exit:  mov eax, 60
        mov edi, ebx
        syscall

; records: "F+P" and the text at rsi, at rdi. Every block read was written whole, so the
; blocks in and the blocks out are the same.
records:
        push rsi
        mov rax, [full]
        call dec
        mov byte [rdi], '+'
        inc rdi
        mov rax, [part]
        call dec
        pop rsi
        jmp cpy

; nofile: "dd: cannot open NAME" on stderr, and exit status 1. rbx = the name.
nofile:
        lea rdi, [line]
        lea rsi, [m_open]
        call cpy
        mov rsi, rbx
        mov ecx, 256                    ; a name longer than that is cut
.c:     lodsb
        test al, al
        jz .nl
        stosb
        dec ecx
        jnz .c
.nl:    mov byte [rdi], 10
        inc rdi
        mov rdx, rdi
        lea rsi, [line]
        sub rdx, rsi
        mov eax, 1
        mov edi, 2
        syscall
        mov eax, 60
        mov edi, 1
        syscall

; option: one "key=value" at rsi.
option:
        lea rdi, [k_if]
        call prefix
        jne .of
        mov [inname], rax
        ret
.of:    lea rdi, [k_of]
        call prefix
        jne .bs
        mov [outname], rax
        ret
.bs:    lea rdi, [k_bs]
        call prefix
        jne .cn
        call number
        test rax, rax
        jz badnum
        cmp rax, MAXBS
        ja badbs
        mov [bs], rax
        ret
.cn:    lea rdi, [k_count]
        call prefix
        jne .sk
        call number
        mov [count], rax
        ret
.sk:    lea rdi, [k_skip]
        call prefix
        jne .ifl
        call number
        mov [skip], rax
        ret
.ifl:   lea rdi, [k_iflag]              ; iflag=skip_bytes: skip= counts bytes, not blocks
        call prefix
        jne .st
        mov rsi, rax
        lea rdi, [k_sbytes]
        call prefix
        jne badopt
        cmp byte [rax], 0
        jne badopt
        mov byte [sbytes], 1
        ret
.st:    lea rdi, [k_status]
        call prefix
        jne badopt
        mov rsi, rax
        lea rdi, [k_none]
        call prefix
        jne .r                          ; noxfer, progress: as without
        cmp byte [rax], 0
        jne .r
        mov byte [quiet], 1
.r:     ret

; prefix: ZF=1 when the text at rsi starts with the 0-ended key at rdi; then rax = the rest.
prefix:
        mov rax, rsi
.c:     mov dl, [rdi]
        test dl, dl
        jz .r
        cmp dl, [rax]
        jne .r
        inc rdi
        inc rax
        jmp .c
.r:     ret

; number: the number in the text at rax, times its ending letter. Bad text ends dd.
number:
        mov rsi, rax
        xor eax, eax
        xor ecx, ecx                    ; digits seen
.d:     movzx edx, byte [rsi]
        sub edx, '0'
        cmp edx, 9
        ja .suf
        imul rax, rax, 10
        add rax, rdx
        inc rsi
        inc ecx
        jmp .d
.suf:   test ecx, ecx
        jz badnum
        movzx edx, byte [rsi]
        test edx, edx
        jz .r
        cmp byte [rsi + 1], 0
        jne badnum
        lea rdi, [sufs]
.s:     mov cl, [rdi]
        test cl, cl
        jz badnum
        cmp cl, dl
        je .m
        add rdi, 5
        jmp .s
.m:     mov ecx, [rdi + 1]
        imul rax, rcx
.r:     ret

badnum: lea rsi, [m_num]
        mov edx, m_num_n
        jmp die
badbs:  lea rsi, [m_bs]
        mov edx, m_bs_n
        jmp die
badopt: lea rsi, [m_opt]
        mov edx, m_opt_n
die:    mov eax, 1
        mov edi, 2
        syscall
        mov eax, 60
        mov edi, 1
        syscall

; dec: rax in decimal at rdi.
dec:    lea rsi, [num + 24]
        mov ecx, 10
.d:     xor edx, edx
        div rcx
        add dl, '0'
        dec rsi
        mov [rsi], dl
        test rax, rax
        jnz .d
        lea rcx, [num + 24]
.c:     cmp rsi, rcx
        je .r
        movsb
        jmp .c
.r:     ret

; cpy: the 0-ended text at rsi to rdi, without the 0.
cpy:    lodsb
        test al, al
        jz .r
        stosb
        jmp cpy
.r:     ret

k_if:     db "if=", 0
k_of:     db "of=", 0
k_bs:     db "bs=", 0
k_count:  db "count=", 0
k_skip:   db "skip=", 0
k_iflag:  db "iflag=", 0
k_sbytes: db "skip_bytes", 0
k_status: db "status=", 0
k_none:   db "none", 0
sufs:   db 'c'
        dd 1
        db 'w'
        dd 2
        db 'b'
        dd 512
        db 'k'
        dd 1024
        db 'K'
        dd 1024
        db 'M'
        dd 1 << 20
        db 'G'
        dd 1 << 30
        db 0
m_in:     db " records in", 10, 0
m_outr:   db " records out", 10, 0
m_bytes:  db " bytes copied", 10, 0
m_open:   db "dd: cannot open ", 0
m_read:   db "dd: read error", 10
m_read_n  equ $ - m_read
m_write:  db "dd: write error", 10
m_write_n equ $ - m_write
m_num:    db "dd: a number is wrong", 10
m_num_n   equ $ - m_num
m_bs:     db "dd: bs is at most 1M", 10
m_bs_n    equ $ - m_bs
m_opt:    db "usage: dd [if=FILE] [of=FILE] [bs=N] [count=N] [skip=N] [iflag=skip_bytes] [status=none]", 10
m_opt_n   equ $ - m_opt

section .bss
bs:      resq 1
count:   resq 1
skip:    resq 1
total:   resq 1
full:    resq 1
part:    resq 1
inname:  resq 1
outname: resq 1
infd:    resd 1
outfd:   resd 1
quiet:   resb 1
sbytes:  resb 1
        alignb 8
num:     resb 24
line:    resb 512
        alignb 4096
buf:     resb MAXBS
