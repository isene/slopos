; The bricks, in the order they hear each message. Delete a line to take one out.
BRICK serial
BRICK screen
BRICK keyboard
%ifdef BARE
BRICK linux             ; built by make bare: runs bare, the CHasm shell, in place of shell
%else
BRICK shell
%endif
%ifdef TEST
BRICK crash             ; built only by test/run.sh: breaks on purpose
%endif
