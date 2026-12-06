; crash: breaks on purpose when it hears a '!' key, so the test can watch
; the base unplug a broken brick. On '?' it sends a KEY, on '#' it opens interrupt
; line 3; its manifest names neither, so the base refuses both. Only test/run.sh
; builds it in.

; What this brick may hear and send, and the interrupt lines it may open (types.inc)
crash_hears equ bit(KEY)
crash_sends equ 0
crash_lines equ 0
crash:  cmp dword [rdi], KEY
        jne .ret
        mov eax, [rdi + 4]
        cmp eax, '?'
        je .key
        cmp eax, '#'
        je .line
        cmp eax, '!'
        jne .ret
        ud2                     ; CPU fault 6: an instruction that does not exist
.key:   mov edi, KEY
        mov esi, 'Z'
        jmp send
.line:  mov edi, 3
        jmp irq_on
.ret:   ret
