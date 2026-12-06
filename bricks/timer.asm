; timer: the PIT chip ticks 100 times a second; each tick is a TICK message. Some
; laptops switch the PIT's clock off; then the HPET ticks on the PIT's line instead.

; What this brick may hear and send, and the interrupt lines it may open (types.inc)
%ifdef TEST
timer_hears equ bit(START) | bit(IRQ) | bit(KEY)
%else
timer_hears equ bit(START) | bit(IRQ)
%endif
timer_sends equ bit(TICK) | bit(TEXT)
timer_lines equ bit(0)
timer:  mov eax, [rdi]
%ifdef TEST
        cmp eax, KEY            ; test/run.sh breaks this brick with Ctrl-B
        jne .real
        cmp dword [rdi + 4], 0x02
        jne .real
        ud2
.real:
%endif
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
        call tm_count
        mov r8d, eax
        mov ecx, 1000           ; about a millisecond: a port 0x80 write takes one µs
.w:     out 0x80, al
        dec ecx
        jnz .w
        call tm_count
        cmp eax, r8d
        jne .on                 ; the PIT counts
        call tm_hpet
.on:    xor edi, edi
        jmp irq_on
.irq:   cmp dword [rdi + 4], 0
        jne .ret
        add qword [tm_ms], 10
        mov edi, TICK
        xor esi, esi
        mov rdx, [tm_ms]
        jmp send
.ret:   ret

; tm_count: ax = the PIT's count, to see whether it moves.
tm_count:
        xor eax, eax
        out 0x43, al            ; hold channel 0's count
        in al, 0x40
        mov ah, al
        in al, 0x40
        ret

; tm_hpet: the PIT stands still. Find the HPET in ACPI's tables and let its first timer
; tick 100 times a second on the PIT's line (legacy routing), so nothing else changes.
tm_hpet:
        push rbx
        mov rsi, [acpi_rsdp]
        test rsi, rsi
        jz .none
        mov rax, PHYS
        mov rsi, [rsi + rax + 24]       ; the XSDT
        add rsi, rax
        mov ecx, [rsi + 4]      ; its length
        sub ecx, 36
        shr ecx, 3              ; the tables it lists
        jz .none
        add rsi, 36
.t:     mov rdi, [rsi]
        add rdi, rax
        cmp dword [rdi], 'HPET'
        je .got
        add rsi, 8
        dec ecx
        jnz .t
        jmp .none
.got:   mov rbx, [rdi + 44]     ; its registers
        add rbx, rax
        test dword [rbx], 0x8000        ; it can take the PIT's line
        jz .none
        mov ecx, [rbx + 4]      ; femtoseconds per count
        test ecx, ecx
        jz .none
        test dword [rbx + 0x100], 0x10  ; its first timer repeats by itself
        jz .none
        mov rax, 10000000000000 ; 10 ms in femtoseconds
        xor edx, edx
        div rcx                 ; counts per tick
        and dword [rbx + 0x10], ~3      ; stopped while it is set
        mov dword [rbx + 0xF0], 0
        mov dword [rbx + 0xF4], 0
        mov edx, [rbx + 0x100]
        or edx, 0x14C           ; interrupts, repeat, 32 bits, the next write sets the period
        mov [rbx + 0x100], edx
        mov [rbx + 0x108], eax  ; the first tick
        mov [rbx + 0x108], eax  ; and the period
        or dword [rbx + 0x10], 3        ; go, on the PIT's line
        lea rsi, [tm_hpet_on]
        mov edx, tm_hpet_none - tm_hpet_on
        jmp .say
.none:  lea rsi, [tm_hpet_none]
        mov edx, tm_hpet_end - tm_hpet_none
.say:   pop rbx
        jmp print

tm_hpet_on:     db "timer: the PIT stands still, so the HPET ticks", 10
tm_hpet_none:   db "timer: the PIT stands still, and there is no HPET to tick", 10
tm_hpet_end:

section .bss
tm_ms:  resq 1                  ; milliseconds since boot
section .text
