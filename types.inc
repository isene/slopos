; The message types. Every brick hears every message and acts on the types it knows.
; A message is 32 bytes: dd type, dd n, then three data words a, b, c.
START   equ 0   ; sent once, at boot
KEY     equ 1   ; n = a typed character
TEXT    equ 2   ; n = how many bytes (1 to 24); the bytes fill a, b, c
CLEAR   equ 3   ; wipe the screen
IRQ     equ 4   ; n = the hardware interrupt line (0 to 15) that fired
FAULT   equ 5   ; a brick broke and was unplugged: n = CPU fault, a = brick, b = address
RESUME  equ 6   ; the linux brick runs its program a bit further (it sends this to itself)
SIZE    equ 7   ; how much text the screen fits: n = columns, a = rows
TICK    equ 8   ; the timer ticked: a = milliseconds since boot
SCAN    equ 9   ; n = a raw scan code from the PS/2 keyboard (set 1)
DISPLAY equ 10  ; n = 1: a program draws the whole screen; n = 0: it gave it back
MOUSE   equ 11  ; the PS/2 mouse: n = buttons held (1 left, 2 right, 4 middle),
                ; a = steps right, b = steps down, c = wheel steps up
SAVED   equ 12  ; the USB disk wrote what the linux brick gave it: n = 0 if it went well
