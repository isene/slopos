# Changelog

## 0.0.2 (2026-12-05)

- bare, the CHasm shell, runs unchanged: `make bare` swaps the shell for
  the new linux brick, which answers bare's Linux system calls.
- The screen reads terminal codes: colours, cursor moves, erasing.
- The base has its own segment table and maps the first GiB in 2 MiB
  pages, so a brick can move one.

## 0.0.1 (2026-12-05)

- First version: boots from UEFI, with four bricks (serial, screen,
  keyboard, shell) on a base that hands every message to every brick.
