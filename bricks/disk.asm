; disk: QEMU's virtio disks, driven the legacy way, through I/O ports. At START it finds
; them, two at most (QEMU's boot disk comes first, then the one for the files), and says
; so with DRIVE (n = DK_VIRTIO for the first, one more for the next; a = its sectors). A
; DISK message for one reads or writes the memory the message lends, and DONE answers
; when it is done. The disks raise no interrupt: while a request runs, each message it
; hears (a TICK every 10 ms, a RESUME while a program runs) is a chance to look whether
; it is done. Idle, it does nothing.
DK_QUEUE equ 3 * 4096           ; a disk's queue: its descriptors, requests, and those done

; What this brick may hear and send, and the interrupt lines it may open (types.inc)
%ifdef TEST
disk_hears equ bit(START) | bit(DISK) | bit(TICK) | bit(RESUME) | bit(KEY)
%else
disk_hears equ bit(START) | bit(DISK) | bit(TICK) | bit(RESUME)
%endif
disk_sends equ bit(DONE) | bit(DRIVE)
disk_lines equ 0
disk:
%ifdef TEST
        cmp dword [rdi], KEY    ; test/run.sh breaks this brick with Ctrl-\
        jne .real
        cmp dword [rdi + 4], 0x1C
        jne .real
        ud2
.real:
%endif
        cmp byte [dk_busy], 0
        jne .look
.type:  mov eax, [rdi]
        cmp eax, DISK
        je dk_ask
        cmp eax, START
        je dk_start
        ret
.look:  mov eax, 10             ; a request runs: look again in 10 ms
        call tick_want
        mov ecx, [dk_cur]
        mov rsi, [dk_qa + rcx * 8]
        mov rdx, [dk_qu + rcx * 8]
        mov ax, [rdx + 2]
        cmp ax, [rsi + 2]
        jne .type               ; still at it
        mov byte [dk_busy], 0
        mov edx, [dk_io + rcx * 4]
        add edx, 0x13
        in al, dx               ; lower its interrupt line, if it raised it anyway
        push rdi
        lea edx, [rcx + DK_VIRTIO]
        xor esi, esi
        cmp byte [dk_st], 0     ; how it went: 0 for well
        setne sil
        mov edi, DONE
        call send
        pop rdi
        jmp .type

; dk_ask: a DISK message. If it is for one of these disks, hand that disk the request.
dk_ask: mov eax, [rdi + 4]
        mov ecx, eax
        shr ecx, 1
        sub ecx, DK_VIRTIO
        cmp ecx, [dk_n]
        jae .ret                ; another brick's disk
        mov [dk_cur], ecx
        and eax, 1              ; 0 to read, 1 to write: virtio's own numbers
        mov [dk_hdr], eax
        mov rdx, [rdi + 8]
        mov [dk_hdr + 8], rdx   ; the first sector
        imul edx, ecx, DK_QUEUE
        lea rsi, [dk_q]
        add rsi, rdx            ; this disk's queue
        mov rdx, [rdi + 16]
        mov [rsi + 16], rdx     ; descriptor 1: the memory lent,
        mov edx, [rdi + 24]
        mov [rsi + 24], edx     ; and its bytes
        xor eax, 1              ; a read: the disk writes to memory (2)
        lea eax, [rax * 2 + 1]  ; and descriptor 2 follows (1)
        mov [rsi + 28], ax
        mov byte [dk_st], 0xFF
        mov rsi, [dk_qa + rcx * 8]
        movzx eax, word [rsi + 2]
        mov edx, [dk_qn + rcx * 4]
        dec edx
        and edx, eax
        mov word [rsi + 4 + rdx * 2], 0 ; descriptor 0 starts it
        inc eax
        mov [rsi + 2], ax
        mov byte [dk_busy], 1
        mov edx, [dk_io + rcx * 4]
        add edx, 0x10
        xor eax, eax            ; queue 0 has a request
        out dx, ax
.ret:   ret

; dk_start: find the virtio disks on PCI bus 0 and set each one up.
dk_start:
        push rbx
        push r12
        xor ebx, ebx
.slot:  xor ecx, ecx
        call pci
        cmp eax, 0x10011AF4     ; virtio (0x1AF4), a disk (0x1001)
        jne .next
        call dk_setup
.next:  inc ebx
        cmp ebx, 32
        jae .out
        cmp dword [dk_n], DK_VIRTIOS
        jb .slot
.out:   pop r12
        pop rbx
        ret

; dk_setup: set up the virtio disk in PCI slot ebx as the next one, with one queue of
; three descriptors (what to do, the memory, how it went), and say it is there.
dk_setup:
        mov ecx, 4
        call pci
        or eax, 5               ; it may answer I/O and reach memory itself
        out dx, ax
        mov ecx, 0x10
        call pci
        and eax, 0xFFFC
        mov r12d, [dk_n]
        mov [dk_io + r12 * 4], eax
        lea edx, [rax + 0x12]
        xor eax, eax            ; status: start again from nothing
        out dx, al
        mov al, 3               ; then: seen, and a driver knows it
        out dx, al
        sub edx, 0x12 - 4
        xor eax, eax            ; no features
        out dx, eax
        add edx, 0x18 - 4
        in eax, dx              ; its size in sectors: the high half,
        mov ecx, eax
        shl rcx, 32
        sub edx, 4
        in eax, dx              ; and the low
        or rcx, rax
        mov [dk_size + r12 * 8], rcx
        imul edi, r12d, DK_QUEUE
        lea rax, [dk_q]
        add rdi, rax            ; its queue, empty
        push rdi
        mov ecx, DK_QUEUE / 8
        xor eax, eax
        cld
        rep stosq
        pop rdi
        mov edx, [dk_io + r12 * 4]
        add edx, 0x0E
        xor eax, eax            ; queue 0
        out dx, ax
        sub edx, 2
        in ax, dx               ; its size, which the disk sets
        movzx eax, ax
        cmp eax, 3
        jb .no
        cmp eax, 256
        ja .no
        mov [dk_qn + r12 * 4], eax
        shl eax, 4
        lea rcx, [rdi + rax]
        mov [dk_qa + r12 * 8], rcx      ; after the descriptors: the requests it may take
        mov word [rcx], 1       ; and no interrupts: the brick looks
        mov eax, [dk_qn + r12 * 4]
        imul eax, eax, 18
        add eax, 6 + 4095
        and eax, -4096
        add rax, rdi
        mov [dk_qu + r12 * 8], rax      ; on a new page, those it is done with
        mov rax, rdi
        call phys
        shr rax, 12
        mov edx, [dk_io + r12 * 4]
        add edx, 8
        out dx, eax             ; where the queue is, in pages
        lea rax, [dk_hdr]       ; descriptor 0: what to do, then 1
        call phys
        mov [rdi], rax
        mov dword [rdi + 8], 16
        mov dword [rdi + 12], 1 << 16 | 1
        mov word [rdi + 30], 2  ; descriptor 1, the memory, then 2
        lea rax, [dk_st]        ; descriptor 2: the disk writes how it went
        call phys
        mov [rdi + 32], rax
        mov dword [rdi + 40], 1
        mov word [rdi + 44], 2
        mov edx, [dk_io + r12 * 4]
        add edx, 0x12
        mov al, 7               ; status: ready
        out dx, al
        inc dword [dk_n]
        mov edi, DRIVE
        lea esi, [r12 + DK_VIRTIO]
        mov rdx, [dk_size + r12 * 8]
        mov r8d, [current]      ; c = this brick, so the linux brick knows whose disk it is
        jmp send
.no:    mov edx, [dk_io + r12 * 4]
        add edx, 0x12
        xor eax, eax            ; a queue we cannot use: off again
        out dx, al
        ret

section .bss
dk_size:        resq DK_VIRTIOS ; each disk's sectors
dk_qa:          resq DK_VIRTIOS ; its queue: the requests it may take,
dk_qu:          resq DK_VIRTIOS ; and those it is done with
dk_hdr:         resq 2          ; a request: read or write, then the first sector
dk_qn:          resd DK_VIRTIOS ; each queue's size
dk_io:          resd DK_VIRTIOS ; each disk's I/O ports
dk_n:           resd 1          ; the disks found
dk_cur:         resd 1          ; the one a request runs on
dk_st:          resb 1          ; how it went: 0 for well
dk_busy:        resb 1          ; 1 while a request runs
                alignb 4096
dk_q:           resb DK_VIRTIOS * DK_QUEUE      ; the queues
section .text
