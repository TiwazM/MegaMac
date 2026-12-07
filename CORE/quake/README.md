# MegaMac Quake

id's Quake for the MegaMac (any 68040 Macintosh with an FPU), 2026-12-07. GPL v2 (`LICENSE`),
a separate program from the core.

It needs your own Quake data: `pak0.pak` (and `pak1.pak` of the registered version).

- `engine/`: the engine of [WarpQuake](https://github.com/andrzej79/WarpQuake) at `35430c7`
  (WinQuake through quakegeneric, the renderer's hot paths in 68k assembly), with the
  changes below. `#if MEGAMAC` marks the C ones.
- `mac/`: the Macintosh side (start, files, screen, Sound Manager, keyboard, ADB mouse).
- `build.sh`: `vasmm68k_mot` on this computer, Retro68 in Docker (`ghcr.io/autc04/retro68`),
  hfsutils for the CD image. `build.sh cd <folder with the paks>` also
  makes `megamac-quake.iso` for the core's CD: line (not in git).

## Why not the old 68k port

"MacQuake68k GNUbuild" ran at 3.9 fps on M8-r5h-R6 without sound. Its `SNDDMA_Init` prints a
line and returns 0: there is no sound driver in it. It is compiled C for the 68020/68881, and
each float-to-int cast switches the FPCR twice (two casts for every 8 pixels).

## What is different from WarpQuake

- **Round to zero.** A 68040 has no FINTRZ (the 68060 has; on the 68040 it traps into the
  ROM's FPSP, where an FSIN takes 22 us). The FPCR is round-to-zero for the whole program, so FMOVE.L truncates.
  The C is compiled for the 68060 and `fintrz.py` drops its FINTRZs, then it is assembled as
  68040 code; the script stops the build at any other FP instruction a 68040 lacks.
- **d2 is a scratch register** in Retro68's calling convention, not in vbcc's: the assembly
  saves it around its calls into C.
- `mac/mac_check.c` checks the structure offsets the assembly carries as numbers.
- **Game speed below 10 fps.** id limits a frame to 0.1 s, so a slow machine plays in slow
  motion. Here a frame may last 0.4 s and `Host_ServerFrame` runs it in steps of 0.1 s.
- **Keys** are queued by a vertical blank task from the key map: a tap shorter than a frame
  still counts. **The mouse** is read raw in front of its ADB service routine.
- **Sound**: double buffers at the chip's own rate (22254.5 Hz, 8-bit stereo), mixed at 11 kHz;
  the mixer works as far ahead as the frame rate needs.
- **Screen**: MOVE16 into the video memory; doubled modes write every second line and the
  MegaMac's blitter copies it to the one below while the next frame is drawn.

## Tests (2026-12-07, QEMU 11 q800 with Mac OS 8.1)

demo1 with `-crc -crcdump 120`: the assembly and the all-C build (`make ASM=0`) differ by at
most 3 of 64,000 pixels a frame. demo1..3 run to the end. The cycle counts below come from
tb_move16 with the committed RTL (2026-12-07), clocks of the 42 MHz CPU, caches warm:

| | clocks |
|---|---|
| textured pixel (D_DrawSpans16) | 9.3 |
| the same with a surface cache of 256-byte rows, two index registers (not done yet) | 5.2 |
| lit surface texel | 4.4 |
| doubled pixel into the line buffer | 3.1 |
| FADD.X / FMUL.X, registers | 5.1 / 4.3 |
| FADD.S / FMUL.S / FMOVE.S from memory | 8.3 / 7.4 / 7.4 |
| FMOVE.S to memory, FMOVE.L FPn to Dn / memory | 10 / 7.4 / 12 |
| FDIV (integer instructions run alongside) | 29 |
| MULS.L, also 64-bit | 3 |

Next for speed: the span drawer (256-byte surface rows, integer gradients at the span starts).
