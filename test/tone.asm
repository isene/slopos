; tone: plays a 440 Hz tone for one second through /dev/dsp, as 16-bit stereo samples
; at 48 kHz, the sound card's own rate. A second of them is more than the card's ring
; takes at once, so the write must wait for the card to play some.
; Build: nasm -f elf64 tone.asm -o tone.o && ld tone.o -o tone
RATE    equ 48000
HALF    equ RATE / 440 / 2              ; samples in half a wave

default rel
section .text
global _start
_start:
        mov r15b, 'o'
        mov eax, 2                      ; open("/dev/dsp", O_WRONLY)
        lea rdi, [dsp]
        mov esi, 1
        syscall
        test rax, rax
        js fail
        mov r12d, eax
        mov r15b, 'f'
        mov esi, 0xC0045005             ; SNDCTL_DSP_SETFMT: 16 bits
        mov dword [arg], 0x10
        call set
        mov esi, 0xC0045006             ; SNDCTL_DSP_CHANNELS: 2
        mov dword [arg], 2
        call set
        mov esi, 0xC0045002             ; SNDCTL_DSP_SPEED: 48 kHz
        mov dword [arg], RATE
        call set
        lea rdi, [wave]                 ; a square wave, left and right alike
        xor ecx, ecx
        xor edx, edx                    ; samples into this half
        mov ax, 8000
.w:     mov [rdi], ax
        mov [rdi + 2], ax
        add rdi, 4
        inc edx
        cmp edx, HALF
        jb .n
        xor edx, edx
        neg ax
.n:     inc ecx
        cmp ecx, RATE
        jb .w
        mov r15b, 'w'
        mov eax, 1                      ; write it all
        mov edi, r12d
        lea rsi, [wave]
        mov edx, RATE * 4
        syscall
        cmp rax, RATE * 4
        jne fail
        mov eax, 3
        mov edi, r12d
        syscall
        lea rsi, [ok]
        mov edx, ok_len
        xor ebx, ebx
        jmp say

; set: ioctl esi on /dev/dsp with arg; it fails unless the card answers what was asked.
set:    mov r13d, [arg]
        mov eax, 16
        mov edi, r12d
        lea rdx, [arg]
        syscall
        test rax, rax
        jnz fail
        cmp [arg], r13d
        jne fail
        ret

fail:   mov [no + no_len - 2], r15b
        lea rsi, [no]
        mov edx, no_len
        mov ebx, 1
say:    mov edi, 1
        mov eax, 1                      ; write
        syscall
        mov edi, ebx
        mov eax, 60                     ; exit
        syscall

section .data
dsp:    db "/dev/dsp", 0
ok:     db "tone: 1 s of 440 Hz went to /dev/dsp", 10
ok_len  equ $ - ok
no:     db "tone: failed at ?", 10
no_len  equ $ - no

section .bss
arg:    resd 1
wave:   resb RATE * 4
