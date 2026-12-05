; usb: USB keyboards and mice, through an xHCI controller, the USB chip in every PC since
; about 2012 (it runs USB 1, 2 and 3 devices alike). At boot it sets up each keyboard and
; mouse plugged into the computer itself, asks each for the short reports of the "boot
; protocol", and turns them into the SCAN, KEY and MOUSE messages the PS/2 brick sends.
; Not yet: hubs, and devices plugged in after boot.
US_SLOTS equ 8                  ; devices at most
US_PIPES equ 8                  ; keyboards and mice at most (one device may be both)
US_RINGS equ 1 + US_SLOTS + US_PIPES    ; commands, each device's control, each pipe
US_TRBS  equ 16                 ; requests in a ring, the last a link back to the first
US_EVS   equ 64                 ; events in the event ring
US_SPMAX equ 64                 ; scratch pages the controller may ask for
US_HIDN  equ 0x66               ; USB key numbers we know
US_MMIO  equ 0xFFFF808000000000 ; where the controller's registers show

usb:    mov eax, [rdi]
        cmp eax, IRQ
        je us_irq
        cmp eax, START
        je us_start
        ret

; us_start: find the controller, reset it, give it its rings, and set up what is plugged in.
us_start:
        push rbx
        push r12
        push r13
        push r14
        push r15
        xor ebx, ebx
.slot:  mov ecx, 8
        call pci
        shr eax, 8
        cmp eax, 0x0C0330       ; serial bus, USB, xHCI
        je .found
        inc ebx
        cmp ebx, 32
        jb .slot
        jmp us_out              ; none: no work, ever
.found: mov ecx, 0x3C
        call pci
        movzx eax, al
        mov [us_line], eax      ; its interrupt line
        mov ecx, 4
        call pci
        or eax, 6               ; it may answer at its addresses, and reach memory itself
        out dx, ax
        mov ecx, 0x10
        call pci
        mov r12d, eax
        and r12d, ~0xF
        xor r13d, r13d
        and eax, 6
        cmp eax, 4              ; a 64-bit address
        jne .map
        mov ecx, 0x14
        call pci
        mov r13d, eax
.map:   shl r13, 32
        or r12, r13             ; r12 = where its registers are
        mov rax, r12            ; show the GiB they are in at US_MMIO, uncached
        and rax, -0x40000000
        or rax, 0x9B
        mov [us_pdpt], rax
        lea rax, [us_pdpt]
        call phys
        or rax, 3
        mov [pml4 + 257 * 8], rax
        mov eax, r12d
        and eax, 0x3FFFFFFF
        mov rbx, US_MMIO
        add rbx, rax            ; rbx = its registers
        mov eax, [rbx + 0x10]   ; its extra abilities, as a list
        shr eax, 16
.cap:   test eax, eax
        jz .own
        lea r13, [rbx + rax * 4]
        cmp byte [r13], 1       ; the firmware's hold on it
        je .bios
        movzx ecx, byte [r13 + 1]
        test ecx, ecx
        jz .own
        add eax, ecx
        jmp .cap
.bios:  mov byte [r13 + 3], 1   ; ask the firmware to let go
        mov ecx, 1 << 24
.bw:    test byte [r13 + 2], 1
        jz .own
        pause
        dec ecx
        jnz .bw
.own:   movzx eax, byte [rbx]
        lea r13, [rbx + rax]    ; r13 = its operational registers
        mov eax, [rbx + 0x18]
        and eax, ~0x1F
        lea rax, [rbx + rax + 0x20]
        mov [us_rt], rax        ; its first interrupter
        mov eax, [rbx + 0x14]
        and eax, ~3
        add rax, rbx
        mov [us_db], rax        ; its doorbells
        mov eax, [rbx + 0x10]
        and eax, 4              ; contexts of 64 bytes, not 32
        shr eax, 2
        add eax, 5
        mov [us_csz], al
        and dword [r13], ~1     ; stop it
        mov ecx, 1 << 24
.halt:  test dword [r13 + 4], 1
        jnz .reset
        pause
        dec ecx
        jnz .halt
        jmp us_out
.reset: mov dword [r13], 2
        mov ecx, 1 << 24
.rw:    pause
        dec ecx
        jz us_out
        test dword [r13], 2     ; still resetting
        jnz .rw
        test dword [r13 + 4], 1 << 11   ; not ready
        jnz .rw
        mov dword [r13 + 0x38], US_SLOTS
        mov eax, [rbx + 8]      ; the scratch pages it wants
        mov ecx, eax
        shr ecx, 27
        shr eax, 21
        and eax, 0x1F
        shl eax, 5
        or ecx, eax
        cmp ecx, US_SPMAX
        ja us_out
        jecxz .nosp
        lea rax, [us_spa]
        call phys
        mov [us_dcbaa], rax
        lea rax, [us_spad]
        call phys
        xor edx, edx
.sp:    mov [us_spa + rdx * 8], rax
        add rax, 4096
        inc edx
        cmp edx, ecx
        jb .sp
.nosp:  lea rax, [us_dcbaa]
        call phys
        lea rdi, [r13 + 0x30]
        call us_w64
        cld
        lea rdi, [us_rcyc]      ; every ring starts on cycle 1
        mov ecx, US_RINGS
        mov al, 1
        rep stosb
        lea rax, [us_rings]     ; ring 0 takes the commands
        call phys
        or rax, 1
        lea rdi, [r13 + 0x18]
        call us_w64
        mov r14, [us_rt]
        mov dword [r14 + 8], 1  ; one segment of events
        lea rax, [us_evr]
        call phys
        mov [us_erst], rax
        mov dword [us_erst + 8], US_EVS
        lea rdi, [r14 + 0x18]
        call us_w64
        lea rax, [us_erst]
        call phys
        lea rdi, [r14 + 0x10]
        call us_w64
        mov byte [us_evc], 1
        mov dword [r14], 3      ; interrupts on, none waiting
        mov dword [r13], 5      ; run, and interrupt
        mov ecx, 1 << 24
.run:   test dword [r13 + 4], 1
        jz .ports
        pause
        dec ecx
        jnz .run
        jmp us_out
.ports: mov [us_op], r13
        mov r15d, [rbx + 4]
        shr r15d, 24            ; its ports
        xor r14d, r14d
.port:  cmp r14d, r15d
        jae .go
        call us_port
        inc r14d
        jmp .port
.go:    xor ebx, ebx
        cmp [us_np], ebx
        jne .pipe
        mov dword [r13], 0      ; nothing to read: stop it again
        jmp us_out
.pipe:  call us_ask
        lea rsi, [us_tkbd]
        cmp byte [us_pkind + rbx], 1
        je .say
        lea rsi, [us_tmouse]
.say:   movzx edx, byte [rsi]
        inc rsi
        call print
        inc ebx
        cmp ebx, [us_np]
        jb .pipe
        mov ecx, [us_line]      ; its line fires on an edge, as the network card's does
        mov edx, 0x4D0
        cmp ecx, 8
        jb .e
        inc edx
        sub ecx, 8
.e:     in al, dx
        btr eax, ecx
        out dx, al
        mov edi, [us_line]
        call irq_on
us_out: pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret

; us_port: port r14d + 1 of the controller at r13. If something is plugged in, wake the
; port and set the device up.
us_port:
        mov rdi, r14
        shl rdi, 4
        lea rdi, [r13 + rdi + 0x400]
        mov eax, [rdi]
        test eax, 1             ; something plugged in
        jz .ret
        test eax, 2             ; on already: USB 3 ports switch on by themselves
        jnz .on
        mov dword [rdi], 0x210  ; power, and reset
        mov ecx, 1 << 24
.rst:   test dword [rdi], 1 << 21
        jnz .done
        pause
        dec ecx
        jnz .rst
        ret
.done:  mov dword [rdi], 0x200 | 1 << 21        ; clear "reset done"
        mov ecx, 10000          ; the device gets 10 ms to recover
.wait:  in al, 0x80
        dec ecx
        jnz .wait
        mov eax, [rdi]
        test eax, 2
        jz .ret
.on:    shr eax, 10
        and eax, 15             ; 1 full, 2 low, 3 high, 4 super speed
        jmp us_dev
.ret:   ret

; us_dev: give the device on port r14d + 1 (speed eax) an address, read what it is, and
; keep its keyboards and mice as pipes.
us_dev: push rbx
        push r12
        push r13
        push r15
        mov r12d, eax
        xor eax, eax
        mov ecx, 9 << 10        ; Enable Slot
        call us_cmd
        cmp eax, 1
        jne .out
        shr edx, 24
        mov r15d, edx           ; its slot
        cmp edx, US_SLOTS
        ja .out
        call us_ictx0
        mov dword [us_ictx + 4], 3      ; the slot and endpoint 0
        movzx ecx, byte [us_csz]
        mov edx, 1
        shl edx, cl
        lea rsi, [us_ictx + rdx]
        mov eax, r12d
        shl eax, 20
        or eax, 1 << 27         ; one endpoint
        mov [rsi], eax
        lea eax, [r14 + 1]
        shl eax, 16
        mov [rsi + 4], eax      ; its port
        add rsi, rdx            ; endpoint 0
        mov eax, 8              ; its packets: 8 bytes at low and full speed, 64 at high,
        cmp r12d, 3             ; 512 at super speed
        jb .mp
        mov eax, 64
        je .mp
        mov eax, 512
.mp:    shl eax, 16
        or eax, 3 << 1 | 4 << 3 ; 3 tries, a control endpoint
        mov [rsi + 4], eax
        mov rax, r15
        shl rax, 8
        lea rax, [us_rings + rax]
        call phys
        or rax, 1
        mov [rsi + 8], rax
        mov dword [rsi + 16], 8
        lea rax, [r15 - 1]
        shl rax, 11
        lea rax, [us_octx + rax]
        call phys
        mov [us_dcbaa + r15 * 8], rax
        mov ecx, 11 << 10       ; Address Device
        call us_ictxcmd
        jne .out
        mov rax, 0x0008000001000680     ; GET_DESCRIPTOR: the device's first 8 bytes
        mov edx, 8
        call us_ctl
        jne .out
        cmp r12d, 4
        jae .cfg                ; super speed: the packet size we gave is the one
        call us_ictx0
        mov dword [us_ictx + 4], 2      ; endpoint 0 again, with the packet size it said
        movzx ecx, byte [us_csz]
        mov edx, 2
        shl edx, cl
        movzx eax, byte [us_dbuf + 7]
        shl eax, 16
        mov [us_ictx + rdx + 4], eax
        mov ecx, 13 << 10       ; Evaluate Context
        call us_ictxcmd
        jne .out
.cfg:   mov rax, 0x0100000002000680     ; GET_DESCRIPTOR: its configuration
        mov edx, 256
        call us_ctl
        jne .out
        mov ebx, [us_np]        ; its first pipe, if it has any
        movzx r8d, word [us_dbuf + 2]
        mov eax, 256
        cmp r8d, eax
        cmova r8d, eax          ; r8d = bytes to read
        xor esi, esi
        xor r9d, r9d            ; in a boot interface: 1 keyboard, 2 mouse
.desc:  lea eax, [rsi + 2]
        cmp eax, r8d
        ja .parsed
        movzx eax, byte [us_dbuf + rsi]
        test eax, eax
        jz .parsed
        movzx ecx, byte [us_dbuf + rsi + 1]
        cmp ecx, 2
        je .conf
        cmp ecx, 4
        je .intf
        cmp ecx, 5
        jne .skip
        test r9d, r9d           ; an endpoint: it is a pipe if it brings reports in
        jz .skip
        test byte [us_dbuf + rsi + 2], 0x80
        jz .skip
        mov cl, [us_dbuf + rsi + 3]
        and cl, 3
        cmp cl, 3
        jne .skip
        mov ecx, [us_np]
        cmp ecx, US_PIPES
        jae .skip
        mov [us_pkind + rcx], r9b
        mov [us_pslot + rcx], r15b
        mov [us_pif + rcx], r10b
        movzx edx, byte [us_dbuf + rsi + 2]
        and edx, 15
        lea edx, [rdx * 2 + 1]
        mov [us_pdci + rcx], dl
        movzx edx, word [us_dbuf + rsi + 4]
        and edx, 0x7FF
        mov [us_pmps + rcx * 2], dx
        mov dl, [us_dbuf + rsi + 6]
        mov [us_pint + rcx], dl
        inc ecx
        mov [us_np], ecx
        xor r9d, r9d
        jmp .skip
.conf:  mov r11b, [us_dbuf + rsi + 5]   ; the configuration's number
        jmp .skip
.intf:  xor r9d, r9d
        cmp word [us_dbuf + rsi + 5], 0x0103    ; a HID with the boot protocol
        jne .skip
        cmp byte [us_dbuf + rsi + 3], 0
        jne .skip
        movzx r9d, byte [us_dbuf + rsi + 7]
        mov r10b, [us_dbuf + rsi + 2]
        cmp r9d, 3
        jb .skip
        xor r9d, r9d
.skip:  add esi, eax
        jmp .desc
.parsed:
        mov r13d, ebx
        cmp [us_np], ebx
        je .out
        movzx eax, r11b
        shl eax, 16
        or eax, 0x0900          ; SET_CONFIGURATION
        xor edx, edx
        call us_ctl
        jne .drop
.proto: movzx eax, byte [us_pif + rbx]
        shl rax, 32
        or rax, 0x0B21          ; SET_PROTOCOL: the boot one
        xor edx, edx
        call us_ctl
        cmp byte [us_pkind + rbx], 1
        jne .pn
        movzx eax, byte [us_pif + rbx]
        shl rax, 32
        or rax, 0x0A21          ; SET_IDLE 0: a keyboard reports only when a key changes
        xor edx, edx
        call us_ctl
.pn:    inc ebx
        cmp ebx, [us_np]
        jb .proto
        call us_ictx0
        mov ebx, r13d
        mov r8d, 1              ; add the slot,
        xor r9d, r9d            ; whose last endpoint is
.ep:    movzx edx, byte [us_pdci + rbx]
        bts r8d, edx            ; and each pipe's endpoint
        cmp edx, r9d
        cmova r9d, edx
        movzx ecx, byte [us_csz]
        lea eax, [rdx + 1]
        shl eax, cl
        lea rsi, [us_ictx + rax]
        movzx eax, byte [us_pint + rbx] ; how often to ask, as 125 us << eax
        cmp r12d, 3
        jae .hs
        or eax, 1               ; low and full speed count in ms
        bsr eax, eax
        add eax, 3
        jmp .iv
.hs:    dec eax
.iv:    shl eax, 16
        mov [rsi], eax
        movzx ecx, word [us_pmps + rbx * 2]
        mov eax, ecx
        shl eax, 16
        or eax, 3 << 1 | 7 << 3 ; 3 tries, interrupts in
        mov [rsi + 4], eax
        mov eax, ecx
        shl eax, 16
        or eax, ecx
        mov [rsi + 16], eax
        lea rax, [rbx + 1 + US_SLOTS]
        shl rax, 8
        lea rax, [us_rings + rax]
        call phys
        or rax, 1
        mov [rsi + 8], rax
        inc ebx
        cmp ebx, [us_np]
        jb .ep
        mov [us_ictx + 4], r8d
        movzx ecx, byte [us_csz]
        mov eax, 1
        shl eax, cl
        lea rsi, [us_ictx + rax]
        mov eax, r9d
        shl eax, 27
        mov edx, r12d
        shl edx, 20
        or eax, edx
        mov [rsi], eax
        lea eax, [r14 + 1]
        shl eax, 16
        mov [rsi + 4], eax
        mov ecx, 12 << 10       ; Configure Endpoint
        call us_ictxcmd
        je .out
.drop:  mov [us_np], r13d       ; it failed: forget its pipes
.out:   pop r15
        pop r13
        pop r12
        pop rbx
        ret

; us_ictx0: wipe the input context.
us_ictx0:
        lea rdi, [us_ictx]
        mov ecx, 4096 / 8
        xor eax, eax
        rep stosq
        ret

; us_ictxcmd: command ecx for slot r15d, with the input context. ZF set when it worked.
us_ictxcmd:
        lea rax, [us_ictx]
        call phys
        mov edx, r15d
        shl edx, 24
        or ecx, edx
        call us_cmd
        cmp eax, 1
        ret

; us_cmd: give the controller command ecx (its type and slot), with rax. eax = how it went
; (1: it worked), edx = the answer's last word.
us_cmd: push rbx
        xor ebx, ebx
        xor edx, edx
        call us_put
        mov rdi, [us_db]
        mov dword [rdi], 0
        pop rbx
        mov ecx, 33             ; wait for: a command done
        jmp us_wait

; us_ctl: a request to slot r15d's endpoint 0: rax = its 8 bytes, edx = bytes to read into
; us_dbuf (0: none). ZF set when it worked.
us_ctl: push rbx
        push r12
        mov ebx, r15d
        mov r12d, edx
        mov ecx, 2 << 10 | 1 << 6       ; setup, the request in the TRB itself
        test edx, edx
        jz .s
        or ecx, 3 << 16         ; data comes in
.s:     mov edx, 8
        call us_put
        test r12d, r12d
        jz .st
        lea rax, [us_dbuf]
        call phys
        mov edx, r12d
        mov ecx, 3 << 10 | 1 << 16      ; data, in
        call us_put
.st:    xor eax, eax
        xor edx, edx
        mov ecx, 4 << 10 | 1 << 5       ; status, and an event when done
        test r12d, r12d
        jnz .go
        or ecx, 1 << 16         ; with no data the status comes in
.go:    call us_put
        mov rdi, [us_db]
        mov dword [rdi + r15 * 4], 1
        pop r12
        pop rbx
        mov ecx, 32             ; wait for: a transfer done
        call us_wait
        cmp eax, 13             ; short: fewer bytes than asked, which is fine
        je .ret
        cmp eax, 1
.ret:   ret

; us_ask: ask pipe ebx's device for its next report.
us_ask: mov rax, rbx
        shl rax, 6
        lea rax, [us_rep + rax]
        mov qword [rax], 0      ; a short report leaves no old bytes behind
        call phys
        movzx edx, word [us_pmps + rbx * 2]
        mov ecx, 8
        cmp edx, ecx
        cmova edx, ecx
        mov ecx, 1 << 10 | 1 << 5 | 1 << 2      ; normal, an event when done or short
        push rbx
        add ebx, 1 + US_SLOTS
        call us_put
        pop rbx
        movzx eax, byte [us_pslot + rbx]
        movzx ecx, byte [us_pdci + rbx]
        mov rdi, [us_db]
        mov [rdi + rax * 4], ecx
        ret

; us_put: add a request to ring ebx: rax, edx, then ecx without its cycle bit.
us_put: movzx esi, byte [us_renq + rbx]
        mov rdi, rbx
        shl rdi, 8
        lea rdi, [us_rings + rdi]
        push rdi
        shl esi, 4
        add rdi, rsi
        mov [rdi], rax
        mov [rdi + 8], edx
        or cl, [us_rcyc + rbx]  ; the cycle bit, written last, hands it over
        mov [rdi + 12], ecx
        pop rdi
        shr esi, 4
        inc esi
        cmp esi, US_TRBS - 1
        jb .keep
        mov rax, rdi            ; the last one links back to the first, and flips the cycle
        call phys
        mov [rdi + (US_TRBS - 1) * 16], rax
        mov dword [rdi + (US_TRBS - 1) * 16 + 8], 0
        movzx ecx, byte [us_rcyc + rbx]
        or ecx, 6 << 10 | 2
        mov [rdi + (US_TRBS - 1) * 16 + 12], ecx
        xor byte [us_rcyc + rbx], 1
        xor esi, esi
.keep:  mov [us_renq + rbx], sil
        ret

; us_wait: wait for an event of type ecx, passing others by. eax = its completion code
; (0 if none came), edx = its last word.
us_wait:
        mov r8d, 1 << 26
.next:  mov eax, [us_evi]
        shl eax, 4
        lea rsi, [us_evr + rax]
        mov edx, [rsi + 12]
        mov al, dl
        and al, 1
        cmp al, [us_evc]
        jne .none
        call us_evstep
        call us_erdp
        mov eax, edx
        shr eax, 10
        and eax, 63
        cmp eax, ecx
        jne .next
        mov eax, [rsi + 8]
        shr eax, 24
        ret
.none:  pause
        dec r8d
        jnz .next
        xor eax, eax
        ret

; us_evstep: step past the event just read.
us_evstep:
        mov eax, [us_evi]
        inc eax
        cmp eax, US_EVS
        jb .w
        xor eax, eax
        xor byte [us_evc], 1
.w:     mov [us_evi], eax
        ret

; us_erdp: tell the controller how far we read, which lets it interrupt again.
us_erdp:
        mov eax, [us_evi]
        shl eax, 4
        lea rax, [us_evr + rax]
        call phys
        or rax, 8
        mov rdi, [us_rt]
        add rdi, 0x18
; us_w64: write rax to the 64-bit register at rdi, low half first.
us_w64: mov [rdi], eax
        shr rax, 32
        mov [rdi + 4], eax
        ret

; us_irq: the controller's line fired: read each report, pass it on, and ask for the next.
us_irq: mov eax, [rdi + 4]
        cmp eax, [us_line]
        jne .ret
        cmp dword [us_np], 0
        je .ret
        push rbx
        push r12
        mov rdi, [us_op]
        mov dword [rdi + 4], 8  ; clear "an event came"
        mov rdi, [us_rt]
        mov dword [rdi], 3      ; and "interrupt waiting", which lowers the line
        xor r12d, r12d
.ev:    mov eax, [us_evi]
        shl eax, 4
        mov edx, [us_evr + rax + 12]
        mov cl, dl
        and cl, 1
        cmp cl, [us_evc]
        jne .done
        mov ecx, [us_evr + rax + 8]
        call us_evstep
        inc r12d
        mov eax, edx
        shr eax, 10
        and eax, 63
        cmp eax, 32             ; a transfer: a report
        jne .ev
        shr ecx, 24
        cmp ecx, 13
        je .ok
        cmp ecx, 1
        jne .ev                 ; it failed: that pipe stops
.ok:    mov eax, edx
        shr eax, 24             ; its slot
        shr edx, 16
        and edx, 31             ; its endpoint
        xor ebx, ebx
.find:  cmp ebx, [us_np]
        jae .ev
        cmp [us_pslot + rbx], al
        jne .nx
        cmp [us_pdci + rbx], dl
        je .got
.nx:    inc ebx
        jmp .find
.got:   call us_report
        call us_ask
        jmp .ev
.done:  test r12d, r12d
        jz .out
        call us_erdp
.out:   pop r12
        pop rbx
.ret:   ret

; us_report: pipe ebx brought a report: a mouse's move, or the keys a keyboard holds.
us_report:
        mov rsi, rbx
        shl rsi, 6
        lea rsi, [us_rep + rsi]
        cmp byte [us_pkind + rbx], 1
        je us_kbd
        movsx rdx, byte [rsi + 1]       ; steps right
        movsx rcx, byte [rsi + 2]       ; down
        movsx r8, byte [rsi + 3]        ; wheel up
        movzx esi, byte [rsi]
        and esi, 7
        mov edi, MOUSE
        jmp send

; us_kbd: a keyboard's report at rsi: Shift and the like as bits, then up to six keys.
; Each key that went down or up since the last report becomes scan codes, as from PS/2.
us_kbd: push r12
        push r13
        push r14
        push r15
        mov r12, rsi
        lea r13, [us_prev + rbx * 8]
        cmp byte [r12 + 2], 1   ; too many keys at once: the report says nothing
        je .out
        movzx r14d, byte [r12]
        xor r14b, [r13]         ; the Shift-like keys that changed
        xor r15d, r15d
.mod:   btr r14d, r15d
        jnc .mn
        mov al, [us_hidmod + r15]
        mov ah, 0x80
        movzx ecx, byte [r12]
        bt ecx, r15d
        jnc .mk
        xor ah, ah
.mk:    call us_key
.mn:    inc r15d
        cmp r15d, 8
        jb .mod
        mov r15d, 2             ; keys let go: in the last report, not in this one
.up:    mov al, [r13 + r15]
        test al, al
        jz .un
        mov rdi, r12
        call us_has
        je .un
        mov al, [r13 + r15]
        mov ah, 0x80
        call us_use
.un:    inc r15d
        cmp r15d, 8
        jb .up
        mov r15d, 2             ; keys pressed: in this report, not in the last
.dn:    mov al, [r12 + r15]
        test al, al
        jz .dx
        mov rdi, r13
        call us_has
        je .dx
        mov al, [r12 + r15]
        xor ah, ah
        call us_use
.dx:    inc r15d
        cmp r15d, 8
        jb .dn
        mov rax, [r12]
        mov [r13], rax
.out:   pop r15
        pop r14
        pop r13
        pop r12
        ret

; us_has: ZF set when key al is among the six of the report at rdi.
us_has: mov ecx, 2
.h:     cmp [rdi + rcx], al
        je .y
        inc ecx
        cmp ecx, 8
        jb .h
        test ecx, ecx
.y:     ret

; us_use: USB key number al went down (ah = 0) or up (ah = 0x80).
us_use: movzx ecx, al
        cmp ecx, US_HIDN
        jae .ret
        mov al, [us_hid + rcx]
        jmp us_key
.ret:   ret

; us_key: al = a scan code, with bit 7 for the ones that start with 0xE0; ah = 0 for down,
; 0x80 for up. Hand it to the PS/2 brick's own path.
us_key: test al, al
        jz .ret                 ; a key we do not know
        push rax
        test al, 0x80
        jz .one
        mov al, 0xE0
        call kb_code
        mov rax, [rsp]
        and al, 0x7F
.one:   or al, ah
        call kb_code
        pop rax
.ret:   ret

us_tkbd:   db 15, "usb: keyboard", 13, 10
us_tmouse: db 12, "usb: mouse", 13, 10
us_hidmod: db 0x1D, 0x2A, 0x38, 0xDB, 0x9D, 0x36, 0xB8, 0xDC   ; Ctrl, Shift, Alt, Win,
                                ; left then right
us_hid: db 0, 0, 0, 0                                           ; USB key numbers 0 to 0x65
        db 0x1E, 0x30, 0x2E, 0x20, 0x12, 0x21, 0x22, 0x23       ; a to z
        db 0x17, 0x24, 0x25, 0x26, 0x32, 0x31, 0x18, 0x19
        db 0x10, 0x13, 0x1F, 0x14, 0x16, 0x2F, 0x11, 0x2D
        db 0x15, 0x2C
        db 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09       ; 1 to 0
        db 0x0A, 0x0B
        db 0x1C, 0x01, 0x0E, 0x0F, 0x39, 0x0C, 0x0D, 0x1A       ; Enter Esc Back Tab Space - = [
        db 0x1B, 0x2B, 0x2B, 0x27, 0x28, 0x29, 0x33, 0x34       ; ] \ # ; ' ` , .
        db 0x35, 0x3A                                           ; / CapsLock
        db 0x3B, 0x3C, 0x3D, 0x3E, 0x3F, 0x40, 0x41, 0x42       ; F1 to F12
        db 0x43, 0x44, 0x57, 0x58
        db 0xB7, 0x46, 0                                        ; PrintScreen ScrollLock Pause
        db 0xD2, 0xC7, 0xC9, 0xD3, 0xCF, 0xD1                   ; Ins Home PgUp Del End PgDn
        db 0xCD, 0xCB, 0xD0, 0xC8                               ; right left down up
        db 0x45, 0xB5, 0x37, 0x4A, 0x4E, 0x9C                   ; NumLock, keypad / * - + Enter
        db 0x4F, 0x50, 0x51, 0x4B, 0x4C, 0x4D, 0x47, 0x48       ; keypad 1 to 9, 0 and .
        db 0x49, 0x52, 0x53
        db 0x56, 0xDD                                           ; the extra \ key, Menu

section .bss
        alignb 4096
us_pdpt:        resq 512        ; the page table that shows the controller's registers
us_dcbaa:       resq 32         ; each slot's device context; entry 0 the scratch pages
us_spa:         resq US_SPMAX   ; the scratch pages' addresses
us_erst:        resq 2          ; the event ring's one segment
        alignb 64
us_evr:         resb US_EVS * 16        ; events from the controller
        alignb 4096
us_rings:       resb US_RINGS * US_TRBS * 16
        alignb 4096
us_ictx:        resb 4096       ; the input context: what a command changes
us_octx:        resb US_SLOTS * 2048    ; the device contexts, which the controller keeps
us_dbuf:        resb 256        ; what a device answers
us_rep:         resb US_PIPES * 64      ; the reports
        alignb 4096
us_spad:        resb US_SPMAX * 4096    ; scratch pages, the controller's own
us_prev:        resq US_PIPES   ; each keyboard's last report
us_op:          resq 1          ; the operational registers, 0 if no controller
us_rt:          resq 1          ; the first interrupter's registers
us_db:          resq 1          ; the doorbells
us_line:        resd 1          ; its interrupt line
us_evi:         resd 1          ; the next event to read
us_np:          resd 1          ; pipes
us_pmps:        resw US_PIPES   ; per pipe: its largest packet,
us_pslot:       resb US_PIPES   ; its device's slot,
us_pdci:        resb US_PIPES   ; its endpoint (as the controller counts),
us_pkind:       resb US_PIPES   ; 1 keyboard, 2 mouse,
us_pif:         resb US_PIPES   ; its interface,
us_pint:        resb US_PIPES   ; how often to ask, as the device said
us_renq:        resb US_RINGS   ; per ring: the next free request,
us_rcyc:        resb US_RINGS   ; and its cycle bit
us_evc:         resb 1          ; the cycle bit of an event not read yet
us_csz:         resb 1          ; a context is 1 << us_csz bytes
section .text
