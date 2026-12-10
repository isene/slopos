; usb: USB keyboards and mice, through an xHCI controller, the USB chip in every PC since
; about 2012 (it runs USB 1, 2 and 3 devices alike). At boot it sets up each keyboard and
; mouse plugged into the computer itself, asks each for the short reports of the "boot
; protocol", and turns them into the SCAN, KEY and MOUSE messages the PS/2 brick sends.
; It also sets up one USB disk (a stick), says so with DRIVE, and answers the DISK messages
; the linux brick sends it, as the disk brick does. A read runs while the message waits; a
; write runs in the background, each part's interrupt starting the next, until DONE. Devices may sit
; behind USB 2 hubs, and a USB 3 hub's USB 2 half. Devices may come and go while it runs:
; the controller says when one of its own ports changes, and each hub when one of its do.
US_SLOTS equ 16                 ; devices at most, hubs among them
US_PIPES equ 16                 ; keyboards, mice and hubs at most (one device may be two)
US_RINGS equ 1 + US_SLOTS + US_PIPES + 2        ; commands, each device's control, each
US_SOUT  equ US_RINGS - 2       ; pipe, and the disk's two ways: out
US_SIN   equ US_RINGS - 1       ; and in
US_TRBS  equ 16                 ; requests in a ring, the last a link back to the first
US_EVS   equ 64                 ; events in the event ring
US_SPMAX equ 64                 ; scratch pages the controller may ask for
US_HIDN  equ 0x66               ; USB key numbers we know
US_MMIO  equ 0xFFFF808000000000 ; where the controller's registers show

; What this brick may hear and send, and the interrupt lines it may open (types.inc)
%ifdef TEST
usb_hears equ bit(START) | bit(IRQ) | bit(DISK) | bit(KEY)
%else
usb_hears equ bit(START) | bit(IRQ) | bit(DISK)
%endif
usb_sends equ bit(KEY) | bit(SCAN) | bit(MOUSE) | bit(DONE) | bit(DRIVE) | bit(TEXT)
usb_lines equ IRQ_PCI
usb:
%ifdef TEST
        cmp dword [rdi], KEY    ; test/run.sh breaks this brick with Ctrl-]
        jne .real
        cmp dword [rdi + 4], 0x1D
        jne .real
        ud2
.real:
%endif
        mov eax, [rdi]
        cmp eax, IRQ
        je us_irq
        cmp eax, DISK
        je us_disk
        cmp eax, START
        je us_start
        ret

; us_disk: a DISK message. If it is for the stick, read now or start the write.
us_disk:
        mov eax, [rdi + 4]
        mov ecx, eax
        shr ecx, 1
        cmp ecx, DK_STICK
        jne .ret
        mov esi, 1
        cmp dword [us_sblk], 0  ; pulled out
        je .say
        mov rdx, [rdi + 8]
        mov rsi, [rdi + 16]
        mov ecx, [rdi + 24]
        and eax, 1              ; 0 to read, 1 to write
        jnz us_wstart
        call us_rw
        mov esi, eax
.say:   mov edi, DONE
        mov edx, DK_STICK
        jmp send
.ret:   ret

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
%ifdef NOLINE
        mov eax, 255            ; test/run.sh: a controller with no line, as new laptops have
%endif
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
.go:    cmp dword [us_line], 16 ; no line of its own (255 on new laptops): the timer's
        jb .ln                  ; tick is its line, so it looks 100 times a second
        mov dword [us_line], 0
        jmp .ev
.ln:    mov ecx, [us_line]      ; its line fires on an edge, as the network card's does,
                                ; and stays open for devices plugged in later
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
.ev:    call us_evs             ; what came meanwhile
        cmp qword [us_op], 0
        je us_out
        mov ebx, 2000           ; a real stick shows a moment after its controller starts:
.st:    cmp dword [us_sblk], 0  ; look for it for two seconds or so, that the linux brick
        jne us_out              ; has its disk, and the crypt brick its passphrase,
        mov ecx, 1000           ; before the first program starts
.ms:    out 0x80, al
        dec ecx
        jnz .ms
        call us_evs
        dec ebx
        jnz .st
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
        mov ecx, eax
        and ecx, 0x00FE0000     ; what changed, which writing it back clears,
        or ecx, 1 << 9          ; with the power left on
        mov [rdi], ecx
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
        mov ecx, 10             ; the device gets 10 ms to recover
        call us_ms
        mov eax, [rdi]
        test eax, 2
        jz .ret
.on:    shr eax, 10
        and eax, 15             ; 1 full, 2 low, 3 high, 4 super speed
        lea rdx, [r14 + 1]
        shl rdx, 56             ; on this port of the computer itself (hub 0),
        mov rcx, rdx
        shr rcx, 32
        or rdx, rcx             ; which is its root port
        jmp us_dev
.ret:   ret

; us_dev: give the device of speed eax an address, read what it is, and keep its
; keyboards and mice as pipes, its disk, or, for a hub, the devices behind it. rdx says
; where it is: the hub port at each tier below the root (bits 0-19), the root port
; (24-31), the high speed hub that splits its low and full speed packets, and that hub's
; port (32-47), and the slot of the hub it is on (0: the computer itself), and its port
; there (48-63).
us_dev: push rbx
        push r12
        push r13
        push r14
        push r15
        mov r12d, eax
        mov r14, rdx
        xor eax, eax
        mov ecx, 9 << 10        ; Enable Slot
        call us_cmd
        cmp eax, 1
        jne .out
        shr edx, 24
        mov r15d, edx           ; its slot
        cmp edx, US_SLOTS
        ja .out
        mov ebx, edx
        call us_rnew            ; its endpoint 0's ring starts afresh
        mov [us_sloc + r15 * 8], r14
        mov [us_sspd + r15], r12b
        mov rax, r14
        shr rax, 48
        mov [us_spar + r15], al
        shr eax, 8
        mov [us_sport + r15], al        ; so it can be found when it is pulled out
        call us_ictx0
        mov dword [us_ictx + 4], 3      ; the slot and endpoint 0
        mov eax, 1 << 27        ; one endpoint
        xor ecx, ecx
        call us_slot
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
        mov al, [us_dbuf + 4]
        mov [us_dcls], al       ; its kind: 9 for a hub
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
        mov r13d, ebx
        cmp byte [us_sslot], 0
        jne .one
        mov word [us_sout], 0   ; no disk yet: forget a disk that failed
.one:   movzx r8d, word [us_dbuf + 2]
        mov eax, 256
        cmp r8d, eax
        cmova r8d, eax          ; r8d = bytes to read
        xor esi, esi
        xor r9d, r9d            ; the interface we are in: 1 keyboard, 2 mouse, 3 disk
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
        cmp r9d, 3
        je .bulk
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
.bulk:  mov cl, [us_dbuf + rsi + 3]   ; an endpoint of the disk: one of its two ways
        and cl, 3
        cmp cl, 2
        jne .skip
        movzx ecx, byte [us_dbuf + rsi + 2]
        movzx edx, word [us_dbuf + rsi + 4]
        and edx, 0x7FF
        test cl, cl
        js .bin
        and ecx, 15
        add ecx, ecx
        mov [us_sout], cl
        mov [us_smps], dx
        jmp .skip
.bin:   and ecx, 15
        lea ecx, [rcx * 2 + 1]
        mov [us_sin], cl
        mov [us_smps + 2], dx
        jmp .skip
.conf:  mov r11b, [us_dbuf + rsi + 5]   ; the configuration's number
        jmp .skip
.intf:  xor r9d, r9d
        cmp byte [us_dbuf + rsi + 3], 0 ; another setting of one: not used
        jne .skip
        cmp byte [us_dbuf + rsi + 5], 9 ; a hub: its endpoint tells which ports changed
        jne .msd
        mov r9d, 4
        jmp .skip
.msd:   cmp word [us_dbuf + rsi + 5], 0x0608    ; a disk that takes SCSI commands
        jne .hid
        cmp byte [us_dbuf + rsi + 7], 0x50      ; in bulk-only wrappers
        jne .skip
        cmp byte [us_sslot], 0  ; one disk at most
        jne .skip
        mov r9d, 3
        jmp .skip
.hid:   cmp word [us_dbuf + rsi + 5], 0x0103    ; a HID with the boot protocol
        jne .skip
        movzx r9d, byte [us_dbuf + rsi + 7]
        mov r10b, [us_dbuf + rsi + 2]
        cmp r9d, 3
        jb .skip
        xor r9d, r9d
.skip:  add esi, eax
        jmp .desc
.parsed:
        cmp byte [us_dcls], 9
        jne .nh
        cmp r12d, 4             ; a USB 3 hub: not yet (its USB 2 half is a hub of its own)
        jae .drop
        mov rax, 0x00080000290006A0     ; GET_DESCRIPTOR: the hub's own
        mov edx, 8
        push r11
        call us_ctl
        pop r11
        jne .drop
        movzx eax, byte [us_dbuf + 2]   ; its ports, 15 at most: a route has room for no more
        mov ecx, 15
        cmp eax, ecx
        cmova eax, ecx
        mov [us_hn], al
        jmp .nd
.nh:    cmp byte [us_sslot], 0
        jne .nd
        cmp byte [us_sout], 0
        je .nd
        cmp byte [us_sin], 0
        je .nd
        mov [us_sslot], r15b    ; a disk, with both its ways
.nd:    cmp [us_sslot], r15b
        je .set
        cmp [us_np], r13d
        je .out                 ; nothing we use
.set:   movzx eax, r11b
        shl eax, 16
        or eax, 0x0900          ; SET_CONFIGURATION
        xor edx, edx
        call us_ctl
        jne .drop
        mov ebx, r13d
.proto: cmp ebx, [us_np]
        jae .cep
        cmp byte [us_pkind + rbx], 4
        je .pn                  ; a hub takes no protocol
        movzx eax, byte [us_pif + rbx]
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
        jmp .proto
.cep:   call us_ictx0
        mov ebx, r13d
        mov r8d, 1              ; add the slot,
        xor r9d, r9d            ; whose last endpoint is
.ep:    cmp ebx, [us_np]        ; and each pipe's endpoint
        jae .disk
        push rbx
        add ebx, 1 + US_SLOTS
        call us_rnew
        pop rbx
        movzx eax, byte [us_pint + rbx] ; how often to ask, as 125 us << eax
        cmp r12d, 3
        jae .hs
        or eax, 1               ; low and full speed count in ms
        bsr eax, eax
        add eax, 3
        jmp .iv
.hs:    dec eax
.iv:    shl eax, 16
        movzx esi, word [us_pmps + rbx * 2]
        mov ecx, esi
        shl ecx, 16
        or ecx, 3 << 1 | 7 << 3 ; 3 tries, interrupts in
        mov edx, esi
        shl edx, 16
        or esi, edx             ; average TRB length, and most bytes per interval
        movzx edx, byte [us_pdci + rbx]
        lea edi, [rbx + 1 + US_SLOTS]
        call us_ep
        inc ebx
        jmp .ep
.disk:  cmp [us_sslot], r15b    ; and the disk's two ways
        jne .sl
        mov ebx, US_SOUT
        call us_rnew
        mov ebx, US_SIN
        call us_rnew
        movzx ecx, word [us_smps]
        shl ecx, 16
        or ecx, 3 << 1 | 2 << 3 ; bulk out
        xor eax, eax
        mov esi, 3072
        movzx edx, byte [us_sout]
        mov edi, US_SOUT
        call us_ep
        movzx ecx, word [us_smps + 2]
        shl ecx, 16
        or ecx, 3 << 1 | 6 << 3 ; bulk in
        xor eax, eax
        mov esi, 3072
        movzx edx, byte [us_sin]
        mov edi, US_SIN
        call us_ep
.sl:    mov [us_ictx + 4], r8d
        mov eax, r9d
        shl eax, 27
        xor ecx, ecx
        cmp byte [us_dcls], 9
        jne .sc
        or eax, 1 << 26         ; a hub, with so many ports
        movzx ecx, byte [us_hn]
        shl ecx, 24
.sc:    call us_slot
        movzx eax, word [us_dbuf + 3]
        and eax, 3 << 5         ; how long a high speed hub's splitter thinks
        shl eax, 11
        cmp byte [us_dcls], 9
        jne .cf
        or [rsi + 8], eax
.cf:    mov ecx, 12 << 10       ; Configure Endpoint
        call us_ictxcmd
        jne .drop
        mov ebx, r13d           ; ask each new pipe for its first report, and say what came
.ask:   cmp ebx, [us_np]
        jae .asked
        call us_ask
        lea rsi, [us_tkbd]
        cmp byte [us_pkind + rbx], 1
        je .say
        lea rsi, [us_tmouse]
        cmp byte [us_pkind + rbx], 2
        je .say
        lea rsi, [us_thub]
.say:   movzx edx, byte [rsi]
        inc rsi
        call print
        inc ebx
        jmp .ask
.asked: cmp [us_sslot], r15b
        jne .hq
        call us_sinit
        jmp .out
.hq:    cmp byte [us_dcls], 9
        jne .out
        movzx eax, byte [us_dbuf + 5]   ; the hub said how long power takes, in 2 ms,
        lea eax, [rax * 2 + 100]        ; and a device gets 100 ms to settle
        push rax
        movzx r13d, byte [us_hn]
        mov ebx, 1
.hpw:   mov rax, rbx            ; switch each port on
        shl rax, 32
        or rax, 8 << 16 | 0x0323        ; SET_FEATURE: power
        xor edx, edx
        call us_ctl
        inc ebx
        cmp ebx, r13d
        jbe .hpw
        pop rcx
        call us_ms
        mov ebx, 1
.hsc:   call us_hport           ; and set up what is plugged in
        inc ebx
        cmp ebx, r13d
        jbe .hsc
        jmp .out
.drop:  mov [us_np], r13d       ; it failed: forget its pipes, and the disk
        cmp [us_sslot], r15b
        jne .out
        mov byte [us_sslot], 0
.out:   pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret

; us_hport: hub r15d's port ebx changed, or was just switched on (r12d is the hub's speed,
; r14 where it is): set up a device plugged in there, or forget one pulled out.
us_hport:
        call us_hst
        push rax
        mov ecx, 16             ; clear each change it reports: features 16 to 20
.clr:   bt dword [rsp], ecx
        jnc .cn
        push rcx
        mov rax, rbx
        shl rax, 32
        mov edx, ecx
        shl edx, 16
        or edx, 0x0123          ; CLEAR_FEATURE
        or rax, rdx
        xor edx, edx
        call us_ctl
        pop rcx
.cn:    inc ecx
        cmp ecx, 20
        jbe .clr
        mov eax, ebx
        shl eax, 8
        or eax, r15d            ; ah = the port, al = the hub
        call us_find
        pop rax
        jecxz .new
        test eax, 1 << 16       ; its plug changed: the device we knew left
        jnz .gone
        test al, 1
        jnz .ret                ; still there
.gone:  push rax
        call us_gone
        pop rax
.new:   test al, 1              ; something plugged in
        jz .ret
        mov rax, rbx
        shl rax, 32
        or rax, 4 << 16 | 0x0323        ; SET_FEATURE: reset
        xor edx, edx
        call us_ctl
        jne .ret
        push 50                 ; half a second, at most
.rw:    mov ecx, 10
        call us_ms
        call us_hst
        test eax, 1 << 20       ; the reset is done
        jnz .rd
        dec qword [rsp]
        jnz .rw
.rd:    pop rcx
        test eax, 1 << 20
        jz .ret
        mov rax, rbx
        shl rax, 32
        or rax, 20 << 16 | 0x0123       ; CLEAR_FEATURE: "reset done"
        xor edx, edx
        call us_ctl
        mov ecx, 10             ; the device gets 10 ms to recover
        call us_ms
        call us_hst
        test al, 2              ; on
        jz .ret
        mov r8d, 1              ; its speed, as the controller counts: full,
        test eax, 1 << 9
        jz .nl
        mov r8d, 2              ; low,
.nl:    test eax, 1 << 10
        jz .nh
        mov r8d, 3              ; or high
.nh:    mov eax, r14d
        and eax, 0xFFFFF        ; the hub's route
        xor ecx, ecx
        test eax, eax
        jz .t0
        bsr ecx, eax
        shr ecx, 2
        inc ecx
        shl ecx, 2              ; where the next tier's port goes
        cmp ecx, 20
        jae .ret                ; five tiers at most
.t0:    mov edx, ebx
        shl edx, cl
        or eax, edx             ; the device's route
        mov edx, r14d
        and edx, 0xFF000000     ; the same root port
        or eax, edx
        mov rdx, r14
        shr rdx, 32
        movzx edx, dx           ; the splitter the hub itself goes through,
        cmp r12d, 3
        jne .tt
        cmp r8d, 3
        jae .tt
        mov edx, ebx            ; or this hub, if it is a high speed one and the
        shl edx, 8              ; device is not
        or edx, r15d
.tt:    mov ecx, ebx
        shl ecx, 8
        or ecx, r15d
        shl ecx, 16
        or edx, ecx             ; and this hub's slot and port
        shl rdx, 32
        or rdx, rax
        mov eax, r8d
        jmp us_dev
.ret:   ret

; us_hst: the state of hub r15d's port ebx: eax = what it is, and what changed << 16.
us_hst: mov rax, rbx
        shl rax, 32
        bts rax, 50             ; 4 bytes back,
        or rax, 0xA3            ; GET_STATUS
        mov edx, 4
        call us_ctl
        jne .no
        mov eax, [us_dbuf]
        ret
.no:    xor eax, eax
        ret

; us_find: the slot of the device on port ah of hub al (0: the computer itself) in ecx,
; or 0 if none.
us_find:
        mov ecx, US_SLOTS
.f:     cmp [us_spar + rcx], al
        jne .n
        cmp [us_sport + rcx], ah
        je .r
.n:     dec ecx
        jnz .f
.r:     ret

; us_gone: the device in slot ecx was pulled out: forget it, and what sat behind it. The
; keys and buttons it held come up, and if it was the disk, saving stops.
us_gone:
        push rbx
        push r12
        mov r12d, ecx
        mov ebx, 1
.ch:    cmp [us_spar + rbx], r12b       ; the devices on it, if it is a hub
        jne .cn
        cmp byte [us_sport + rbx], 0
        je .cn
        mov ecx, ebx
        call us_gone
.cn:    inc ebx
        cmp ebx, US_SLOTS
        jbe .ch
        xor ebx, ebx
.pp:    cmp ebx, [us_np]        ; its pipes
        jae .pd
        cmp [us_pslot + rbx], r12b
        jne .pn
        mov rax, rbx
        shl rax, 6
        mov qword [us_rep + rax], 0
        call us_report          ; an empty report: nothing held
        mov byte [us_pslot + rbx], 0
.pn:    inc ebx
        jmp .pp
.pd:    mov ebx, [us_np]        ; those at the end are free again
.tr:    test ebx, ebx
        jz .tw
        cmp byte [us_pslot + rbx - 1], 0
        jne .tw
        dec ebx
        jmp .tr
.tw:    mov [us_np], ebx
        btr [us_hpend], r12d
        mov word [us_hbits + r12 * 2], 0
        mov byte [us_sport + r12], 0
        cmp [us_sslot], r12b    ; its disk
        jne .off
        mov byte [us_sslot], 0
        mov dword [us_sblk], 0
        mov byte [us_wbusy], 0
        lea rsi, [us_tgone + 1]
        movzx edx, byte [us_tgone]
        call print
        mov edi, DONE           ; a request under way failed, and no more come
        mov esi, 1
        mov edx, DK_STICK
        call send
.off:   mov ecx, r12d
        shl ecx, 24
        or ecx, 10 << 10        ; Disable Slot
        xor eax, eax
        call us_cmd
        mov qword [us_dcbaa + r12 * 8], 0
        pop r12
        pop rbx
        ret

; us_rport: the computer's port r14d + 1 changed: set up a device plugged in there, or
; forget one pulled out.
us_rport:
        call .reg
        mov eax, [rdi]
        push rax
        lea eax, [r14 + 1]
        shl eax, 8              ; ah = the port, al = 0: the computer itself
        call us_find
        pop rax                 ; its state; ecx = the device we knew there
        jecxz .new
        test eax, 1 << 17       ; its plug changed: that device left
        jnz .gone
        test al, 1
        jnz .clr                ; still there
.gone:  push rax
        call us_gone
        pop rax
.new:   test al, 1
        jz .clr
        mov r13, [us_op]
        jmp us_port             ; which clears what changed
.clr:   call .reg
        mov eax, [rdi]
        and eax, 0x00FE0000     ; what changed, which writing it back clears,
        or eax, 1 << 9          ; with the power left on
        mov [rdi], eax
        ret
.reg:   mov rdi, [us_op]        ; rdi = its register
        mov eax, r14d
        shl eax, 4
        lea rdi, [rdi + rax + 0x400]
        ret

; us_chg: handle each port the controller or a hub said changed. Handling one may bring
; news of more, so it goes on until none is left.
us_chg: push rbx
        push r12
        push r13
        push r14
        push r15
.root:  xor ecx, ecx
.rq:    mov eax, [us_pchg + rcx * 4]
        test eax, eax
        jnz .rb
        inc ecx
        cmp ecx, 8
        jb .rq
        mov eax, [us_hpend]     ; then the hubs
        test eax, eax
        jz .out
        bsf r15d, eax
        btr [us_hpend], r15d
        movzx r13d, word [us_hbits + r15 * 2]
        mov word [us_hbits + r15 * 2], 0
        movzx r12d, byte [us_sspd + r15]
        mov r14, [us_sloc + r15 * 8]
        mov ebx, 1
.hp:    bt r13d, ebx
        jnc .hn
        call us_hport
.hn:    inc ebx
        cmp ebx, 15
        jbe .hp
        jmp .root
.rb:    bsf edx, eax
        btr [us_pchg + rcx * 4], edx
        shl ecx, 5
        lea r14d, [rcx + rdx - 1]       ; the port, counted from 0
        call us_rport
        jmp .root
.out:   pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret

; us_rnew: ring ebx starts afresh, for a device that takes over its slot or pipe.
us_rnew:
        mov rdi, rbx
        shl rdi, 8
        lea rdi, [us_rings + rdi]
        mov ecx, US_TRBS * 2
        xor eax, eax
        rep stosq
        mov [us_renq + rbx], al
        mov byte [us_rcyc + rbx], 1
        ret

; us_slot: the input context's slot part for the device us_dev sets up: eax and ecx are
; what its words 0 and 1 add (the endpoints, a hub's ports). r12d is its speed, r14 where
; it is. rsi = the slot's part, edx = a part's size.
us_slot:
        mov esi, ecx
        movzx ecx, byte [us_csz]
        mov edx, 1
        shl edx, cl
        mov ecx, r12d
        shl ecx, 20
        or eax, ecx
        mov ecx, r14d
        and ecx, 0xFFFFF        ; its route
        or eax, ecx
        mov [us_ictx + rdx], eax
        mov eax, r14d
        shr eax, 24
        shl eax, 16             ; its root port
        or eax, esi
        mov [us_ictx + rdx + 4], eax
        mov rax, r14
        shr rax, 32
        movzx eax, ax           ; the hub that splits for it, and that hub's port
        mov [us_ictx + rdx + 8], eax
        lea rsi, [us_ictx + rdx]
        ret

; us_ms: wait about ecx ms (1 or more): port 0x80 takes about a microsecond to answer.
us_ms:  imul ecx, ecx, 1000
.w:     in al, 0x80
        dec ecx
        jnz .w
        ret

; us_ep: put endpoint edx (as the controller counts) in the input context: eax, ecx and
; esi are its words 0, 1 and 4, edi its ring. r8d gathers the endpoints, r9d the last.
us_ep:  bts r8d, edx
        cmp edx, r9d
        cmova r9d, edx
        push rcx
        movzx ecx, byte [us_csz]
        inc edx
        shl edx, cl
        pop rcx
        mov [us_ictx + rdx], eax
        mov [us_ictx + rdx + 4], ecx
        mov [us_ictx + rdx + 16], esi
        mov eax, edi
        shl eax, 8
        lea rax, [us_rings + rax]
        call phys
        or rax, 1
        mov [us_ictx + rdx + 8], rax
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

; us_wait: wait for an event of type ecx. Reports from keyboards and mice that come
; meanwhile are passed on. eax = its completion code (0 if none came), edx = its last word.
us_wait:
        push rbx
        push r12
        push r13
        mov r12d, ecx
        mov r13d, 1 << 28       ; a few seconds: a stick may take its time to write
.next:  mov eax, [us_evi]
        shl eax, 4
        mov edx, [us_evr + rax + 12]
        mov cl, dl
        and cl, 1
        cmp cl, [us_evc]
        jne .none
        mov ebx, [us_evr + rax + 8]
        call us_evpc
        call us_evstep
        call us_erdp
        mov eax, edx
        shr eax, 10
        and eax, 63
        cmp eax, 32
        jne .typ
        mov ecx, ebx
        push rdx
        call us_xfer
        jc .pass                ; a report, passed on
        cmp byte [us_wbusy], 0
        je .mine
        cmp al, [us_sslot]
        jne .mine
        call us_wev             ; a background write's next step
.pass:  pop rdx
        jmp .next
.mine:  pop rdx
        mov eax, 32
.typ:   cmp eax, r12d
        jne .next
        mov eax, ebx
        shr eax, 24
        jmp .out
.none:  pause
        dec r13d
        jnz .next
        xor eax, eax
.out:   pop r13
        pop r12
        pop rbx
        ret

; us_evpc: if the event at us_evr + rax (edx its last word) says a port of the computer
; changed, note which.
us_evpc:
        mov ecx, edx
        shr ecx, 10
        and ecx, 63
        cmp ecx, 34
        jne .r
        movzx ecx, byte [us_evr + rax + 3]
        bts [us_pchg], ecx
.r:     ret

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

; us_irq: the controller's line fired: read each report, pass it on, and ask for the next;
; take a background write's next step; or see to a port that changed.
us_irq: mov eax, [rdi + 4]
        cmp eax, [us_line]
        jne .ret
        mov rdi, [us_op]
        test rdi, rdi
        jz .ret                 ; no controller: line 0 is the timer's
        mov dword [rdi + 4], 8  ; clear "an event came"
        mov rdi, [us_rt]
        mov dword [rdi], 3      ; and "interrupt waiting", which lowers the line
        jmp us_evs
.ret:   ret

; us_evs: read the events waiting, then see to the ports that changed.
us_evs: push rbx
        push r12
        xor r12d, r12d
.ev:    mov eax, [us_evi]
        shl eax, 4
        mov edx, [us_evr + rax + 12]
        mov cl, dl
        and cl, 1
        cmp cl, [us_evc]
        jne .done
        mov ebx, [us_evr + rax + 8]
        call us_evpc
        call us_evstep
        inc r12d
        mov eax, edx
        shr eax, 10
        and eax, 63
        cmp eax, 32             ; a transfer: a report, or the disk's
        jne .ev
        mov ecx, ebx
        call us_xfer
        jc .ev
        call us_wev
        jmp .ev
.done:  test r12d, r12d
        jz .busy
        call us_erdp
        mov eax, 10             ; something came: look again in 10 ms, for a controller
        call tick_want          ; with no interrupt line of its own
.busy:  cmp byte [us_wbusy], 0
        je .chg
        mov eax, 10             ; and while the disk writes
        call tick_want
.chg:   call us_chg
        pop r12
        pop rbx
        ret

; us_xfer: a transfer event: edx = its last word, ecx = how it went. If it was a
; keyboard's or mouse's report, pass it on, ask for the next, and set CF.
us_xfer:
        push rbx
        mov eax, edx
        shr eax, 24             ; its slot
        shr edx, 16
        and edx, 31             ; its endpoint
        xor ebx, ebx
.find:  cmp ebx, [us_np]
        jae .no
        cmp [us_pslot + rbx], al
        jne .nx
        cmp [us_pdci + rbx], dl
        je .got
.nx:    inc ebx
        jmp .find
.no:    pop rbx
        clc
        ret
.got:   shr ecx, 24
        cmp ecx, 13             ; short, which is fine
        je .ok
        cmp ecx, 1
        jne .yes                ; it failed: that pipe stops
.ok:    call us_report
        call us_ask
.yes:   pop rbx
        stc
        ret

; us_report: pipe ebx brought a report: a mouse's move, or the keys a keyboard holds.
us_report:
        mov rsi, rbx
        shl rsi, 6
        lea rsi, [us_rep + rsi]
        cmp byte [us_pkind + rbx], 1
        je us_kbd
        cmp byte [us_pkind + rbx], 4
        je .hub
        movsx rdx, byte [rsi + 1]       ; steps right
        movsx rcx, byte [rsi + 2]       ; down
        movsx r8, byte [rsi + 3]        ; wheel up
        movzx esi, byte [rsi]
        and esi, 7
        mov edi, MOUSE
        jmp send
.hub:   movzx eax, word [rsi]   ; a hub's: a bit for each port that changed
        movzx ecx, byte [us_pslot + rbx]
        or [us_hbits + rcx * 2], ax
        bts [us_hpend], ecx     ; seen to once the events are read
        ret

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
        lea r11, [us_kbs]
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

; us_sinit: wake the USB disk and read its size into us_sblk (left 0 if it will not do).
us_sinit:
        push rbx
        mov rax, 0x0000002400000012     ; INQUIRY, 36 bytes: some disks want it first
        mov ecx, 6
        mov edx, 36
        call us_scsiin
        mov ebx, 5
.tur:   xor eax, eax            ; TEST UNIT READY
        mov ecx, 6
        xor edx, edx
        call us_scsiin
        test eax, eax
        jz .cap
        mov rax, 0x0000001200000003     ; REQUEST SENSE: read why, which clears it
        mov ecx, 6
        mov edx, 18
        call us_scsiin
        dec ebx
        jnz .tur
        jmp .out
.cap:   mov eax, 0x25           ; READ CAPACITY (10)
        mov ecx, 10
        mov edx, 8
        call us_scsiin
        test eax, eax
        jnz .out
        cmp dword [us_dbuf + 4], 0x00020000     ; sectors of 512 bytes (big-endian)
        jne .out
        mov eax, [us_dbuf]      ; its last sector
        bswap eax
        inc eax
        mov [us_sblk], eax
        lea rsi, [us_tdisk + 1]
        movzx edx, byte [us_tdisk]
        call print
        mov edi, DRIVE
        mov esi, DK_STICK
        mov edx, [us_sblk]
        mov r8d, [current]      ; c = this brick, so the linux brick knows whose disk it is
        call send
.out:   pop rbx
        ret

; us_scsiin: SCSI command rax (its first 8 bytes, ecx long) to the USB disk, with edx
; bytes coming back into us_dbuf. eax = 0 when it went well.
us_scsiin:
        mov [us_cbw + 15], rax
        mov qword [us_cbw + 23], 0
        lea rax, [us_dbuf]
        call phys
        mov rsi, rax
        mov r8d, 0x80
; us_bot: the SCSI command at us_cbw + 15 (ecx bytes long) to the USB disk, wrapped as
; the bulk-only transport wants: the command out, edx bytes at rsi (a physical address)
; in (r8b = 0x80) or out (0), then how it went in. eax = 0 when it went well.
us_bot: push rbx
        push r12
        push r13
        mov r12d, edx
        mov r13, rsi
        call us_cbwh
        lea rax, [us_cbw]
        call phys
        mov edx, 31
        mov ebx, US_SOUT
        call us_bulk
        jne .bad
        test r12d, r12d
        jz .csw
        mov rax, r13
        mov edx, r12d
        mov ebx, US_SOUT
        test byte [us_cbw + 12], 0x80
        jz .data
        mov ebx, US_SIN
.data:  call us_bulk
        jne .bad
.csw:   lea rax, [us_csw]
        call phys
        mov edx, 13
        mov ebx, US_SIN
        call us_bulk
        jne .bad
        cmp dword [us_csw], 0x53425355  ; "USBS"
        jne .bad
        movzx eax, byte [us_csw + 12]   ; 0: it worked
        jmp .out
.bad:   mov eax, 2
.out:   pop r13
        pop r12
        pop rbx
        ret

; us_cbwh: wrap the SCSI command at us_cbw + 15 (cl bytes long) for USB, with edx bytes
; to come in (r8b = 0x80) or go out (0).
us_cbwh:
        mov dword [us_cbw], 0x43425355  ; "USBC"
        inc dword [us_cbw + 4]  ; a new tag
        mov [us_cbw + 8], edx
        mov [us_cbw + 12], r8b
        mov byte [us_cbw + 13], 0       ; its first unit
        mov [us_cbw + 14], cl
        ret

; us_bulk: move edx bytes at rax (physical) one of the disk's ways, ring ebx, and wait.
; ZF set when it went well.
us_bulk:
        mov ecx, 1 << 10 | 1 << 5 | 1 << 2      ; normal, an event when done or short
        call us_bgo
        mov ecx, 32
        call us_wait
        cmp eax, 13
        je .ret
        cmp eax, 1
.ret:   ret

; us_bgo: put edx bytes at rax (physical) on ring ebx, one of the disk's ways, as a
; request of kind ecx, and ring the disk's doorbell for it.
us_bgo: call us_put
        movzx eax, byte [us_sslot]
        movzx ecx, byte [us_sout]
        cmp ebx, US_SOUT
        je .db
        movzx ecx, byte [us_sin]
.db:    mov rdi, [us_db]
        mov [rdi + rax * 4], ecx
        ret

; us_rw: read (eax = 0) or write (1) ecx bytes from sector rdx of the USB disk, into or
; out of memory at rsi (physical, 512-byte aligned), and wait. eax = 0 when it went well.
us_rw:  push rbx
        mov ebx, eax
        mov [us_wsec], rdx
        mov [us_wmem], rsi
        mov [us_wleft], ecx
.chunk: xor eax, eax
        cmp [us_wleft], eax
        je .out
        mov eax, ebx
        call us_cdb
        mov rsi, [us_wmem]
        call us_bot
        test eax, eax
        jnz .out
        call us_wadv
        jmp .chunk
.out:   pop rbx
        ret

; us_cdb: the SCSI command that reads (eax = 0) or writes (1) the next part of us_wleft
; bytes at us_wmem, from sector us_wsec: as much as fits before the next 64 KiB line in
; memory, which one request may not cross. edx = its bytes, ecx = the command's length,
; r8b = its way, as us_bot wants them.
us_cdb: mov edx, [us_wmem]
        and edx, 0xFFFF
        neg edx
        add edx, 0x10000
        cmp edx, [us_wleft]
        cmova edx, [us_wleft]
        mov [us_wlen], edx
        mov qword [us_cbw + 15], 0
        mov qword [us_cbw + 23], 0
        mov cl, 0x28            ; READ (10)
        mov r8d, 0x80
        test eax, eax
        jz .op
        mov cl, 0x2A            ; WRITE (10)
        xor r8d, r8d
.op:    mov [us_cbw + 15], cl
        mov eax, [us_wsec]
        bswap eax
        mov [us_cbw + 17], eax
        mov eax, edx
        shr eax, 9
        xchg al, ah
        mov [us_cbw + 22], ax
        mov ecx, 10
        ret

; us_wadv: step past the part just moved. ZF set when nothing is left.
us_wadv:
        mov eax, [us_wlen]
        add [us_wmem], rax
        shr eax, 9
        add [us_wsec], rax
        mov eax, [us_wlen]
        sub [us_wleft], eax
        ret

; us_wstart: write ecx bytes at rsi (physical, 512-byte aligned) to sector rdx of the
; USB disk, in the background. Each command goes out whole (the command, its bytes, a
; request for how it went), and only how it went brings an interrupt; then us_wev sends
; the next. A DONE message says when all is written.
us_wstart:
        mov [us_wsec], rdx
        mov [us_wmem], rsi
        mov [us_wleft], ecx
        mov byte [us_wbusy], 1
        mov eax, 10
        call tick_want
us_wcmd:
        push rbx
        mov eax, 1
        call us_cdb
        call us_cbwh
        lea rax, [us_cbw]
        call phys
        mov edx, 31
        mov ebx, US_SOUT
        mov ecx, 1 << 10        ; normal, no event unless it fails
        call us_bgo
        mov rax, [us_wmem]
        mov edx, [us_wlen]
        mov ecx, 1 << 10
        call us_bgo
        lea rax, [us_csw]
        call phys
        mov edx, 13
        mov ebx, US_SIN
        mov ecx, 1 << 10 | 1 << 5 | 1 << 2      ; an event when done or short
        call us_bgo
        pop rbx
        ret

; us_wev: a transfer event no keyboard or mouse claimed: eax = its slot, edx = its
; endpoint, ecx = how it went. If it is the background write's, send the next command,
; or say DONE.
us_wev: cmp byte [us_wbusy], 0
        je .ret
        cmp al, [us_sslot]
        jne .ret
        cmp dl, [us_sin]        ; an event from the way out means it failed
        jne .bad
        shr ecx, 24
        cmp ecx, 1
        je .ok
        cmp ecx, 13             ; short, which is fine
        jne .bad
.ok:    cmp dword [us_csw], 0x53425355  ; "USBS"
        jne .bad
        cmp byte [us_csw + 12], 0       ; 0: it worked
        jne .bad
        call us_wadv
        jnz us_wcmd
        xor esi, esi
        jmp .say
.bad:   mov esi, 1
.say:   mov byte [us_wbusy], 0
        mov edi, DONE
        mov edx, DK_STICK
        jmp send
.ret:   ret

us_tkbd:   db 15, "usb: keyboard", 13, 10
us_tmouse: db 12, "usb: mouse", 13, 10
us_tdisk:  db 11, "usb: disk", 13, 10
us_thub:   db 10, "usb: hub", 13, 10
us_tgone:  db 16, "usb: disk gone", 13, 10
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
us_cbw:         resb 32         ; a SCSI command for the disk, wrapped for USB
us_csw:         resb 16         ; and how it went
        alignb 4096
us_spad:        resb US_SPMAX * 4096    ; scratch pages, the controller's own
us_prev:        resq US_PIPES   ; each keyboard's last report
us_op:          resq 1          ; the operational registers, 0 if no controller
us_rt:          resq 1          ; the first interrupter's registers
us_db:          resq 1          ; the doorbells
us_wsec:        resq 1          ; a disk request: the next sector,
us_wmem:        resq 1          ; the memory for it (physical),
us_wleft:       resd 1          ; the bytes left,
us_wlen:        resd 1          ; and those the command under way moves
us_line:        resd 1          ; its interrupt line
us_evi:         resd 1          ; the next event to read
us_np:          resd 1          ; pipes
us_pmps:        resw US_PIPES   ; per pipe: its largest packet,
us_pslot:       resb US_PIPES   ; its device's slot,
us_pdci:        resb US_PIPES   ; its endpoint (as the controller counts),
us_pkind:       resb US_PIPES   ; 1 keyboard, 2 mouse, 4 hub,
us_pif:         resb US_PIPES   ; its interface,
us_pint:        resb US_PIPES   ; how often to ask, as the device said
us_renq:        resb US_RINGS   ; per ring: the next free request,
us_rcyc:        resb US_RINGS   ; and its cycle bit
us_evc:         resb 1          ; the cycle bit of an event not read yet
us_csz:         resb 1          ; a context is 1 << us_csz bytes
us_sblk:        resd 1          ; the USB disk's sectors, 0 if there is none
us_smps:        resw 2          ; its two ways' largest packets: out, in
us_sout:        resb 1          ; its endpoints (as the controller counts): out,
us_sin:         resb 1          ; in
us_sslot:       resb 1          ; its slot, 0 for none
us_wbusy:       resb 1          ; 1 while a background write runs
us_dcls:        resb 1          ; the kind of device just read: 9 for a hub
us_hn:          resb 1          ; the ports of the hub being set up
us_pchg:        resd 8          ; the computer's ports that changed, a bit each
us_hpend:       resd 1          ; the hubs whose ports changed, a bit per slot,
us_hbits:       resw US_SLOTS + 1       ; and which of their ports
us_sloc:        resq US_SLOTS + 1       ; per slot: where its device is (see us_dev),
us_sspd:        resb US_SLOTS + 1       ; its speed,
us_spar:        resb US_SLOTS + 1       ; the hub it is on (0: the computer itself),
us_sport:       resb US_SLOTS + 1       ; and that hub's port (0: the slot is free)
us_kbs:         resb 3          ; kb_code's Shift, Ctrl and 0xE0 for USB keyboards
section .text
