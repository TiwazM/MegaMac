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
- `release.sh 1.0`: a release from the committed sources - a clean build, then in
  `build/release` the CD image without id's data (`MegaMacQuake-1.0.iso`, 2 MB: the folder
  Quake with the game, "Read Me" and an empty id1), the MacBinary and `SHA256SUMS`. It stops
  when the version in `mac_quake.h`, `mac_engine.h`, `quake.r`'s 'vers' and `ReadMe.txt`
  disagree. The version also opens the log and `profile.txt`.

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
  MegaMac's blitter copies it to the one below while the next frame is drawn. A core with the doubled
  scan-out (the DAFB's register $400, commit 7c4b697) doubles the picture itself on a 640x480,
  800x600 or 1024x768 screen. There the game draws straight into the video memory, into the
  hidden right half of the screen's rows, and the blitter copies the finished frame over.
  `-nodirect` in "Quake Options" keeps the frame buffer in RAM, `-noscan` the doubling by the
  blitter, for a comparison; the bench says `scan-out, direct`, `scan-out` or `blitter`. If
  the game crashes with it on, the Mac's screen stays in its top left quarter until a restart.

## Speed round 1 (2026-12-08)

The first version ran demo1 at **5.0 fps on the board** (M8-r5i-R6, 199.6 ms a frame). Where
the time went came from replaying captured frames on the core's own RTL: QEMU stops demo1
at `R_RenderView`, the memory goes into a Verilator build of `ap040_island.v` with the SDRAM,
L2 and VRAM models of `tb_move16.sv`, and every CPU clock is booked on the retired PC (tools
in `~/megamac-builds/quake-test`: `measure.sh`, `prof.py`, `line.py`, `mem.py`). A frame takes
12 s; the two frames used (a quiet one and a fight) were 113 and 257 ms, the board's average
in between. Now they are 94 and 193 ms.

**On the board (M9-pf3-R6, 2026-12-08): 161.5 ms a frame, 6.2 fps**, 24 % more than the first
version, with the doubled scan-out. The table of that run, in ms: spans, z, sky and water 47.3,
world BSP + edges 26.8, alias models 19.3, edge sort + span generation 16.2, surface cache 10.9,
the gun 9.8, setup 5.5, brush models 5.3, sound 3.8, HUD 2.8, particles 2.3, messages 2.3, the
copy to the screen 2.0. The replay agrees for the spans and the world edges (47 and 27 ms
between its two frames).

- **The palette**: the ROM's video driver waits for the vertical blank at every change, 11 ms,
  and Quake changes it in 392 of demo1's 969 frames. On the MegaMac it goes straight into the
  RAMDAC, through the driver's gamma table.
- **Dynamic lights**: id relights every surface whose plane a light reaches; `D_DlightReaches`
  asks whether it reaches the surface (the fight: 46 -> 14 ms of surface building).
- **Spans in integers** (`d_ispans040.s`): 48 / 61 -> 32 / 37 ms. A 64-bit MULS.L costs 3
  clocks and a 64/32 DIVU.L 19, an FP operation with a memory operand 8. The surface cache
  has rows of 16..256 bytes (`d_surf.c`); rows of 256 for all put a floor into a quarter of
  the 4 KB data cache.
- **World edges in integers** (`r_iedge040.s`): each vertex once per view, float clipping
  only for edges that cross the view's sides (the fight: 35 -> 27 ms). The box test of the BSP
  walk too.
- **Surfaces in batches** (`D_DrawBatch`), a phase at a time: one after the other ran through
  4 KB of code each, all of the instruction cache.
- `surf_t` / `edge_t`: what the edge scan reads is in one cache line (24 -> 19 ms).

Against the first version, every 10th frame of demo1..3: about 1.5 % of the pixels take the
neighbouring texel, no holes or streaks.

## Speed round 2 (2026-12-08, late)

Six frames spread over demo1 (80, 240, .. 880) replayed as in round 1: 164.3 -> 143.0 ms for the
3D view, and the copy to the screen (2 ms) is the blitter's now. **On the board (2026-12-08,
23:23): 139.3 ms a frame, 7.2 fps** (6.2 after round 1). In ms, round 1 -> 2: spans, z, sky and water
47.3 -> 41.7, world BSP + edges 26.8 -> 23.0, edge sort + span generation 16.2 -> 11.1, models
19.3 -> 16.3, the copy 2.0 -> 0.04; hardly changed: surface cache 10.9, the gun 9.4, setup 5.4. The tools
are in `~/megamac-builds/quake-r2`: `pm.sh TAG` captures and replays the six side by side (80 s),
`avg.py`, `lst.py` and `hot.py` say what every instruction waits for.

- **Drawing in the video memory** (`QG_DirectBuffer`): a byte store there costs the CPU nothing,
  while a frame buffer in RAM went through the data cache twice. -5 ms with the copy.
- **Branches**: this 68040 guesses every conditional branch taken; one that falls through costs
  ~5 clocks. The hot loops are laid out for it.
- **Records for the cache**: all the edge scan needs of a surface in one line, spans of 8 bytes
  (16), a projected vertex in one line; edges 48 and surfaces 80 bytes apart, because at 32 and
  64 their hot lines shared a half and a quarter of the cache. The edge scan 17.6 -> 11.4 ms.
- **Spans**: the z-buffer part right after the pixels and in integers, perspective correct
  points up to 64 pixels apart where a straight line is at most about a texel off
  (`d_ispans040.s`). The stray carry that round 1 could take into a block is gone.
- **World edges**: clipped vertices projected in integers, planes that both ends are surely
  inside of skipped, the 1/z gradients only for surfaces that show. 31.2 -> 27.3 ms.
- **Models** (`r_ialias040.s`, `CalcGradients`): vertices, their light and the triangles'
  gradients in integers. 10.6 -> 6.3 ms.

Every 10th frame of demo1..3 against round 1: neighbouring texels, no holes or streaks. The
frames drawn in the video memory and in RAM are the same.

### What the core could do (2026-12-08, r5i's RTL, the same two frames)

| variant | quiet | fight | L1 line fills |
|---|---|---|---|
| r5i: 4 KB + 4 KB L1 | 93.8 ms | 192.9 ms | 52k / 104k |
| 8 KB + 8 KB (128 sets) | 85.3 | 177.5 | 31k / 71k |
| 16 KB + 16 KB (256 sets) | 82.8 | 169.6 | 26k / 55k |

Same instruction counts and the same picture in all three. 256 sets still index inside a 4 KB
page. The variants are made by `l1mid.py` / `l1big.py` in `~/megamac-builds/quake-test/rtl/vl`
(the tags stay [31:10]), for simulation only: the valid, dirty and round-robin bits are flops
with a mux per set (1,024 now, 4,096 with 256 sets), which is what broke M8-r3's timing, so a
build needs them in RAM; and the sweep of the VRAM lines after a blit grows with the sets
(3 us now, 12 us with 256). A 512 KB L2: 2..3 % at best (the same frame a second time, so
that the L2 is warm: 3.0 % and 2.4 %). The first replay starts with an empty L2 and shows
nothing (0.5 % faster, 1.9 % slower).

**Branch prediction** (measured in round 2): 67,000 conditional branches a frame fall through and
are guessed taken, ~4 clocks each too many: 6 ms, 4.4 % of the frame, after the hot loops were laid out
for it. Other programs are not, so a small direction predictor should help them more.

A third of the clocks retire an instruction. The rest: 14 % data lines, 12 % the FPU, 5..6 %
a dirty line written out before the new one is fetched (a victim buffer would hide it), 4 %
refilling after branches. Doubling the frame
took 6.7 ms (the view's 152 rows); copied as it is for the doubled scan-out it takes 1.5..1.7
(simulation).

The span drawer's pixel loop is 6 instructions at a clock each and takes 15 clocks a pixel: the
rest waits for texels (and the frame's lines). About half of the quiet frame's waits are 14
clocks (a line from the L2), the others 35 to more than 63 (the SDRAM, some behind a dirty
line). An L1 of 16 KB takes it to 11.8 in the quiet frame and leaves the fight at 14.3
(`tb_px.sv` in `rtl/vl` books the waits of that loop alone).

A bench for this needs the RAM on the 16-bit bus as `tb_dmastress.sv` has it: a misaligned
store that misses the L1 drains that way, and without it single stores vanish.

`d_mipscale 1.4` in the console trades texture sharpness for 2..12 ms.

## On newer cores (2026-12-11..24)

Round 2's program, unchanged, demo1 on the board with the Mac's desktop at 640x480:

| core | ms a frame | fps |
|---|---|---|
| M9-pf3-R6, M9-romrc2-R6 | 139.3 | 7.2 |
| M9-l1k16-R6: L1 16 KB + 16 KB | 122.9 | 8.1 |
| M9-lat2-R6: L2 answers sooner | 119.4 | 8.4 |
| 0.4-pre1 (M9-pre1-R6): branch direction predictor | 114.5 | 8.7 |

The L1 gave the 12 % the replay predicted, the predictor 4 % (the 4.4 % that round 2 counted
in falling-through branches). Measure at one desktop size: a larger one cost ~9 % in the core
conversation's runs, because the scaler reads more from the HyperRAM, which the frame's
writes and the blitter share.

In ms, round 2 on pf3 -> 0.4-pre1: spans, z, sky and water 41.7 -> 36.8, world BSP + edges
23.0 -> 19.3, alias models 16.3 -> 13.1, edge sort + span generation 11.1 -> 9.4, surface cache
10.9 -> 8.6, the gun 9.4 -> 7.2, setup 5.4 -> 4.7, brush models 4.9 -> 4.0, sound 3.5 -> 2.2.
The spans gained least (12 %).

The 1.0 program (round 3, every line drawn), the same demo and desktop:

| core | ms a frame | fps |
|---|---|---|
| 0.4-pre1 (M9-pre1-R6) | 112.4 | 8.9 |
| M9-lat3d-R6: the L2 and the SDRAM take stores faster, the SDRAM controller schedules freely with open rows | 105.4 | 9.5 |
| M9-clk45-R6: the CPU at 45.4 MHz instead of 42.04 (and the second branch prediction of M9-bp2-R6, flat here at 105.35) | 97.0 | 10.3 |
| M9-l2k512-R6: the L2 at 512 KB (the block RAM the 3D unit would have used) | 94.3 | 10.6 |

In ms, 0.4-pre1 -> lat3d: spans, z, sky and water 37.1 -> 35.0, world BSP + edges 19.2 -> 18.1,
surface cache 8.6 -> 7.5, alias models 10.6 -> 10.0, edge sort + span generation 9.5 -> 9.2,
the gun 6.5 -> 6.2. Speedometer did not move on that core (its loops fit the 16 KB L1s);
Quake reads its textures, its BSP and its surface cache from the SDRAM, so the -6 % shows here.

lat3d -> clk45: every phase shrank by 0.92 (spans 35.0 -> 32.3, world BSP + edges 18.1 -> 16.6,
alias models 10.0 -> 9.2, edge sort + span generation 9.2 -> 8.4, surface cache 7.5 -> 6.9, the
gun 6.2 -> 5.7), a little more than the clock's 0.926. If the spans' waits were SDRAM accesses,
they would not have shrunk with the CPU clock, so they are mostly L1 misses that hit the L2,
which runs on the CPU clock.

clk45 -> l2k512: -2.8 %, the 2..3 % the replay gave a warm 512 KB L2 (spans 32.3 -> 31.6, world
BSP + edges 16.6 -> 16.0, surface cache 6.9 -> 6.6, alias models 9.2 -> 8.9, edge sort 8.4 ->
8.4). Few of the misses ever went past the 256 KB L2.

The 0.5 release core (M9-rel05-R6 = l2k512 + the 1351 mouse, the mouse speed and the self-loop
hold) runs it at 94.30 ms, 10.6 fps: the same, phase for phase (spans 31.57, world BSP + edges
16.01, alias models 8.93, edge sort 8.40, surface cache 6.61). The self-loop's extra clock is
only for a branch to itself, which no frame loop has.

Two switches on M9-romrc2-R6 (139.4 ms stock): `d_mipcap 1` 131.7 ms (the surface cache
32.0 -> 14.2 KB a frame, the spans themselves hardly faster: their loop waits on the access
pattern, not on the amount of texels), `r_drawviewmodel 0` 128.5 ms: the gun is ~11 ms for
~1,700 of the 2,430 model span pixels, so models cost their triangle setup, about 7 times the
world's cost a pixel.

"World span pixels", "world spans" and "world vertices" in profile.txt read 0 since rounds 1
and 2: the integer span drawer counts only the z-buffer words and the integer edge code no
vertices.

## Speed round 3: the models (2026-12-16)

**On the board (0.4-pre1, desktop 640x480): 112.6 ms a frame, 8.9 fps** (114.5 with round 2's
program on the same core). The replay now runs on the core's current RTL (16 KB L1s, the branch
predictor; `rtl/vl/rtlc`, `tb_c.sv`, `objc` in `~/megamac-builds/quake-r2`, `O=objc pm.sh TAG`):
124.5 -> 121.3 ms for the six frames.

What a model costs, in the replay: a drawn triangle has ~12 pixels on ~6 lines and takes ~2,000
clocks (setup 965, the lines 514, the calls 90, the pixels 470), ~170 clocks a pixel against the
world's ~15. The gun is 6.3 ms of it, 2.3 ms in its float clip path. Tried and dropped: z coverage
off (+4.3 ms: the spans write the whole z-buffer), every model subdivided (+6.4), none (+0.7).

- **The box test once a frame** (`R_AliasBoxTest`, `R_AliasBoxProject`, `R_AliasMakeTransform` in
  `r_alias.c`): the z coverage pass makes R_AliasCheckBBox's own test with the transform the model
  is then drawn with, and keeps both in the entity. Before, the transform was made up to three
  times a model and the box corners projected twice. -2.6 ms; every frame of demo1..3 has the
  same CRC as round 2's. `r_bbshare 0` is the old way.
- **Near vertices** (`r_ialias040.s`, `R_AliasAuxVert`): a gun vertex nearer than z = 5 sent the
  whole gun to the float vertex code; now the integer code marks it ALIAS_Z_CLIP and the clipper
  works out its view position. -0.6 ms; the gun's texels shift in the frames it happens (at most
  290 pixels, all inside the gun).

Left on the models: a one-pass rasteriser (left edge, right edge and pixels in one loop instead
of span packages) ~1 ms, the box test in integers ~1 ms. The rest of the frame is the world, whose
spans wait mostly for texels (~5 clocks a texel on top of the loop).

## Half lines (2026-12-17)

`r_halflines 1` (or L in Options > Video Options) renders the 3D view half as high, into every
second line, as Duke Nukem 3D's "do not render odd lines" did on 68k Macs: the work is saved, not
hidden. id's interleaved view for LCD shutter glasses (`lcd_x`) had the parts: `V_RenderView`
doubles `vid.rowbytes` and halves `vid.aspect` around `R_RenderView`, and `R_ViewChanged` halves
the view while `r_vshift` is set, so the projection, the frustum and every drawer (the assembly
reads `screenwidth` and `d_scantable`) work on 320x76 with pixels twice as tall. Then
`QG_HalfLines` fills the odd lines before the status bar and the menus are drawn over the view:
the blitter copies the line above (`r_halflines 1`) or fills them black (`2`); without a blitter
the CPU does. Fixed on the way: the sky (`D_Sky_uv_To_st` takes the row as a screen line), the
underwater warp (`D_WarpScreen` writes at the real row length and stretches the half view over
every line, so it needs no fill), particles (half their rows, rounded up, so they stay square),
and the models take the same paths as at full height (`res_scale`). The mip levels are the same
(they follow `xscale`), so is the surface cache. Off, demo1's CRC is round 3's.

Replay on the current RTL, six demo1 frames: 121.4 -> 94.9 ms, -22 % (-19..-25 % a frame).

**On the board (0.4-pre1, desktop 640x480), demo1: 112.4 -> 89.3 ms, 8.9 -> 11.2 fps.** In ms a frame:
spans, z, sky and water 37.1 -> 22.3, edge sort + span generation 9.5 -> 5.0, alias models
10.6 -> 8.5, the gun 6.5 -> 5.2, surface cache 8.6 -> 7.9; world BSP + edges 19.2 -> 19.1 (its work
is per edge, not per line). The fill of the odd lines is the 0.8 ms more in "2D" (2.1 -> 2.9).
Black lines (`r_halflines 2`, a blitter fill instead of a copy) run at the same speed.

## Where the time goes on the 0.5 core (2026-12-25)

The replay on the 0.5 core's RTL (10c103d: lat3, bp2, the 512 KB L2, the real `sdram_ctrl.v`
scheduler on `sdram_chip.sv`, the CPU at 45.4 MHz; `rtl/vl/tb_r5.sv`, `mk5.sh`, `obj5`, and
`KEEP=1 O=obj5 MHZK=45400 pm5.sh TAG` in `~/megamac-builds/quake-r2`, `MHZK=45400 avg.py TAG 40`),
six new demo1 frames at full height: 3D view 121.4 ms on 0.4-pre1's RTL, **104.1 on 0.5's**
(x0.857; the board's whole frame x0.839), the pictures identical. The six frames are about
17 % heavier than the board's average view (88.8 ms).

Of the clocks, 45 % retire an instruction (a third in December), 20 % are pipeline bubbles with
no miss pending (multi-clock instructions, dependencies), 11 % the FPU, 8 % data misses, the rest
store holds, multiply/divide, refills after branches and pushes. The 16 KB L1s and the faster L2
took most of the texel waiting away: **the spans are mostly instructions now**.

The span drawer (`D_DrawISpans`, 25.0 ms of the 104): the pixels 9.6 ms (6 instructions and 9.5
clocks a pixel, 46,000 pixels a frame), and the setup about as much - ~1,650 spans a frame of 28
pixels on average, each ~260 clocks: the first point 4.7 ms, the last point 3.7 ms (each a
20-clock DIVU.L and four MULS.L), the next span 1.1 ms; the 16..64-pixel block points 2.6 ms,
the z-buffer part 3.2 ms. The rest of the 104, by function: `R_ClipEdge` 6.5, `R_GenerateSpans`
6.4, `R_RenderFace` 4.0, the surface cache blocks 5.9, the BSP walk 3.9, the vertices 3.3, the
models ~8 (polyset spans 2.7, vertices 2.6, the triangles' setup), the water 3.7 (`Turbulent8`
in C with float divides + the 060 span: 17.8 ms in frame 880), the particles 5.5 (C with the
FPU: 13..17 ms in the two explosion frames, nearly nothing in the others; the board's average
is 1.5).

Left for software, estimated (board ms of the average frame): the span setup ~3 (fewer
instructions, one divide where the surface has zu = 0, a cheaper reciprocal than DIVU.L), the
models ~2 (round 3's list), the water in integers ~1 (~4 in water scenes), the particles in
integers ~0.7 (~6 in an explosion), the surface cache blocks for the 040 ~1, the edge code
(already assembly) ~2 with work: about 10 ms together, 94 -> ~85 ms, ~11.7 fps.

## Speed round 4 (2026-12-25)

Measured on the replay of the 0.5 core above, with the frames captured at `+host_framerate 0.1`:
a timedemo's clock follows real time (light styles, particles), so two captures of the same
program differed by up to 0.2 ms; at a fixed frame time three captures of 1.0 replay within
0.06 ms, frames 240, 400, 560 and 880 bit for bit (80 and 720 differ in a few particles).
`r4.sh TAG` in `~/megamac-builds/quake-r2` builds, captures, replays and compares with `b0`
(1.0); `vcmp.py` counts differing longwords, `pic.py` shows them. **Six frames: 103.87 ->
100.16 ms (-3.6 %).**

**On the board (0.5 core, M9-rel05-R6, desktop 640x480): 94.30 -> 91.97 ms a frame, 10.6 ->
10.9 fps (-2.5 %).** In ms: spans, z, sky and water 31.57 -> 30.54, particles 1.46 -> 0.96,
setup + mark leaves 4.46 -> 4.04 (the z coverage pass projects the particles), the 3D view
88.76 -> 86.60; the rest flat. Less than the replay's -3.6 %: its six frames have two explosions
and a slime pool, more particles and water than demo1's average. No difference to be seen.

- **The gradient cache** (`D_CalcGradients`, d_edge.c): the float half depends only on the
  texinfo, the mip level and the view, a 64-entry cache keyed by them gives the same values bit
  for bit; the view's 16 words are compared once a batch and at an entity switch (on every call
  the compare cost as much as it saved). 1.46 -> 0.81 ms. Only ~62 surfaces a frame go through
  the integer drawer (not ~700: a MOVEM retires once a register in the profile).
- **Particles in integers** (r_part.c, d_part.c): the spawners still write floats, the first
  visit copies them into 16.16 fields (`R_ParticleFix`), physics and projection in integers
  (64-bit MULS.L by inline assembly, one divide for 1/z), and what a frame touches in the first
  64 bytes of a 16-aligned 112-byte particle: four cache lines instead of six. R_DrawParticles
  2.66 -> 1.31 ms, the projection 2.88 -> 1.84 (its first touch of each particle misses the
  cache). The explosion frames' particles take a pixel's offset here and there, as two 1.0
  captures do.
- **The water in integers** (`TurbulentI`, d_scan.c): Turbulent8's float divide and two
  conversions every 16 pixels replaced by d_ispans040.s's points from `D_SetISpansX`'s
  gradients. Mod_LoadFaces gives every water face extents of 16384 texels from -8192, beyond
  the 256 the integer scheme holds, so the water's S and T carry 6 bits less (the points to
  1/16 texel; the adjust term scaled the same - the first version forgot it and drew bands).
  Turbulent8 1.63 -> 0.89 ms, in the slime frame 880 7.9 -> ~4; 0.8 % of its pixels take a
  neighbouring texel.
- One call of `D_DrawISpans` a batch instead of a surface: -0.07 ms, inside the noise (kept).

Left (estimated): the span setup ~2 ms (a rewrite of d_ispans040.s's per-span path, ~260
clocks a span), the models ~2 (the one-pass rasteriser, the box test ~0.3), `D_SetISpans`
little (123 FP instructions, 12 of them spills).

## The server in a fight (2026-12-27)

A timedemo never runs the server; real play does. `-hitch` (see the hitch log) on the board,
start and e2m1: a fight frame ~120 ms, the server 25-45 ms of it - frames over 0.1 s run two
world steps (the real-time speed below 10 fps) - and the 3D view still ~70 %. Pickups cost only
the palette (0.2 ms on the board).

**The fight bench** (`~/megamac-builds/quake-r2`): `snap/fight.sav` is an e1m1 save with the
player moved among the grunt group and a dog, in god mode (flags + 64), so the fight goes on
with no input. `sv.sh TAG [N..]` captures the N-th `SV_Physics` in QEMU with `-detrand
+host_framerate 0.06` (a board fight's step length) and replays it on the 0.5 core (`step` =
the captured step with cold caches, `next` = the one after it, warm); `det.sh TAG` runs 200
frames and saves at five points, and two builds whose servers behave the same write the same
files. `-detrand` (host.c, for tests) leaves out id's one `rand ()` a host frame "to keep the
random time dependent", which counted skipped frames too: without it two runs of one build
went apart within 12 frames. A board-length step costs ~16 ms there, like the board's 13-15.

**Server round 1: 16.25 -> 12.33 ms a step (-24 %)** on six frames of the fight; every
change gives the same game (the five saves of `det.sh` identical to the old build's, demo1's
frame CRC 449bae17 unchanged):

- **The clip hulls' nodes in integers** (`fclipnode_t`, model.h; `Mod_MakeFastHull`): a node
  in one 16-byte line (the dist's key, the plane, the children, the type), the axial planes
  (three in four) tested as `FloatKey (p) < key` - a float as an int that orders the same,
  +0 and -0 alike - so `SV_HullPointContents` and `SV_RecursiveHullCheck` walk them with no
  FPU and no multiply by the plane's 20 bytes; a node the two points straddle gets t1/t2 as
  before. SV_HullPointContents 4.42 -> 2.06 ms, SV_RecursiveHullCheck 2.93 -> 2.35.
- **Point caches**: `SV_PointContents` (each monster asks for its origin at every step,
  `SV_CheckWaterTransition`) and `Mod_PointInLeaf` (each monster's `checkclient` asks for its
  eye position at every think) keep 64 recent points; the BSP is fixed while a map runs, the
  caches are cleared at a spawn and with the models. Mod_PointInLeaf 0.94 -> 0.32, with an
  integer test for the planes that are exactly an axis.
- **Cvar names hashed**: QuakeC's `cvar()` walked ~150 names with strcmp, 0.44 -> ~0 ms.
- **The interpreter** stores `pr_xstatement` only where it is read (a call's return point,
  the error reports) and keeps `pr_xfunction` in a register: 1.88 -> 1.71 ms. The hitch log's
  statement count now comes from the functions' profile counters.

Left: the hull walks 4.4 ms (~40 nodes a walk of hull 0), the interpreter 1.7, the area links
0.8, `SV_FindTouchedLeafs` + `BoxOnPlaneSide` 1.0.

## Cycle counts (tb_move16, warm caches, 42 MHz)

| | clocks |
|---|---|
| lit surface texel | 4.4 |
| doubled pixel into the line buffer | 3.1 |
| FADD.X / FMUL.X, registers | 5.1 / 4.3 |
| FADD.S / FMUL.S / FMOVE.S from memory | 8.3 / 7.4 / 7.4 |
| FMOVE.S to memory, FMOVE.L FPn to Dn / memory | 10 / 7.4 / 12 |
| FDIV (integer instructions run alongside) | 29 |
| MULS.L, also 64-bit | 3 |
| DIVU.L, DIVS.L, also 64/32 | 19..20 |
