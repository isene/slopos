; keyboard: KEYs from the PS/2 keyboard (the i8042 chip), US layout.
keyboard:
        mov eax, [rdi]
        cmp eax, IRQ
        je .irq
        cmp eax, START
        jne .done
        in al, 0x64
        cmp al, 0xFF            ; no chip there
        je .done
        mov cl, 0x20            ; read the chip's settings
        call .cmd
.full:  in al, 0x64
        test al, 1
        jz .full
        in al, 0x60
        or al, 0x41             ; interrupt on a key; translate to scan code set 1
        and al, ~0x10           ; keyboard on
        mov ah, al
        mov cl, 0x60            ; write the settings
        call .cmd
        call .ready
        mov al, ah
        out 0x60, al
.flush: in al, 0x64             ; drop anything left from UEFI
        test al, 1
        jz .on
        in al, 0x60
        jmp .flush
.on:    mov edi, 1
        jmp irq_on
.irq:   cmp dword [rdi + 4], 1
        jne .done
.read:  in al, 0x64
        test al, 1
        jz .done
        test al, 0x20           ; a mouse byte: drop it
        in al, 0x60
        jnz .read
        push rax
        movzx esi, al           ; the raw code, for programs that read keys themselves
        mov edi, SCAN
        call send
        pop rax
        call .scan
        jmp .read
.done:  ret
.ready: in al, 0x64             ; wait until the chip takes a byte
        test al, 2
        jnz .ready
        ret
.cmd:   call .ready             ; cl = the command
        mov al, cl
        out 0x64, al
        ret
.scan:  cmp al, 0xE0            ; al = a scan code
        je .e0
        cmp byte [kb_e0], 0
        mov byte [kb_e0], 0
        jne .ret                ; arrows and other extended keys: not yet
        mov ah, al
        and ah, 0x7F
        cmp ah, 0x2A
        je .shift
        cmp ah, 0x36
        je .shift
        cmp ah, 0x1D
        je .ctrl
        cmp al, 58
        jae .ret                ; a release, or a key we do not map
        movzx eax, al
        cmp byte [kb_shift], 0
        je .map
        add eax, 58
.map:   movzx esi, byte [kb_map + rax]
        test esi, esi
        jz .ret
        cmp byte [kb_ctrl], 0
        je .send
        and esi, 0x1F           ; Ctrl+letter
.send:  mov edi, KEY
        jmp send
.shift: test al, 0x80
        setz byte [kb_shift]
        ret
.ctrl:  test al, 0x80
        setz byte [kb_ctrl]
        ret
.e0:    mov byte [kb_e0], 1
.ret:   ret

kb_map:                         ; scan codes 0 to 57, then the same with Shift
        db 0, 27, "1234567890-=", 8, 9, "qwertyuiop[]", 13, 0
        db "asdfghjkl;'`", 0, "\zxcvbnm,./", 0, "*", 0, " "
        db 0, 27, "!@#$%^&*()_+", 8, 9, "QWERTYUIOP{}", 13, 0
        db 'ASDFGHJKL:"~', 0, "|ZXCVBNM<>?", 0, "*", 0, " "

section .bss
kb_shift:       resb 1
kb_ctrl:        resb 1
kb_e0:          resb 1
section .text
