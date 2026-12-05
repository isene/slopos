; linux: runs Linux programs as if SlopOS were Linux, starting with bare (the CHasm
; shell). A program gets 8 MiB at its own addresses (0x400000 and up) and runs until
; it waits for a key; its system calls land here. The files are built into SlopOS
; and can only be read. One program may start one other at a time: fork copies the
; 8 MiB, the copy runs to its end, then the first program goes on.
LX_VIRT  equ 0x400000           ; where a program lives
LX_SIZE  equ 8 << 20
LX_TOP   equ LX_VIRT + LX_SIZE - 0x1000     ; its stack starts here and grows down
LX_STACK equ 1 << 20            ; room kept for the stack: a program must end below it
LX_FDS   equ 16                 ; open files a program may have
LX_ARGS  equ 4096               ; room for the words and settings execve passes on
DIR      equ 0x41ED             ; file modes: a folder, a program, a text
EXE      equ 0x81ED
TXT      equ 0x81A4

; Show physical memory rax at LX_VIRT. Uses no stack, since the stack is in there.
%macro LXMAP 0
        or rax, 0x83
        lea rdi, [pd_low + (LX_VIRT >> 21) * 8]
        mov ecx, LX_SIZE >> 21
%%m:    mov [rdi], rax
        add rdi, 8
        add rax, 0x200000
        dec ecx
        jnz %%m
        mov rax, cr3
        mov cr3, rax
%endmacro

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
        lea rsi, [mm_buf]       ; find 16 MiB of free memory on a 2 MiB boundary,
        mov rcx, [mm_size]      ; above the addresses programs use
        add rcx, rsi
.mm:    cmp rsi, rcx
        jae .noroom
        cmp dword [rsi], 7
        jne .mmnext
        mov rax, [rsi + 8]
        mov rdx, [rsi + 24]
        shl rdx, 12
        add rdx, rax
        mov r8d, LX_VIRT + LX_SIZE
        cmp rax, r8
        cmovb rax, r8
        add rax, 0x1FFFFF
        and rax, -0x200000
        lea r8, [rax + 2 * LX_SIZE]
        cmp r8, rdx
        jbe .room
.mmnext:
        add rsi, [mm_dsize]
        jmp .mm
.room:  mov [lx_phys], rax      ; the program's half, then the half fork copies into
        LXMAP
        mov word [lx_cwd], "/"
        lea rsi, [lx_boot]      ; start bare
        lea rdi, [lx_args]
        mov ecx, lx_boot_len
        rep movsb
        mov [lx_args_end], rdi
        lea rdi, [lx_boot + 8]
        call lx_find
        mov rsi, rax
        call lx_load
        sub rdx, 56             ; a frame for lx_enter that "returns" to its start
        mov [rdx + 48], rax
        mov [lx_prog_rsp], rdx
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
        mov byte [lx_last], 10  ; the cursor starts at the left edge
        mov byte [lx_ready], 1  ; start it once the screen has told us its size
        mov edi, RESUME
        xor esi, esi
        jmp send
.noroom:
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
lx_calls:                       ; the Linux system calls answered here
        LXCALL 0, lx_read
        LXCALL 1, lx_write
        LXCALL 2, lx_open
        LXCALL 3, lx_close
        LXCALL 4, lx_stat
        LXCALL 5, lx_fstat
        LXCALL 6, lx_stat       ; lstat: there are no links
        LXCALL 7, lx_poll
        LXCALL 8, lx_lseek
        LXCALL 9, lx_mmap
        LXCALL 11, lx_zero      ; munmap
        LXCALL 13, lx_zero      ; rt_sigaction
        LXCALL 14, lx_zero      ; rt_sigprocmask
        LXCALL 16, lx_ioctl
        LXCALL 20, lx_writev
        LXCALL 21, lx_access
        LXCALL 33, lx_dup2
        LXCALL 39, lx_getpid
        LXCALL 57, lx_fork
        LXCALL 59, lx_execve
        LXCALL 60, lx_exit
        LXCALL 61, lx_wait4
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
        LXCALL 217, lx_getdents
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
lx_enotdir:
        mov rax, -20
        ret
lx_einval:
        mov rax, -22
        ret

; ---- Files ----

; lx_find: rdi = a path. rax = its entry in lx_files, or 0. The whole path, from the
; folder the program is in and with . and .. taken out, is left in lx_pbuf.
lx_find:
        push rbx
        mov rsi, rdi
        lea rbx, [lx_pbuf]      ; rbx: where the path built so far ends
        cmp byte [rsi], '/'
        je .part
        lea rdi, [lx_cwd]       ; a path not starting with / starts from the folder
        cmp word [rdi], "/"
        je .part
.cwd:   mov al, [rdi]
        test al, al
        jz .part
        mov [rbx], al
        inc rbx
        inc rdi
        jmp .cwd
.part:  cmp byte [rsi], '/'     ; skip slashes
        jne .word
        inc rsi
        jmp .part
.word:  cmp byte [rsi], 0
        je .whole
        xor ecx, ecx            ; ecx = the length of this part
.len:   mov al, [rsi + rcx]
        test al, al
        jz .got
        cmp al, '/'
        je .got
        inc ecx
        jmp .len
.got:   cmp ecx, 1              ; "." stays here
        jne .dots
        cmp byte [rsi], '.'
        je .skip
.dots:  cmp ecx, 2              ; ".." goes up one
        jne .add
        cmp word [rsi], ".."
        jne .add
        lea rax, [lx_pbuf]
.up:    cmp rbx, rax
        je .skip
        dec rbx
        cmp byte [rbx], '/'
        jne .up
.skip:  add rsi, rcx
        jmp .part
.add:   lea rax, [rbx + rcx + 2]
        lea rdx, [lx_pbuf + 256]
        cmp rax, rdx
        ja .none                ; too long
        mov byte [rbx], '/'
        lea rdi, [rbx + 1]
        rep movsb
        mov rbx, rdi
        jmp .part
.whole: lea rax, [lx_pbuf]
        cmp rbx, rax
        jne .end
        mov byte [rbx], '/'     ; nothing left: the top folder
        inc rbx
.end:   mov byte [rbx], 0
        lea rbx, [lx_files]
.look:  cmp qword [rbx], 0
        je .none
        lea rsi, [lx_pbuf]
        lea rdi, [rbx + 24]
.cmp:   mov al, [rsi]
        cmp al, [rdi]
        jne .next
        inc rsi
        inc rdi
        test al, al
        jnz .cmp
        mov rax, rbx
        pop rbx
        ret
.next:  add rbx, [rbx]
        jmp .look
.none:  xor eax, eax
        pop rbx
        ret

; lx_fdent: edi = an fd. rax = the file open on it, 0 for the terminal or a bad fd.
lx_fdent:
        xor eax, eax
        cmp edi, LX_FDS
        jae .r
        mov eax, edi
        mov rax, [lx_fd_file + rax * 8]
.r:     ret

lx_open:                        ; open(path, flags): for reading only
        test esi, 0x243         ; O_WRONLY, O_RDWR, O_CREAT, O_TRUNC
        jnz .rofs
        push rsi
        call lx_find
        pop rsi
        test rax, rax
        jz lx_enoent
        test esi, 0x10000       ; O_DIRECTORY
        jz .free
        cmp dword [rax + 16], DIR
        jne lx_enotdir
.free:  mov ecx, 3
.f:     cmp qword [lx_fd_file + rcx * 8], 0
        je .take
        inc ecx
        cmp ecx, LX_FDS
        jb .f
        mov rax, -24            ; EMFILE
        ret
.take:  mov [lx_fd_file + rcx * 8], rax
        mov qword [lx_fd_pos + rcx * 8], 0
        mov eax, ecx
        ret
.rofs:  mov rax, -30            ; EROFS: nothing can be written
        ret

lx_close:                       ; close(fd): fd 0 to 2 go back to the terminal
        cmp edi, LX_FDS
        jae lx_ebadf
        mov eax, edi
        mov qword [lx_fd_file + rax * 8], 0
        xor eax, eax
        ret

lx_dup2:                        ; dup2(old, new)
        cmp edi, LX_FDS
        jae lx_ebadf
        cmp esi, LX_FDS
        jae lx_ebadf
        mov eax, edi
        mov ecx, esi
        mov rdx, [lx_fd_file + rax * 8]
        mov [lx_fd_file + rcx * 8], rdx
        mov rdx, [lx_fd_pos + rax * 8]
        mov [lx_fd_pos + rcx * 8], rdx
        mov eax, esi
        ret

lx_stat:                        ; stat(path, buf)
        push rsi
        call lx_find
        pop rsi
        test rax, rax
        jz lx_enoent
        jmp lx_fill
lx_fstat:                       ; fstat(fd, buf)
        cmp edi, LX_FDS
        jae lx_ebadf
        call lx_fdent
lx_fill:                        ; rax = the entry (0: the terminal), rsi = struct stat
        mov rdx, rax
        mov rdi, rsi
        mov ecx, 144 / 8
        xor eax, eax
        rep stosq
        mov qword [rsi + 16], 1         ; links
        mov qword [rsi + 56], 4096      ; block size
        mov eax, 0x2190                 ; the terminal: a character device
        test rdx, rdx
        jz .mode
        mov [rsi + 8], rdx              ; the inode number: where the entry is
        mov rax, [rdx + 8]
        mov [rsi + 48], rax             ; size
        add rax, 511
        shr rax, 9
        mov [rsi + 64], rax             ; 512-byte blocks
        mov eax, [rdx + 16]
.mode:  mov [rsi + 24], eax
        xor eax, eax
        ret

lx_access:                      ; access(path, mode)
        push rsi
        call lx_find
        pop rsi
        test rax, rax
        jz lx_enoent
        test esi, 1             ; X_OK: may it run?
        jz lx_zero
        test dword [rax + 16], 0x49
        jnz lx_zero
        mov rax, -13            ; EACCES
        ret

lx_lseek:                       ; lseek(fd, offset, whence)
        call lx_fdent
        test rax, rax
        jz .pipe
        mov ecx, edi
        cmp edx, 1
        jb .set
        je .cur
        cmp edx, 2
        jne lx_einval
        add rsi, [rax + 8]
        jmp .set
.cur:   add rsi, [lx_fd_pos + rcx * 8]
.set:   test rsi, rsi
        js lx_einval
        mov [lx_fd_pos + rcx * 8], rsi
        mov rax, rsi
        ret
.pipe:  mov rax, -29            ; ESPIPE: the terminal has no place to seek to
        ret

lx_mmap:                        ; mmap: pages below the stack, a file copied in
        xor r11d, r11d          ; r11 = the file, 0 for plain memory
        test r10d, 0x20         ; MAP_ANONYMOUS
        jnz .room
        mov edi, r8d
        call lx_fdent
        test rax, rax
        jz lx_ebadf
        mov r11, rax
.room:  lea rax, [rsi + 0xFFF]
        and rax, -0x1000        ; whole pages
        mov rdi, [lx_mtop]
        sub rdi, rax
        jb .no
        cmp rdi, [lx_pend]
        jb .no                  ; it would run into the program
        mov [lx_mtop], rdi
        test r11, r11
        jz .done                ; never handed out before, so still zero
        mov rcx, [r11 + 8]
        sub rcx, r9             ; what the file has past the offset
        jbe .done
        cmp rcx, rsi
        cmova rcx, rsi
        mov eax, [r11 + 20]
        lea rsi, [r11 + rax]
        add rsi, r9
        push rdi
        rep movsb
        pop rax
        ret
.done:  mov rax, rdi
        ret
.no:    mov rax, -12            ; ENOMEM
        ret

lx_read:                        ; read(fd, buf, n): a file, or the typed keys
        call lx_fdent
        test rax, rax
        jnz .file
        cmp edi, 2
        ja lx_ebadf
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
.file:  cmp dword [rax + 16], DIR
        je .dir
        mov ecx, edi
        mov r8, [lx_fd_pos + rcx * 8]
        mov r9, [rax + 8]
        sub r9, r8              ; what is left to read
        jle lx_zero
        cmp rdx, r9
        cmova rdx, r9
        add [lx_fd_pos + rcx * 8], rdx
        mov ecx, [rax + 20]
        add rax, rcx
        add rax, r8
        mov rdi, rsi
        mov rsi, rax
        mov rcx, rdx
        mov rax, rdx
        rep movsb
        ret
.dir:   mov rax, -21            ; EISDIR
        ret

; getdents64(fd, buf, n): the folder's entries. The fd's place counts entries of
; lx_files already looked at.
lx_getdents:
        call lx_fdent
        test rax, rax
        jz lx_ebadf
        cmp dword [rax + 16], DIR
        jne lx_enotdir
        push rbx
        push rbp
        push r12
        push r13
        push r14
        push r15
        mov r12, rax            ; the folder
        mov r13, rsi            ; where the next record goes
        lea r14, [rsi + rdx]    ; the end of the buffer
        mov r15d, edi
        mov r9, rsi             ; where the buffer starts
        xor r8d, r8d            ; the folder's path length, 0 for /
        cmp word [r12 + 24], "/"
        je .start
.dl:    cmp byte [r12 + 24 + r8], 0
        je .start
        inc r8d
        jmp .dl
.start: xor ebx, ebx            ; the entry's number
        lea rbp, [lx_files]
.walk:  cmp qword [rbp], 0
        je .end
        cmp rbx, [lx_fd_pos + r15 * 8]
        jb .skip
        xor ecx, ecx            ; is it in the folder? the folder's path, then /
.pre:   cmp ecx, r8d
        je .slash
        mov al, [r12 + 24 + rcx]
        cmp al, [rbp + 24 + rcx]
        jne .skip
        inc ecx
        jmp .pre
.slash: cmp byte [rbp + 24 + rcx], '/'
        jne .skip
        lea rsi, [rbp + 25 + rcx]       ; its name in the folder
        xor edx, edx
.nm:    mov al, [rsi + rdx]
        test al, al
        jz .fits
        cmp al, '/'
        je .skip                ; deeper down
        inc edx
        jmp .nm
.fits:  test edx, edx
        jz .skip                ; the folder itself
        lea eax, [edx + 20 + 7] ; the record: 19 bytes, the name, a 0, up to 8
        and eax, -8
        lea rdi, [r13 + rax]
        cmp rdi, r14
        ja .full
        mov [r13], rbp          ; d_ino
        lea rdi, [rbx + 1]
        mov [r13 + 8], rdi      ; d_off
        mov [r13 + 16], ax      ; d_reclen
        mov byte [r13 + 18], 8  ; DT_REG
        cmp dword [rbp + 16], DIR
        jne .name
        mov byte [r13 + 18], 4  ; DT_DIR
.name:  lea rdi, [r13 + 19]
        lea ecx, [edx + 1]
        rep movsb
        add r13, rax
.skip:  inc rbx
        add rbp, [rbp]
        jmp .walk
.full:  cmp r13, r9
        jne .end
        mov rax, -22            ; EINVAL: not even one name fits
        jmp .out
.end:   mov [lx_fd_pos + r15 * 8], rbx
        mov rax, r13
        sub rax, r9
.out:   pop r15
        pop r14
        pop r13
        pop r12
        pop rbp
        pop rbx
        ret

; ---- Programs ----

lx_getpid:                      ; getpid: 1, and 2 for a child
        movzx eax, byte [lx_child]
        inc eax
        ret

lx_fork:                        ; fork: copy the program; the copy (the child) runs first
        cmp byte [lx_child], 0
        jne .busy
        push rbx
        push rbp
        push r12
        push r13
        push r14
        push r15
        mov [lx_parent_rsp], rsp
        lea rsi, [lx_state]     ; keep the parent's open files and folder
        lea rdi, [lx_saved]
        mov ecx, lx_state_len
        rep movsb
        mov esi, LX_VIRT        ; its memory, into the second half
        mov rdi, [lx_phys]
        add rdi, LX_SIZE
        mov ecx, LX_SIZE / 8
        rep movsq
        mov rax, [lx_phys]
        add rax, LX_SIZE
        LXMAP
        mov byte [lx_child], 1
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbp
        pop rbx
        xor eax, eax            ; 0: this is the child
        ret
.busy:  mov rax, -11            ; EAGAIN: one child at a time
        ret

lx_wait4:                       ; wait4(pid, status): the child has already ended
        cmp byte [lx_child_done], 0
        je .none
        mov byte [lx_child_done], 0
        test rsi, rsi
        jz .r
        mov eax, [lx_status]
        mov [rsi], eax
.r:     mov eax, 2
        ret
.none:  mov rax, -10            ; ECHILD
        ret

lx_exit:                        ; exit: the program has ended
        cmp byte [lx_child], 0
        jne .child
        lea rsi, [lx_ended]
        mov edx, lx_ended_len
        call print
        jmp lx_leave            ; nothing runs it again
.child: movzx edi, dil          ; a child: keep its exit code for wait4
        shl edi, 8
        mov [lx_status], edi
        mov byte [lx_child], 0
        mov byte [lx_child_done], 1
        lea rsi, [lx_saved]     ; the parent's open files and folder back
        lea rdi, [lx_state]
        mov ecx, lx_state_len
        rep movsb
        cli                     ; the parent's memory back, then its stack
        mov rax, [lx_phys]
        LXMAP
        mov rsp, [lx_parent_rsp]
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbp
        pop rbx
        mov eax, 2              ; to the parent, fork returns the child's number
        ret

lx_execve:                      ; execve(path, words, settings): replace the program
        push rsi
        push rdx
        call lx_find
        pop rdx
        pop rsi
        test rax, rax
        jz lx_enoent
        push rax
        mov rdi, rax
        call lx_check
        test rax, rax
        jnz .fail
        call lx_gather
        test rax, rax
        jnz .fail
        pop rsi                 ; from here on the old program is gone
        lea rsp, [lx_kstack_top]
        call lx_load
        mov rsp, rdx
        xor edx, edx            ; Linux starts a program with rdx = 0
        push 0x202              ; and interrupts on
        popfq
        jmp rax
.fail:  pop rcx
        ret

; lx_check: rdi = a file's entry. rax = 0 if it is a program that fits here, else the
; error. Keeps rsi and rdx.
lx_check:
        test dword [rdi + 16], 0x49     ; may it run?
        jz .acc
        mov eax, [rdi + 20]
        add rax, rdi            ; the file
        cmp dword [rax], 0x464C457F     ; 0x7F "ELF"
        jne .no
        cmp word [rax + 16], 2  ; a program with fixed addresses
        jne .no
        cmp word [rax + 18], 0x3E       ; for x86-64
        jne .no
        mov r8, [rax + 32]
        add r8, rax             ; its pieces
        movzx ecx, word [rax + 56]
.ph:    test ecx, ecx
        jz .ok
        cmp dword [r8], 3       ; it wants a loader for shared libraries: none here
        je .no
        cmp dword [r8], 1
        jne .next
        mov r9, [r8 + 16]
        cmp r9, LX_VIRT
        jb .no
        add r9, [r8 + 40]
        cmp r9, LX_TOP - LX_STACK
        ja .no
.next:  movzx r9d, word [rax + 54]
        add r8, r9
        dec ecx
        jmp .ph
.ok:    xor eax, eax
        ret
.acc:   mov rax, -13            ; EACCES
        ret
.no:    mov rax, -8             ; ENOEXEC
        ret

; lx_gather: copy the words (rsi) and settings (rdx) passed to execve into lx_args,
; before the memory they are in is replaced. rax = 0, or -7 (E2BIG) if they do not fit.
lx_gather:
        lea rdi, [lx_args + 8]
        lea r9, [lx_args + LX_ARGS]
        mov r10, rsi
        call .list
        jc .big
        mov [lx_args], ecx
        mov r10, rdx
        call .list
        jc .big
        mov [lx_args + 4], ecx
        mov [lx_args_end], rdi
        xor eax, eax
        ret
.big:   mov rax, -7
        ret
.list:  xor ecx, ecx            ; r10 = strings, ended by a 0 pointer; ecx = how many
        test r10, r10
        jz .done
.item:  mov r8, [r10 + rcx * 8]
        test r8, r8
        jz .done
.ch:    cmp rdi, r9
        jae .full
        mov al, [r8]
        mov [rdi], al
        inc r8
        inc rdi
        test al, al
        jnz .ch
        inc ecx
        jmp .item
.done:  clc
        ret
.full:  stc
        ret

; lx_load: rsi = a checked program's entry. Put it in place in zeroed memory, with
; the words and settings from lx_args on its stack. rax = where it starts, rdx = its
; stack pointer.
lx_load:
        push rbx
        push r12
        push r13
        mov eax, [rsi + 20]
        lea rbx, [rsi + rax]    ; the ELF file
        mov edi, LX_VIRT        ; Linux hands a program zeroed memory
        mov ecx, LX_SIZE / 8
        xor eax, eax
        rep stosq
        mov qword [lx_mtop], LX_TOP - LX_STACK
        mov qword [lx_pend], LX_VIRT
        mov r12, [rbx + 32]     ; copy each loadable piece into place
        add r12, rbx
        movzx r13d, word [rbx + 56]
.ph:    test r13d, r13d
        jz .stack
        cmp dword [r12], 1
        jne .next
        mov rdi, [r12 + 16]
        mov rax, [r12 + 40]
        add rax, rdi            ; where the piece ends
        cmp rax, [lx_pend]
        jbe .copy
        mov [lx_pend], rax
.copy:
        mov rsi, [r12 + 8]
        add rsi, rbx
        mov rcx, [r12 + 32]
        rep movsb
.next:  movzx eax, word [rbx + 54]
        add r12, rax
        dec r13d
        jmp .ph
.stack: lea rsi, [lx_args + 8]  ; the strings go at the top of the stack
        mov rcx, [lx_args_end]
        sub rcx, rsi
        mov edx, LX_TOP
        sub rdx, rcx
        and rdx, -16
        mov rdi, rdx
        rep movsb
        mov r8, rdx             ; r8 = the strings
        mov eax, [lx_args]
        mov ecx, [lx_args + 4]
        lea r9, [rax + rcx + 5] ; argc, the words, 0, the settings, 0, an empty auxv
        shl r9, 3
        sub rdx, r9
        and rdx, -16            ; the stack pointer, at argc
        mov rdi, rdx
        stosq
        mov rsi, r8
        mov r9d, eax
        call .ptrs
        mov r9d, [lx_args + 4]
        call .ptrs
        xor eax, eax            ; auxv ends at once: AT_NULL
        stosq
        stosq
        mov rax, [rbx + 24]
        pop r13
        pop r12
        pop rbx
        ret
.ptrs:  test r9d, r9d           ; a pointer to each of r9d strings from rsi, then 0
        jz .end
        mov [rdi], rsi
        add rdi, 8
.skip:  lodsb
        test al, al
        jnz .skip
        dec r9d
        jmp .ptrs
.end:   mov qword [rdi], 0
        add rdi, 8
        ret

; ---- The terminal ----

lx_write:                       ; write(fd, buf, n): the terminal; files are read only
        call lx_fdent
        test rax, rax
        jnz lx_ebadf
        cmp edi, 2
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
        call lx_fdent
        test rax, rax
        jnz lx_ebadf
        cmp edi, 2
        ja lx_ebadf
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
        call lx_fdent
        test rax, rax
        jz .tty
        mov rax, -25            ; ENOTTY: a file
        ret
.tty:   cmp esi, 0x5401         ; TCGETS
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

lx_getcwd:                      ; getcwd(buf, size)
        xor ecx, ecx
.n:     inc ecx
        cmp byte [lx_cwd + rcx - 1], 0
        jne .n                  ; ecx = the length, with the 0
        cmp rsi, rcx
        jb .small
        mov rax, rcx
        lea rsi, [lx_cwd]
        rep movsb
        ret
.small: mov rax, -34            ; ERANGE
        ret

lx_chdir:                       ; chdir(path)
        call lx_find
        test rax, rax
        jz lx_enoent
        cmp dword [rax + 16], DIR
        jne lx_enotdir
        lea rsi, [lx_pbuf]      ; lx_find left the whole path there
        lea rdi, [lx_cwd]
        mov ecx, 256
        rep movsb
        xor eax, eax
        ret

lx_clock:                       ; clock_gettime(clock, ts): no clock yet, so 0
        mov qword [rsi], 0
        mov qword [rsi + 8], 0
        jmp lx_zero

lx_noroom:      db "linux: no 16 MiB of free memory for programs", 10
lx_noroom_len   equ $ - lx_noroom
lx_ended:       db 10, "[bare has ended]", 10
lx_ended_len    equ $ - lx_ended
lx_cpr:         db 27, "[1;1R"
lx_cpr_len      equ $ - lx_cpr
lx_boot:        dd 1, 4                 ; bare's words and settings, as lx_args holds them
                db "/bin/bare", 0
                db "HOME=/", 0, "PATH=/bin", 0, "TERM=xterm-256color", 0, "USER=slop", 0
lx_boot_len     equ $ - lx_boot
lx_cols:        dw 80
lx_rows:        dw 24

; The files, built in. An entry: dq the distance to the next entry, dq its size,
; dd its mode, dd where its data starts, then its path and a 0.
%macro LXF 2-3                  ; mode, path [, the file in this repo]
%%e:    dq %%next - %%e
        dq %%end - %%data
        dd %1
        dd %%data - %%e
        db %2, 0
%%data:
  %if %0 = 3
        incbin %3
  %endif
%%end:  align 8, db 0
%%next:
%endmacro
lx_files:
        LXF DIR, "/"
        LXF DIR, "/bin"
        LXF EXE, "/bin/bare", "programs/bare"
        LXF EXE, "/bin/show", "programs/show"
        LXF TXT, "/README.md", "README.md"
        dq 0

section .bss
lx_host_rsp:    resq 1
lx_prog_rsp:    resq 1
lx_parent_rsp:  resq 1
lx_phys:        resq 1          ; the program's memory; the half fork copies into follows
lx_args_end:    resq 1
lx_kb_head:     resd 1
lx_kb_tail:     resd 1
lx_status:      resd 1          ; how the child ended, for wait4
lx_kb:          resb 256
lx_waiting:     resb 1          ; the program waits for a key
lx_ready:       resb 1          ; a RESUME should run the program
lx_last:        resb 1          ; the last byte the program wrote
lx_child:       resb 1          ; a child runs
lx_child_done:  resb 1          ; a child has ended, and wait4 has not said so yet
lx_termios:     resb 60
lx_pbuf:        resb 256        ; a whole path, made by lx_find
        alignb 8
lx_state:                       ; what fork keeps for the parent:
lx_fd_file:     resq LX_FDS     ; the file open on each fd, 0 for the terminal
lx_fd_pos:      resq LX_FDS     ; how far it has been read
lx_cwd:         resb 256        ; the folder the program is in
lx_mtop:        resq 1          ; mmap hands out pages below this, down to lx_pend
lx_pend:        resq 1          ; where the program ends
lx_state_len    equ $ - lx_state
lx_saved:       resb lx_state_len
lx_args:        resb LX_ARGS    ; dd words, dd settings, then the strings
                resb 4096       ; a stack for execve while it replaces the program
lx_kstack_top:
section .text
