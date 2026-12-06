; truncate: sets the size of each file named, as Linux's truncate -s SIZE. SIZE may end in K,
; M or G, and start with + or - to grow or shrink by that much. A file that is not there is
; made, unless -c. Growing fills with zeros.
; Build: nasm -f elf64 truncate.asm -o truncate.o && ld truncate.o -o truncate
default rel
section .text
global _start
_start:
        mov rbx, [rsp]                  ; argc
        lea rbp, [rsp + 16]             ; argv[1]
        lea r12, [rbp]                  ; first pass: the options
        mov r13, rbx
.o:     dec r13
        jz .go
        mov rsi, [r12]
        add r12, 8
        cmp byte [rsi], '-'
        jne .o
        cmp byte [rsi + 1], 's'
        jne .oc
        lea rdi, [rsi + 2]              ; -sSIZE, or -s SIZE
        cmp byte [rdi], 0
        jne .size
        dec r13
        jz usage
        mov rdi, [r12]
        add r12, 8
.size:  call parse
        jmp .o
.oc:    cmp word [rsi + 1], 'c'         ; -c and its end
        jne usage
        mov byte [nocreat], 1
        jmp .o

.go:    cmp byte [have], 0
        je usage
        xor r14d, r14d                  ; the exit status
        xor r15d, r15d                  ; files named
.arg:   dec rbx
        jz .end
        mov rsi, [rbp]
        add rbp, 8
        cmp byte [rsi], '-'
        jne .file
        cmp byte [rsi + 1], 's'         ; -s takes the next word too
        jne .next
        cmp byte [rsi + 2], 0
        jne .next
        dec rbx
        jz .end
        add rbp, 8
        jmp .arg
.file:  inc r15d
        mov [name], rsi
        call one
        or r14d, eax
.next:  jmp .arg
.end:   test r15d, r15d
        jz usage
        mov eax, 60
        mov edi, r14d
        syscall

; one: give [name] its size. eax = 0, or 1 when it cannot.
one:    mov esi, 0x41                   ; O_WRONLY | O_CREAT, or only O_WRONLY with -c
        cmp byte [nocreat], 0
        je .op
        mov esi, 1
.op:    mov eax, 2
        mov rdi, [name]
        mov edx, 0o644
        syscall
        test eax, eax
        js .gone
        mov r12d, eax
        mov rax, [size]
        cmp byte [rel_], 0
        je .set
        mov eax, 5                      ; fstat: the size it has now
        mov edi, r12d
        lea rsi, [st]
        syscall
        mov rax, [st + 48]
        add rax, [size]                 ; + or -
        jns .set
        xor eax, eax                    ; shrinking past 0 stops at 0
.set:   mov rsi, rax
        mov eax, 77                     ; ftruncate(fd, size)
        mov edi, r12d
        syscall
        push rax
        mov eax, 3
        mov edi, r12d
        syscall
        pop rax
        test eax, eax
        js .fail
        xor eax, eax
        ret
.gone:  cmp byte [nocreat], 0           ; -c and not there: nothing to do
        je .fail
        cmp eax, -2
        jne .fail
        xor eax, eax
        ret
.fail:  lea rsi, [m_no]                 ; "truncate: cannot set the size of 'NAME'"
        call err
        mov rsi, [name]
        call err
        lea rsi, [m_no2]
        call err
        mov eax, 1
        ret

; parse: the SIZE at rdi into [size], [rel_] when it starts with + or -.
parse:  mov byte [have], 1
        mov byte [rel_], 0
        xor r8d, r8d                    ; -1 to shrink
        mov al, [rdi]
        cmp al, '+'
        je .rel
        cmp al, '-'
        jne .num
        dec r8
.rel:   mov byte [rel_], 1
        inc rdi
.num:   xor eax, eax
        xor ecx, ecx                    ; digits seen
.d:     movzx edx, byte [rdi]
        sub edx, '0'
        cmp edx, 9
        ja .unit
        imul rax, rax, 10
        add rax, rdx
        inc rdi
        inc ecx
        jmp .d
.unit:  test ecx, ecx
        jz usage
        movzx edx, byte [rdi]
        or dl, 0x20                     ; k, m, g in either case
        mov ecx, 10
        cmp dl, 'k'
        je .sh
        mov ecx, 20
        cmp dl, 'm'
        je .sh
        mov ecx, 30
        cmp dl, 'g'
        je .sh
        cmp byte [rdi], 0
        jne usage
        jmp .sign
.sh:    shl rax, cl
        inc rdi
        cmp byte [rdi], 0               ; K, KB and KiB are all 1024 here
        je .sign
        cmp byte [rdi], 'i'
        jne .b
        inc rdi
.b:     cmp byte [rdi], 'B'
        jne usage
.sign:  test r8, r8
        jz .put
        neg rax
.put:   mov [size], rax
        ret

err:    xor edx, edx                    ; the text at rsi to stderr
.l:     cmp byte [rsi + rdx], 0
        je .w
        inc edx
        jmp .l
.w:     mov eax, 1
        mov edi, 2
        syscall
        ret

usage:  lea rsi, [m_use]
        call err
        mov eax, 60
        mov edi, 1
        syscall

section .rodata
m_no:   db "truncate: cannot set the size of '", 0
m_no2:  db "'", 10, 0
m_use:  db "usage: truncate [-c] -s [+|-]SIZE[K|M|G] FILE...", 10, 0

section .bss
name:    resq 1
size:    resq 1
have:    resb 1
rel_:    resb 1
nocreat: resb 1
        alignb 8
st:      resb 144
