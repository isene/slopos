; spin: hangs on purpose when it hears a '~' key, so the test can watch the base's
; watchdog unplug a brick that never returns. Only test/run.sh builds it in.

; What this brick may hear and send, and the interrupt lines it may open (types.inc)
spin_hears equ bit(KEY)
spin_sends equ 0
spin_lines equ 0
spin:   cmp dword [rdi], KEY
        jne .ret
        cmp dword [rdi + 4], '~'
        jne .ret
.ever:  pause
        jmp .ever
.ret:   ret
