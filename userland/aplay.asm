; aplay: plays raw 16-bit samples from its input through /dev/dsp, for programs that
; pipe their sound to aplay, as funkey's games do. It takes -r RATE and -c CHANNELS
; (1 or 2) and skips every other argument. The card plays 16-bit stereo at 48 kHz, so
; each sample is repeated or skipped to fit, and a mono one goes to both sides. With
; no sound card it reads its input to the end, so the program that writes never waits.
; Build: nasm -f elf64 aplay.asm -o aplay.o && ld aplay.o -o aplay
CARD    equ 48000                       ; the card's rate
INB     equ 4096                        ; bytes read at a time
OUTF    equ 8192                        ; stereo frames written at a time

default rel
section .text
global _start
_start:
        mov r12d, 48000                 ; r12 = the input's rate
        mov r13d, 2                     ; r13 = its channels
        mov rbx, [rsp]                  ; argc
        lea rbp, [rsp + 16]             ; argv[1]
.arg:   dec rbx
        jle .args
        mov rsi, [rbp]
        add rbp, 8
        cmp word [rsi], "-r"
        jne .c
        cmp byte [rsi + 2], 0
        jne .arg
        call num
        mov r12d, eax
        jmp .arg
.c:     cmp word [rsi], "-c"
        jne .arg
        cmp byte [rsi + 2], 0
        jne .arg
        call num
        mov r13d, eax
        jmp .arg
.args:  test r12d, r12d                 ; a rate of 0 would never move on
        jz bad
        lea eax, [r13 - 1]
        cmp eax, 1
        ja bad
        mov eax, r12d                   ; r14 = input frames per output frame, times 65536
        shl rax, 16
        xor edx, edx
        mov ecx, CARD
        div rcx
        mov r14, rax
        mov eax, 2                      ; open("/dev/dsp", O_WRONLY)
        lea rdi, [dsp]
        mov esi, 1
        syscall
        mov r15, rax                    ; r15 = the card, or negative: none
        xor ebp, ebp                    ; rbp = the place within the input, times 65536
        xor ebx, ebx                    ; rbx = bytes kept from the last read
.read:  xor eax, eax                    ; read(0, in + kept, INB - kept)
        xor edi, edi
        lea rsi, [inb]
        add rsi, rbx
        mov edx, INB
        sub edx, ebx
        syscall
        cmp rax, -4                     ; EINTR
        je .read
        test rax, rax
        jle done
        test r15, r15
        js .read                        ; no card: only drain
        add rbx, rax                    ; rbx = bytes in the buffer
        mov eax, r13d                   ; r8 = whole frames in it
        add eax, eax
        mov ecx, eax                    ; ecx = bytes in a frame
        mov rax, rbx
        xor edx, edx
        div rcx
        mov r8, rax
        lea rdi, [outb]                  ; rdi = where the next output frame goes
.frame: mov rax, rbp
        shr rax, 16
        cmp rax, r8
        jae .used
        lea rsi, [inb]
        cmp r13d, 1
        je .mono
        mov eax, [rsi + rax * 4]        ; left and right as they are
        jmp .put
.mono:  movzx eax, word [rsi + rax * 2]
        mov edx, eax
        shl edx, 16
        or eax, edx                     ; the same sample on both sides
.put:   stosd
        add rbp, r14
        lea rax, [outb + OUTF * 4]
        cmp rdi, rax
        jb .frame
        call flush
        jmp .frame
.used:  call flush
        mov rax, rbp                    ; frames used up: drop them, keep the rest
        shr rax, 16
        and ebp, 0xFFFF
        mov ecx, r13d
        add ecx, ecx
        imul rax, rcx                   ; bytes used
        cmp rax, rbx
        jbe .keep
        sub rax, rbx                    ; skipped past the end: carry it over in frames
        xor edx, edx
        div rcx
        shl rax, 16
        add rbp, rax
        xor ebx, ebx
        jmp .read
.keep:  lea rsi, [inb + rax]             ; move what is left to the front
        lea rdi, [inb]
        mov rcx, rbx
        sub rcx, rax
        mov rbx, rcx
        cld
        rep movsb
        jmp .read

; flush: write outb up to rdi to the card, then rdi = outb again.
flush:  lea rsi, [outb]
        mov rdx, rdi
        sub rdx, rsi
.w:     test rdx, rdx
        jz .done
        mov eax, 1                      ; write(card, out, bytes)
        mov rdi, r15
        push rsi
        push rdx
        syscall
        pop rdx
        pop rsi
        cmp rax, -4
        je .w
        test rax, rax
        jle done                        ; the card went away
        add rsi, rax
        sub rdx, rax
        jmp .w
.done:  lea rdi, [outb]
        ret

; num: eax = the decimal number in the next argument, or 0.
num:    xor eax, eax
        test rbx, rbx
        jle .r
        dec rbx
        mov rsi, [rbp]
        add rbp, 8
.d:     movzx ecx, byte [rsi]
        sub ecx, '0'
        cmp ecx, 9
        ja .r
        imul eax, eax, 10
        add eax, ecx
        inc rsi
        jmp .d
.r:     ret

bad:    mov edi, 1
        jmp quit
done:   xor edi, edi
quit:   mov eax, 60                     ; exit
        syscall

section .rodata
dsp:    db "/dev/dsp", 0

section .bss
inb:    resb INB
outb:   resd OUTF
