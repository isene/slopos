; files.asm: files SlopOS reads from its boot disk at start (the file \files beside
; EFI), so programs and libraries too big for the image need not be in it. make copies
; them from the Linux that builds SlopOS into build/host and assembles this into
; build/files. The linux brick links the list in after its built-in files.
DIR      equ 0x41ED             ; the same modes and layout as the brick's own list
EXE      equ 0x81ED
%macro LXF 2-3                  ; mode, path [, the file to copy in]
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

        LXF EXE, "/bin/dash", "build/host/dash"
        LXF DIR, "/lib"
        LXF DIR, "/lib/x86_64-linux-gnu"
        LXF EXE, "/lib/x86_64-linux-gnu/libc.so.6", "build/host/libc.so.6"
        LXF DIR, "/lib64"
        LXF EXE, "/lib64/ld-linux-x86-64.so.2", "build/host/ld-linux-x86-64.so.2"
        dq 0, 0, 0, 0           ; the end: the brick points it at the files made later
