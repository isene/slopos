; linux: runs one Linux program, bare (the CHasm shell), as if SlopOS were Linux.
; The program gets 8 MiB of free memory at its own addresses (0x400000 and up),
; runs until it waits for a key, and makes Linux system calls that land here.
; There are no files: open fails, and the only directory is /.
LX_VIRT  equ 0x400000           ; where the program lives (its code must fit below LX_TOP)
LX_SIZE  equ 8 << 20
LX_TOP   equ LX_VIRT + LX_SIZE - 0x1000     ; its stack starts here and grows down

linux:
        mov eax, [rdi]
        cmp eax, KEY
        je .key
        cmp eax, RESUME
        je .resume
        cmp eax, SIZE
        je .size
        cmp eax, START
        jne .ret
        push rbx
        push r12
        push r13
        lea rsi, [mm_buf]       ; find 8 MiB of free memory on a 2 MiB boundary
        mov rcx, [mm_size]
        add rcx, rsi
.mm:    cmp rsi, rcx
        jae .noroom
        cmp dword [rsi], 7
        jne .mmnext
        mov rax, [rsi + 8]
        mov rdx, [rsi + 24]
        shl rdx, 12
        add rdx, rax
        add rax, 0x1FFFFF
        and rax, -0x200000
        lea r8, [rax + LX_SIZE]
        cmp r8, rdx
        jbe .room
.mmnext:
        add rsi, [mm_dsize]
        jmp .mm
.room:  or rax, 0x83            ; show it at LX_VIRT, in 2 MiB pages
        lea rdi, [pd_low + (LX_VIRT >> 21) * 8]
        mov ecx, LX_SIZE >> 21
.map:   mov [rdi], rax
        add rdi, 8
        add rax, 0x200000
        dec ecx
        jnz .map
        mov rax, cr3
        mov cr3, rax
        mov edi, LX_VIRT        ; Linux hands a program zeroed memory
        mov ecx, LX_SIZE / 8
        xor eax, eax
        rep stosq
        lea rbx, [lx_elf]       ; copy each loadable piece of the ELF file into place
        mov r12, [rbx + 32]
        add r12, rbx
        movzx r13d, word [rbx + 56]
.ph:    cmp dword [r12], 1
        jne .phnext
        mov rdi, [r12 + 16]
        mov rsi, [r12 + 8]
        add rsi, rbx
        mov rcx, [r12 + 32]
        rep movsb
.phnext:
        movzx eax, word [rbx + 54]
        add r12, rax
        dec r13d
        jnz .ph
        mov edi, LX_TOP         ; its stack: argc, argv, the environment
        lea rsi, [lx_stack]
        mov ecx, lx_stack_len
        rep movsb
        mov rax, [rbx + 24]     ; and a frame for lx_enter that "returns" to its entry
        mov [rdi - lx_stack_len - 8], rax
        mov qword [lx_prog_rsp], LX_TOP - 56
        mov ecx, 0xC0000080     ; EFER: let the syscall instruction work
        rdmsr
        or eax, 1
        wrmsr
        mov ecx, 0xC0000082     ; LSTAR: where a system call lands
        lea rax, [lx_syscall]
        mov rdx, rax
        shr rdx, 32
        wrmsr
        mov ecx, 0xC0000081     ; STAR: our code selector (data is the next one)
        xor eax, eax
        mov edx, CODE_SEL
        wrmsr
        mov ecx, 0xC0000084     ; FMASK: interrupts and the direction flag off on entry
        mov eax, 0x600
        xor edx, edx
        wrmsr
        pop r13
        pop r12
        pop rbx
        mov byte [lx_last], 10  ; the cursor starts at the left edge
        mov byte [lx_ready], 1  ; start it once the screen has told us its size
        mov edi, RESUME
        xor esi, esi
        jmp send
.noroom:
        pop r13
        pop r12
        pop rbx
        lea rsi, [lx_noroom]
        mov edx, lx_noroom_len
        jmp print
.size:  mov eax, [rdi + 4]
        mov [lx_cols], ax
        mov eax, [rdi + 8]
        mov [lx_rows], ax
        ret
.key:   mov eax, [lx_kb_tail]   ; keep the key for the program
        lea ecx, [eax + 1]
        and ecx, 255
        cmp ecx, [lx_kb_head]
        je .ret                 ; full: drop it
        mov dl, [rdi + 4]
        mov [lx_kb + rax], dl
        mov [lx_kb_tail], ecx
        cmp byte [lx_waiting], 0
        je .ret
        mov byte [lx_waiting], 0
        jmp lx_enter
.resume:
        cmp byte [lx_ready], 0
        je .ret
        mov byte [lx_ready], 0
        jmp lx_enter
.ret:   ret

; Run the program until it waits, yields or ends. Returns to the brick's caller.
lx_enter:
        push rbx
        push rbp
        push r12
        push r13
        push r14
        push r15
        mov [lx_host_rsp], rsp
        mov rsp, [lx_prog_rsp]
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbp
        pop rbx
        ret

; From inside a system call: park the program and go back to the brick.
lx_leave:
        push rbx
        push rbp
        push r12
        push r13
        push r14
        push r15
        mov [lx_prog_rsp], rsp
        mov rsp, [lx_host_rsp]
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbp
        pop rbx
        ret

; Let the loop deliver what is queued (the program's text first), then go on.
lx_yield:
        mov byte [lx_ready], 1
        mov edi, RESUME
        xor esi, esi
        call send
        jmp lx_leave

; The syscall instruction lands here: rax = the call, rdi rsi rdx r10 r8 r9 = its
; arguments, rcx = where to go back, r11 = the program's flags.
lx_syscall:
        push rcx
        push r11
        push rdi
        push rsi
        push rdx
        push r8
        push r9
        push r10
        lea r11, [lx_calls]
.find:  movzx ecx, word [r11]
        cmp ecx, 0xFFFF
        je .nosys
        cmp eax, ecx
        je .found
        add r11, 10
        jmp .find
.found: call [r11 + 2]
        jmp .back
.nosys:
        mov rax, -38            ; ENOSYS: not here
.back:  pop r10
        pop r9
        pop r8
        pop rdx
        pop rsi
        pop rdi
        popfq                   ; the program's flags, then its next instruction
        ret

%macro LXCALL 2
        dw %1
        dq %2
%endmacro
lx_calls:                       ; the Linux system calls bare needs, and the answers
        LXCALL 0, lx_read
        LXCALL 1, lx_write
        LXCALL 2, lx_enoent     ; open
        LXCALL 3, lx_zero       ; close
        LXCALL 4, lx_enoent     ; stat
        LXCALL 5, lx_ebadf      ; fstat
        LXCALL 6, lx_enoent     ; lstat
        LXCALL 7, lx_poll
        LXCALL 13, lx_zero      ; rt_sigaction
        LXCALL 14, lx_zero      ; rt_sigprocmask
        LXCALL 16, lx_ioctl
        LXCALL 20, lx_writev
        LXCALL 21, lx_enoent    ; access
        LXCALL 39, lx_one       ; getpid
        LXCALL 60, lx_exit
        LXCALL 62, lx_zero      ; kill
        LXCALL 72, lx_zero      ; fcntl
        LXCALL 79, lx_getcwd
        LXCALL 80, lx_chdir
        LXCALL 89, lx_enoent    ; readlink
        LXCALL 102, lx_zero     ; getuid
        LXCALL 104, lx_zero     ; getgid
        LXCALL 109, lx_zero     ; setpgid
        LXCALL 110, lx_zero     ; getppid
        LXCALL 121, lx_one      ; getpgid
        LXCALL 228, lx_clock
        LXCALL 231, lx_exit     ; exit_group
        dw 0xFFFF

lx_zero:
        xor eax, eax
        ret
lx_one: mov eax, 1
        ret
lx_enoent:
        mov rax, -2
        ret
lx_ebadf:
        mov rax, -9
        ret

lx_read:                        ; read(fd, buf, n): fd 0 gets the typed keys
        test edi, edi
        jnz lx_ebadf
        push rbx
        push r12
        mov rbx, rsi
        mov r12, rdx
.wait:  mov eax, [lx_kb_head]
        cmp eax, [lx_kb_tail]
        jne .take
        mov byte [lx_waiting], 1
        call lx_leave
        jmp .wait
.take:  xor edx, edx
.byte:  cmp rdx, r12
        jae .done
        mov eax, [lx_kb_head]
        cmp eax, [lx_kb_tail]
        je .done
        mov cl, [lx_kb + rax]
        mov [rbx + rdx], cl
        inc eax
        and eax, 255
        mov [lx_kb_head], eax
        inc rdx
        jmp .byte
.done:  mov rax, rdx
        pop r12
        pop rbx
        ret

lx_write:                       ; write(fd, buf, n): fd 1 and 2 become TEXT
        lea eax, [edi - 1]
        cmp eax, 1
        ja lx_ebadf
        cmp rdx, 4              ; "where is the cursor?" (ESC [ 6 n): answered here
        jne .text
        cmp dword [rsi], 0x6E365B1B
        je lx_where
.text:  push rdx
        call lx_out
        pop rax
        ret

lx_writev:                      ; writev(fd, iov, count)
        push rbx
        push r12
        push r13
        mov rbx, rsi
        mov r12, rdx
        xor r13d, r13d
.v:     test r12, r12
        jz .done
        mov rsi, [rbx]
        mov rdx, [rbx + 8]
        add r13, rdx
        call lx_out
        add rbx, 16
        dec r12
        jmp .v
.done:  mov rax, r13
        pop r13
        pop r12
        pop rbx
        ret

; lx_out: show rdx bytes from rsi, 100 messages at a time, so the queue never fills.
lx_out: push rbx
        push r12
        mov rbx, rsi
        mov r12, rdx
.part:  test r12, r12
        jz .done
        mov edx, 100 * 24
        cmp r12, rdx
        cmovb rdx, r12
        mov al, [rbx + rdx - 1]
        mov [lx_last], al
        mov rsi, rbx
        add rbx, rdx
        sub r12, rdx
        call print
        call lx_yield
        jmp .part
.done:  pop r12
        pop rbx
        ret

; The answer to "where is the cursor?": column 1 right after a newline, else column 2.
; It goes in with the typed keys, as a terminal's answer would.
lx_where:
        lea rsi, [lx_cpr]
        mov ecx, lx_cpr_len
.b:     mov al, [rsi]
        cmp ecx, 2              ; the column digit
        jne .put
        cmp byte [lx_last], 10
        je .put
        mov al, '2'
.put:   mov edx, [lx_kb_tail]
        mov [lx_kb + rdx], al
        inc edx
        and edx, 255
        mov [lx_kb_tail], edx
        inc rsi
        dec ecx
        jnz .b
        mov eax, 4
        ret

lx_poll:                        ; poll(fds, n, ms): only fd 0 can be ready, when a key waits
        push rbx
        push r12
        push r13
        mov rbx, rdi
        mov r12, rsi
        mov r13d, edx
.again: mov eax, [lx_kb_head]
        cmp eax, [lx_kb_tail]
        jne .ready
        xor eax, eax
        test r13d, r13d         ; no key: a timed poll ends at once (there is no timer)
        jns .done
        mov byte [lx_waiting], 1        ; wait forever: until a key comes
        call lx_leave
        jmp .again
.ready: xor eax, eax
.fd:    test r12, r12
        jz .done
        mov word [rbx + 6], 0
        cmp dword [rbx], 0
        jne .next
        mov word [rbx + 6], 1   ; POLLIN
        inc eax
.next:  add rbx, 8
        dec r12
        jmp .fd
.done:  pop r13
        pop r12
        pop rbx
        ret

lx_ioctl:                       ; ioctl(fd, request, arg): a terminal that says yes
        cmp esi, 0x5401         ; TCGETS
        je .get
        lea eax, [esi - 0x5402] ; TCSETS, TCSETSW, TCSETSF
        cmp eax, 2
        jbe .set
        cmp esi, 0x5413         ; TIOCGWINSZ
        je .size
        cmp esi, 0x540F         ; TIOCGPGRP
        jne lx_zero
        mov dword [rdx], 1
        jmp lx_zero
.get:   mov rdi, rdx
        lea rsi, [lx_termios]
        mov ecx, 60
        rep movsb
        jmp lx_zero
.set:   lea rdi, [lx_termios]
        mov rsi, rdx
        mov ecx, 60
        rep movsb
        jmp lx_zero
.size:  mov ax, [lx_rows]
        mov [rdx], ax
        mov ax, [lx_cols]
        mov [rdx + 2], ax
        mov dword [rdx + 4], 0
        jmp lx_zero

lx_getcwd:                      ; getcwd(buf, size): always /
        mov word [rdi], "/"
        mov eax, 2
        ret

lx_chdir:                       ; chdir(path): / is the only place to go
        cmp word [rdi], "/"
        jne lx_enoent
        jmp lx_zero

lx_clock:                       ; clock_gettime(clock, ts): no clock yet, so 0
        mov qword [rsi], 0
        mov qword [rsi + 8], 0
        jmp lx_zero

lx_exit:                        ; the program has ended; it never runs again
        lea rsi, [lx_ended]
        mov edx, lx_ended_len
        call print
        jmp lx_leave

lx_noroom:      db "linux: no 8 MiB of free memory for the program", 10
lx_noroom_len   equ $ - lx_noroom
lx_ended:       db 10, "[bare has ended]", 10
lx_ended_len    equ $ - lx_ended
lx_cpr:         db 27, "[1;1R"
lx_cpr_len      equ $ - lx_cpr
lx_arg0:        db "bare", 0
lx_env1:        db "HOME=/", 0
lx_env2:        db "PATH=/bin", 0
lx_env3:        db "TERM=xterm-256color", 0
lx_env4:        db "USER=slop", 0
        align 8
lx_stack:       dq 1, lx_arg0, 0, lx_env1, lx_env2, lx_env3, lx_env4, 0, 0, 0
lx_stack_len    equ $ - lx_stack
lx_cols:        dw 80
lx_rows:        dw 24
lx_elf:         incbin "programs/bare"

section .bss
lx_host_rsp:    resq 1
lx_prog_rsp:    resq 1
lx_kb_head:     resd 1
lx_kb_tail:     resd 1
lx_kb:          resb 256
lx_waiting:     resb 1          ; the program waits for a key
lx_ready:       resb 1          ; a RESUME should run the program
lx_last:        resb 1          ; the last byte the program wrote
lx_termios:     resb 60
section .text
