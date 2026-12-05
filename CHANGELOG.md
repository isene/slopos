# Changelog

## 0.0.3 (2026-12-05)

- bare starts programs: the linux brick has three built-in files
  (`/bin/bare`, `/bin/show`, `/README.md`) and answers `open`, `stat`,
  `getdents64`, `mmap`, `fork`, `execve` and `wait4`. `show README.md`
  pages through the README.
- `fork` copies the program's 8 MiB to a second 8 MiB; the copy runs to
  its end, then the first program gets its memory back.
- The screen keeps its text aside while a full-screen program uses the
  other screen, and wraps a full line only when the next character
  comes, as terminals do.

## 0.0.2 (2026-12-05)

- bare, the CHasm shell, runs unchanged: `make bare` swaps the shell for
  the new linux brick, which answers bare's Linux system calls.
- The screen reads terminal codes: colours, cursor moves, erasing.
- The base has its own segment table and maps the first GiB in 2 MiB
  pages, so a brick can move one.

## 0.0.1 (2026-12-05)

- First version: boots from UEFI, with four bricks (serial, screen,
  keyboard, shell) on a base that hands every message to every brick.
