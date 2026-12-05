; timer: the PIT chip ticks 100 times a second; each tick is a TICK message.
timer:  mov eax, [rdi]
        cmp eax, IRQ
        je .irq
        cmp eax, START
        jne .ret
        mov al, 0x36            ; channel 0, both bytes, a square wave
        out 0x43, al
        mov eax, 1193182 / 100
        out 0x40, al
        mov al, ah
        out 0x40, al
        xor edi, edi
        jmp irq_on
.irq:   cmp dword [rdi + 4], 0
        jne .ret
        add qword [tm_ms], 10
        mov edi, TICK
        xor esi, esi
        mov rdx, [tm_ms]
        jmp send
.ret:   ret

section .bss
tm_ms:  resq 1                  ; milliseconds since boot
section .text
