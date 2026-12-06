; The bricks, in the order they hear each message. Delete a line to take one out.
BRICK serial
BRICK screen
BRICK keyboard
BRICK usb               ; USB keyboards and mice, through an xHCI controller
%ifdef DESK
  %define LINUX
%endif
%ifdef BARE
  %define LINUX
%endif
%ifdef LINUX
BRICK timer
BRICK quiet             ; cards no brick drives go to sleep
BRICK disk              ; QEMU's virtio disk, for the files programs make
BRICK sound             ; an AC97 card, for /dev/dsp
BRICK linux             ; make bare / make desk: runs Linux programs in place of shell
BRICK net               ; QEMU's virtio network card; after linux, which reads its frames
%else
BRICK shell
%endif
%ifdef TEST
BRICK timer             ; the plain image has no timer; the watchdog counts its ticks
BRICK crash             ; built only by test/run.sh: breaks on purpose
BRICK spin              ; and this one hangs on purpose
%endif
