; shuf: the lines of a file (or the input, for - or no name) in a random order, as Linux's
; shuf. -n N prints at most N lines, -e takes the words after it as the lines, -i LO-HI the
; numbers LO to HI. The order comes from getrandom.
; Build: nasm -f elf64 shuf.asm -o shuf.o && ld shuf.o -o shuf
default rel
MAXLINES equ 1 << 20
BUFSZ    equ 32 << 20
section .text
global _start
_start:
        mov rbx, [rsp]                  ; argc
        lea rbp, [rsp + 16]             ; argv[1]
        mov qword [limit], -1
        xor r13d, r13d                  ; the file named, 0 for the input
.arg:   dec rbx
        jz .go
        mov rsi, [rbp]
        add rbp, 8
        cmp byte [rsi], '-'
        jne .file
        mov al, [rsi + 1]
        test al, al
        jz .next                        ; -: the input
        cmp word [rsi + 1], 'e'
        je .e
        cmp al, 'n'
        je .n
        cmp al, 'i'
        je .i
        jmp usage
.file:  mov r13, rsi
.next:  jmp .arg
.n:     lea rdi, [rsi + 2]              ; -nN, or -n N
        cmp byte [rdi], 0
        jne .nn
        dec rbx
        jz usage
        mov rdi, [rbp]
        add rbp, 8
.nn:    call number
        cmp byte [rdi], 0
        jne usage
        mov [limit], rax
        jmp .arg
.i:     lea rdi, [rsi + 2]              ; -iLO-HI, or -i LO-HI
        cmp byte [rdi], 0
        jne .ii
        dec rbx
        jz usage
        mov rdi, [rbp]
        add rbp, 8
.ii:    call number
        mov [lo], rax
        cmp byte [rdi], '-'
        jne usage
        inc rdi
        call number
        cmp byte [rdi], 0
        jne usage
        cmp rax, [lo]
        jb usage
        mov [hi], rax
        mov byte [range], 1
        jmp .arg
.e:     mov byte [words], 1             ; every word after -e is a line, but -n N
.ew:    dec rbx
        jz .go
        mov rsi, [rbp]
        add rbp, 8
        cmp word [rsi], '-n'
        jne .eput
        lea rdi, [rsi + 2]
        cmp byte [rdi], 0
        jne .en
        dec rbx
        jz usage
        mov rdi, [rbp]
        add rbp, 8
.en:    call number
        mov [limit], rax
        jmp .ew
.eput:  mov ecx, [nlines]
        cmp ecx, MAXLINES
        jae .ew
        lea rax, [line]
        mov [rax + rcx * 8], rsi
        inc dword [nlines]
        jmp .ew

.go:    cmp byte [range], 0
        jne .rng
        cmp byte [words], 0
        jne .mix
        xor r12d, r12d                  ; fd 0, or the file
        test r13, r13
        jz .rd
        mov eax, 2
        mov rdi, r13
        xor esi, esi
        syscall
        test eax, eax
        js nofile
        mov r12d, eax
.rd:    xor r14d, r14d                  ; bytes read
.r:     mov eax, 0
        mov edi, r12d
        lea rsi, [buf]
        add rsi, r14
        mov edx, BUFSZ - 1
        sub rdx, r14
        jz .split
        syscall
        test rax, rax
        jle .split
        add r14, rax
        jmp .r
.split: test r14, r14                   ; the lines, each ended by a 0 where its newline was
        jz .done
        lea rsi, [buf]
        cmp byte [rsi + r14 - 1], 10
        je .sp
        mov byte [rsi + r14], 10        ; a last line with no newline gets one
        inc r14
.sp:    lea r8, [rsi + r14]
        lea r9, [line]
        xor ecx, ecx
        mov [r9], rsi
.s:     cmp rsi, r8
        jae .sdone
        cmp byte [rsi], 10
        jne .s1
        mov byte [rsi], 0
        inc ecx
        cmp ecx, MAXLINES
        jae .sdone
        lea rax, [rsi + 1]
        mov [r9 + rcx * 8], rax
.s1:    inc rsi
        jmp .s
.sdone: mov [nlines], ecx

.mix:   mov ecx, [nlines]               ; Fisher and Yates: from the end, swap each line with
        lea r9, [line]                  ; one at or before it
.m:     cmp ecx, 1
        jbe .out
        call rand                       ; rax = random
        xor edx, edx
        div rcx                         ; rdx = 0 .. ecx-1
        dec ecx
        mov rax, [r9 + rcx * 8]
        mov r10, [r9 + rdx * 8]
        mov [r9 + rcx * 8], r10
        mov [r9 + rdx * 8], rax
        jmp .m
.out:   xor r15d, r15d
.o:     cmp r15d, [nlines]
        jae .done
        cmp r15, [limit]
        jae .done
        lea r9, [line]
        mov rsi, [r9 + r15 * 8]
        call puts
        mov al, 10
        call putc
        inc r15d
        jmp .o
.done:  call flush
        mov eax, 60
        xor edi, edi
        syscall

.rng:   mov rcx, [hi]                   ; -i: how many numbers
        sub rcx, [lo]
        inc rcx
        mov r14, rcx
        xor r15d, r15d                  ; printed
        cmp rcx, MAXLINES
        ja .ri
        lea r9, [swv]                   ; few enough for a table: fill it, then swap as it goes
        mov rax, [lo]
        xor edx, edx
.fill:  mov [r9 + rdx * 8], rax
        inc rax
        inc edx
        cmp rdx, rcx
        jb .fill
.ti:    cmp r15, rcx
        jae .done
        cmp r15, [limit]
        jae .done
        push rcx
        call rand
        pop rcx
        mov r10, rcx                    ; a pick from place r15 to the end
        sub r10, r15
        xor edx, edx
        div r10
        add rdx, r15
        lea r9, [swv]
        mov rax, [r9 + rdx * 8]
        mov r10, [r9 + r15 * 8]
        mov [r9 + rdx * 8], r10
        mov [r9 + r15 * 8], rax
        push rcx
        call putn
        mov al, 10
        call putc
        pop rcx
        inc r15
        jmp .ti
.ri:    test r14, r14                   ; too many for a table: keep only the places swapped
        jz .done
        cmp r15, [limit]
        jae .done
        call rand                       ; a pick from those left: index r15 + (0 .. r14-1)
        xor edx, edx
        div r14
        add rdx, r15
        mov rdi, rdx
        call slot                       ; rax = the number at that place
        push rax
        mov rdi, r15
        call slot                       ; the number at r15 moves to the picked place
        pop rcx
        push rcx
        mov rdi, rdx
        mov rsi, rax
        call setslot
        pop rax
        call putn
        mov al, 10
        call putc
        inc r15
        dec r14
        jmp .ri

; slot: the number at place rdi of the -i range, after swaps. rdx stays.
slot:   push rdx
        mov ecx, [nswap]
        lea r8, [swk]
.sl:    test ecx, ecx
        jz .none
        dec ecx
        cmp [r8 + rcx * 8], rdi
        jne .sl
        lea r8, [swv]
        mov rax, [r8 + rcx * 8]
        pop rdx
        ret
.none:  mov rax, rdi
        add rax, [lo]
        pop rdx
        ret

; setslot: place rdi now has rsi. Up to MAXLINES swaps are kept; past that the order
; stays random but a number may come twice.
setslot:
        mov ecx, [nswap]
        lea r8, [swk]
        xor eax, eax
.f:     cmp eax, ecx
        jae .add
        cmp [r8 + rax * 8], rdi
        je .put
        inc eax
        jmp .f
.add:   cmp ecx, MAXLINES
        jae .r
        inc dword [nswap]
.put:   mov [r8 + rax * 8], rdi
        lea r8, [swv]
        mov [r8 + rax * 8], rsi
.r:     ret

; rand: rax = 8 random bytes, from a pool filled by getrandom.
rand:   push rcx
        push rdx
        push r9
        mov eax, [rpos]
        test eax, eax
        jnz .take
        mov eax, 318                    ; getrandom(pool, 4096, 0)
        lea rdi, [pool]
        mov esi, 4096
        xor edx, edx
        syscall
        mov eax, 4096
.take:  sub eax, 8
        mov [rpos], eax
        lea rcx, [pool]
        mov rax, [rcx + rax]
        pop r9
        pop rdx
        pop rcx
        ret

; number: the digits at rdi as rax; rdi ends after them.
number: xor eax, eax
        xor ecx, ecx
.d:     movzx edx, byte [rdi]
        sub edx, '0'
        cmp edx, 9
        ja .e
        imul rax, rax, 10
        add rax, rdx
        inc rdi
        inc ecx
        jmp .d
.e:     test ecx, ecx
        jz usage
        ret

putn:   lea rdi, [num + 24]             ; rax as a decimal number
        mov byte [rdi], 0
        mov ecx, 10
.d:     xor edx, edx
        div rcx
        add dl, '0'
        dec rdi
        mov [rdi], dl
        test rax, rax
        jnz .d
        mov rsi, rdi
puts:   lodsb                           ; the text at rsi, to its 0
        test al, al
        jz .e
        push rsi
        call putc
        pop rsi
        jmp puts
.e:     ret

putc:   mov edx, [outn]
        lea rdi, [out]
        mov [rdi + rdx], al
        inc edx
        mov [outn], edx
        cmp edx, 4096
        jb .r
        call flush
.r:     ret

flush:  mov edx, [outn]
        test edx, edx
        jz .r
        mov eax, 1
        mov edi, 1
        lea rsi, [out]
        syscall
        mov dword [outn], 0
.r:     ret

nofile: lea rsi, [m_no]
        mov edx, m_no_n
        jmp die
usage:  lea rsi, [m_use]
        mov edx, m_use_n
die:    mov eax, 1
        mov edi, 2
        syscall
        mov eax, 60
        mov edi, 1
        syscall

section .rodata
m_no:   db "shuf: cannot open the file", 10
m_no_n  equ $ - m_no
m_use:  db "usage: shuf [-n N] [FILE]  or  shuf -e WORD...  or  shuf -i LO-HI", 10
m_use_n equ $ - m_use

section .bss
limit:  resq 1
lo:     resq 1
hi:     resq 1
nlines: resd 1
nswap:  resd 1
rpos:   resd 1
outn:   resd 1
range:  resb 1
words:  resb 1
        alignb 8
num:    resb 32
pool:   resb 4096
out:    resb 4096
line:   resq MAXLINES
swk:    resq MAXLINES
swv:    resq MAXLINES
buf:    resb BUFSZ
