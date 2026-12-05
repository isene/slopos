# make: build slopos.efi    make test: check it in QEMU
# make run: try it in this terminal (Ctrl-A X quits)    make window: see its screen
# make bare: the same, running bare (the CHasm shell) in place of the shell
OVMF ?= /usr/share/OVMF
QEMU = qemu-system-x86_64 -accel kvm -accel tcg -cpu max -m 256 -net none \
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

slopos-bare.efi: slopos.asm types.inc bricks.inc bricks/*.asm font.inc programs/bare programs/show README.md
	nasm -f bin -dBARE slopos.asm -o $@

bare: ESP = build/bare
bare: slopos-bare.efi build/vars.fd
	mkdir -p build/bare/EFI/BOOT
	cp slopos-bare.efi build/bare/EFI/BOOT/BOOTX64.EFI
	$(QEMU) -nographic

clean:
	rm -rf slopos.efi slopos-bare.efi build

.PHONY: test run window bare clean
