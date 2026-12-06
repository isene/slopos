; wifi: Intel's BE201 wifi card (8086:7740, the family Linux's iwlwifi driver calls BZ),
; built from what that driver does (Intel, BSD-3-Clause). At START it finds the card,
; wakes it, copies the firmware from the boot disk into memory the card reads, sets up
; the rings it talks through, and starts the firmware. It reads the card on each TICK
; until the firmware is alive, gives it the radio's settings (the PNVM), sets it up,
; reads the card's address and scans every channel once, naming each network it hears
; (about 4 s). Then it stops the firmware and puts the card to sleep (D3hot): joining a
; network comes later. With no firmware on the boot disk the card sleeps at once. With
; no card, a TICK is one compare.
WF_IO    equ 0xFFFF818000000000 ; where the card's registers show (PML4 slot 259)
WF_RBN   equ 256                ; entries in each ring of buffers in
WF_RBS   equ 64                 ; buffers in, 4 KiB each
WF_TFDS  equ 128                ; entries in the command ring, 256 bytes each
WF_FWMAX equ 0x220000           ; room for the firmware's parts, each on pages of its own
WF_IMLMAX equ 0x4000            ; room for its image loader
WF_SCRN  equ 1724               ; the scratch page the firmware boots from: its size,
WF_DRAM  equ 124                ; and where the parts' addresses start in it: umac, lmac,
WF_WAIT  equ 1000               ; then paging, 64 each. TICKs to wait for the firmware
WF_CMDS  equ 16                 ; commands kept, 2 KiB each
WF_ROWS  equ 13                 ; steps in wf_talk
WF_END   equ WF_ROWS + 3         ; the state after the last step
WF_NETS  equ 64                 ; networks the scan remembers
WF_PNVMAX equ 0x10000           ; room for the PNVM's pieces, each on pages of its own

; The card's registers (Linux's iwl-csr.h)
WF_HWIF  equ 0x000              ; owner bits; bit 1 boots from the context info
WF_COAL  equ 0x004              ; interrupts gathered, in 32 us steps (a byte)
WF_INT   equ 0x008              ; what happened: a 1 written clears it
WF_MASK  equ 0x00C              ; which of those interrupt
WF_GP    equ 0x024              ; MAC on, firmware start, reset
WF_REV   equ 0x028              ; the chip's revision
WF_SCRAT equ 0x02C              ; scratch, set before the firmware starts
WF_GIO   equ 0x03C
WF_GP1C  equ 0x05C              ; clears handshake bits with the firmware
WF_MBOX  equ 0x088
WF_SHAD  equ 0x0A8              ; shadow registers
WF_CHICK equ 0x100
WF_CTXT  equ 0x118              ; where the context info is (64 bits)
WF_IMLA  equ 0x120              ; where the image loader is (64 bits)
WF_IMLN  equ 0x128              ; and its length
WF_HPET  equ 0x240
WF_LPM   equ 0x250
WF_WRPTR equ 0x460              ; a ring's write index: the ring's number in bits 16 and up
WF_FHC   equ 0x2800             ; MSI-X causes from the DMA side (bit 0: ring 0 of buffers in)
WF_FHM   equ 0x2804             ; and which of them are masked
WF_HWC   equ 0x2808             ; MSI-X causes from the rest (bit 0: alive)
WF_HWM   equ 0x280C
WF_IVAR  equ 0x2880             ; a byte per cause: its vector, bit 7 = left set until cleared

; What this brick may hear and send, and the interrupt lines it may open (types.inc)
wifi_hears equ bit(START) | bit(TICK)
wifi_sends equ bit(TEXT)
wifi_lines equ 0
wifi:   mov eax, [rdi]
        cmp eax, TICK
        je wf_tick
        cmp eax, START
        je wf_start
        ret

; wf_start: find the card; with firmware, wake it and start that, else let it sleep.
wf_start:
        push rbx
        push r12
        xor ebx, ebx            ; the slot on bus 0
.slot:  xor r12d, r12d          ; the function * 256, as pci takes it
.fn:    mov ecx, r12d
        call pci
        cmp eax, 0x77408086     ; Intel, BE201
        je .found
        add r12d, 0x100
        cmp r12d, 0x800
        jb .fn
        inc ebx
        cmp ebx, 32
        jb .slot
        jmp .out                ; no card
.found: mov [wf_fn], r12d
        mov [wf_slot], ebx
        call wf_find
        jnc .fw
        mov esi, 3              ; no firmware: D3hot
        call wf_power
        lea rsi, [wf_nofw]
        jmp .say
.fw:    call wf_load
        lea rsi, [wf_badfw]
        jc .say
        xor esi, esi            ; awake (D0), then 10 ms to wake up
        call wf_power
        mov ecx, 10
        call wf_ms
        mov ecx, [wf_fn]
        or ecx, 4
        call pci
        or eax, 6               ; it answers at its registers and reaches memory itself
        out dx, ax
        mov ecx, [wf_fn]
        or ecx, 0x40
        call pci
        and eax, ~0xFF00        ; no retry timeout (byte 0x41), as Linux sets it
        out dx, eax
        mov ecx, [wf_fn]
        or ecx, 0x10
        call pci                ; BAR 0: the registers
        mov esi, eax
        and esi, -16
        and eax, 6
        cmp eax, 4
        jne .b32
        mov ecx, [wf_fn]
        or ecx, 0x14
        call pci
        shl rax, 32
        or rsi, rax
.b32:   lea rax, [wf_pdpt]      ; show the GiB they are in at WF_IO, uncached
        call phys
        or rax, 3
        mov [pml4 + 259 * 8], rax
        mov rax, rsi
        and rax, -0x40000000
        or rax, 0x9B
        mov [wf_pdpt], rax
        and esi, 0x3FFFFFFF
        mov r12, WF_IO
        add r12, rsi
        mov [wf_regs], r12
        invlpg [r12]            ; started again: the CPU may remember the old page
        call wf_hw
        lea rsi, [wf_noans]
        jc .say
        call wf_rings
        call wf_go
        lea rsi, [wf_noans]
        jc .say
        mov byte [wf_state], 1
        mov dword [wf_left], WF_WAIT
        lea rsi, [wf_started]
        test dword [r12 + WF_GP], 0x08000000    ; the radio switch
        jnz .rv
        lea rsi, [wf_rfkill]
.rv:    lea rdi, [wf_line]
        call wf_txt
        lea rsi, [wf_revs]
        mov eax, [wf_rev]
        call wf_also
        jmp .end
.say:   lea rdi, [wf_line]
        call wf_txt
.end:   call wf_say
.out:   pop r12
        pop rbx
        ret

; wf_find: find the firmware among the files on the boot disk. rsi = its first byte,
; rcx = its length; CF if it is not there.
wf_find:
        cmp qword [files_n], 0
        je .no
        mov rdx, PHYS
        add rdx, [files_at]
        cld
.e:     mov rax, [rdx]          ; the entry's size, 0 at the end
        test rax, rax
        jz .no
        lea rsi, [rdx + 24]     ; its name
        lea rdi, [wf_fwname]
        mov ecx, wf_fwname_n
        repe cmpsb
        je .yes
        add rdx, rax
        jmp .e
.yes:   mov eax, [rdx + 20]     ; where its bytes start
        lea rsi, [rdx + rax]
        mov rcx, [rdx + 8]
        clc
        ret
.no:    stc
        ret

; wf_load: copy each part of the firmware that runs (a SEC_RT entry) into wf_fw, on
; pages of its own, and note where it is in the scratch page: first the lmac parts, then
; after a marker the umac parts, then after another the paging parts. Copy the image
; loader (IML) into wf_iml. rsi = the file, rcx = its length. CF if it is not firmware
; this brick knows.
wf_load:
        cmp rcx, 88
        jb .bad
        cmp dword [rsi + 4], 0x0A4C5749 ; "IWL" and a newline
        jne .bad
        lea r8, [rsi + rcx]     ; its end
        add rsi, 88             ; the first entry: type, length, then the data
        lea r9, [wf_fw]         ; where the next part goes
        mov r10d, WF_DRAM + 512 ; the lmac parts' addresses
        xor r11d, r11d          ; parts of this kind so far
        cld
.tlv:   lea rax, [rsi + 8]
        cmp rax, r8
        ja .end
        mov eax, [rsi]          ; its type
        mov ecx, [rsi + 4]      ; its length
        lea rdx, [rsi + 8 + rcx]
        cmp rdx, r8
        ja .bad
        cmp eax, 19             ; SEC_RT: a part of the firmware that runs
        je .sec
        cmp eax, 52             ; IML: the image loader
        je .iml
        cmp eax, 54             ; where the UMAC keeps its error table
        je .uerr
        cmp eax, 55             ; and where the LMAC keeps its
        je .lerr
        cmp eax, 23             ; PHY_SKU: the radio's setting, for the PHY command
        je .phy
        cmp eax, 22             ; DEF_CALIB: its calibration words
        je .cal
        cmp eax, 74             ; PNVM_DATA: the PNVM a BZ card takes, as Linux does
        je .pnv
.next:  add ecx, 3              ; each entry starts on 4 bytes
        and ecx, -4
        lea rsi, [rsi + 8 + rcx]
        jmp .tlv
.sec:   cmp ecx, 4
        jb .bad
        mov eax, [rsi + 8]      ; where it loads, or a marker
        cmp eax, 0xFFFFCCCC
        je .umac
        cmp eax, 0xAAAABBBB
        je .paging
        cmp r11d, 64
        jae .bad
        lea eax, [rcx - 4 + 4095]
        and eax, -4096
        add rax, r9
        lea rdx, [wf_fw + WF_FWMAX]
        cmp rax, rdx
        ja .bad
        push rax
        mov rax, r9
        call phys
        mov [wf_scr + r10 + r11 * 8], rax
        inc r11d
        push rsi
        push rcx
        add rsi, 12
        sub ecx, 4
        mov rdi, r9
        rep movsb
        pop rcx
        pop rsi
        pop r9
        jmp .next
.umac:  mov r10d, WF_DRAM
        xor r11d, r11d
        jmp .next
.uerr:  mov eax, [rsi + 8]
        and eax, 0x3FFFFFFF     ; without the cache bits
        mov [wf_uerr], eax
        jmp .next
.lerr:  mov eax, [rsi + 8]
        and eax, 0x3FFFFFFF
        mov [wf_lerr], eax
        jmp .next
.pnv:   lea rax, [rsi + 8]
        mov [wf_pnvp], rax
        mov [wf_pnvl], ecx
        jmp .next
.phy:   mov eax, [rsi + 8]      ; Linux masks it with the antennas it names itself
        mov [wf_phyc], eax
        jmp .next
.cal:   cmp dword [rsi + 8], 0  ; those for the firmware that runs (IWL_UCODE_REGULAR)
        jne .next
        mov rax, [rsi + 12]
        mov [wf_phyc + 4], rax
        jmp .next
.paging:
        mov r10d, WF_DRAM + 1024
        xor r11d, r11d
        jmp .next
.iml:   cmp ecx, WF_IMLMAX
        ja .bad
        mov [wf_imln], ecx
        push rsi
        push rcx
        add rsi, 8
        lea rdi, [wf_iml]
        rep movsb
        pop rcx
        pop rsi
        jmp .next
.end:   cmp dword [wf_imln], 0
        je .bad
        clc
        ret
.bad:   stc
        ret

; wf_cap: eax = where the card keeps its power switch (its PCI power capability), 0 for
; none. ebx = its slot. Changes rcx rdx r8 r9.
wf_cap: mov ecx, [wf_fn]
        or ecx, 4
        call pci
        bt eax, 20              ; it has a list of capabilities
        jnc .no
        mov ecx, [wf_fn]
        or ecx, 0x34
        call pci
        movzx r8d, al           ; the first one
        mov r9d, 48             ; no list is longer
.cap:   and r8d, 0xFC
        jz .no
        mov ecx, [wf_fn]
        or ecx, r8d
        call pci
        cmp al, 1               ; the power capability
        je .yes
        shr eax, 8
        movzx r8d, al           ; the next one
        dec r9d
        jnz .cap
.no:    xor eax, eax
        ret
.yes:   mov eax, r8d
        ret

; wf_power: put the card in power state esi: 0 awake (D0), 3 asleep (D3hot).
wf_power:
        call wf_cap
        test eax, eax
        jz .r
        mov ecx, [wf_fn]
        lea ecx, [rcx + rax + 4]
        call pci
        and eax, ~3
        or eax, esi
        out dx, ax
.r:     ret

; wf_ms: wait about ecx ms: port 0x80 takes about a microsecond to answer. Changes al ecx.
wf_ms:  imul ecx, ecx, 1000
.w:     in al, 0x80
        dec ecx
        jnz .w
        ret

; wf_ready: take the card from whoever had it (iwl_pcie_prepare_card_hw). r12 = its
; registers. CF if it will not let go. Changes rax rcx rdx r8.
wf_ready:
        call .try
        jnc .r
        or dword [r12 + WF_LPM], 0x80000000     ; link power management off
        mov ecx, 2
        call wf_ms
        mov edx, 10             ; ten rounds
.round: or dword [r12 + WF_HWIF], 0x08000000    ; wake me
        mov r8d, 150            ; each about 150 ms of tries
.t:     call .try
        jnc .r
        mov ecx, 1
        call wf_ms
        dec r8d
        jnz .t
        mov ecx, 25
        call wf_ms
        dec edx
        jnz .round
        stc
.r:     ret
.try:   or dword [r12 + WF_HWIF], 0x00400000    ; the driver owns it
        mov ecx, 50             ; it says yes within 50 us
.w:     test dword [r12 + WF_HWIF], 0x00400000
        jnz .ok
        in al, 0x80
        dec ecx
        jnz .w
        stc
        ret
.ok:    or dword [r12 + WF_MBOX], 1 << 5        ; the driver is alive
        clc
        ret

; wf_apm: the card's basic functions on (iwl_pcie_gen2_apm_init). CF if its MAC does
; not come up within 25 ms. Changes al ecx.
wf_apm: or dword [r12 + WF_CHICK], 0x00800000   ; L1 without waiting for L0s
        or dword [r12 + WF_HPET], 0xFFFF0000    ; its longest wait for memory
        or dword [r12 + WF_HWIF], 0x00080000    ; the bus may wake it from L1
        or dword [r12 + WF_GIO], 2              ; no L0s
        or dword [r12 + WF_GP], (1 << 21) | (1 << 6)    ; MAC access, MAC on
        mov ecx, 25000
.w:     test dword [r12 + WF_GP], 1 << 20       ; the MAC is up (test clears CF)
        jnz .r
        in al, 0x80
        dec ecx
        jnz .w
        stc
.r:     ret

; wf_hw: take the card, reset it, and turn on its basic functions (Linux's start_hw).
; CF if it does not answer.
wf_hw:  call wf_ready
        jc .r
        or dword [r12 + WF_GP], (1 << 21) | (1 << 6)    ; MAC access, MAC on
        mov ecx, 25000
.w:     test dword [r12 + WF_GP], 1 << 20       ; the MAC is up
        jnz .up
        in al, 0x80
        dec ecx
        jnz .w
        stc
        ret
.up:    call wf_step
        and dword [r12 + WF_GP], ~(1 << 21)     ; give the MAC back
        or dword [r12 + WF_GP], 1 << 31 ; reset
        mov ecx, 15
        call wf_ms
        call wf_ready
        jc .r
        call wf_apm
        jc .r
        mov eax, 0xA05C00       ; UREG_CHICK: causes as MSI-X, the only way a BZ is driven
        mov edx, 1 << 25
        call wf_prphw
        xor ecx, ecx            ; buffers in from ring n go to vector n, as Linux maps them
.rx:    mov [r12 + WF_IVAR + rcx], cl
        inc ecx
        cmp ecx, 15
        jb .rx
        lea rsi, [wf_ivars]     ; the other causes go to vector 15 and stay set
        mov ecx, wf_ivars_n
.iv:    movzx eax, byte [rsi]
        mov byte [r12 + WF_IVAR + rax], 0x8F
        inc rsi
        loop .iv
        mov dword [r12 + WF_FHM], 0x002B7FFF    ; all masked: the device sends nothing,
        mov dword [r12 + WF_HWM], 0xFFFFFFFF    ; this brick reads the causes on each TICK
        or dword [r12 + WF_GP], 1 << 26 ; the radio switch may wake it from L1
        clc
.r:     ret

; wf_step: before the reset, give the MAC the bus to the radio side (WFPM), which the
; firmware waits for, then read the chip's step into wf_rev (Linux's get_crf_id).
wf_step:
        mov eax, 0xA03030       ; WFPM_CTRL: the MAC owns the bus to the radio side
        call wf_prph
        bts eax, 31
        mov edx, eax
        mov eax, 0xA03030
        call wf_prphw
        mov eax, 0xA200B0       ; CNVI_AUX_MISC_CHIP: on a BZ the MAC's step is here
        call wf_prph0
        mov ecx, eax
        shr ecx, 24
        and ecx, 15             ; the step: A = 0, B = 1
        jnz .step
        and eax, 0xFFF
        cmp eax, 0x930          ; a BZ-U counts step A as B
        jne .step
        inc ecx
.step:  mov eax, [r12 + WF_REV]
        mov edx, eax
        shr edx, 4
        and edx, 0xFFF
        cmp edx, 0x46           ; a BZ: the revision carries that step
        jne .rev
        or eax, ecx
.rev:   mov [wf_rev], eax
        ret

; wf_rings: fill in the scratch page, the context info and the ring of buffers in.
wf_rings:
        mov eax, [wf_rev]
        mov [wf_scr], ax        ; the chip's revision, as the firmware checks it
        mov word [wf_scr + 4], WF_SCRN / 4
        mov dword [wf_scr + 8], 0xF0000 ; 4 KiB buffers in, 256-byte command entries
        lea rax, [wf_free]
        call phys
        mov [wf_scr + 48], rax  ; the ring of buffers in
        lea rax, [wf_info]
        call phys
        mov [wf_ctxt + 8], rax  ; a page for the card's own notes,
        lea rcx, [rax + 2048]
        mov [wf_ctxt + 24], rcx ; and in its second half, indexes nobody reads
        add rax, 3072
        mov [wf_ctxt + 32], rax
        lea rax, [wf_stts]
        call phys
        mov [wf_ctxt + 16], rax ; where the card counts the buffers it filled
        lea rax, [wf_tfd]
        call phys
        mov [wf_ctxt + 52], rax ; the command ring
        lea rax, [wf_used]
        call phys
        mov [wf_ctxt + 60], rax ; the ring of buffers filled
        mov dword [wf_ctxt + 68], 4 | (8 << 16) ; 128 commands (2^(4+3)), 256 buffers (2^8)
        lea rax, [wf_scr]
        call phys
        mov [wf_ctxt + 88], rax
        mov dword [wf_ctxt + 96], WF_DRAM + 3 * 512     ; the scratch page, without fseq
        lea rax, [wf_rb]
        call phys
        mov [wf_rbp], rax
        xor ecx, ecx            ; buffer i, number i + 1, goes in entry i
.rb:    mov edx, ecx
        shl edx, 4
        lea r8d, [rcx + 1]
        mov [wf_free + rdx], r8w
        mov r8, rcx
        shl r8, 12
        add r8, rax
        mov [wf_free + rdx + 8], r8
        inc ecx
        cmp ecx, WF_RBS
        jb .rb
        mov dword [wf_rxw], WF_RBS
        ret

; wf_go: start the firmware (iwl_trans_pcie_gen2_start_fw and the context info kick).
; CF if the card does not answer.
wf_go:  call wf_ready
        jc .r
        mov dword [r12 + WF_INT], -1    ; forget what happened before
        mov dword [r12 + WF_MASK], 0
        mov dword [r12 + WF_GP1C], 2    ; the radio switch handshake,
        mov dword [r12 + WF_GP1C], 4    ; and commands blocked
        mov dword [r12 + WF_INT], -1
        call wf_apm
        jc .r
        mov byte [r12 + WF_COAL], 0x40
        or dword [r12 + WF_SHAD], 0x800FFFFF
        mov dword [r12 + WF_HWC], -1    ; forget old causes
        mov dword [r12 + WF_FHC], -1
        lea rax, [wf_ctxt]
        call phys
        mov [r12 + WF_CTXT], eax
        shr rax, 32
        mov [r12 + WF_CTXT + 4], eax
        lea rax, [wf_iml]
        call phys
        mov [r12 + WF_IMLA], eax
        shr rax, 32
        mov [r12 + WF_IMLA + 4], eax
        mov eax, [wf_imln]
        mov [r12 + WF_IMLN], eax
        or dword [r12 + WF_HWIF], 2     ; boot from the context info
        mov dword [r12 + WF_SCRAT], 0x01010101
        or dword [r12 + WF_GP], 1 << 7  ; go (test clears CF)
        test eax, eax
.r:     ret

; wf_tick: while the firmware starts, read what the card says, until it is set up or
; WF_WAIT TICKs have passed. After that a TICK does nothing.
wf_tick:
        cmp byte [wf_state], 0
        je .r
        push r12
        mov r12, [wf_regs]
        mov eax, [r12 + WF_HWC]
        cmp eax, -1
        je .err                 ; the card is gone
        test eax, (1 << 29) | (1 << 5) | (1 << 3) ; a hardware, firmware or TOP error (BZ bits)
        jnz .err
        cmp byte [wf_state], 1
        jne .rx
        test al, 1              ; alive: the firmware can take buffers now
        jz .wait
        mov dword [r12 + WF_HWC], 1
        mov eax, [wf_rxw]
        and eax, ~7
        or eax, 512 << 16       ; ring 0 of buffers in
        mov [r12 + WF_WRPTR], eax
        mov byte [wf_state], 2
.rx:    call wf_rx
        cmp byte [wf_state], WF_END
        je .sleep
.wait:  dec dword [wf_left]
        jnz .out
        lea rsi, [wf_quiet]
        jmp .tell
.err:   lea rsi, [wf_error]
.tell:  lea rdi, [wf_line]
        call wf_txt
        mov eax, [r12 + WF_HWC]
        mov ecx, 8
        call wf_hex
        lea rsi, [wf_gpis]
        mov eax, [r12 + WF_GP]
        call wf_also
        lea rsi, [wf_imls]
        mov eax, [r12 + 0x12C]          ; the image loader's answer
        call wf_also
        lea rsi, [wf_boots]
        mov eax, [wf_info]              ; how far the card's boot got
        call wf_also
        lea rsi, [wf_roms]
        mov eax, 0xA038C4               ; the boot ROM's error or state
        call wf_prph
        call wf_also
        lea rsi, [wf_datas]
        mov eax, 0xA038C0
        call wf_prph
        call wf_also
        call wf_say
        mov eax, [wf_uerr]
        lea rsi, [wf_uerrs]
        call wf_errs
        mov eax, [wf_lerr]
        lea rsi, [wf_lerrs]
        call wf_errs
.done:  mov byte [wf_state], 0
.out:   pop r12
        ret
.sleep: or dword [r12 + WF_GP], 1 << 31 ; the firmware works: stop it, and the card
        push rbx                        ; sleeps until this brick can give it work
        mov ebx, [wf_slot]
        mov esi, 3
        call wf_power
        pop rbx
        lea rsi, [wf_sleeps]
        lea rdi, [wf_line]
        call wf_txt
        call wf_say
        mov byte [wf_state], 0
        pop r12
.r:     ret

; wf_errs: print the text at rsi, then the first words of the firmware's error table at
; eax in the card's memory: valid, error id, then where and with what it stopped.
wf_errs:
        test eax, eax
        jz .r
        mov [r12 + 0x40C], eax  ; HBUS_TARG_MEM_RADDR
        lea rdi, [wf_line]
        call wf_txt
        push rbx
        mov ebx, 15
.w:     mov al, ' '
        stosb
        mov eax, [r12 + 0x41C]  ; HBUS_TARG_MEM_RDAT: the next word
        mov ecx, 8
        call wf_hex
        dec ebx
        jnz .w
        pop rbx
        call wf_say
.r:     ret

; wf_also: write the text at rsi, then eax in hex, at rdi.
wf_also:
        push rax
        call wf_txt
        pop rax
        mov ecx, 8
        jmp wf_hex

; wf_prph: eax = the card's own register eax, on its UMAC side (iwl_read_umac_prph).
; Changes eax.
wf_prph:
        add eax, 0x300000
wf_prph0:                       ; the same for a register outside the UMAC side
        and eax, 0x00FFFFFF
        or eax, 3 << 24
        mov [r12 + 0x448], eax
        mov eax, [r12 + 0x450]
        ret

; wf_prphw: set the card's own register eax, on its UMAC side, to edx
; (iwl_write_umac_prph). Changes eax.
wf_prphw:
        add eax, 0x300000
        and eax, 0x00FFFFFF
        or eax, 3 << 24
        mov [r12 + 0x444], eax
        mov [r12 + 0x44C], edx
        ret

; wf_rx: read each buffer the card filled, in order, say what it holds, and give it back.
wf_rx:  push rbx
        mov dword [r12 + WF_FHC], 1     ; ring 0's cause
.next:  movzx eax, word [wf_stts]
        and eax, WF_RBN - 1
        mov ecx, [wf_rxr]
        cmp eax, ecx
        je .r
        movzx ebx, word [wf_used + rcx * 4]     ; which buffer, from 1
        inc ecx
        and ecx, WF_RBN - 1
        mov [wf_rxr], ecx
        dec ebx
        cmp ebx, WF_RBS
        jae .next               ; not one of ours
        mov rsi, rbx
        shl rsi, 12
        lea rsi, [wf_rb + rsi]
        call wf_packet
        call wf_give
        jmp .next
.r:     pop rbx
        ret

; wf_give: give buffer ebx back to the card. Changes rax rcx rdx.
wf_give:
        mov eax, [wf_rxw]
        mov ecx, eax
        shl ecx, 4
        lea edx, [rbx + 1]
        mov [wf_free + rcx], dx
        mov rdx, rbx
        shl rdx, 12
        add rdx, [wf_rbp]
        mov [wf_free + rcx + 8], rdx
        inc eax
        and eax, WF_RBN - 1
        mov [wf_rxw], eax
        test al, 7              ; the card hears of them 8 at a time
        jnz .r
        or eax, 512 << 16
        mov [r12 + WF_WRPTR], eax
.r:     ret

; wf_packet: a buffer the card filled, at rsi: a length, then the command and its group,
; then the data. The alive message starts the talk in wf_talk; the packet each step
; waits for moves it on.
wf_packet:
        movzx eax, word [rsi + 4]       ; the command, then its group
        cmp eax, 0x00C1                 ; a frame heard on the air
        je wf_heard
        cmp eax, 1                      ; command 1 of group 0: alive
        jne .next
        cmp word [rsi + 8], 0xCAFE
        je .alive
.next:  movzx ecx, byte [wf_state]
        sub ecx, 3
        jb .r
        cmp ecx, WF_ROWS - 1
        ja .r
        shl ecx, 4
        lea rdx, [wf_talk + rcx]
        cmp ax, [rdx]
        jne .r
        inc byte [wf_state]
        cmp eax, 0x0C02                 ; the NVM's answer: say the card's address
        jne .send
        push rdx
        call wf_done
        pop rdx
.send:  movzx eax, word [rdx + 2]
        test eax, eax
        jz wf_found
        movzx ecx, word [rdx + 4]
        movzx r9d, word [rdx + 6]
        mov rsi, [rdx + 8]
        mov edx, eax
        jmp wf_send
.alive: mov eax, [rsi + 124]            ; the card's kind (SKU), which picks its PNVM part
        mov [wf_sku], eax
        mov eax, [rsi + 128]
        mov [wf_sku + 4], eax
        mov eax, [rsi + 132]
        mov [wf_sku + 8], eax
        push rsi
        lea rsi, [wf_alive]
        lea rdi, [wf_line]
        call wf_txt
        mov rsi, [rsp]
        mov eax, [rsi + 12]     ; the firmware's version, as Linux shows it
        call wf_dec
        mov al, '.'
        stosb
        pop rsi
        mov eax, [rsi + 16]
        mov ecx, 8
        call wf_hex
        lea rsi, [wf_kinds]
        mov eax, [wf_sku]
        call wf_also
        call wf_say
        mov byte [wf_state], 3
        mov eax, [wf_sku]
        or eax, [wf_sku + 4]
        or eax, [wf_sku + 8]
        mov eax, 0x0CFE         ; no kind: Linux gives no PNVM, so go on as if it was taken
        jz .next
        call wf_pnvm
        jmp wf_bell
.r:     ret

; wf_pnvm: find the card's own part of the PNVM inside the firmware file (by the kind the
; alive message gave). A BZ card takes this copy, not the separate .pnvm file, whose
; pieces differ. Copy its pieces into wf_pnv, each on pages of its own, and give the firmware
; a list of where they are in the scratch page, as this firmware wants them
; (FRAGMENTED_PNVM_IMG). The file is the FM radio's, the only one this brick drives,
; so its hardware entries are not checked. If the part is not there, the firmware
; starts without it, as Linux lets it.
wf_pnvm:
        mov rsi, [wf_pnvp]
        mov ecx, [wf_pnvl]
        test rsi, rsi
        jz .r
        lea r8, [rsi + rcx]     ; its end
.tlv:   lea rax, [rsi + 8]
        cmp rax, r8
        ja .r
        mov eax, [rsi]          ; its type
        mov ecx, [rsi + 4]      ; its length
        lea rdx, [rsi + 8 + rcx]
        cmp rdx, r8
        ja .r
        cmp eax, 64             ; PNVM_SKU: a part for one kind of card
        jne .next
        cmp ecx, 12
        jb .r
        mov eax, [rsi + 8]
        cmp eax, [wf_sku]
        jne .next
        mov eax, [rsi + 12]
        cmp eax, [wf_sku + 4]
        jne .next
        mov eax, [rsi + 16]
        cmp eax, [wf_sku + 8]
        je .mine
.next:  add ecx, 3              ; each entry starts on 4 bytes
        and ecx, -4
        lea rsi, [rsi + 8 + rcx]
        jmp .tlv
.mine:  lea r9, [wf_pnv]        ; where the next piece goes
        xor r10d, r10d          ; pieces so far
        xor r11d, r11d          ; and their bytes
.part:  add ecx, 3              ; the entry after
        and ecx, -4
        lea rsi, [rsi + 8 + rcx]
        lea rax, [rsi + 8]
        cmp rax, r8
        ja .give
        mov eax, [rsi]
        mov ecx, [rsi + 4]
        lea rdx, [rsi + 8 + rcx]
        cmp rdx, r8
        ja .give
        cmp eax, 64             ; the next kind's part
        je .give
        cmp eax, 19             ; SEC_RT: a piece, after where it loads
        jne .part
        cmp ecx, 4
        jbe .part
        cmp dword [rsi + 8], 0xDDDDEEEE ; an old separator, no piece
        je .part
        cmp r10d, 64
        jae .give
        lea eax, [rcx - 4 + 4095]
        and eax, -4096
        add rax, r9
        lea rdx, [wf_pnv + WF_PNVMAX]
        cmp rax, rdx
        ja .give
        push rax
        mov rax, r9
        call phys
        mov [wf_pnvd + r10 * 8], rax
        inc r10d
        lea r11d, [r11 + rcx - 4]
        push rsi
        push rcx
        add rsi, 12
        sub ecx, 4
        mov rdi, r9
        rep movsb
        pop rcx
        pop rsi
        pop r9
        jmp .part
.give:  test r10d, r10d
        jz .r
        lea rax, [wf_pnvd]
        call phys
        mov [wf_scr + 16], rax  ; where the list is,
        mov [wf_scr + 24], r11d ; and the pieces' bytes together
.r:     ret

; wf_bell: tell the firmware the PNVM is in place (UREG_DOORBELL_TO_ISR6), with the MAC
; held awake around it, as Linux does.
wf_bell:
        or dword [r12 + WF_GP], 1 << 21 ; MAC access
        mov ecx, 25000
.w:     test dword [r12 + WF_GP], 1 << 20       ; granted
        jnz .up
        in al, 0x80
        dec ecx
        jnz .w
.up:    mov eax, 0xA05C04
        mov edx, 1 << 20
        call wf_prphw
        and dword [r12 + WF_GP], ~(1 << 21)
        ret

; wf_send: send command edx (its group in bits 8 to 15) with the ecx bytes at rsi on the
; command ring: a wide header, then the bytes, in two pieces as Linux splits them
; (iwl_pcie_gen2_enqueue_hcmd). If r9 is not 0, the card's address goes in at byte r9
; of the bytes. Changes rax rcx rdx rsi rdi r8.
wf_send:
        mov r8d, [wf_cmdw]      ; the ring's entry
        mov eax, r8d
        and eax, WF_CMDS - 1
        shl eax, 11
        lea rdi, [wf_cmd + rax]
        push rdi
        mov [rdi], dx           ; the command, then its group
        mov [rdi + 2], r8w      ; sequence: ring 0, this entry
        mov [rdi + 4], cx       ; the bytes' count
        mov word [rdi + 6], 0   ; and version 0
        add rdi, 8
        push rcx
        cld
        rep movsb
        pop rcx
        test r9d, r9d
        jz .head
        mov rax, [rsp]
        mov edx, [wf_mac]
        mov [rax + 8 + r9], edx
        mov dx, [wf_mac + 4]
        mov [rax + 12 + r9], dx
.head:  add ecx, 8              ; with the header
        pop rax
        call phys
        mov edx, r8d
        shl edx, 8
        lea rdi, [wf_tfd + rdx]
        mov [rdi + 4], rax      ; piece 1: up to 20 bytes
        cmp ecx, 20
        jbe .one
        mov word [rdi], 2
        mov word [rdi + 2], 20
        add rax, 20
        mov [rdi + 14], rax     ; piece 2: the rest
        sub ecx, 20
        mov [rdi + 12], cx
        jmp .go
.one:   mov word [rdi], 1
        mov [rdi + 2], cx
.go:    inc r8d
        and r8d, WF_TFDS - 1
        mov [wf_cmdw], r8d
        mov [r12 + WF_WRPTR], r8d       ; ring 0's new write index
        ret

; wf_done: the NVM answered, so the firmware is set up: say so, with the card's address
; (MAC_ADDR0_OTP and MAC_ADDR1_OTP, where a BZ has it), and keep the address in wf_mac.
wf_done:
        call wf_mkscan
        lea rsi, [wf_set]
        lea rdi, [wf_line]
        call wf_txt
        mov r8d, [r12 + 0x30]   ; bytes 0 to 3, byte 0 on top
        shl r8, 16
        mov eax, [r12 + 0x34]   ; bytes 4 and 5
        mov r8w, ax
        shl r8, 16              ; byte 0 in the top 8 bits
        mov r9d, 6
.b:     rol r8, 8
        movzx eax, r8b
        lea rdx, [wf_mac + 6]
        sub rdx, r9
        mov [rdx], al
        mov ecx, 2
        call wf_hex
        mov al, ':'
        stosb
        dec r9d
        jnz .b
        dec rdi                 ; no ':' after the last
        jmp wf_say

; wf_mkscan: build the scan request in wf_scan (SCAN_REQ_UMAC, version 17), as Linux
; asks for it: each channel in wf_chans once, all beacons passed up, and a probe request
; that asks every network to answer. Changes rax rcx rsi rdi r8.
wf_mkscan:
        lea rdi, [wf_scan]
        mov dword [rdi + 4], 6          ; priority when off the channel
        mov word [rdi + 8], 0x0082      ; pass all beacons up; adaptive dwell
        mov word [rdi + 12], 0x0A0A     ; listen 10 TU after a probe, on both radios
        mov dword [rdi + 14], 0x000A0802 ; networks to expect: 2.4 GHz, 5 GHz, social
        mov word [rdi + 18], 300        ; adaptive dwell adds at most 300 TU
        mov dword [rdi + 36], 6         ; the scan's priority
        mov word [rdi + 40], 0x6E6E     ; listen 110 TU on a channel where probes are banned
        mov dword [rdi + 44], 0x020A0027 ; channel flags as Linux's, count below, networks
        lea r8, [rdi + 48]
        lea rsi, [wf_chans]
        xor ecx, ecx
.ch:    lodsb
        test al, al
        jz .chd
        mov dword [r8], 1
        cmp al, 14
        ja .five
        mov byte [r8 + 3], 0x40 ; 2.4 GHz (band 1 in bit 30)
.five:  mov [r8 + 4], al
        mov byte [r8 + 6], 1    ; once
        add r8, 8
        inc ecx
        jmp .ch
.chd:   mov [rdi + 45], cl
        mov byte [rdi + 586], 1                 ; one round
        mov dword [rdi + 596], 26 << 16         ; the probe's head: 26 bytes from 0
        mov dword [rdi + 600], (19 << 16) | 26  ; its 2.4 GHz part
        mov dword [rdi + 604], (10 << 16) | 45  ; its 5 GHz part
        mov dword [rdi + 608], 55               ; no 6 GHz part,
        mov dword [rdi + 612], 55               ; and nothing common
        add rdi, 616
        lea rsi, [wf_probe]
        mov ecx, wf_probe_n
        rep movsb
        ret

; wf_heard: a frame the card heard during the scan, at rsi: the packet's head, a
; 64-byte description (signal at 40 and 41, channel at 42), then the frame. A beacon or
; a probe answer names a network: say each one once, by its BSSID.
wf_heard:
        movzx ecx, word [rsi + 8]       ; the frame's length
        cmp ecx, 36
        jb .r
        cmp ecx, 4096 - 72
        ja .r
        lea rdi, [rsi + 72]             ; the frame
        mov ax, [rdi]
        cmp ax, 0x0080                  ; a beacon
        je .net
        cmp ax, 0x0050                  ; an answer to a probe
        jne .r
.net:   mov eax, [rdi + 16]             ; the BSSID: heard before?
        movzx edx, word [rdi + 20]
        xor r8d, r8d
.seen:  cmp r8d, [wf_nets]
        jae .new
        lea r9, [r8 + r8 * 2]
        cmp eax, [wf_bss + r9 * 2]
        jne .on
        cmp dx, [wf_bss + r9 * 2 + 4]
        je .r
.on:    inc r8d
        jmp .seen
.new:   cmp r8d, WF_NETS
        jae .r
        lea r9, [r8 + r8 * 2]
        mov [wf_bss + r9 * 2], eax
        mov [wf_bss + r9 * 2 + 4], dx
        inc dword [wf_nets]
        push rbx
        push rsi
        lea r8, [rdi + rcx]             ; the frame's end
        add rdi, 36                     ; its first element, after the fixed fields
.ie:    lea rax, [rdi + 2]
        cmp rax, r8
        ja .hid
        movzx ecx, byte [rdi + 1]
        cmp byte [rdi], 0               ; element 0: the network's name
        je .name
        lea rdi, [rdi + 2 + rcx]
        jmp .ie
.name:  lea rbx, [rdi + 2]
        lea rax, [rbx + rcx]
        cmp rax, r8
        ja .hid
        test ecx, ecx
        jz .hid
        cmp byte [rbx], 0               ; a hidden name is all zeros
        je .hid
        mov r9d, ecx
        lea rsi, [wf_nett]
        lea rdi, [wf_line]
        call wf_txt
.ch:    mov al, [rbx]
        inc rbx
        cmp al, ' '
        jb .odd
        cmp al, 127
        jne .put
.odd:   mov al, '?'
.put:   stosb
        dec r9d
        jnz .ch
        jmp .rest
.hid:   lea rsi, [wf_nett]
        lea rdi, [wf_line]
        call wf_txt
        lea rsi, [wf_hidden]
        call wf_txt
.rest:  mov rbx, [rsp]                  ; the packet
        lea rsi, [wf_chs]
        call wf_txt
        movzx eax, byte [rbx + 50]
        call wf_dec
        lea rsi, [wf_sigs]
        call wf_txt
        movzx eax, byte [rbx + 48]      ; the stronger of the two radios: the lower number
        movzx ecx, byte [rbx + 49]
        test eax, eax
        jz .b
        test ecx, ecx
        jz .db
        cmp ecx, eax
        jae .db
.b:     mov eax, ecx
.db:    call wf_dec
        lea rsi, [wf_dbm]
        call wf_txt
        call wf_say
        pop rsi
        pop rbx
.r:     ret

; wf_found: the scan ended: say how many networks it heard.
wf_found:
        lea rsi, [wf_scanned]
        lea rdi, [wf_line]
        call wf_txt
        mov eax, [wf_nets]
        call wf_dec
        lea rsi, [wf_netss]
        call wf_txt
        jmp wf_say

; wf_txt: copy the 0-ended text at rsi to rdi. Changes al rsi.
wf_txt: lodsb
        test al, al
        jz .r
        stosb
        jmp wf_txt
.r:     ret

; wf_hex: write the low ecx hex digits of eax at rdi. Changes eax ecx edx.
wf_hex: mov edx, eax
        shl ecx, 2              ; in bits
.d:     sub ecx, 4
        mov eax, edx
        shr eax, cl
        and eax, 15
        mov al, [wf_digits + rax]
        stosb
        test ecx, ecx
        jnz .d
        ret

; wf_dec: write eax in decimal at rdi. Changes eax ecx edx.
wf_dec: mov ecx, 10
        xor edx, edx
        div ecx
        test eax, eax
        jz .d
        push rdx
        call wf_dec
        pop rdx
.d:     lea eax, [rdx + '0']
        stosb
        ret

; wf_say: print wf_line up to rdi, with a newline.
wf_say: mov al, 10
        stosb
        lea rsi, [wf_line]
        mov rdx, rdi
        sub rdx, rsi
        jmp print

wf_fwname:      db "/lib/firmware/iwlwifi-bz-b0-fm-c0-c101.ucode", 0
wf_fwname_n     equ $ - wf_fwname
; The talk after the PNVM (Linux's iwl_mld_run_fw_init_sequence, the NVM read, then
; iwl_mld_config_fw and a scan): in state n, from 3, the packet that moves it on (most
; are the answer to the command before), the command sent then, its bytes' count, where
; the card's address goes in it (0: nowhere), and where the bytes are. Command 0: the
; scan has ended.
wf_talk:        dw 0x0CFE, 0x0203, 4, 0 ; PNVM taken: INIT_EXTENDED_CFG
                dq wf_extc
                dw 0x0203, 0x016A, 28, 0        ; PHY_CONFIGURATION_CMD
                dq wf_phyc
                dw 0x0004, 0x0C02, 4, 0 ; INIT_COMPLETE: NVM_GET_INFO
                dq wf_nvmc
                dw 0x0C02, 0x0198, 4, 0 ; TX_ANT_CONFIGURATION_CMD
                dq wf_antc
                dw 0x0198, 0x019B, 8, 0 ; BT_CONFIG
                dq wf_btc
                dw 0x019B, 0x0201, 8, 0 ; SOC_CONFIGURATION_CMD
                dq wf_socc
                dw 0x0201, 0x010C, 12, 0        ; SCAN_CFG_CMD
                dq wf_scfc
                dw 0x010C, 0x0177, 4, 0 ; POWER_TABLE_CMD
                dq wf_powc
                dw 0x0177, 0x01C8, 28, 0        ; MCC_UPDATE_CMD
                dq wf_mccc
                dw 0x01C8, 0x0308, 52, 12       ; MAC_CONFIG_CMD
                dq wf_macc
                dw 0x0308, 0x0309, 208, 16      ; LINK_CONFIG_CMD
                dq wf_linkc
                dw 0x0309, 0x010D, 1940, 626    ; SCAN_REQ_UMAC
                dq wf_scan
                dw 0x000F, 0, 0, 0      ; SCAN_COMPLETE_UMAC
                dq 0
wf_extc:        dd 1 << 2       ; the PHY command comes before the init ends (IWL_INIT_PHY)
wf_nvmc:        dd 0
wf_antc:        dd 3            ; send on radios A and B
wf_btc:         dd 1, 0x11      ; Bluetooth shares the air as the firmware decides
wf_socc:        dd 0x0A, 12000  ; built in, low latency; the clock settles in 12 ms
wf_scfc:        dd 0, 3, 3      ; scans send and listen on radios A and B
wf_powc:        dd 1            ; the card may save power
wf_mccc:        dw 'ZZ'         ; the world's rules, until a network says the country
                db 0x10, 0
                times 24 db 0
wf_macc:        dd 0, 1, 5      ; MAC 0: add, a station
                times 8 db 0    ; its address
                dd 0x0C         ; take group frames and beacons
                times 28 db 0
wf_linkc:       dd 1, 0, 0, 0xFF        ; link 0: add, on MAC 0, no channel yet
                times 8 db 0    ; its address
                times 184 db 0
wf_chans:       db 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13
                db 36, 40, 44, 48, 52, 56, 60, 64
                db 100, 104, 108, 112, 116, 120, 124, 128, 132, 136, 140, 144
                db 149, 153, 157, 161, 165, 169, 173, 177, 0
wf_probe:       db 0x40, 0, 0, 0                ; a probe request
                db -1, -1, -1, -1, -1, -1       ; to everyone
                times 6 db 0                    ; from the card
                db -1, -1, -1, -1, -1, -1       ; any network
                dw 0
                db 0, 0                         ; any name
                db 1, 8, 0x02, 0x04, 0x0B, 0x16, 0x0C, 0x12, 0x18, 0x24 ; 2.4 GHz rates
                db 50, 4, 0x30, 0x48, 0x60, 0x6C
                db 3, 1, 0                      ; the channel, set by the card
                db 1, 8, 0x0C, 0x12, 0x18, 0x24, 0x30, 0x48, 0x60, 0x6C ; 5 GHz rates
wf_probe_n      equ $ - wf_probe
wf_nett:        db "wifi: network ", 0
wf_hidden:      db "(hidden)", 0
wf_chs:         db ", channel ", 0
wf_sigs:        db ", signal -", 0
wf_dbm:         db " dBm", 0
wf_scanned:     db "wifi: the scan heard ", 0
wf_netss:       db " networks", 0
wf_digits:      db "0123456789abcdef"
wf_ivars:       db 0x10, 0x11, 0x13, 0x15, 0x20, 0x21, 0x22, 0x23, 0x25, 0x26, 0x27, 0x28
                db 0x3A, 0x3B, 0x3D, 0x3E
wf_ivars_n      equ $ - wf_ivars
wf_nofw:        db "wifi: no firmware on the boot disk, so the card sleeps", 0
wf_badfw:       db "wifi: the firmware file is not one this brick knows", 0
wf_noans:       db "wifi: the card does not answer", 0
wf_started:     db "wifi: the card starts its firmware", 0
wf_rfkill:      db "wifi: the card starts its firmware; the radio switch is off", 0
wf_alive:       db "wifi: the firmware is alive, version ", 0
wf_kinds:       db ", kind ", 0
wf_set:         db "wifi: the firmware is set up; the card's address is ", 0
wf_sleeps:      db "wifi: the card sleeps until this brick can use it", 0
wf_quiet:       db "wifi: no word from the firmware; int ", 0
wf_error:       db "wifi: the card stopped with an error; int ", 0
wf_gpis:        db ", gp ", 0
wf_revs:        db "; revision ", 0
wf_imls:        db ", iml ", 0
wf_boots:       db ", boot ", 0
wf_roms:        db ", rom ", 0
wf_datas:       db ", data ", 0
wf_uerrs:       db "wifi: umac error table:", 0
wf_lerrs:       db "wifi: lmac error table:", 0

section .bss
                alignb 4096
wf_pdpt:        resq 512        ; the page table that shows the card's registers
wf_ctxt:        resb 4096       ; the context info: where everything below is
wf_scr:         resb 4096       ; the scratch page: settings, and the firmware's parts
wf_info:        resb 4096       ; the card's own notes
wf_free:        resb WF_RBN * 16        ; buffers in the card may fill: number, address
wf_used:        resb WF_RBN * 4         ; buffers it filled: number, flags
wf_stts:        resb 64                 ; how many it filled (16 bits, wrapping)
                alignb 4096
wf_tfd:         resb WF_TFDS * 256      ; the command ring
wf_iml:         resb WF_IMLMAX          ; the image loader
wf_rb:          resb WF_RBS * 4096      ; the buffers in
wf_fw:          resb WF_FWMAX           ; the firmware's parts
wf_pnv:         resb WF_PNVMAX          ; the PNVM's pieces
wf_cmd:         resb WF_CMDS * 2048     ; the commands
wf_scan:        resb 1940               ; the scan request
wf_bss:         resb WF_NETS * 6        ; the networks heard, by BSSID
wf_nets:        resd 1                  ; and how many
wf_mac:         resb 8                  ; the card's address
wf_pnvd:        resq 64         ; where the PNVM's pieces are, as the firmware reads them
wf_phyc:        resd 7          ; the PHY command: setting, calibration words, 4 filters
wf_sku:         resd 3          ; the card's kind, from the alive message
wf_pnvp:        resq 1          ; the PNVM inside the firmware file, and its length
wf_pnvl:        resd 1
wf_cmdw:        resd 1          ; the next entry on the command ring
wf_regs:        resq 1          ; where the card's registers are
wf_rbp:         resq 1          ; where the buffers in are, physical
wf_fn:          resd 1          ; the card's function * 256, as pci takes it
wf_slot:        resd 1          ; and its slot on bus 0
wf_imln:        resd 1          ; the image loader's length
wf_rev:         resd 1          ; the chip's revision, with its step
wf_uerr:        resd 1          ; the UMAC's error table, in the card's memory
wf_lerr:        resd 1          ; the LMAC's
wf_left:        resd 1          ; TICKs left to wait for the firmware
wf_rxr:         resd 1          ; the next filled buffer to read
wf_rxw:         resd 1          ; the next entry to give a buffer in
wf_state:       resb 1          ; 0 idle, 1 starting, 2 alive soon, 3 to 6 in wf_talk, 7 set up
wf_line:        resb 256        ; a line to print
section .text
