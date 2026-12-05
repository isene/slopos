; screen: draws TEXT on the screen UEFI handed over, in the 8x13 font.
; Each font pixel is a square, sized so that about 40 lines fit.
SC_COLS equ 256                 ; the most text the screen keeps
SC_ROWS equ 128
SC_INK  equ 0xF2E8CF            ; colours as 0xRRGGBB
SC_PAPER equ 0x1B2340

screen:
        cmp qword [fb_base], 0
        je .done                ; no screen
        mov eax, [rdi]
        cmp eax, TEXT
        je .text
        cmp eax, CLEAR
        je screen_clear
        cmp eax, START
        jne .done
        mov eax, [fb_h]
        xor edx, edx
        mov ecx, 13 * 40
        div ecx
        test eax, eax
        jnz .s
        inc eax
.s:     mov [sc_scale], eax
        lea ecx, [eax * 8]      ; a cell's width
        mov eax, [fb_w]
        xor edx, edx
        div ecx
        mov ecx, SC_COLS
        cmp eax, ecx
        cmova eax, ecx
        mov [sc_cols], eax
        imul ecx, [sc_scale], 13
        mov eax, [fb_h]
        xor edx, edx
        div ecx
        mov ecx, SC_ROWS
        cmp eax, ecx
        cmova eax, ecx
        mov [sc_rows], eax
        mov eax, SC_INK
        mov ecx, SC_PAPER
        cmp dword [fb_fmt], 0
        jne .col
        bswap eax               ; this screen wants red in the low byte
        shr eax, 8
        bswap ecx
        shr ecx, 8
.col:   mov [sc_ink], eax
        mov [sc_paper], ecx
        jmp screen_clear
.text:  push rbx
        push r12
        lea rbx, [rdi + 8]
        mov r12d, [rdi + 4]
        mov r8d, [sc_ink]       ; hide the cursor
        mov r9d, [sc_paper]
        call screen_here
.ch:    movzx eax, byte [rbx]
        inc rbx
        call screen_put
        dec r12d
        jnz .ch
        pop r12
        pop rbx
        jmp screen_cursor
.done:  ret

; Wipe everything, cursor to the top left.
screen_clear:
        mov eax, [sc_rows]
        imul eax, [sc_cols]
        mov ecx, eax
        lea rdi, [sc_text]
        mov al, ' '
        rep stosb
        mov dword [sc_col], 0
        mov dword [sc_row], 0
        mov ecx, [fb_pitch]
        imul ecx, [fb_h]
        mov rdi, [fb_base]
        mov eax, [sc_paper]
        rep stosd
screen_cursor:                  ; the cursor: the cell under it in reverse
        mov r8d, [sc_paper]
        mov r9d, [sc_ink]
screen_here:                    ; draw the cell under the cursor
        mov edi, [sc_col]
        mov esi, [sc_row]
        jmp screen_cell

; Write character al at the cursor and move on.
screen_put:
        cmp al, 10
        je .nl
        cmp al, 13
        je .cr
        cmp al, 8
        je .bs
        mov edi, [sc_col]
        mov esi, [sc_row]
        mov ecx, esi
        imul ecx, [sc_cols]
        add ecx, edi
        mov [sc_text + rcx], al
        mov r8d, [sc_ink]
        mov r9d, [sc_paper]
        call screen_cell
        mov eax, [sc_col]
        inc eax
        mov [sc_col], eax
        cmp eax, [sc_cols]
        jb .ret
.nl:    mov dword [sc_col], 0
        mov eax, [sc_row]
        inc eax
        cmp eax, [sc_rows]
        jae screen_scroll
        mov [sc_row], eax
        ret
.cr:    mov dword [sc_col], 0
        ret
.bs:    cmp dword [sc_col], 0
        je .ret
        dec dword [sc_col]
.ret:   ret

; Move all text up one line and draw it again.
screen_scroll:
        mov ecx, [sc_rows]
        dec ecx
        imul ecx, [sc_cols]
        lea rdi, [sc_text]
        mov esi, [sc_cols]
        lea rsi, [sc_text + rsi]
        rep movsb
        mov ecx, [sc_cols]
        mov al, ' '
        rep stosb
        push rbx
        push r12
        xor r12d, r12d
.r:     xor ebx, ebx
.c:     mov edi, ebx
        mov esi, r12d
        mov r8d, [sc_ink]
        mov r9d, [sc_paper]
        call screen_cell
        inc ebx
        cmp ebx, [sc_cols]
        jb .c
        inc r12d
        cmp r12d, [sc_rows]
        jb .r
        pop r12
        pop rbx
        ret

; Draw the character at column edi, row esi, in ink r8d on paper r9d.
screen_cell:
        push rbx
        push r12
        push r13
        push r14
        push r15
        mov eax, esi
        imul eax, [sc_cols]
        add eax, edi
        movzx eax, byte [sc_text + rax]
        sub eax, 32
        cmp eax, 95
        jb .g
        xor eax, eax            ; not printable: a blank
.g:     imul eax, 13
        lea rbx, [font + rax]   ; the glyph's 13 rows
        mov r12d, [sc_scale]
        imul eax, esi, 13
        imul eax, r12d
        imul eax, [fb_pitch]
        mov ecx, edi
        shl ecx, 3
        imul ecx, r12d
        add eax, ecx
        mov r13, [fb_base]
        lea r13, [r13 + rax * 4] ; the cell's top left pixel
        mov r14d, 13
.row:   movzx r15d, byte [rbx]  ; leftmost pixel in bit 7
        mov r10d, r12d
.line:  mov rdi, r13
        mov edx, 0x80
.bit:   mov eax, r9d
        test r15d, edx
        cmovnz eax, r8d
        mov ecx, r12d
        rep stosd
        shr edx, 1
        jnz .bit
        mov eax, [fb_pitch]
        lea r13, [r13 + rax * 4]
        dec r10d
        jnz .line
        inc rbx
        dec r14d
        jnz .row
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret

section .bss
sc_scale:       resd 1
sc_cols:        resd 1
sc_rows:        resd 1
sc_col:         resd 1
sc_row:         resd 1
sc_ink:         resd 1
sc_paper:       resd 1
sc_text:        resb SC_COLS * SC_ROWS
section .text
