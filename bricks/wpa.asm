; wpa: the sums WPA2 needs to join a network by password, for the wifi brick, which
; includes this file. SHA-1 and HMAC-SHA1 (FIPS 180-4, RFC 2104), the PMK from the
; password and the network's name (PBKDF2, 4096 rounds), the PTK from the PMK, both
; addresses and both nonces (802.11's PRF), and AES-128 key unwrap (RFC 3394) for the
; group key. General registers only: a TICK may stop any program, and its SSE state
; stays as it was. Each routine keeps rbx, rbp and r12 to r15.

; wpa_blk: SHA-1's step: mix the 64 bytes at rsi into the five words at rdi.
; Changes rax rcx rdx r8-r11.
wpa_blk:
        push r12
        xor ecx, ecx
.ld:    mov eax, [rsi + rcx * 4]        ; the block's 16 words, big endian,
        bswap eax
        mov [wpa_w + rcx * 4], eax
        inc ecx
        cmp ecx, 16
        jb .ld
.ex:    mov eax, [wpa_w + rcx * 4 - 12] ; and 64 more from them
        xor eax, [wpa_w + rcx * 4 - 32]
        xor eax, [wpa_w + rcx * 4 - 56]
        xor eax, [wpa_w + rcx * 4 - 64]
        rol eax, 1
        mov [wpa_w + rcx * 4], eax
        inc ecx
        cmp ecx, 80
        jb .ex
        mov r8d, [rdi]                  ; a
        mov r9d, [rdi + 4]              ; b
        mov r10d, [rdi + 8]             ; c
        mov r11d, [rdi + 12]            ; d
        mov r12d, [rdi + 16]            ; e
        xor ecx, ecx
.rnd:   cmp ecx, 20
        jae .r2
        mov eax, r10d                   ; rounds 0-19: d ^ (b & (c ^ d))
        xor eax, r11d
        and eax, r9d
        xor eax, r11d
        mov edx, 0x5A827999
        jmp .mix
.r2:    cmp ecx, 40
        jae .r3
        mov eax, r9d                    ; 20-39: b ^ c ^ d
        xor eax, r10d
        xor eax, r11d
        mov edx, 0x6ED9EBA1
        jmp .mix
.r3:    cmp ecx, 60
        jae .r4
        mov eax, r9d                    ; 40-59: the majority of b, c and d
        or eax, r10d
        and eax, r11d
        mov edx, r9d
        and edx, r10d
        or eax, edx
        mov edx, 0x8F1BBCDC
        jmp .mix
.r4:    mov eax, r9d                    ; 60-79: b ^ c ^ d
        xor eax, r10d
        xor eax, r11d
        mov edx, 0xCA62C1D6
.mix:   add eax, edx
        add eax, r12d
        add eax, [wpa_w + rcx * 4]
        mov edx, r8d
        rol edx, 5
        add eax, edx
        mov r12d, r11d                  ; e = d, d = c, c = b turned 30, b = a
        mov r11d, r10d
        mov r10d, r9d
        rol r10d, 30
        mov r9d, r8d
        mov r8d, eax
        inc ecx
        cmp ecx, 80
        jb .rnd
        add [rdi], r8d
        add [rdi + 4], r9d
        add [rdi + 8], r10d
        add [rdi + 12], r11d
        add [rdi + 16], r12d
        pop r12
        ret

; wpa_h0: SHA-1's five starting words at rdi.
wpa_h0: mov dword [rdi], 0x67452301
        mov dword [rdi + 4], 0xEFCDAB89
        mov dword [rdi + 8], 0x98BADCFE
        mov dword [rdi + 12], 0x10325476
        mov dword [rdi + 16], 0xC3D2E1F0
        ret

; wpa_fin: end a SHA-1 whose five words at rdi have taken one 64-byte block, as both
; halves of an HMAC have: add the rcx bytes at rsi, pad, and leave the 20-byte digest
; at rdi. Changes rax rcx rdx rsi r8-r11.
wpa_fin:
        push rbx
        lea rbx, [rcx + 64]             ; the whole length, for the padding
        cld
.full:  cmp rcx, 64
        jb .tail
        push rcx
        call wpa_blk
        pop rcx
        add rsi, 64
        sub rcx, 64
        jmp .full
.tail:  push rdi
        lea rdi, [wpa_pad]
        mov edx, ecx
        rep movsb
        mov al, 0x80
        stosb
        lea ecx, [rdx + 1]
        neg ecx
        add ecx, 128
        xor eax, eax
        rep stosb
        pop rdi
        shl rbx, 3                      ; the length in bits, big endian, ends the
        bswap rbx                       ; last block
        lea rsi, [wpa_pad]
        cmp edx, 56
        jb .one
        call wpa_blk                    ; no room for it in this block: one more
        add rsi, 64
.one:   mov [rsi + 56], rbx
        call wpa_blk
        xor ecx, ecx
.out:   mov eax, [rdi + rcx * 4]
        bswap eax
        mov [rdi + rcx * 4], eax
        inc ecx
        cmp ecx, 5
        jb .out
        pop rbx
        ret

; wpa_hkey: set up the HMAC at rdi (40 bytes: the inner half's five words, then the
; outer's) for the key at rsi, ecx bytes (at most 64).
; Changes rax rcx rdx rsi r8-r11.
wpa_hkey:
        push rbx
        mov rbx, rdi
        cld
        push rsi
        push rcx
        lea rdi, [wpa_pad]
        xor eax, eax
        mov ecx, 64
        rep stosb
        pop rcx
        pop rsi
        lea rdi, [wpa_pad]
        rep movsb
        mov dl, 0x36                    ; the inner pad
        call .half
        add rbx, 20
        mov dl, 0x36 ^ 0x5C             ; then the outer one
        call .half
        pop rbx
        ret
.half:  xor ecx, ecx
.x:     xor [wpa_pad + rcx], dl
        inc ecx
        cmp ecx, 64
        jb .x
        mov rdi, rbx
        call wpa_h0
        lea rsi, [wpa_pad]
        jmp wpa_blk

; wpa_hmac: the HMAC set up at rdi of the rcx bytes at rsi, as 20 bytes at rdx (which
; may be the message itself). Changes rax rcx rdx rsi rdi r8-r11.
wpa_hmac:
        push rbx
        push r12
        mov rbx, rdi
        mov r12, rdx
        lea rdi, [wpa_si]
        mov rax, [rbx]
        mov [rdi], rax
        mov rax, [rbx + 8]
        mov [rdi + 8], rax
        mov eax, [rbx + 16]
        mov [rdi + 16], eax
        call wpa_fin
        lea rdi, [wpa_so]
        mov rax, [rbx + 20]
        mov [rdi], rax
        mov rax, [rbx + 28]
        mov [rdi + 8], rax
        mov eax, [rbx + 36]
        mov [rdi + 16], eax
        lea rsi, [wpa_si]
        mov ecx, 20
        call wpa_fin
        mov rax, [wpa_so]
        mov [r12], rax
        mov rax, [wpa_so + 8]
        mov [r12 + 8], rax
        mov eax, [wpa_so + 16]
        mov [r12 + 16], eax
        pop r12
        pop rbx
        ret

; wpa_pmk: the PMK from the password at rsi (ecx bytes) and the network's name at rdx
; (r8d bytes, at most 32): 40 bytes at rdi, of which the first 32 count.
; Changes rax rcx rdx rsi rdi r8-r11.
wpa_pmk:
        push rbx
        push r12
        push r13
        push r14
        push r15
        mov r13, rdx
        mov r14d, r8d
        mov r15, rdi
        lea rdi, [wpa_hp]
        call wpa_hkey
        mov ebx, 1                      ; the block's number
.blk:   lea rdi, [wpa_msg]              ; the name, then the number, big endian
        mov rsi, r13
        mov ecx, r14d
        rep movsb
        mov eax, ebx
        bswap eax
        stosd
        lea rdi, [wpa_hp]
        lea rsi, [wpa_msg]
        lea ecx, [r14 + 4]
        mov rdx, r15
        call wpa_hmac                   ; the first round, which the block starts as
        mov rax, [r15]
        mov [wpa_u], rax
        mov rax, [r15 + 8]
        mov [wpa_u + 8], rax
        mov eax, [r15 + 16]
        mov [wpa_u + 16], eax
        mov r12d, 4095
.it:    lea rdi, [wpa_hp]               ; each round takes the last one's HMAC,
        lea rsi, [wpa_u]
        mov ecx, 20
        mov rdx, rsi
        call wpa_hmac
        mov rax, [wpa_u]                ; and the block gathers them all
        xor [r15], rax
        mov rax, [wpa_u + 8]
        xor [r15 + 8], rax
        mov eax, [wpa_u + 16]
        xor [r15 + 16], eax
        dec r12d
        jnz .it
        add r15, 20
        inc ebx
        cmp ebx, 2
        jbe .blk
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret

; wpa_two: write the two strings at rsi and rdx (ecx bytes each) at rdi, the smaller
; first. rdi ends after them. Changes rcx rdx rsi.
wpa_two:
        push rsi
        push rdi
        push rcx
        mov rdi, rdx
        repe cmpsb
        pop rcx
        pop rdi
        pop rsi
        jb .in
        xchg rsi, rdx
.in:    push rcx
        rep movsb
        pop rcx
        mov rsi, rdx
        rep movsb
        ret

; wpa_pke: the message the PTK comes from, in wpa_msg: "Pairwise key expansion", 0,
; the addresses at rsi and rdx (6 bytes each), the nonces at r8 and r9 (32 each),
; each pair smaller first, and a byte for the counter. Changes rcx rdx rsi rdi.
wpa_pke:
        cld
        push r9
        push r8
        push rsi
        lea rdi, [wpa_msg]
        lea rsi, [wpa_pkes]
        mov ecx, wpa_pkes_n
        rep movsb
        pop rsi
        mov ecx, 6
        call wpa_two
        pop rsi
        pop rdx
        mov ecx, 32
        jmp wpa_two

; wpa_ptk: the PTK at rdi from the PMK at rsi and the message wpa_pke made: KCK, KEK
; and TK, 16 bytes each (60 written). Changes rax rcx rdx rsi rdi r8-r11.
wpa_ptk:
        push rbx
        push r12
        mov r12, rdi
        lea rdi, [wpa_hp]
        mov ecx, 32
        call wpa_hkey
        xor ebx, ebx
.b:     mov [wpa_msg + wpa_pkes_n + 76], bl
        lea rdi, [wpa_hp]
        lea rsi, [wpa_msg]
        mov ecx, wpa_pkes_n + 77
        mov rdx, r12
        call wpa_hmac
        add r12, 20
        inc ebx
        cmp ebx, 3
        jb .b
        pop r12
        pop rbx
        ret

; wpa_aeskey: AES-128's 11 round keys in wpa_rk from the key at rsi, and the inverse
; S-box in wpa_inv. Changes rax rcx rdx r8.
wpa_aeskey:
        push rbx
        lea rbx, [wpa_sbox]
        xor ecx, ecx
.inv:   movzx eax, byte [rbx + rcx]
        mov [wpa_inv + rax], cl
        inc ecx
        cmp ecx, 256
        jb .inv
        mov rax, [rsi]
        mov [wpa_rk], rax
        mov rax, [rsi + 8]
        mov [wpa_rk + 8], rax
        mov ecx, 16
        mov edx, 1                      ; the round constant
.w:     mov eax, [wpa_rk + rcx - 4]
        test ecx, 15
        jnz .x
        ror eax, 8                      ; each 16 bytes: turn the word, put its bytes
%rep 4                                  ; through the S-box, add the constant
        movzx r8d, al
        mov al, [rbx + r8]
        ror eax, 8
%endrep
        xor al, dl
        add dl, dl
        jnc .x
        xor dl, 0x1B
.x:     xor eax, [wpa_rk + rcx - 16]
        mov [wpa_rk + rcx], eax
        add ecx, 4
        cmp ecx, 176
        jb .w
        pop rbx
        ret

; WPA_XT: times x in AES's field, on a byte in the low bits of a 32-bit register.
%macro WPA_XT 1
        add %1, %1
        test %1, 0x100
        jz %%n
        xor %1, 0x11B
%%n:
%endmacro

; wpa_aesdec: decrypt the 16 bytes at wpa_s in place, with the keys wpa_aeskey made.
; Changes rax rcx rdx r8-r11.
wpa_aesdec:
        push rbx
        push r12
        lea rbx, [wpa_inv]
        mov rax, [wpa_rk + 160]
        xor [wpa_s], rax
        mov rax, [wpa_rk + 168]
        xor [wpa_s + 8], rax
        mov r12d, 144                   ; round 9's key
.rnd:   mov rax, [wpa_s]                ; rows turned back, bytes through the
        mov [wpa_s2], rax               ; inverse S-box
        mov rax, [wpa_s + 8]
        mov [wpa_s2 + 8], rax
        xor ecx, ecx
.sb:    movzx eax, byte [wpa_isr + rcx]
        movzx eax, byte [wpa_s2 + rax]
        mov al, [rbx + rax]
        mov [wpa_s + rcx], al
        inc ecx
        cmp ecx, 16
        jb .sb
        mov rax, [wpa_rk + r12]         ; the round's key
        xor [wpa_s], rax
        mov rax, [wpa_rk + r12 + 8]
        xor [wpa_s + 8], rax
        test r12d, r12d
        jz .done
        xor ecx, ecx                    ; the columns mixed back: first times 4 and 5,
.col:   movzx r8d, byte [wpa_s + rcx]   ; then as the forward mix
        movzx r9d, byte [wpa_s + rcx + 1]
        movzx r10d, byte [wpa_s + rcx + 2]
        movzx r11d, byte [wpa_s + rcx + 3]
        mov eax, r8d
        xor eax, r10d
        WPA_XT eax
        WPA_XT eax
        xor r8d, eax
        xor r10d, eax
        mov eax, r9d
        xor eax, r11d
        WPA_XT eax
        WPA_XT eax
        xor r9d, eax
        xor r11d, eax
        mov edx, r8d
        xor edx, r9d
        xor edx, r10d
        xor edx, r11d
        mov eax, r8d
        xor eax, r9d
        WPA_XT eax
        xor eax, edx
        xor eax, r8d
        mov [wpa_s + rcx], al
        mov eax, r9d
        xor eax, r10d
        WPA_XT eax
        xor eax, edx
        xor eax, r9d
        mov [wpa_s + rcx + 1], al
        mov eax, r10d
        xor eax, r11d
        WPA_XT eax
        xor eax, edx
        xor eax, r10d
        mov [wpa_s + rcx + 2], al
        mov eax, r11d
        xor eax, r8d
        WPA_XT eax
        xor eax, edx
        xor eax, r11d
        mov [wpa_s + rcx + 3], al
        add ecx, 4
        cmp ecx, 16
        jb .col
        sub r12d, 16
        jmp .rnd
.done:  pop r12
        pop rbx
        ret

; wpa_unwrap: AES key unwrap of the rcx bytes at rsi (a multiple of 8, at least 24)
; with the 16-byte key at rdx, into rdi (rcx - 8 bytes). CF if its check fails.
; Changes rax rcx rdx rsi rdi r8-r11.
wpa_unwrap:
        push rbx
        push r12
        push r13
        push r14
        push r15
        mov rbx, rdi
        mov r12, rcx
        shr r12, 3
        dec r12                         ; n, its 8-byte blocks after the check
        push rsi
        mov rsi, rdx
        call wpa_aeskey
        pop rsi
        mov r13, [rsi]                  ; A
        add rsi, 8
        mov rdi, rbx
        lea rcx, [r12 * 8]
        cld
        rep movsb                       ; R[1..n]
        mov r14d, 5                     ; j
.j:     mov r15, r12                    ; i
.i:     mov rax, r12                    ; t = n * j + i, big endian, into A
        imul rax, r14
        add rax, r15
        bswap rax
        xor rax, r13
        mov [wpa_s], rax
        mov rax, [rbx + r15 * 8 - 8]
        mov [wpa_s + 8], rax
        call wpa_aesdec
        mov r13, [wpa_s]
        mov rax, [wpa_s + 8]
        mov [rbx + r15 * 8 - 8], rax
        dec r15
        jnz .i
        dec r14d
        jns .j
        mov rax, 0xA6A6A6A6A6A6A6A6
        cmp r13, rax
        je .ok
        stc
        jmp .out
.ok:    clc
.out:   pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret

%ifdef TEST
; wpa_test: check the sums against answers worked out elsewhere (Python's hashlib and
; cryptography): the PMK of "password" on "IEEE" (802.11's own example), a PTK, an HMAC
; whose message needs two padding blocks, and RFC 3394's first unwrap. CF if one is wrong.
wpa_test:
        lea rsi, [wpa_tpw]
        mov ecx, 8
        lea rdx, [wpa_tpw + 8]
        mov r8d, 4
        lea rdi, [wpa_out]
        call wpa_pmk
        lea rsi, [wpa_out]
        lea rdi, [wpa_tpmk]
        mov ecx, 32
        repe cmpsb
        jne .bad
        lea rsi, [wpa_tsrc]             ; addresses and nonces: the S-box's bytes
        lea rdx, [wpa_tsrc + 6]
        lea r8, [wpa_tsrc + 12]
        lea r9, [wpa_tsrc + 44]
        call wpa_pke
        lea rsi, [wpa_tpmk]
        lea rdi, [wpa_out]
        call wpa_ptk
        lea rsi, [wpa_out]
        lea rdi, [wpa_tptk]
        mov ecx, 48
        repe cmpsb
        jne .bad
        lea rsi, [wpa_tpmk]
        mov ecx, 16
        lea rdi, [wpa_hp]
        call wpa_hkey
        lea rdi, [wpa_hp]
        lea rsi, [wpa_tsrc]
        mov ecx, 121
        lea rdx, [wpa_out]
        call wpa_hmac
        lea rsi, [wpa_out]
        lea rdi, [wpa_tmac]
        mov ecx, 20
        repe cmpsb
        jne .bad
        lea rsi, [wpa_tc]
        mov ecx, 24
        lea rdx, [wpa_tk]
        lea rdi, [wpa_out]
        call wpa_unwrap
        jc .bad
        lea rsi, [wpa_out]
        lea rdi, [wpa_tp]
        mov ecx, 16
        repe cmpsb
        jne .bad
        clc
        ret
.bad:   stc
        ret

wpa_tsrc        equ wpa_sbox
wpa_tpw:        db "passwordIEEE"
wpa_tpmk:       db 0xf4,0x2c,0x6f,0xc5,0x2d,0xf0,0xeb,0xef,0x9e,0xbb,0x4b,0x90,0xb3,0x8a,0x5f,0x90
                db 0x2e,0x83,0xfe,0x1b,0x13,0x5a,0x70,0xe2,0x3a,0xed,0x76,0x2e,0x97,0x10,0xa1,0x2e
wpa_tptk:       db 0xa5,0x32,0x23,0x04,0xfc,0x7f,0x16,0xa7,0x2f,0x3e,0xab,0x54,0x30,0x14,0xed,0xf6
                db 0x40,0x66,0x8c,0xa1,0x18,0xdb,0x0c,0x9e,0x1c,0x37,0x69,0x1e,0x03,0xd4,0xfb,0xaa
                db 0x12,0xb2,0x81,0xe8,0xa3,0x89,0xbc,0x10,0x23,0x9d,0x17,0xd3,0x91,0xb6,0x95,0x5e
wpa_tmac:       db 0xa9,0xfc,0xeb,0xdc,0x0c,0x38,0xb5,0x4e,0xb2,0x8e,0xa9,0xe6,0x6e,0x60,0x37,0x65
                db 0x9a,0x74,0x0c,0xb4
wpa_tk:
%assign i 0
%rep 16
                db i
%assign i i + 1
%endrep
wpa_tc:         db 0x1f,0xa6,0x8b,0x0a,0x81,0x12,0xb4,0x47,0xae,0xf3,0x4b,0xd8,0xfb,0x5a,0x7b,0x82
                db 0x9d,0x3e,0x86,0x23,0x71,0xd2,0xcf,0xe5
wpa_tp:
%assign i 0
%rep 16
                db i * 0x11
%assign i i + 1
%endrep
%endif

wpa_pkes:       db "Pairwise key expansion", 0
wpa_pkes_n      equ $ - wpa_pkes
wpa_isr:        db 0, 13, 10, 7, 4, 1, 14, 11, 8, 5, 2, 15, 12, 9, 6, 3 ; rows turned back
wpa_sbox:       db 0x63,0x7c,0x77,0x7b,0xf2,0x6b,0x6f,0xc5,0x30,0x01,0x67,0x2b,0xfe,0xd7,0xab,0x76
                db 0xca,0x82,0xc9,0x7d,0xfa,0x59,0x47,0xf0,0xad,0xd4,0xa2,0xaf,0x9c,0xa4,0x72,0xc0
                db 0xb7,0xfd,0x93,0x26,0x36,0x3f,0xf7,0xcc,0x34,0xa5,0xe5,0xf1,0x71,0xd8,0x31,0x15
                db 0x04,0xc7,0x23,0xc3,0x18,0x96,0x05,0x9a,0x07,0x12,0x80,0xe2,0xeb,0x27,0xb2,0x75
                db 0x09,0x83,0x2c,0x1a,0x1b,0x6e,0x5a,0xa0,0x52,0x3b,0xd6,0xb3,0x29,0xe3,0x2f,0x84
                db 0x53,0xd1,0x00,0xed,0x20,0xfc,0xb1,0x5b,0x6a,0xcb,0xbe,0x39,0x4a,0x4c,0x58,0xcf
                db 0xd0,0xef,0xaa,0xfb,0x43,0x4d,0x33,0x85,0x45,0xf9,0x02,0x7f,0x50,0x3c,0x9f,0xa8
                db 0x51,0xa3,0x40,0x8f,0x92,0x9d,0x38,0xf5,0xbc,0xb6,0xda,0x21,0x10,0xff,0xf3,0xd2
                db 0xcd,0x0c,0x13,0xec,0x5f,0x97,0x44,0x17,0xc4,0xa7,0x7e,0x3d,0x64,0x5d,0x19,0x73
                db 0x60,0x81,0x4f,0xdc,0x22,0x2a,0x90,0x88,0x46,0xee,0xb8,0x14,0xde,0x5e,0x0b,0xdb
                db 0xe0,0x32,0x3a,0x0a,0x49,0x06,0x24,0x5c,0xc2,0xd3,0xac,0x62,0x91,0x95,0xe4,0x79
                db 0xe7,0xc8,0x37,0x6d,0x8d,0xd5,0x4e,0xa9,0x6c,0x56,0xf4,0xea,0x65,0x7a,0xae,0x08
                db 0xba,0x78,0x25,0x2e,0x1c,0xa6,0xb4,0xc6,0xe8,0xdd,0x74,0x1f,0x4b,0xbd,0x8b,0x8a
                db 0x70,0x3e,0xb5,0x66,0x48,0x03,0xf6,0x0e,0x61,0x35,0x57,0xb9,0x86,0xc1,0x1d,0x9e
                db 0xe1,0xf8,0x98,0x11,0x69,0xd9,0x8e,0x94,0x9b,0x1e,0x87,0xe9,0xce,0x55,0x28,0xdf
                db 0x8c,0xa1,0x89,0x0d,0xbf,0xe6,0x42,0x68,0x41,0x99,0x2d,0x0f,0xb0,0x54,0xbb,0x16

section .bss
wpa_w:          resd 80                 ; SHA-1's words for one block
wpa_pad:        resb 128                ; the last block or two, padded
wpa_si:         resb 20                 ; an HMAC's inner half, while it runs,
wpa_so:         resb 20                 ; and its outer half
wpa_hp:         resb 40                 ; an HMAC set up for the password or the PMK
wpa_u:          resb 20                 ; the PMK's round
wpa_msg:        resb 128                ; the message for the PMK or the PTK
wpa_rk:         resb 176                ; AES's round keys
wpa_inv:        resb 256                ; its inverse S-box
wpa_s:          resb 16                 ; the block being decrypted,
wpa_s2:         resb 16                 ; and a copy of it
%ifdef TEST
wpa_out:        resb 64                 ; a sum to check
%endif
section .text
