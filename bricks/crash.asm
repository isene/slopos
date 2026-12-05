; crash: breaks on purpose when it hears a '!' key, so the test can watch
; the base unplug a broken brick. Only test/run.sh builds it in.
crash:  cmp dword [rdi], KEY
        jne .ret
        cmp dword [rdi + 4], '!'
        jne .ret
        ud2                     ; CPU fault 6: an instruction that does not exist
.ret:   ret
