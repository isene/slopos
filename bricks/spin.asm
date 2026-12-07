; spin: hangs on purpose when it hears a '~' key, so the test can watch the base's
; watchdog unplug a brick that never returns. On '!' it says so, to show that a message
; one brick broke on still reaches the bricks after it. Only test/run.sh builds it in.

; What this brick may hear and send, and the interrupt lines it may open (types.inc)
spin_hears equ bit(KEY)
spin_sends equ bit(TEXT)
spin_lines equ 0
spin:   cmp dword [rdi], KEY
        jne .ret
        cmp dword [rdi + 4], '!'        ; the key crash breaks on: spin comes after crash,
        jne .hang                       ; and must hear it all the same
        lea rsi, [.heard]
        mov edx, .heard_n
        jmp print
.hang:  cmp dword [rdi + 4], '~'
        jne .ret
.ever:  pause
        jmp .ever
.ret:   ret
.heard: db "spin: heard the key crash broke on", 10
.heard_n equ $ - .heard
