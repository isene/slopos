; quiet: cards that no brick drives still draw power. At START it puts each such card
; to sleep (D3hot, the deepest sleep a card enters by itself): a display card that does
; not show the screen (a laptop's second GPU), a network card that is not QEMU's virtio
; one (wifi), and an NVMe disk (UEFI has read the files by then). It looks at bus 0 and
; the buses under its bridges. Two TICKs later it reads each card back and says which
; sleep, which card shows the screen, and which have no power switch. After that it
; does nothing. The Intel graphics of Meteor Lake and Arrow Lake show the screen and
; stay awake, but their GPU gets RC6, the state where it cuts its own power when idle.
QT_MAX  equ 16                  ; the cards it keeps track of
QT_FW   equ 0xA188              ; Intel GT: forcewake, written with its mask bit (16)
QT_FWACK equ 0xDFC              ; its answer in bit 0 (Meteor Lake and later)
QT_RCCTL equ 0xA090             ; RC6 control
QT_RCIDLE equ 0xA0AC            ; idle time before RC6, in steps of 1.28 us
QT_RC6CNT equ 0x138108          ; counts while the GT rests in RC6
QT_MEDIA equ 0x380000           ; the media GT's registers: the same, this much higher
QT_RC6T equ 700                 ; TICKs until the counter is read again (7 s)

; What this brick may hear and send, and the interrupt lines it may open (types.inc)
%ifdef TEST
quiet_hears equ bit(START) | bit(TICK) | bit(KEY)
%else
quiet_hears equ bit(START) | bit(TICK)
%endif
quiet_sends equ bit(TEXT)
quiet_lines equ 0
quiet:  mov eax, [rdi]
%ifdef TEST
        cmp eax, KEY            ; test/run.sh breaks this brick with Ctrl-A
        jne .real
        cmp dword [rdi + 4], 0x01
        jne .real
        ud2
.real:
%endif
        cmp eax, TICK
        je qt_tick
        cmp eax, START
        je qt_start
        ret

qt_start:
        push rbx
        push r12
        push r13
        xor ebx, ebx            ; bus * 32 + slot, as pci takes it
        mov r13d, 32            ; where to stop: past bus 0, or past the last bridged bus
.slot:  xor r12d, r12d          ; the function
.fn:    mov ecx, r12d
        shl ecx, 8
        call pci
        cmp ax, 0xFFFF
        je .none
        mov r8d, eax            ; vendor, and device above it
        mov ecx, r12d
        shl ecx, 8
        or ecx, 0x0C
        call pci
        shr eax, 16
        mov r9d, eax            ; its header type: bit 7 on function 0 = it has more
        and al, 0x7F
        cmp al, 1
        jne .card
        mov ecx, r12d           ; a bridge: the buses under it
        shl ecx, 8
        or ecx, 0x18
        call pci
        shr eax, 16
        movzx eax, al           ; the last bus under it
        inc eax
        shl eax, 5
        cmp eax, r13d
        cmova r13d, eax
        jmp .next
.card:  push r9
        call qt_maybe
        pop r9
.next:  test r12d, r12d
        jnz .more
        test r9b, 0x80
        jz .nexts
.more:  inc r12d
        cmp r12d, 8
        jb .fn
        jmp .nexts
.none:  test r12d, r12d         ; no function 0: no card in the slot
        jnz .more
.nexts: inc ebx
        cmp ebx, r13d
        jb .slot
        cmp dword [qt_n], 0
        je .out
        mov byte [qt_wait], 2   ; a card needs 10 ms to fall asleep
.out:   pop r13
        pop r12
        pop rbx
        ret

; qt_maybe: function r12d in slot ebx, r8d = its vendor and device. A card no brick
; drives goes to sleep.
qt_maybe:
        mov ecx, r12d
        shl ecx, 8
        or ecx, 8
        call pci
        shr eax, 8              ; class, subclass, interface
        mov r10d, eax
        shr eax, 16
        cmp al, 2
        je .net
        cmp al, 3
        je .display
        mov eax, r10d
        shr eax, 8
        cmp eax, 0x0108         ; an NVMe disk
        je qt_sleep
        ret
.net:   cmp r8w, 0x1AF4         ; QEMU's virtio card: the net brick drives it
        jne qt_sleep
        ret
.display:
        call qt_screen
        jnc qt_sleep
        call qt_rc6             ; its GPU may still rest
        mov r9d, 1              ; it shows the screen: it stays awake
        jmp qt_keep

; qt_rc6: Intel graphics of Meteor Lake and Arrow Lake (devices 0x7Dxx) never rest with
; no driver, since RC6 is off until one turns it on. Turn it on for the main GT and the
; media GT as the xe driver does when the GuC does not: wake the GT (forcewake), set
; the idle time, enable RC6, let the GT sleep again. r8d = vendor and device. Keeps r8
; rbx r12.
qt_rc6: cmp r8w, 0x8086
        jne .r
        mov eax, r8d
        shr eax, 24
        cmp al, 0x7D
        jne .r
        mov ecx, r12d
        shl ecx, 8
        or ecx, 0x10
        call pci                ; BAR 0: the registers
        test al, 1
        jnz .r                  ; an I/O BAR: not the card it knows
        mov esi, eax
        and esi, -16
        and eax, 6
        cmp eax, 4
        jne .b32
        mov ecx, r12d
        shl ecx, 8
        or ecx, 0x14
        call pci
        shl rax, 32
        or rsi, rax
.b32:   test rsi, rsi
        jz .r
        mov rax, 1 << 39        ; PHYS maps the first 512 GiB
        cmp rsi, rax
        jae .r
        mov rax, PHYS
        add rsi, rax
        mov [qt_mmio], rsi
        mov eax, [rsi + QT_RC6CNT]
        mov [qt_rc6a], eax
        call .gt                ; the main GT
        add rsi, QT_MEDIA
        call .gt                ; and the media GT
        mov dword [qt_rc6w], QT_RC6T
.r:     ret
.gt:    mov dword [rsi + QT_FW], 0x00010001
        mov ecx, 1000000        ; a few ms for its answer
.w:     mov eax, [rsi + QT_FWACK]
        test al, 1
        jnz .on
        pause
        dec ecx
        jnz .w
        ret                     ; no answer: no such GT, so leave it
.on:    mov dword [rsi + QT_RCIDLE], 0x3B9ACA   ; RC6 after 5 s idle
        mov dword [rsi + QT_RCCTL], 0x90040000  ; hardware control, timeout mode, RC6
        mov dword [rsi + QT_FW], 0x00010000     ; the GT may sleep again
        inc byte [qt_gts]
        ret

; qt_rc6say: seven seconds after qt_rc6, say how far the RC6 counter moved; it moves
; only while the GPU rests.
qt_rc6say:
        mov rsi, [qt_mmio]
        mov r8d, [rsi + QT_RC6CNT]
        sub r8d, [qt_rc6a]
        lea rdi, [qt_line]
        lea rsi, [qt_rc6m]
.m:     lodsb
        stosb
        test al, al
        jnz .m
        dec rdi
        movzx eax, byte [qt_gts]
        add al, '0'
        stosb
        lea rsi, [qt_rc6n]
.n:     lodsb
        stosb
        test al, al
        jnz .n
        dec rdi
        mov eax, r8d
        mov ecx, 8
        call qt_hex
        lea rsi, [qt_rc6s]
.s:     lodsb
        stosb
        test al, al
        jnz .s
        mov byte [rdi - 1], 10
        lea rsi, [qt_line]
        mov rdx, rdi
        sub rdx, rsi
        jmp print

; qt_screen: carry set if function r12d in slot ebx shows the screen: the screen's
; memory is inside one of its BARs. Each BAR is sized the usual way, with the card's
; memory switched off meanwhile. Keeps r8 r10.
qt_screen:
        mov r11, [fb_base]
        test r11, r11
        jz .no                  ; no screen
        mov rax, PHYS
        sub r11, rax            ; where the screen's memory really is
        mov ecx, r12d
        shl ecx, 8
        or ecx, 4
        call pci
        push rax                ; its command word, for after
        and eax, ~2
        out dx, ax              ; memory off while the BARs are sized
        push r14
        push r15
        mov r14d, 0x10          ; the BAR
.bar:   mov ecx, r12d
        shl ecx, 8
        or ecx, r14d
        call pci
        test al, 1
        jnz .nextb              ; an I/O BAR
        mov r15d, eax           ; its low half
        or eax, -1
        out dx, eax
        in eax, dx
        mov r9d, eax            ; what it answers: the size
        mov eax, r15d
        out dx, eax             ; back as it was
        mov eax, r15d
        and eax, 6
        cmp eax, 4              ; a 64-bit BAR: the high half is next
        jne .b32
        add r14d, 4
        mov ecx, r12d
        shl ecx, 8
        or ecx, r14d
        call pci
        push rax                ; its high half
        or eax, -1
        out dx, eax
        in eax, dx
        mov rcx, rax
        pop rax
        out dx, eax
        shl rcx, 32
        or r9, rcx
        shl rax, 32
        or r15, rax
        jmp .test
.b32:   and r9d, -16            ; a 32-bit BAR: no answer, no BAR
        jz .nextb
        mov rax, 0xFFFFFFFF00000000
        or r9, rax              ; the size's high bits are all set
        mov r15d, r15d
.test:  and r15, -16            ; where it starts
        and r9, -16
        jz .nextb
        neg r9                  ; how big
        mov rax, r11
        sub rax, r15
        jb .nextb
        cmp rax, r9
        jb .yes
.nextb: add r14d, 4
        cmp r14d, 0x24
        jbe .bar
        clc
        jmp .back
.yes:   stc
.back:  pop r15
        pop r14
        pop rax                 ; the command word as it was
        pushfq
        push rax
        mov ecx, r12d
        shl ecx, 8
        or ecx, 4
        call pci
        pop rax
        out dx, ax
        popfq
        ret
.no:    clc
        ret

; qt_sleep: find the card's power switch (the PCI power capability) and set D3hot.
qt_sleep:
        mov ecx, r12d
        shl ecx, 8
        or ecx, 4
        call pci
        bt eax, 20              ; it has a list of capabilities
        jnc .none
        mov ecx, r12d
        shl ecx, 8
        or ecx, 0x34
        call pci
        movzx r9d, al           ; the first one
        mov r11d, 48            ; no list is longer
.cap:   and r9d, 0xFC
        jz .none
        mov ecx, r12d
        shl ecx, 8
        or ecx, r9d
        call pci
        cmp al, 1               ; the power capability
        je .got
        shr eax, 8
        movzx r9d, al           ; the next one
        dec r11d
        jnz .cap
.none:  xor r9d, r9d            ; no power switch
        jmp qt_keep
.got:   call qt_keep
        mov ecx, r12d
        shl ecx, 8
        lea ecx, [rcx + r9 + 4]
        call pci                ; its power state
        or eax, 3               ; D3hot
        out dx, ax
        ret

; qt_keep: note function r12d in slot ebx for the read-back. r8d = its vendor and
; device, r9d = its power capability, or 0 for none, or 1 for the screen's card.
qt_keep:
        mov eax, [qt_n]
        cmp eax, QT_MAX
        jae .r
        inc dword [qt_n]
        lea rcx, [qt_list + rax * 8]
        mov [rcx], r8d
        mov edx, ebx
        shl edx, 8
        or edx, r12d
        shl edx, 8
        or edx, r9d
        mov [rcx + 4], edx      ; bus * 32 + slot, function, capability
.r:     ret

; qt_tick: the second TICK after START, read each card back and say how it sleeps.
qt_tick:
        cmp dword [qt_rc6w], 0
        je .d3
        dec dword [qt_rc6w]
        jnz .d3
        call qt_rc6say
.d3:    cmp byte [qt_wait], 0
        je .r
        dec byte [qt_wait]
        jnz .r
        push rbx
        push r12
        push r13
        xor r13d, r13d
.c:     mov edx, [qt_list + r13 * 8 + 4]
        mov ebx, edx
        shr ebx, 16
        movzx ecx, dl           ; the capability
        lea r12, [qt_noswitch]
        test ecx, ecx
        jz .name
        lea r12, [qt_shows]
        cmp ecx, 1
        je .name
        add ecx, 4
        mov eax, edx
        and eax, 0xFF00         ; the function
        or ecx, eax
        call pci                ; its power state
        lea r12, [qt_asleep]
        and eax, 3
        cmp eax, 3
        je .name
        lea r12, [qt_awake]
.name:  mov rax, 'quiet: '
        mov [qt_line], rax
        lea rdi, [qt_line + 7]  ; then BB:SS.F VVVV:DDDD
        mov eax, ebx
        shr eax, 5
        mov ecx, 2
        call qt_hex
        mov al, ':'
        stosb
        mov eax, ebx
        and eax, 31
        mov ecx, 2
        call qt_hex
        mov al, '.'
        stosb
        mov edx, [qt_list + r13 * 8 + 4]
        movzx eax, dh
        add al, '0'
        stosb
        mov al, ' '
        stosb
        movzx eax, word [qt_list + r13 * 8]
        mov ecx, 4
        call qt_hex
        mov al, ':'
        stosb
        movzx eax, word [qt_list + r13 * 8 + 2]
        mov ecx, 4
        call qt_hex
        mov rsi, r12
.say:   lodsb
        stosb
        test al, al
        jnz .say
        mov byte [rdi - 1], 10
        lea rsi, [qt_line]
        mov rdx, rdi
        sub rdx, rsi
        call print
        inc r13d
        cmp r13d, [qt_n]
        jb .c
        pop r13
        pop r12
        pop rbx
.r:     ret

; qt_hex: write the low ecx hex digits of eax at rdi. Changes rax rcx rdx.
qt_hex: mov edx, eax
        shl ecx, 2              ; in bits
.d:     sub ecx, 4
        mov eax, edx
        shr eax, cl
        and eax, 15
        add al, '0'
        cmp al, '9'
        jbe .p
        add al, 'a' - '9' - 1
.p:     stosb
        test ecx, ecx
        jnz .d
        ret

qt_asleep:      db " asleep (D3hot)", 0
qt_awake:       db " would not sleep", 0
qt_shows:       db " shows the screen: awake", 0
qt_noswitch:    db " has no power switch", 0
qt_rc6m:        db "quiet: graphics RC6 on in ", 0
qt_rc6n:        db " of 2 GTs; its counter moved 0x", 0
qt_rc6s:        db " in 7 s (0 = never rested)", 0

section .bss
qt_n:   resd 1                  ; the cards put to sleep
qt_wait: resb 1                 ; TICKs until the read-back, 0 once done
qt_gts: resb 1                  ; Intel GTs that took RC6
qt_rc6w: resd 1                 ; TICKs until the RC6 counter is read again
qt_rc6a: resd 1                 ; the counter when RC6 was turned on
qt_mmio: resq 1                 ; the Intel card's registers, through PHYS
        alignb 8
qt_list: resq QT_MAX            ; each: vendor and device; bus * 32 + slot, function, capability
qt_line: resb 128               ; a line it says
section .text
