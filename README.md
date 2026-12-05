# SlopOS - A Lego-Simple Operating System in Assembly

<img src="img/slopos.svg" align="left" width="150" height="150">

![Version](https://img.shields.io/badge/version-0.0.3-blue)
![Assembly](https://img.shields.io/badge/language-x86__64%20Assembly-purple)
![License](https://img.shields.io/badge/license-Unlicense-green)
![Platform](https://img.shields.io/badge/platform-UEFI%20x86__64-blue)
![Dependencies](https://img.shields.io/badge/dependencies-none-brightgreen)
![Binary](https://img.shields.io/badge/binary-12KB-orange)
![Design](https://img.shields.io/badge/design-Lego-ff6600)
![Stay Amazing](https://img.shields.io/badge/Stay-Amazing-important)

SlopOS is a tiny operating system in x86-64 assembly, built like Lego: a
base, and bricks that snap onto it. It boots on a UEFI PC, draws text on
the screen, reads the keyboard and the serial port, and runs a small shell.
The whole thing is one 12 KB file. It also runs bare, the CHasm shell,
from the same file Linux runs, unchanged, and bare can start show, the
CHasm pager.

It started as a question: can Claude Code write a working OS? The name is
a joke on the "AI slop" fight. It does not try to save battery.

It is pure NASM assembly: no C, no libc, no linker. NASM writes the UEFI
file header itself.
<br clear="left"/>

![SlopOS in QEMU](img/screenshot.png)

## The design

The whole design fits in six lines:

1. **One file boots.** `slopos.efi` is a UEFI program. UEFI hands over the
   screen and a map of the memory, then SlopOS takes the machine.
2. **One place to live.** One CPU, one address space. No processes and
   no memory allocator: every buffer has a fixed size.
3. **One message shape.** 32 bytes: a type, a number `n`, and three data
   words. Text rides inside the message, 24 bytes at a time, so bricks
   never share memory.
4. **One rule.** Every brick hears every message. It acts on the types it
   knows and ignores the rest. No brick knows another brick exists.
5. **One loop.** Take the oldest message and hand it to each brick in
   turn. When no message waits, the CPU halts until an interrupt. An
   interrupt does nothing but post an `IRQ` message.
6. **A broken brick is unplugged.** If a brick crashes the CPU, the base
   takes it out, reports it, and the rest runs on.

Delete a line in `bricks.inc` and that brick is gone; nothing else changes.

## The bricks

| Brick | What it does |
|-------|--------------|
| serial   | Prints `TEXT` to the first serial port; turns bytes from it into `KEY`s |
| screen   | Draws `TEXT` on the screen in the 8x13 misc-fixed font, scaled to fit about 40 lines; reads terminal codes |
| keyboard | Turns PS/2 keyboard scan codes into `KEY`s (US layout) |
| shell    | Gathers `KEY`s into a line and runs it: `help bricks mem echo clear reboot off` |
| linux    | Runs bare and the programs it starts, answering their Linux system calls (`make bare`) |

## The message types

| Type | Meaning |
|------|---------|
| `START` | Sent once, at boot |
| `KEY`   | `n` is a typed character |
| `TEXT`  | `n` bytes (1 to 24) of text, in the data words |
| `CLEAR` | Wipe the screen |
| `IRQ`   | Hardware interrupt line `n` fired |
| `FAULT` | A brick broke and was unplugged: `n` is the CPU fault, then the brick and the address |
| `RESUME` | The linux brick runs its program a bit further (it sends this to itself) |
| `SIZE`  | How much text the screen fits: `n` columns, the first data word rows |

New types go in `types.inc`.

## Write a brick

A brick is one file in `bricks/` with one label, its name. The base calls
it with `rdi` pointing at the message. This one answers the key `h`:

```nasm
; hello: says hi when someone types h
hello:  cmp dword [rdi], KEY
        jne .ret
        cmp dword [rdi + 4], 'h'
        jne .ret
        lea rsi, [.hi]
        mov edx, 4
        jmp print
.ret:   ret
.hi:    db "hi!", 10
```

Add `BRICK hello` to `bricks.inc` and run `make`. A brick keeps `rbx`,
`rbp` and `r12` to `r15` as it found them. The base offers:

- `send`: post a message (`edi` type, `esi` n, `rdx`, `rcx`, `r8` data).
- `print`: send `rdx` bytes from `rsi` as `TEXT`.
- `irq_on`: let hardware interrupt line `edi` through.
- `power`: reboot (`edi` 0) or switch off (`edi` 2).
- What UEFI told it: `fb_base`, `fb_w`, `fb_h`, `fb_pitch` for the screen,
  `mm_buf`, `mm_size`, `mm_dsize` for the memory map.

## Build and run

```sh
make            # needs nasm; makes slopos.efi
make test       # boots it in QEMU and types at it; needs qemu-system-x86_64 and OVMF
make run        # try it in this terminal, over the serial port (Ctrl-A X quits)
make window     # the same in a QEMU window, to see the screen
make bare       # run bare, the CHasm shell, in place of the shell
```

On Debian and Ubuntu, `apt install nasm qemu-system-x86 ovmf` gives all
three.

## Running bare

![bare on SlopOS](img/bare.png)

[bare](https://github.com/isene/bare) is the CHasm shell, a Linux program
in assembly. `make bare` builds SlopOS with the linux brick in place of the
shell, and the brick carries a copy of bare (`programs/bare`), byte for byte
the file Linux runs.

The brick copies bare to its usual address (`0x400000`) in 8 MiB of free
memory and starts it. When bare makes a system call, the CPU jumps into
the brick, which answers 35 of them: keys for `read`, `TEXT` for `write`,
a terminal for `ioctl`, and files for `open`, `stat` and `getdents64`.
bare runs until it waits for a key; then the loop goes on with other
messages.

Three files are built in, and they can only be read: `/bin/bare`,
`/bin/show` and `/README.md`. Type `show README.md` and
[show](https://github.com/isene/show), the CHasm pager, pages through this
file; `q` brings bare back.

![show on SlopOS](img/show.png)

SlopOS has one set of addresses, so `fork` is faked. The brick copies
bare's 8 MiB to a second 8 MiB and points the addresses there. The copy
calls `execve`, which loads show over it. When show ends, the brick points
the addresses back at bare's 8 MiB, and bare's `wait4` finds show already
ended.

## On a real PC

Copy `slopos.efi` to a FAT32 USB stick as `EFI/BOOT/BOOTX64.EFI`, switch
off Secure Boot, and boot from the stick. It needs a CPU with 1 GiB pages
(Intel since 2010, AMD since 2007) and a PS/2 keyboard, which is what most
laptop keyboards are inside. It has not been tried on real hardware yet.

## How it boots

UEFI loads the file anywhere in memory. SlopOS asks for the screen and the
memory map, then calls ExitBootServices.

It builds its own page tables: the first 512 GiB of memory stay where they
are, and SlopOS itself appears at `0xFFFFFFFF80000000`. From there on, all
code uses plain fixed addresses.

Then it points the CPU's interrupt table at its own entry points, moves the
hardware interrupts to vectors 32 to 47, and sends `START`.

## What it cannot do yet

No disk, network, USB, mouse, timer or sound. The only files are the
three built in, and nothing can be written. No power saving beyond
halting the CPU between interrupts. bare runs one program at a time,
and pipes (`a | b`) do not work.

## License

[Unlicense](https://unlicense.org/): public domain.
