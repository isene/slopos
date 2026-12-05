# make: build slopos.efi    make test: check it in QEMU
# make run: try it in this terminal (Ctrl-A X quits)    make window: see its screen
# make bare: the same, running bare (the CHasm shell) in place of the shell
# make desk: the CHasm desktop (frame, tile, glass) in a QEMU window
OVMF ?= /usr/share/OVMF
MEM = 256
QEMU = qemu-system-x86_64 -accel kvm -accel tcg -cpu max -m $(MEM) -net none \
	-drive if=pflash,format=raw,readonly=on,file=$(OVMF)/OVMF_CODE_4M.fd \
	-drive if=pflash,format=raw,file=build/vars.fd \
	-drive if=virtio,format=raw,file=fat:rw:$(ESP)
ESP = build/esp

slopos.efi: slopos.asm types.inc bricks.inc bricks/*.asm font.inc
	nasm -f bin slopos.asm -o $@

test:
	test/run.sh

build/esp/EFI/BOOT/BOOTX64.EFI: slopos.efi
	mkdir -p build/esp/EFI/BOOT
	cp slopos.efi $@

build/vars.fd:
	mkdir -p build
	cp $(OVMF)/OVMF_VARS_4M.fd $@

run: build/esp/EFI/BOOT/BOOTX64.EFI build/vars.fd
	$(QEMU) -nographic

window: build/esp/EFI/BOOT/BOOTX64.EFI build/vars.fd
	$(QEMU) -serial stdio

build/host/dash:
	mkdir -p build/host
	cp /bin/dash /lib/x86_64-linux-gnu/libc.so.6 /lib64/ld-linux-x86-64.so.2 build/host/

build/files: files.asm build/host/dash
	nasm -f bin files.asm -o $@

slopos-bare.efi: slopos.asm types.inc bricks.inc bricks/*.asm font.inc programs/bare programs/show README.md
	nasm -f bin -dBARE slopos.asm -o $@

bare: ESP = build/bare
bare: slopos-bare.efi build/vars.fd build/files
	mkdir -p build/bare/EFI/BOOT
	cp slopos-bare.efi build/bare/EFI/BOOT/BOOTX64.EFI
	cp build/files build/bare/files
	$(QEMU) -nographic

slopos-desk.efi: slopos.asm types.inc bricks.inc bricks/*.asm font.inc programs/* README.md
	nasm -f bin -dDESK slopos.asm -o $@

desk: ESP = build/desk
desk: MEM = 2048
desk: slopos-desk.efi build/vars.fd build/files
	mkdir -p build/desk/EFI/BOOT
	cp slopos-desk.efi build/desk/EFI/BOOT/BOOTX64.EFI
	cp build/files build/desk/files
	$(QEMU) -serial stdio

clean:
	rm -rf slopos.efi slopos-bare.efi slopos-desk.efi build

.PHONY: test run window bare desk clean
