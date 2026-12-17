# MegaMac Quake releases

## 1.0

id's Quake for 68040 Macintoshes with an FPU, made for the MegaMac core on the MEGA65 and
built on [WarpQuake](https://github.com/andrzej79/WarpQuake)'s engine. With sound.

**8.9 fps in demo1 on a MegaMac, 11.2 fps with half the lines** (0.4-pre1, desktop at 640x480,
the 320x200 view doubled: 112.4 and 89.3 ms a frame). The old "MacQuake68k GNUbuild" port ran at 3.9 fps on the same machine, with no sound.

| | ms a frame | fps |
|---|---|---|
| MacQuake68k GNUbuild (M8-r5h core) | | 3.9 |
| first version (M9-pf3 core) | 199.6 | 5.0 |
| speed round 1: spans and edges in integers | 161.5 | 6.2 |
| speed round 2: drawn straight into video memory, data laid out for the cache | 139.3 | 7.2 |
| the same program on 0.4-pre1 (16 KB L1 caches, faster L2, branch predictor) | 114.5 | 8.7 |
| speed round 3: alias models | 112.6 | 8.9 |
| half the lines (`r_halflines 1`, Video Options L) | 89.3 | 11.2 |

### Files

- `MegaMacQuake-1.0.iso`: a CD image (Apple partition map + HFS, 2 MB) with the folder
  Quake: the game, "Read Me" and an empty `id1` folder. Mount it on the MegaMac's `CD:` line,
  or in an emulator.
- `MegaMacQuake-1.0.bin`: the game alone as MacBinary.
- `SHA256SUMS`.

**The game data is not included** (it is id's): put your own `pak0.pak` (and `pak1.pak` of
the registered version) into the `id1` folder next to the game. On a MegaMac: copy the
paks onto the SD card, then onto the Mac with the SD Card Tool from the MegaMac tools CD.

### Requirements

- A 68040 with its FPU (not a 68LC040: the game says so and quits). Tried on System 7.5
  (the MegaMac) and Mac OS 8.1 (QEMU's Quadra 800).
- 22 MB of memory for the game, 36 MB are better.
- A screen with 256 colors; Quake switches the depth itself.

### What it does

- Sound through the Sound Manager at the chip's own rate.
- Keyboard and mouse: W A S D or the arrow keys, mouse look, CTRL or the button fires. The
  keys can be changed in Options > Customize controls. MEGA + Q quits at once.
- Save and load, settings in `id1/config.cfg`. A text file "Quake Options" next to the game
  is its command line (for example `-mem 20 +map e1m1`).
- On a MegaMac: the core doubles the 320x200 picture in its video scan-out (on 640x480, 800x600
  and 1024x768 desktops). The game draws straight into hidden video memory and the core's
  blitter copies the finished frame over. On other Macs the frame is drawn in RAM and the
  CPU doubles it on the way to the screen.
- Half the lines (Options > Video Options, L; `r_halflines` in the console): the 3D view is
  rendered in every second line, the others repeat it or stay black: 8.9 -> 11.2 fps in demo1.
- `bench` in the console runs demo1 with a time table per phase, written to
  `id1/profile.txt`.

No CD music and no network play.

### Source and licence

GPL version 2 (`LICENSE`). Quake is (C) 1996-1997 id Software. Build: `build.sh` (vasm on
the host, Retro68 in Docker); the release files: `release.sh 1.0`. The design notes and the
speed rounds' measurements are in `README.md`.
