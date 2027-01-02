# AExp / Megamiga — Amiga for MEGA65

Port of the MiSTer Minimig-AGA core to the MEGA65, built on the
MiSTer2MEGA65 (M2M) framework V2.0.1. Upstream is **AExp** by sy2002 (Amiga
500 OCS). This repo is the fork **Megamiga** (johansmolinski/Megamiga,
default branch `main`), which grew A500+/A600/A1200 profiles on top.

## FORK NOTICE - Megamac (fantasy Macintosh), read first

This checkout is **Megamac** (Steve Hanff, GitHub `Tiwaz`), a fork of
Megamiga started 2026-10-20 to build a 68040 colour Macintosh that Apple
never built, on the MEGA65 R6, reusing the AP68040 island, the SDRAM path,
the RTG framebuffer/blitter, the IDE/SD engine and the M2M framework.
Johan's Megamiga is the `upstream` remote; nothing merges back. Plan,
milestones and open decisions: `doc/developers/fantasy-mac.md`.

Differences from the text below, which is Johan's/sy2002's and is kept
verbatim so upstream merges stay easy:

- The user is Steve, not sy2002 and not Johan. Commit as the repo-local
  git identity (`Tiwaz`); no `Co-Authored-By` trailer (hard rule 8 applies).
- Vivado runs in Steve's Docker container with a MEGA65 patch, not in a
  Parallels/Fedora VM. The incremental-build advice still applies. **Build with
  `VIVADO_VER=2022.2 CORE/docker-build.sh R6`** (2026-10-23): the container holds
  2022.2 (the projects' own version, incremental compile in its free tier) next
  to 2026.1, whose BASIC tier refuses `read_checkpoint -incremental` (error
  12-29181). 2022.2 cannot read 2026.1 checkpoints, so `REF=` must name a 2022.2
  build; keep the `.xpr` files in 2022.2 format (a 2026.1 run rewrites them and
  2022.2 then opens them read-only).
- The Amiga-specific "do not re-litigate" lists, profiles and roadmap
  describe the upstream core, not this fork's target.
- **M1 (2026-10-21)**: the Amiga chipset, floppy, cartridges, network, share
  folder and profiles are gone from the project; `CORE/vhdl/main.vhd`,
  `mega65.vhd`, `config.vhd`, `globals.vhd` and `CORE/m2m-rom/m2m-rom.asm` are
  MegaMac's own (the `MEGA65_Core` entity is still Megamiga's, verbatim, for the
  board tops). The CPU island and the SDRAM controller are copies in
  `CORE/rtl_mac/` (`PROVENANCE.md`); the submodule is reference only. New
  blocks: `mac_bus.v`, `mac_sdram.vhd`, `mac_video_timing.vhd`. Memory map,
  file table and the island's `MACBUS` patch: `doc/developers/fantasy-mac.md`
  "M1". `make_rom.sh` exports `MAC_OSM_*`, `MAC_OPTM_G_*`, `MAC_DEV_*` (not
  `AEXP_*`); the firmware keeps Johan's FAT32 write layer in code banks 0/1.
  Quick HDL check before a build: `BUILD_CMD='vivado -mode batch -source
  elab_check.tcl -tclargs R6' CORE/docker-build.sh` (an RTL elaboration, minutes).
  Hard rules 1, 2, 4, 5, 6, 10, 11 still apply; 3 (BRAM full) does not (the
  Amiga memory left the BRAM long ago); 8: commit as `Tiwaz`, no trailer.
- **M2M exception 22 `fb-bigendian`** (MegaMac, 2026-10-25): `ascal.vhd`
  `shift_opix` reads framebuffer format bit 5 as "big-endian pixels" (16 bpp =
  the pixel word in memory order, 32 bpp = the bytes x, R, G, B), so the VRAM
  holds the Mac's words as the 68040 writes them (dumps, a future blitter).
  The bit was unused (Megamiga's RTG driver called it "swap bytes", the
  framework dropped it); 0 keeps every other core bit-identical.
- **M2M exception 23 `fb-1to1`** (MegaMac, 2026-10-25): `digital_pipeline.vhd`
  shows a framebuffer that is smaller than the HDMI mode (in zoom/crop mode,
  and not exactly half of it) pixel for pixel in the middle of the screen
  instead of scaling it: the Mac's 832x624 inside 1024x768, 1152x870 inside
  1080p30 (`C_RTGV_832`/`C_RTGV_1152` in mega65.vhd). Other cores never
  produce that case (their native table maps exact and half sizes only).
- **M2M exception 24 `pre-autoload`** (MegaMac, 2026-10-26): `shell.asm`
  calls the core callback `PREP_AUTOLOAD` right before `CRTROM_AUTOLOAD`
  (the card is mounted, the settings file read). MegaMac's boot picture
  uses it: `SPLASH_LOAD` (firmware bank 3 `BANK_MAC`) copies
  `/megamac/splash.bin` (`CORE/tools/make_splash.py`, `CORE/splash/`) into
  the VRAM through `M2M$HYPERRAM` and sets QNICE device `C_DEV_MAC_SPLASH`
  0x010D; `mac_dafb.vhd` shows it until the Mac draws. Another core needs a
  `PREP_AUTOLOAD RET`.
- **M2M exception 25 `osm-corner`** (MegaMac, 2026-10-27): `vga_osm.vhd`
  scales a shrunken menu around the TOP RIGHT corner of its canvas
  (generic `G_OSM_CORNER`, pivot (G_VGA_DX, 0)) instead of the window's
  centre, threaded `globals.vhd HDMI_OSM_CORNER` -> framework ->
  av_pipeline `G_HDMI_OSM_CORNER` -> digital_pipeline -> video_overlay; the
  analog overlay and every default keep the original pivot. The canvas
  already sits at the HDMI picture's right edge (`hdmi_shift`), so the help
  menu now stays in the upper right corner in the 640x480 (50 %) and 800x600
  (63 %) modes too, where the centre pivot dragged it into the middle.
- **M5 SD card tool** (2026-10-25): Megamiga's shared folder lives on in
  MegaMac - `CORE/vhdl/share_buf.vhd` at `$50F3C000` (mac_bus.v's old IDE
  port, which the Mac never saw), QNICE device `C_DEV_MAC_SHARE` 0x010C, the
  firmware's bank 2 `BANK_SHARE` (Megamiga's bank-0 code with the home card
  and no menu toggle, ~3,840 words), its variables (~960 words: HEAP_SIZE
  -1152). The Mac half is `CORE/sdtool` (Retro68 in Docker, `build.sh`),
  shipped as the HFS CD image `megamac-tools.iso`. Firmware-only changes
  there still need `patch_firmware.sh`; the app needs no core build.
- **M5 Ethernet** (2026-10-28): the Quadra 800's SONIC (DP83932) as
  `CORE/vhdl/mac_sonic.vhd` at the I/O slice's $08000 (PROM) / $0A000
  (registers), behaviour = QEMU's `hw/net/dp8393x.c` (which runs the ROM's own
  "Quadra Ethernet Driver"), DMA through mac_sdram's `dm_*` port (the IDE
  board never used it; every DMA write snoops the island: L1-D via the compat,
  the L2 via `ap040_l2.v i_we/i_addr`), Megamiga's RMII MAC + the PHY management
  in `CORE/vhdl/mac_eth.vhd` (mega65.vhd `i_eth`, the 50/200 MHz MMCM, XDC
  `eth_clk50/200`), the address = 08:00:07 + the DNA's low 3 bytes; interrupt =
  NuBus slot 9 (VIA2 PA0 + CA1) in classic mode, level 3 in A/UX mode. Bench
  `CORE/sim/mac/tb_sonic.vhd`; trace status words 12..15 (`eth=/isr=/scr=/lnk=`
  in the `t` dump). No menu toggle yet. History: `fantasy-mac.md` "Ethernet".
  **sonic-coh** (2026-10-28 evening): EtherTalk crashed the Finder - the driver's
  descriptors sat dirty in the 68040's copyback cache, the DMA read the SDRAM. Now every
  DMA access first asks the island (`dc_req/dc_ack` through mac_bus.v): the compat's
  cache pushes the line if dirty (the walker's wk_* port, a second client), a write's
  line is invalidated (L1 + L2), the queue drains, then the SDRAM access. Also an L2
  store-vs-invalidate race fixed. Benches `tb_dmacoh.sv` (the island, `move16_asm/`),
  tb_l2, tb_sonic; the Mac-side `CORE/sonictest/` app proves it on the board. Then
  HTX had to stay set in the CR until the next TXP (the driver polls for it after
  RXDIS+HTX). **EtherTalk switches on M5-sonic4-R6 (2026-10-28):** the ROM driver runs
  end to end, frames on the wire; "no zones" without an AppleTalk router.
  **2026-10-29: received frames crash the Mac** (a LAN broadcast flood kills it in ~30 s): a hole
  in the island's data cache - Mac OS's 2-mod-4 stack + MISPLIT 1 split stores + DMA snoops +
  interrupts leave a stale dirty line whose push overwrites memory. Reproduced in
  `CORE/sim/mac/run_dmastress.sh`; the fix is the in-line misaligned access (one cache access
  for a longword at 2 mod 4). Fragmented images, the SD controller, the engine and the firmware's
  map are CLEARED (`run_frag.sh`). History: `fantasy-mac.md` "2026-10-29". Fixed 2026-10-30:
  the merge yields to a same-cycle snoop (sonic6, +0.098); and **MISLINE**: a misaligned access
  inside one line is ONE cache access (`ap040_cache.v` C_LOOK2/C_MERGE2, the bus unit splits only
  a line crossing; sonic7, +0.050 - which did NOT boot: a word at 1 mod 4 sits inside one
  longword but was handled with the two-word forms, bytes in the wrong lanes, Sad Mac 0F/0001
  behind a grey screen; sonic8 has the fix). Regression: `run_dmastress.sh` (2-mod-4 stack, DMA +
  interrupts), `run_frag.sh`, `run.sh`, and the directed `move16_asm/misalign.s` (every size and
  offset of a line, copyback/write-through/non-cacheable, `misalign_nc.s` with the caches off:
  `vvp work/tb_dmastress.vvp +hex=move16_asm/misalign.hex +nodma +noirq [+tmo=400]`);
  `tb_dmastress` has a RAM on the Macintosh bus, and `+latlog=N` prints every coherency
  handshake that waited N bus clocks or more and where (the "13 ms DMA starvation" of
  2026-10-29 was its 32-bit timestamp wrapping every 4.29 ms; the real worst wait is 94
  bus clocks = 3.3 us, a line push draining, 2026-10-30).
  **move16line (2026-10-30):** a MOVE16 is ONE line read and ONE line store (a `line` flag
  beside the size on every port, EA-fetch -> bus unit -> MMU -> cache -> island; the cache
  answers a line miss from the fill channel without allocating, updates a resident line in
  place on a line store, the island unrolls a line store into four queue entries), plus the
  island's next-line prefetch into the L2 for sequential SDRAM fills (`pf_*`, a third
  queue-entry flag, its own answer toggle). tb_move16 RAM -> VRAM: 55 -> 30 cold, 32 -> 18
  warm CPU clocks a MOVE16. History: fantasy-mac.md "MOVE16 as a line path". **l2-store-pace
  (2026-10-31):** move16line did not boot - the island handed the L2 the four longwords of a
  line store on consecutive clocks and the L2 dropped the second (`n_go` now waits for
  `l2_srdy && !l2_swe`); found by `CORE/sim/mac/run_pfstress.sh` (the ROM's own patterns, run
  into WARM caches), history "l2-store-pace". **fphand (2026-10-31 evening):** the FP hand-over's
  second round - the unit's staged shifter is one clock (a barrel shift), `accepted` comes
  in the last datatype-check clock (only with no exception enabled), the unit exports `last`
  so the next FP instruction's request leaves in the done clock, the release takes the raw
  `done`, a memory operand's request goes with its last beat: FADD 11 -> 9, FCMP 11 -> 8,
  FMOVE.L FPn,Dn 19 -> 12 clocks a loop turn (`tb_fdiv_irq.sv` W0..W3 = any loop body).
  History "The FP hand-over, second round". **On the board 2026-11-01 (M5-fphand-R6, +0.257 after a
  re-roll): boots, Speedometer KWhet 4.27 -> 4.35, Math 15.2 -> 15.5.** **fpu3 (2026-11-01):** the third round -
  dyadic operations start in F_BIN with the destination unpacked at accept, the alignment
  shift inside F_ADDX, the request in the P_FPU entry clock, and an FP instruction waits
  only for older instructions that can still redirect or fault (`older_live`, `ser_wait`):
  FADD 9 -> 6 a loop turn, five in a chain; history "The FP hand-over, third round". **sonic8 under the flood (2026-10-30):** no
  crash, no crawl. The "restarts by itself" of the flood runs (and the ROM-init hangs after
  them, sonic6's "VBL lost") were the firmware's `R` RAM read: `mac_sdram.vhd` raised
  `rom_busy` for the read window too, and rom_busy is the Mac's RESET (`main_rom_hold`).
  Fixed in M5-sonic9-R6 (the writer's states only). Until then never ramdump a running Mac.
  History: fantasy-mac.md "sonic8 under the flood".
- **M6.1 QDAccel (2026-11-01/02, board-confirmed on M5-fphand-R6):** `CORE/qdaccel/` - the
  accelerator is an INIT (`qdinit.c`, a Retro68 flat code resource: no BSS, `_NewGestalt` by
  `.word 0xA3AD` because Multiverse inlines it as plain Gestalt, boot markers through unused
  blitter registers, a parade icon) patching `_StdRect`/`_StdBits`: solid fills (a type 0 PixPat
  of all 0/1 bits -> the port's bkColor/fgColor; QuickDraw's `patXData` expansion is STALE after
  a colour change, `pat1Data` is not the pattern in 7.5) and same-size srcCopy screen copies on
  `rtg_blitter`, `ShieldCursor`/`ShowCursor` around every blit (the cursor's VBL task
  otherwise restores a half-done fill), `_FlushCodeCache` after it. QDAccel the app = the
  monitor (counters, reasons, the switch, Gestalt 'MMqd'), QDBench the numbers: EraseRect/
  PaintRect 5747 -> 2384 us, CopyBits 300x200 10345 -> 2245 at 8 bit; dithers, regions,
  ScrollRect (an update region), text stay the ROM's until M6.2 (the `_BitBlt` hook, as
  NuBusFPGA's INIT: the ROM hands over the clipped rect and the expanded pattern). The
  extension's state block is readable with `ramdump.py` at the resource base + `nm acc`.
  **fpu3 was a board regression** (error 10 / F-line three times where fphand passes; the
  upstream suite does not catch it) - **fline-fix (2026-11-03, 8af6aec)**: `eaf_quiet` counted an
  ordinary store in EX as quiet (its `st_v` is set by EX, from `dk == DK_MEM`), an FP instruction
  went in behind a bus store, and the unit's one-clock unimp pulse was lost in the store's WB
  stall; fixed (DK_MEM is live, the pulse is held in `fp_unq/fp_usq`), found by the new random
  island bench `run_rand_isl.sh` (seed 5). Run `OLD=<commit> run_funimp_isl.sh` and
  `run_rand_isl.sh` after every hand-over change. **M5-fpu4-R6 on the board (2026-11-04): Speedometer's
  1-bit to 2-bit switch corrupts pointers (an exception recursion with the SP in the void, the ROM's
  region walk through $FFFFxxxx, a record pointer with its high word replaced); the fallback
  M5-fprevert-R6 (fphand's three FPU files on fpu4's placement) fails the SAME way with extensions
  on and passes with them off, so the FPU rounds are cleared and the suspect is the software
  (the 2026-11-02 QDAccel INIT with the `_BitBlt` hook first). Firmware `G` = the masked single-shot
  trace watch (address, mask, any data); the low-memory write entries carry the SDRAM address
  ($00100AF0 = DSErrCode). `CORE/fputest` = FPU Test, the self-checking stress app (on the tools
  ISO). History: fantasy-mac.md "2026-11-04".** `ramdump.py`
  reads all of the Macintosh's 60 MB since M5-fpcon-R6 (2026-11-06; before: the first 31 MB). History: fantasy-mac.md "M6".
- **M6.3 pattern fills (2026-11-07, board-confirmed):** dithered and colour patterns at the `_BitBlt`
  hook (`PatFill` in `qdinit.c`): eight strided fills, one per pattern row - a row that repeats within
  four bytes as a fill with BPP told as 4 (the engine cycles all four bytes), the rest as copies from
  the rows laid out behind the screen (VRAM below $1F0000, cached). The ROM's frame: `PATROW` 0 =
  4-byte rows. `PatCheck` (on the tools ISO) compares the blitter's fills with the ROM's at every
  alignment AND reports who did them (a refused fill matches the ROM for free). QDBench FillRect
  gray/dkGray 6944 -> 2868 us (lost again the same day to the MemTop gate, see M6.4 version 4). Also 2026-11-07: the first web page (iCab, amiga-news.de); MacTCP's
  name-server row must be domain "." + Default. Open: the ROM's Ethernet driver fails to open on some
  boots (AppleTalk falls back to LocalTalk, the network extension gets an X); the trace filter
  `f50F0A000FFFFE000` confines the ring to the SONIC's registers to catch a failed open.
- **M6.4 text (2026-11-09; correct on the board, but SLOWER than the ROM, so off by default):**
  `_StdText` patched (`PatchText`): the ROM renders into a 1-bit offscreen port, the bits are staged
  in the VRAM at $1F8000 and ONE template blit (CMD 3) draws them in fgColor/bkColor; an install-time
  `TemplateCheck` leaves text with the ROM on a mismatch. TextCheck on the board: all 17 cases match
  the ROM. QDBench at 8 bit: 1 char 308 -> 771 us, 10 chars 669 -> 1072, 43 chars 1988 -> 2040 (a
  fixed ~460 us a call, break-even beyond 46 characters), so `acc.textOn` is 0 after a start (the
  monitor's `t`, TextCheck and QDBench's blitter column switch it on). Text needs a glyph cache in
  the VRAM (no ROM rendering) and a cheaper blit to win. Inverts/XOR/hilite need a blitter ROP =
  next core build; the hook's `bbModes`/`bbRing` record which modes the screen really gets.
  **Error 28 (first board run) = the ROM's VBL stack sniffer (ROM $A296)** caught the extension on
  its private stack in the one instruction where StkLowPt ($110) was restored and the SP not yet;
  fixed and board-confirmed (b3f6b74): $110 is cleared BEFORE the stack switch and restored AFTER the
  switch back. Rule: only the extension's own C code runs on `pstack`, never a ROM drawing procedure
  (refusals answer through `long *rom`, the entry jumps to the ROM on the caller's stack). The ROM
  is readable at `FFF00000 + offset` (`ramdump.py`); the state block of a running Mac is found by
  scanning a RAM dump for `MMqd`.
  **Version 4 (2026-11-09, board-confirmed 2026-11-14: PatCheck all lines on the blitter and matching,
  QDBench FillRect gray 6944 -> 3048 us, an old port's EraseRect 2564 vs 2597 for a colour port):** (1) the `_BitBlt` hook's pattern gate
  was bounded by MemTop ($108 = $37E7C0 on a running System 7.5, far below the application heaps):
  every application's dither went to the ROM since the 2026-11-07 review (QDBench FillRect gray
  6944 us with and without the extension); now `acc.ramTop` (BufPtr / Gestalt 'lram'), refusals
  counted in `bbGate`. A refused fill matches the ROM, so read PatCheck's "on the blitter" COUNTS.
  (2) `PatchRect`/`PatchBits` take old-style GrafPorts whose `portBits.baseAddr` is the main
  device's (classic colours through QDColors $8B0 + Color2Index, cached per ctSeed; copies only
  black on white); text stays refused there. That saves only the ROM's front end (the hook did
  these blits already) and old ports were 2.4 % of the rectangle calls on the measured boot.
  Counters `opCalls/opDone/opOff`, PatCheck and QDBench have old-port cases. `qdctx.h` = the block.
  History: fantasy-mac.md "M6.4" and the three 2026-11-09 entries.
- **M6.5 raster ops + cache sweep (2026-11-14, M6-rop-R6 at +0.208, board-confirmed: BlitTest/PatCheck all OK, QDBench EraseRect 60x16 295 -> 157 us, InvertRect 400x300 3.6x, srcOr 5.7x; the invert verb in PatchRect as an XOR fill: InvertRect 60x16 514 -> 133 us, board-confirmed):** `rtg_blitter.vhd`
  register $26 `ROP` (1 OR, 2 XOR, 3 BIC with the old byte; reads back; the plane-mask read-modify-write
  path, every command) - the inverts (notPatXor = every selection/caret) and srcOr copies at the `_BitBlt`
  hook. And **blit-sweep**: when a command ends, the island's L1 data cache drops its VRAM-tagged lines
  (write-through, never dirty; `ap040_cache.v` `C_SWEEP` with `sweep_vram`, 2 clocks a row, ~3 us) and the
  CMD busy bit is held meanwhile (`main.vhd` `p_sweep` -> `vinv_req/vinv_ack` through mac_bus/island/
  compat -> `rtg_blitter m_hold_i`), so the extension flushes NOTHING after a blit (the `_HWPriv` CPUSHA
  pushed every dirty RAM line and emptied the cache: ~265 us a blit). Extension version 5 (`hwRop`,
  `bbRop[]`, `flushSel` 0 = no flush); BlitTest/PatCheck/QDBench have ROP and sweep cases. Benches
  `tb_blitter.vhd` (nvc) and `tb_vinv.sv` (the island; in `run.sh`); the six island benches got the
  new ports. History: fantasy-mac.md "2026-11-14".
- **Floppy: line (2026-11-07/08, builds M6-flp-R6, M6-flp2-R6):** a raw floppy image as a small
  WRITABLE REMOVABLE SCSI disk (ID 1, `mac_scsi.vhd`'s third target, INQUIRY RMB) in unit 0's
  address space behind the disk image: [disk][floppy][128 virtual blocks beyond the engine's sector
  count, served by the firmware's ATA server as zeros]; on the target the virtual blocks come first
  (0..127), the image behind them. Menu line 4 (manual load 3, `C_DEV_MAC_IDE2`), `/megamac/floppy.img`
  auto; needs the Disk: mounted on the same card; raw images only (DC42 and NDIF files are refused
  with an explanation). **The Mac side is the Floppy driver extension `CORE/flpdrv/flpinit.c`**
  ("MegaMac Floppy" on the tools ISO, Extensions folder): a DRVR for ID 1 that polls the target each
  second, posts the disk-inserted event (the Finder shows the image a second after the mount), reads
  and writes through the old SCSI Manager API and ejects with START STOP UNIT - because the disk's
  Apple HD driver never looks at a target after boot (2026-11-08 trace: it polls ID 3 = the CD-ROM
  driver, never ID 1; the first design with a borrowed driver + synthetic map needed a restart). The
  target has NO medium until a mount (FLOP_BASE 0 sectors; FLOP_PREP 0 then 128 + image, the 0 -> n
  step is what raises mac_scsi's medium-changed). **Board-confirmed 2026-11-09** (flp2 + the patched
  firmware: the first image mounts without a restart; write/eject/re-mount still to be tried).
  Gap: `state_o` lacks unit 2 (the firmware cannot
  see a Finder eject). History: `fantasy-mac.md` 2026-11-07 (late) and 2026-11-08.
  **M2M exception 26 `typematic-time`**: the OSM key repeat is time-based (`IO$CYC_MID`;
  `sysdef.asm` DLY 305 / SPD 38 ticks) - the iteration counts crawled with the busy main loop.
- **M2M exception 27 `vga-from-hdmi` (2026-11-15, from z486 f8eb69a):** the VGA connector shows the
  HDMI picture - `digital_pipeline.vhd`'s `VGA_OUT_HDMI` block registers the scaler's output with
  the menu on the HDMI clock (black outside the picture, syncs in the mode's polarity, the DAC on
  the HDMI clock, `pblock_vga` in the four board XDCs on it); the analog pipeline's VGA outputs are
  open in `av_pipeline.vhd`. Before, the analog output carried only `mac_video_timing.vhd`'s
  placeholder raster (the Mac's picture exists only as ascal's framebuffer). 1080p30 is no VGA
  timing; the 60 Hz modes are. Build M6-vga-R6 (+0.249, 93.8k LUTs), board-confirmed (the Dell at 1024x768 60 Hz) = the REF. History:
  fantasy-mac.md "2026-11-15".
- **800x600 (2026-11-15 evening):** the core had not shown it since M4-video (2026-10-25): `mac_dafb.vhd`
  took the size from the sensed monitor type alone; under the VGA sense it now follows CTRL1's row
  stride (832-byte rows = 800x600: $0D0/$1A0/$340; 640x480 = $100/$200/$400), `tb_dafb` has the cases.
  The choice is the Mac's own Monitors > Options (kept in PRAM, on the card as pram.bin) - a core menu
  entry for it was built and taken out the same day (the ROM writes the PRAM bytes back from elsewhere;
  two switches for one choice). `CORE/tools/pramdump.py` reads the PRAM over the firmware's `M`.
- **Doubled scan-out, DAFB register $400 SCAN (2026-12-08, the drawing round; in builds M9-pf-R6 and M9-pf2-R6; the
  build boots, the register itself is untested until the Quake port uses it):** `mac_dafb.vhd` - a word at `$F9800400`: bit 0 = the scaler is handed HALF the mode's width and
  height (320x240 for 640x480, 400x300, 512x384: the framework shows an exact half 2:1; the 832x624 and
  1152x870 halves are scaled), the frame's top-left quarter fills the screen with every pixel doubled; bit
  1 = packed rows (the stride halved too: a 320x240 frame contiguous at 320 bytes a row at 8 bit); the base
  stays the mode's; 8/16/32 bit only (ignored below 8); a reset clears it. Reads back `$4D` in the high
  byte + the bits (a real DAFB and QEMU read 0 at $400: `(*(volatile unsigned short *)0xF9800400 >> 8) ==
  0x4D` = the register exists). For the games (Quake doubled its 320x200 frame with the blitter, 7 ms a
  frame): write 1 (or 3), draw the frame into the top-left quarter (or the packed rows), restore the
  screen's contents and write 0 at the end. Bench `tb_dafb`. History: fantasy-mac.md "2026-12-08".
- **VRAM read prefetcher (2026-12-08; build M9-pf2-R6 = rounds 1-3 + SCAN, +0.125 from M9-pf-R6, 88.0k LUTs; **on the board 2026-12-08 evening = the REF: boots, Speedometer runs through, the ROM's drawing rows +30-50 % at every depth - B&W ~0.5 -> 0.77, 2 bit ~0.5 -> 0.68, 4 bit 0.72 -> 0.98, 8 bit 1.33 -> 1.56, 16 bit 1.50 -> 1.77, Color Ave. 0.99 -> 1.15, Graf ~0.5 -> 0.74; CPU 2.41, integer average 2.79, FPU 1.13 = flat. **BUT PatCheck halts the Mac on pf2** (the island's double-fault halt, h=01, `be=0` = no bus watchdog, the last retired PC in the System's fill at $A88E0; cause open - r5i to be tried, the ring with the VRAM filter `fF9000000FFE00000`), and the new random stress `CORE/sim/mac/tb_vstress.vhd` (the chain under the island's mix with the 16-bit port, busy bursts, the expander) found WRONG READ DATA: two fetches in flight sharing a line INDEX - fixed (`idx_used`, 2026-12-08 evening). **The bisect: QDBench with the INIT out halts pf2 at the ROM's srcOr RMW loop, runs through on M8-r5i-R6 and on M9-pf3-R6 (pf2 + the fix, +0.245, 88.0k LUTs) - the index collision was the halt. **M9-pf3-R6 board-confirmed with the INIT on 2026-12-08 night = the REF: PatCheck all ok (every line on the blitter), QDBench through; the ROM's own drawing is 4-20x November's (EraseRect 400x300 1257 us, CopyBits 300x200 1225, FillRect gray 1153, DrawText 43 chars 90), so the blitter's gains are now the solid fills/copies/inverts/srcOr (1.9-4.4x), dithers at parity, text LOSES beyond ~10 characters (43 chars: ROM 90, blitter 135) - next extension change: a text length cap at 8 bit = **extension version 11 `textMax` (12; board-confirmed 22:30: short strings 1.2-1.8x, long ones to the ROM); the drawing glitch WITH the INIT = the Finder's marquee leftovers = a RACE: the blitter's start waited only for the FIFO's output and the combiner to be quiet (a heuristic from the Amiga's synchronous writes), while the island's fire-and-forget VRAM writes sit in vramfp's queue, the stream and the expander - a cursor restore's 64 longwords were still queued when the marquee's XOR read the bytes. **blit-drain (2026-12-08 late night, build M9-pf4-R6): `hr_vram_quiet` also takes the core side's "no VRAM write pending" (vramfp/vexp/rtg_vram idle outputs, registered, two ASYNC_REG flops into hr_clk, CORE.xdc); tb_vstress checks quiet => landed (red with the old condition); PatCheck has four marquee cases**; Speedometer on pf3 = pf2's run (B&W 0.77, 8 bit 1.57, 16 bit 1.78, CPU 2.41, integer 2.79, FPU 1.13, headline 1.158)**; a `REF=` incremental SYNTHESIS gave 100 phantom Synth 8-295 loops in the untouched mac_asc DSP - `NO_REF_SYNTH=1` cleared them):** `mac_vramfp.vhd` - 32
  lines of 16 bytes, 8-word fills (`rtg_vram.vhd` half fetch `lf_half_i`/`lf_a4_i`), a stride detector
  on longword addresses that prefetches the line at the repeated delta (vertical loops at any stride,
  sequential walks with 32-byte block fetches and one line further when the target is cached or being
  fetched), one fill at a time with F_DONE's settle clock; coherence: a fill starts with the queue
  drained and the port idle, a write into the line being fetched spoils the fill, a write into another
  cached line in a fill word's clock drops the line. Bench `CORE/sim/mac/tb_vchain.vhd` = the WHOLE
  chain (vramfp, expander, adapter, avm_fifo with `axi_fifo_sim.vhd` for the XPM FIFO, rtg_wcomb,
  avm_arbit, a HyperRAM model with hyperram_ctrl's timing) under the ROM's loop shapes with data checks;
  bus clocks: a cold line read 36 -> 28, a vertical RMW row 42 -> 25, a horizontal longword 10.6 -> 6.8,
  sequential line reads 24 -> 15. **Round 2 (same day): two fetches in flight** - `rtg_vram` state `S_LF`
  issues a presented fetch's read while the previous one's words arrive (`lf_take_o`, a two-entry
  queue of word counts; a streamed write may pass between the reads), `mac_vramfp` keeps the presented
  fetch and a two-deep in-flight queue (`d0`/`d1`), the write stream runs during fetches, a write into
  any fetch's line (in flight or presented) spoils that fetch: a vertical RMW row 42 -> 18.2 bus
  clocks, vertical reads 38 -> 16.2, sequential line reads 24 -> 13. **Round 3 (afternoon): MERGE instead
  of spoil** - a fetch's words go into a line buffer (one per fetch in flight), a write into a line being
  fetched goes into the cache at once and marks its bytes in the fetch's written mask, the buffer is copied
  in behind the words skipping them (the fills' and copies' right-edge read no longer misses: tb_vchain's
  `edge_fill` 67 -> 39.5 a row); the detector also fires on a period-2 pattern (a delta equal to the one
  two reads back: the two edge reads a row) and predicts one period on; a fetch is presented when no
  queued or streaming write targets ITS line (`v_qdem`/`v_qpf`), and the adapter issues a presented fetch
  before a streamed write. Run tb_vramfp AND tb_vchain (run.sh) after any change to the VRAM path; a
  bench's memory model must queue a read issued during a burst, as the FIFO does. History:
  fantasy-mac.md "2026-12-08".
- **M2M exception 29 `sd-stop-after-block`** (MegaMac, 2026-12-15; from MegaPPC 17ba34b / z486 c7a4791):
  `M2M/vhdl/QNICE/sdhost.vhd`'s SPI read path sent CMD12 straight behind CMD18 when an engine run parked in
  `P_RD_TOKEN` (no ring room, the SD clock stopped) was preempted by a QNICE access, before the card's first data
  token - a card in SPI mode then answers the NEXT read with 512 zeros and a valid CRC, no error (the firmware's
  FAT, or the Mac's block). Now that run takes the one block the card has ready and drops it (`p_drop`: not stored,
  not counted, the engine asks for it again), then CMD12 follows a whole block as at every other end; `p_drop` is
  cleared at the controller's reset. The native path is unchanged (data and command lines are separate there). The
  tray card is in SPI mode after a JTAG load unless it was re-inserted (the MEGA65's own boot read it in SPI, and a
  card leaves SPI only when it loses power), so the SPI path is the one running in the board tests. Benches brought
  over from z486 into `CORE/sim/`: `sd_card_model.vhd` (G_ABORT_ZERO), `tb_sdhost_qmix.vhd` + `run_sdhost_qmix.sh`
  (36 cases: the old file fails all 18 SPI ones, the fixed file passes 36/36), `tb_sdhost.vhd` + `run_sdhost.sh`
  (z486's card behaviours). **Hardening (2026-12-16):** z486's whole `sdhost.vhd` (1cc7764: a card left mid-read
  takes CMD12 before CMD0, a failed native init tried once more before SPI and a failed SPI init once more, late busies
  (C_BUSY_START, C_TMO_BUSY 1.5 s, SPI: four FF bytes before every command but CMD0/CMD12), a late SPI data response
  searched bit by bit, a native data block starts on all four lines low) ported as is - the same entity and
  instantiation: `run_sdhost.sh` 8/8 (was 2/8), `run_sdhost_qmix.sh` 36/36. History: fantasy-mac.md "2026-12-15: the
  SD host" and "2026-12-16: the SD host hardening". **The native bus too (2026-12-25 night, from MegaPPC 1dbc398;
  build M9-sdnat-R6 incremental from M9-rel05-R6 at +0.118, saved with fw/; ON THE BOARD 2026-12-26 00:33 IT HUNG
  8.1's boot at the Finder's launch (the desktop pattern, no menu bar, the Finder in its event loop, no SCSI traffic)
  on the card in NATIVE mode, where M9-rel05-R6 with the same firmware boots; **2026-12-26 12:21-12:40: 9 of 9 boots to
  8.1's Finder with the inbox on the native card** (a JTAG load + 8 firmware `r` resets with HDMI captures, sdhost register
  6 = 0035 every time), so Steve took the build: **M9-sdnat-R6 + fw/patched-inbox2.bit = the REF and the 0.5.1 core**; the
  one hang (with the first inbox firmware, before bit 30) stays unexplained, 1 in 10):** `N_RD_START` had the same shape - a run parked for ring room and preempted went to CMD12 at once
  with the card holding the next block ready; MegaPPC's board (a native card at 50 MHz, the Mac reading its disks)
  failed 30 of 30 firmware mounts with FAT32$ERR_CHAIN, 30 of 30 ok with the fix. Now the native run takes and drops
  that block as the SPI one does (`p_drop` cleared in N_RD_CMD and at the stop). MegaMac's file was the identical code
  (comments apart); a card is native only after a re-insert with the machine on, which is why our board runs did not
  meet it. Both benches pass; the card model has the stale block for SPI only, so no bench is red without the fix.
  History: fantasy-mac.md "2026-12-25 (night): the SD host's native bus".
- **Menu lines and the framework's load-status poll (2026-11-15 night, M6-lines-R6):** " ROM: ROM:<Load>"
  and the vanishing disk names: `OPT_MENU_GETKEY` polls each manual CRT/ROM device's CSR STATUS and flips
  the line's loaded flag; the ROM loader's STATUS is OK after `MAC_RELEASE`, the three disk lines shared
  the IDE board's one STATUS. `ide_board.vhd` keeps it per line (`q_lst`, `qnice_line_i`), `DISK_AUTO`
  writes OK, and the names of the start-up mounts (ROM, Disk, CD, Floppy; `AUTO_NAMES`) go into the
  lines through **M2M exception 28 `auto-names`**: `HELP_MENU` calls the core callback `OSM_HEAP_READY`
  right after `OPTM_HEAP` exists (it is 0 until the first menu open, so a name written at start went
  nowhere since 2026-10-29). The ROM is "loaded" when its file is on the card, NOT by the loader's
  STATUS (the auto-load never writes it - that held the Mac at the logo once). Board-confirmed on
  M6-lines2-R6 (+0.231, the auto-names firmware patched in) = the REF. History: fantasy-mac.md
  "2026-11-15 (night)".
- **4-bit screens (extension version 7, 2026-11-15 night; board-confirmed at 16 colours: PatCheck all ok, QDBench EraseRect 400x300 24390 -> 3676 us, CopyBits 4.4x, InvertRect 4.4x, Speedometer's 4-bit row 0.44 -> 0.72; text 0.9x there, ~40 us a refusal, unexplained):** solid fills,
  inverts and same-parity copies at 16 colours on the blitter - every operation twice, the packed
  screen (half bytes at odd edges through the plane mask, `BltFillM`/`BltCopyM`) and the expander's
  8-bit shadow at VRAM + $200000 (the scaler shows the shadow, which the expander fills from CPU
  writes only). `Scr.nib/pitch`, `NibFill`/`NibCopy`; dithers and text stay the ROM's at 4 bit;
  counters `nibFill/nibCopy/nibOdd`; PatCheck compares packed bytes and opens with the depth and the
  version. A packed copy is THREE commands a row set (left half byte, whole bytes, right half byte):
  the blitter's line buffer covers an in-row overlap only inside ONE command, so `NibCopy` runs them
  right to left when the destination's bytes start behind the source's (PatCheck's wide srcXor/srcBic
  copies failed at the first byte, first board run). The dithers at 4 bit (the ROM's take 24 ms for
  400x300, 3.5x its 8-bit time): `PatFillNib` = BPP-4 strided fills with masked edges on the packed
  screen, the shadow's rows from the expanded nibbles (a fill or scratch rows); board-confirmed
  2026-11-15 (PatCheck: every dither and ROP paint on the blitter and matching; QDBench FillRect gray
  24206 -> 4366 us, patXor gray 4.0x; Speedometer's 4-bit row unchanged at 0.71: the monitor says it
  is TEXT - 25060 StdText calls, 24978 refused at 4 bit, against 7054 BitBlts - so text at 4 bit is
  the next 4-bit gain, and it needs a NIBBLE TEMPLATE MODE in `rtg_blitter.vhd` (a set bit = one
  nibble through the RMW path, mask from the bit pair), a core build; the glyph cache itself is
  depth-independent). **Nibble template (2026-11-15 late night, build M6-nibtpl-R6 at +0.249 = the REF;
  board-confirmed: TextCheck at depth 4 all 17 cases match, PatCheck all ok; but SLOW - 47 us a glyph
  against the ROM's 31 with two commands a glyph, so 4-bit text was OFF by default, `acc.nibText`,
  the monitor's `n`. **dst2 (2026-11-16, M6-dst2-R6 at +0.060 = the REF, board-confirmed):** the
  nibble template with TCTRL bit 7 writes the shadow in the same command (DST2 $2E/$30, DSTRIDE2
  $32: a second pass per line from the line buffer, a byte a pixel; bit 7 reads back) - extension
  version 10 `hwDst2`, one command a glyph, 4-bit text ON by default there: QDBench at depth 4
  1 char 314 -> 186 us, 43 chars 1592 -> 970 (1.6x), Geneva 9 1.2x, ~19 us a glyph against the
  ROM's ~30; QDBench's third column "2 cmds" measures the old way in the same run. Also in that
  build: the help menu at 800x600 at 50 % (8-pixel cells) instead of the uneven 63 % - the reason
  z486's menu looked cleaner; board-confirmed.):**
  (continued below) **Copy from RAM (2026-11-16, ram-copy, build M6-ramcopy-R6 at +0.095 = the REF;
  board-confirmed: PatCheck "GWorld copy" 15/15, QDBench's GWorld row 10638 -> 6250 us, 1.7x - the
  reader's four-line FIFO = M6-ramcopy2-R6 at +0.249, 5747 us, 1.8x; the one-time cache push = RCTRL
  $2C bit 0 `pushed` (the extension's `cpusha dc` before the copy, the reader handshakes the first
  line only) = M6-ramcopy3-R6 at +0.249 = the REF, 4405 us, 2.4x: the pace left is the SDRAM's two
  slots a line; Marathon
  gains NOTHING - it copies its frame with its own loop, never CopyBits - Speedometer 16 bit 1.20 ->
  1.35 does):** `rtg_blitter.vhd` CMD 4 copies from the Macintosh RAM (RSRC $28/$2A, a 32-bit address,
  reads back) - a game's frame (CopyBits from an offscreen buffer; Marathon's 640x480 a frame ~40 of
  its 85 ms, the ROM's at 12 fps full screen). The lines come from `mac_ramblit.vhd` (bus clock:
  the SDRAM DMA port's 16-byte line reads behind the island's coherency handshake, the next line's
  handshake overlapped, the SONIC's bank map) over a toggle handshake; main.vhd shares the DMA
  port and the handshake between the SONIC and the reader (arbiters); `sdram_ctrl.v dmRD` = the DMA
  port's own line copy (fpRD is the 68040 port's and gets overwritten). Bench: tb_blitter's ten
  `ramcopy` cases with the handshake count. Extension version 9: `hwRam` (read-back, 32-bit mode,
  no VM), the hook takes RAM-source CopyBits of the screen's depth and ctSeed at 8/16 bit
  (`rcCopies/rcWhy`), PatCheck "GWorld copy", the monitor's line, QDBench's GWorld row measures it.
  Run `tb_blitter` (run.sh) after any change to the blitter or the reader.** `rtg_blitter.vhd` template with BPP 0 = a nibble a bit (two bits a lane, PAT's high
  nibble, every byte RMW with a per-byte nibble mask, JAM1/JAM2), TCTRL bit 5 ODDS / bit 6 ODDE for
  an odd first/end pixel (never written, no template bit), TCTRL reads back (`BltHasNibTpl`);
  `tb_blitter` has eight nibble cases. Extension version 8: `hwNib`, PatchText at 4 bit = nibble
  template on the packed screen + byte template on the shadow per glyph; TextCheck at 4 bit. The ROM's BitBlt
  (ROM $2A87A) IGNORES PATVMASK when PATROW is 0: the expansion is 16 longwords, line y takes
  EXPAT[y & 15]; the hook takes n = 64 there (PATVMASK + 1 was 64 at 8 bit, 1 at 4 bit). The ROM
  is readable with capstone from `~/Desktop/megamac/quadra800.rom`: the writers/readers of a BitBlt
  frame local are found by its a6 offset (`xx2E FF72` = PATROW, `FF76` = PATVMASK, `FF78` = EXPAT).
  History: "2026-11-15 (night)".
- **Glyph cache (extension version 6, 2026-11-14/15):** text through a cache of glyph bitmaps in the
  VRAM (`GlyphRender`/`StrikeFor`/`PatchText` in `qdinit.c`): each glyph of a strike rendered once
  by the ROM, a string = one shield + one template blit per glyph; `textMin` 1; counters
  `txBlits/txMiss/txReset`. Two ROM quirks matter: a glyph's ink beyond its own bitmap is cut when
  it ENDS a string (so a glyph is rendered alone AND followed by spaces, `wend` for the last glyph)
  and the underline runs under the spaces (the underline rows come from the alone render).
  TextCheck: 17/17 on the board (89072c2). **QDBench 2026-11-15: text wins at every length** (1 char
  317 -> 164 us, 43 chars 1980 -> 749), so text is ON by default since then (`acc.textOn` at install).
  BlitTest's fixed-cost rows: shield 8 us, registers/busy/64x1 ~0, 60x16 16, the old flush 0 - ~150
  of a small blit's 183 us are QuickDraw's entry + the extension's checks (next: a `_Microseconds`
  profile inside PatchRect). Speedometer colour: 8 bit 0.873 -> 1.198, 16 bit 0.824 -> 1.197 (Quadra 605
  = 1.0; 1/2/4 bit untouched at ~0.5). Against Speedometer's Quadra 800 record: integer average 1.84 vs
  1.88 (array/loop code above, Dhry/Permute/KWhet below), FPU 0.93 vs 0.98, disk 4.45 vs 1.90, 8/16 bit
  1.26 vs 1.25/1.29, 1/2/4 bit and Graf at half. History: fantasy-mac.md "2026-11-15" and "(late)".
- **sonic-cdc (2026-11-07, board-confirmed):** EtherTalk failed to start on ~2 of 5 boots ("the
  built-in LocalTalk port will be used instead", the network extension with an X): the Sonic driver's
  open runs a LOOPBACK SELF-TEST (RCR LB bits 0x200/0x400/0x600, a 0x53-byte frame to itself, 50 ms,
  byte compare), and `mac_sonic.vhd` set the frame length and loopback flag in the same core clock as
  the request toggle while `p_mac` synchronises the toggle in 3 stages and the data in 2 - the MAC side
  could act on the PREVIOUS frame's length and flag. Fixed (`ES_TX_SEND2`: the data a clock before the
  toggle). M5-sonic10-R6 (+0.360) = the REF. Tools for the next network question: the trace filter
  `f50F0A000FFFFE000` confines the ring to the SONIC's registers (whole boots fit); the driver's code is
  readable from RAM (its base from the ring's PCs) and disassembles with capstone; the trace records the
  high half of the driver's longword register accesses (always 0). **sonic-stale (2026-11-17):** the
  second cause of the failed EtherTalk start - the model's MAC side kept every frame from the wire in
  its 8-slot ring through a reset and a boot (the real chip receives nothing with the receiver off),
  and at the driver's RXEN delivered the backlog first: the load-CAM waited behind one frame (139
  unbounded polls in the ring of a captured failed boot) and the self-test's loopback copy found no
  free slot, lost, no echo. Fixed: frames ending while RXEN is clear are dropped, CR RST empties the
  ring; tb_sonic has the case. Also the trace's status words 32..36 (`dmn/dcx/dmx/lcd/lcc`, the serial
  dump's third line) count the SONIC's DMA path since the reset. Capture method: the filter
  `f50F0A000FFFFE000` + a reset loop reading `scr=` (RXEN = a good open) from the status words
  (history "2026-11-16/17"). **2026-11-19: M6-lbwire-R6 STILL fails the open** - the pure case (an
  empty ring, no wire frame possible, one echo delivered, rejected); SONIC Test's `sonic-drv` rounds
  (the driver's exact frame: a stack buffer at 0/2 mod 4, fresh data, no flush) 50/50 ok, so the chip,
  the DMA and the coherency are cleared; the driver's self-test (en51 `$124752`) = EAttachPH $809B,
  async ERead, EWrite of one 97-byte fragment, ioResult polled 4 ticks, 83 bytes compared, and its
  failure routine `$123A50` tears the driver down (SIntRemove, DisposPtr), so `_Open` fails at once
  after a failed boot (`sonic-open` x50: all -23 in 1..2 ms; valid only after a good boot with .ENET
  closed). Next: `trace-pair`/`trace-ms` (mac_trace records both halves of a longword and a ms byte;
  build M6-trace-R6) and the ring of a failed open: 0..1 ms echo-to-close = a rejected echo, ~66 =
  the ERead never completed. History "2026-11-19". **FOUND 2026-11-24 (sonic-txcfg, be90a68):** the
  transmit's config-word read used the PREVIOUS descriptor's base (f_base set in the same clock) - after
  the LCAM that is the CAM descriptor + 16, its field 1 = the RRA's first buffer pointer, bit 13 = CRCI,
  the echo 4 bytes short; seen with **sonic-dmatrace** (ee3f6ac: the SONIC's DMA accesses as ring
  entries, firmware `e`/`E`, `sonicframe.py`). Rules: no RAM read before the Finder is up (a 64 KB
  dump starves the disk service: "System file may be damaged"); arm the trace >= 60 s after a load.
  **M6-txcfg-R6 board-confirmed 2026-12-04: EtherTalk up on the first hard boot (scr=0028) = the REF.**
  History "2026-11-23/24". **Disk Copy 6.3.3's type 1 / -8819 (closed 2026-12-04):** raw floppy images
  (no DC42 header) - -8819 is Disk Copy's checksum refusal, the type 1 its own bug on that error path
  (an uninitialized handle disposed; the INIT only changes the stack garbage). `CORE/tools/raw2dc42.py`
  wraps a raw image for Disk Copy; `tracewait.py` = the single-shot watch with its answer (`g00100AF00001`
  = DSErrCode 1, the masked G hits on the ROM's routine clearing). Open: "unreadable disk, 2,047.9 GB" at
  some boots (an imageless SCSI target at the ROM's scan) - always Eject; the help menu does not see a
  Finder eject of the floppy (`state_o` unit 2). **2026-12-04 afternoon:** `<No disk>` as the first entry of
  the CD:/Floppy: browsers ejects the line's medium (`BROWSE_EXTRA` + `SF_VIRTUAL`, `DISK_EJECT`/`FLOP_EJECT`;
  firmware only). **cue/bin:** the CD: line takes a raw .bin (2352-byte sectors, by its sync) and a .cue (one
  BINARY FILE, the first TRACK data; audio/WAVE/more files refused) - `mac_scsi` raw mode (`u1_raw`/`u1_rbase`,
  SCSI words $E/$10/$11), firmware `CD_PREP` in code bank 4; `iso2bin.py` makes a test bin/cue. ROM 32737/32768:
  new texts go to `m2m-rodata.asm`. **M6-cuebin-R6 + patched.bit board-confirmed 14:15 (tools.cue mounts) = the REF.**
  History "2026-12-04 (afternoon)". **scsi-log** (M6-scsilog-R6, evening): mac_scsi reports every command
  into the trace ring (firmware `e`, `scsilog.py`); the length rides x 4 since the night commit because
  mac_trace drops a DMA address's two low bits (`--v1` for M6-scsilog-R6 dumps). **Monkey Island = the disc:**
  the redump is the PC CD with a mastering-stub HFS (its catalog points into the ISO file area); the Mac reads
  MDB, bitmap, extents and catalog headers, as a Quadra would, and says unreadable. The cue/bin path still
  needs a real Mac hybrid image as its test. `tb_scsi` has the FIFO-way READ(10) with ATN. History
  "2026-12-04 (night)".
- **A/UX 3.0.1 RUNS (2026-12-22, build M9-bf-R6 at +0.049 = the REF, board-confirmed):** the kernel's panic was the
  island - a bit-field through a memory-indirect <ea> (`bfins d0,([-8,a6],$1c){9:1}` in the kernel's vadrspace)
  read and wrote the POINTER's bytes: `ap040_ea_fetch.v` `bf_addr` from `eac_i.dst_ea` (before the indirection),
  now `d_addr_now` (after the pointer read); directed test `move16_asm/auxbf.s` (in run_dmastress.sh), battery
  green. Then: the installer floppy boots by itself (the remembered floppy), Easy Install from the CD (the kernel's
  own SCSI driver: newfs at ~2 MB/s with the drive LED solid, then the copy), the first boot to sysinitrc (the RTC
  right, the SONIC found at slot 9 by A/UX's autoconfig), the rebuilt kernel boots to A/UX's Finder. History:
  fantasy-mac.md "2026-12-17 (02:30-04:00)" and "2026-12-22". Next: CommandShell, colour, the SONIC and SCC under
  A/UX's drivers; a drive LED blinker and the Close Menu column for the next build.
- **Bootable floppy + remembered mounts (2026-12-17, firmware only, in M9-toc-R6's fw/patched.bit):** the floppy
  target's 128 virtual blocks carry a synthetic partition map with the Disk: image's own Apple_Driver43 again (bank 3
  `B3_AS_RDSEC`/`B3_FLOP_DRIVER`/`B3_FLOP_VBLOCK`; the driver looked up at the first virtual block after a Disk:
  mount), so the ROM boots a floppy image with a System (Startup Disk set to it, or MEGA+ALT+Shift+DEL); the
  MegaMac Floppy extension (v2) leaves a ROM-mounted image alone. A/UX 3.0.1's Installation Boot Disk booted and its
  kernel ran - and panicked (`Kernel bus error vaddr 0x22902F59 pc 0x1001D36A`, open). RULE: a FAR_CALL stub must be
  a subroutine entered by RSUB (inline, FAR_CALL's RET leaves the enclosing routine: every SCSI command stalled).
  The mounts are remembered: `disk=/cd=/floppy=` in the settings file's text (`B3_PLI`, `B3_MOUNT_NOTE`,
  `MNT_PATHOF`, `MNT_START`; `-` = nothing; no key = the fixed names), written on menu close; board-confirmed.
  The Finder's restart ejects an extension-mounted floppy (a ROM-mounted one stays); the firmware `r` clears the
  trace ring and its `e` flag. History: fantasy-mac.md "2026-12-17 (night)" and "(02:00)".
- **READ TOC format 2 (2026-12-16 night, M9-toc-R6 at +0.191 = the REF, board-confirmed):** Apple CD-ROM 5.1.7
  sizes its drive from the raw TOC (format 1 session info, then format 2 per session, 48 bytes, the lead-out's
  MSF in BCD from the A2 descriptor at byte 26, minus track 1's 00:02:00, x 4), never from READ CAPACITY;
  `mac_scsi.vhd` answered every non-session format with the 20-byte plain TOC and the driver read its lead-out
  from its own stack: 970 blocks on Steve's System, so every file beyond 1.9 MB of a CD gave "disk error" (The
  7th Guest's installer and the Finder's copy of AT.GJD) while every SCSI command succeeded. Now format 2 answers
  A0/A1/A2/track 1 with the lead-out counted in BCD by `p_leadout`; tb_scsi has formats 1 and 2. `CORE/cdtest`
  = CD Test, the app that found it (raw READ(10)s, File Manager reads with the landed bytes, READ CAPACITY, the
  drive queue). The driver's code was read out of the running Mac (UTableBase $11C -> the DCE -> dCtlDriver; the
  extension file is packed). History: fantasy-mac.md "2026-12-16 (night)".
- **M8 ifetch-2mb (2026-12-04 night, build M8-ifetch-R6 at +0.249, board-confirmed: Speedometer runs through, 16-bit colour 1.197 -> 1.39, 8-bit 1.23; B&W/Graf unchanged at ~0.5 = the ROM's drawing against the VRAM):** the pipe's instruction read path (`IFP`, a
  longword a clock) refused the first 2 MB (`ia_chip`, the Amiga's chip RAM) - the Mac's system heap took
  the slow fetch slot, ~2.5 clocks an instruction and ~12 a taken branch instead of ~1 and ~2 (pipe.s at
  $9D00 vs $209D00; the one-line fix in `ap040_pipe_tg68k_compat.v`). `tb_move16.sv` TRACE=4 = the front
  end clock by clock. Next M8 candidates: BTB (1 clock a taken branch), RAS (3 an rts, `CPU040_OPTS` bit
  3), the 12-clock stall of a load from a just-stored address (push / `movea.l (a7)`). History
  "2026-12-04 (night): M8 begins".
- **M8 round 2 (2026-12-04 late night, build M8-r2-R6 at +0.373 = the REF; board-confirmed: Speedometer runs through, integer average 1.85 -> 1.91, Towers/Permute/Quicksort +6-9 %):** three changes for the load/store side:
  **fwd2** - WB's store answers a read waiting in the bus unit's slot when it covers it whole
  (`fw2_ok` in `ap040_pipe_bcu.v`, `d_rd_fwd2`/`slot_ram` in `ap040_pipe_core.v`): the push-then-
  load pattern (`move.l a3,-(a7) / movea.l (a7),a0`) no longer waits ~12 clocks for the store to
  drain; **RAS + BTB on** - `CPU040_OPTS` 831 (311 + bit 3 the return stack + bit 9 the fetch unit's
  branch target buffer, new island parameter `BTB`); **ovl-byte** - the pending-store overlap tests
  (`lwo`/`lwol`, `sb_lo/sb_hi`) compare byte intervals of the page offset, not longwords (byte loops
  took the slow path behind a store to the neighbour byte). pipe.s: virtual call 36.1 -> 23.1,
  bsr/rts 11.1 -> 8.1, byte shift 11.5 -> 8.8, bare loop 3.0 -> 2.6. `move16_asm/gen_fwd.py` ->
  `fwd.s` = the self-checking forwarding program (tb_dmastress `+nodma +noirq +tmo=4000`, ~30 min);
  `tb_move16.sv` TRACE=5 = the data side clock by clock. Run fwd.s, misalign, dmastress, rand and
  stale after any change to the forwarding, the overlap tests or the bus unit's slot. History
  "2026-12-04 (late night): M8 round 2".
- **M8 round 3 (2026-12-05, build M8-r3-R6):** the unstuff was PAGE-TABLE WALKS (250,000 a second at
  ~90 CPU clocks: the trace counters during the run, `pipe3.s`). **walk-l2**: the walker's reads look
  the L2 up and a miss fetches the descriptor's line into it (`ap040_island.v` `wl_*`, `c_wln`; every
  mux that meant "the walker's push" must key on `n_walk`, not `wk_req`) - a walk 68 -> 26 clocks;
  **atc-64**: `ap040_mmu.v` `SB` = 6 set bits, 512 ATC entries instead of 128. Benches `pipe3.s`
  (K pages of one set), `pipe3w.s` (the pure walk cost), `pipe3v.s` (values checked), tb_move16
  TRACE=6/7 (the walker's reads / handshake). History "2026-12-05: M8 round 3". **M8-r3-R6 FAILED
  timing by 5.8 ns** - not a slow path but congestion (86-90 % in the island's band, the router gave
  up everywhere): atc-64's 512 valid FLOPS with sixteen 128:1 read muxes and a 512-way write decode
  next to the hot lookups. **atc-rows (2026-12-05 early morning):** the valid bits and the round-robin
  pointer live in the block RAM rows (`EW` 46, `ROWW` 186); every PFLUSH variant (PFLUSHA included,
  ~130 clocks) and the PTEST pre-flush clear through the sweep, which writes the judged row back on
  port B (`pb_*` = the fill or the sweep; the copies and the poisons key on it); the cold-start clear
  is the block RAM's zero initialisation (`ap040_dpram.v` and the `iatc`/`datc` copies zero themselves
  under `ifndef SYNTHESIS` - a plain reg array's X hung the first translated fetch in simulation,
  found with tb_move16 TRACE=8). Rule: no more flop arrays indexed by the ATC set. Build M8-r3b-R6
  (+0.271, 95.0k LUTs). **On the board 2026-12-05 = the REF: boots, Speedometer flat against r2
  (integer 1.92, FPU 0.96, 16-bit 1.45), the unstuff 8:20 -> 8:06 - three percent, not the half the
  walk counters promised; the walks were a symptom or are still there (a flush between them), to be
  measured on the rerun (counters, pcprof, the RAM ring). `wk` reads 0 since walk-l2 (the walker's
  misses are fills).** History "2026-12-05 (early morning)". **Measured (midday): the memory side is a
  quarter of r2's and the CPU is 98 % in StuffIt's C++ decoder - the time is the CALL FRAMES (link, pushes,
  pops, unlk, rts; a call per bit, a virtual call per byte, byte/word pushes that leave callees on a 2-mod-4
  stack). `move16_asm/pipe4.s` (the island bench, RAS/BTB on: `tb_move16.sv` now matches the board's 831; the
  other island benches still run RAS off): the six-register C call 50 clocks (128 at 2 mod 4), four pushes
  3.8 each, four 2-mod-4 pops 28 clocks instead of 9. TRACE=5: stores drain ONE PER FOUR CLOCKS (the FIFO
  fills, the cache's 2-cycle hit accepts nothing in its ack clock, the bus unit idles a clock between
  stores), and the fast data path refuses every misaligned read (`dfp_ok_q`: aligned only) - six clocks
  through the slot, ten for a line crossing. Round 4 = the store throughput, then the misaligned stack.
  Bench traps: tb_move16 writes its parameters at byte $800 (keep code out of $800-$80F); two vvp side by
  side overrun a 20-min `timeout`, which kills vvp before it flushes. `CORE/tools/runprobe.sh` = counters
  around pcprof rounds. History "2026-12-05 (midday)".
- **M8 round 4 (2026-12-05 afternoon): the store chain and the misaligned stack.** **st-chain**
  (`ap040_pipe_bcu.v`): the FIFO's next store, and the next piece of a split transfer, go out in the ACK
  clock of the one before (`sb_more`/`sp_more`; the MMU's lookup pipe and the cache's C_IDLE take the
  back-to-back request): a store hit 4 -> 2 clocks, the C call 50 -> 43. **dfp-mis/dfp-cross**
  (`ap040_cache.v` g_dfp, compat `dfp_ok_q`): the fast data path's copies in EVEN/ODD-longword halves
  ({set, word[1]}) read the two longwords an access spans in one clock, a second tag copy (`dtag2`)
  reads the next set for a line crossing (both lines must hit; a page crossing is refused): a 2-mod-4
  pop costs an aligned one's two clocks (four pops with a crossing 37 -> 13). **mis-one**: the MAIN
  arrays in the same halves (`cd_pair`, `data_q*`/`data_h*`, `cd_we2`): a misaligned hit answers in
  C_LOOK, a misaligned store merges both longwords in its first C_PASS clock; C_LOOK2/C_MERGE2 are gone.
  The C call on a 2-mod-4 stack 128 -> 53 (aligned 43), the bit reader 91 -> 51. Left: line-crossing
  stores (two word pieces, chained), a read and a store a clock on the aligned side, write-allocate on
  a copyback store miss (pushes into a line never read back drain to the island, 4 clocks each: window
  14). Run `misalign.s`/`misalign_nc.s`, dmastress, stale, upstream, run.sh after any change to the
  cache's arrays, the fast path or the bus unit's issue logic. Rule learned there: a block RAM array
  gets ONE write statement (two, even to different halves, became 345k LUTs). Build M8-r4-R6 from
  M8-r3b-R6 at +0.038, 95.3k LUTs, 177.5 BRAM tiles; **boots on the board (2026-12-05 18:52) = the REF**;
  **The Mac's stacks ARE at 2 mod 4** (ring samples during the unstuff: 906 of 906 single longword
  writes, 453 push sequences, all at 2 mod 4 - the app's and the system's), so dfp-mis/mis-one hit every
  push, pop, call and return. **The unstuff 8:06 -> 6:10 on M8-r4-R6** (board, 2026-12-05 19:10);
  Speedometer integer average 1.92 -> 2.35 (every row above the Quadra 800 now; Dhrystone 1.20 ->
  1.61, Permute 1.11 -> 1.62), FPU 0.96 -> 1.07, 8 bit 1.33, 16 bit 1.49; the headline CPU figure
  1.73 -> 1.56 (a bubble sort of 2048 words, `CPUTest`) was the chain's doing: the chained second
  store's merge landed in the next read's answer clock and the fast path's set-wide data-write
  collision rule refused it (six clocks instead of two). **dfp-col**: a data write refuses a lookup
  only at the lookup's own index in the launch edge (`g_dfp` w_dat_e/w_dat_o; no data term in
  d_busy_now) - pipe4.s windows 18-21 (the sort; `pipe4b.s` = 18/19 alone) back at r3b's clocks.
  Bench: `tb_move16` TRACE_FROM/TRACE_LEN pick the traced clocks. Rule: whenever the store pace
  changes, re-read the fast path's refusal rules. Build M8-r4b-R6 from M8-r4-R6 at +0.374, 95.4k
  LUTs; **boots on the board (2026-12-06 00:02) = the REF; Speedometer CPU 1.73 again, integer
  average 2.41 (r4 2.35, r3b 1.92; Permute 1.77, Towers 1.91), FPU 1.07, colour 1.34/1.50 - round 4
  final on the board with the unstuff at 5:53 (r3b 8:06).** Two Vivado builds in parallel are
  fine (16 CPUs / 31 GB in the VM, ~2 cores and 5 GB a build). History "2026-12-05 (afternoon)".
- **M8 round 5, item A: a store a clock (st-acc, 2026-12-06 night; bench-confirmed, not yet built).**
  The data cache says in the accept clock that it took a store (`c_acc` -> compat -> core -> bus
  unit `mem_acc`) and accepts the NEXT store in the PASS clock of one that merged into a copyback
  line (`pa_ok`); the bus unit presents the FIFO's next store at the accept (issue pointer `sb_ip`,
  `st_out` acks pending, the pop stays on the ack), WB's hand-over store straight from its port when
  the array has nothing newer (`nx_wb`), and tells the cache which requests are the stream's
  (`mem_stream`/`c_stream`: never a level-held store - the first version took a level-held store twice
  and lost the exception frame). The MMU keys `pass_hold` to the logical request (`pass_la`). Switch:
  island `ST_ACC` (default 1), compat `AP040_ST_ACC`, cache `ST_ACC`, bus unit `ACC`. **FACT: the
  island's bus unit runs in the MIX mode** (the compat never sets the core's `STORE_POST`; posted
  stores come through `sp_v`, synchronous ones are held on `st_v`). TRACE=5: nine stores a clock each.
  pipe4c.s (the store windows): C call 43.1 -> 41.1, four pops at 2 mod 4 17.1 -> 15.1, the rest flat -
  the stream pays in bursts longer than the FIFO; a read a clock (item B) and the line-crossing store
  whole (item C) are the next two. Traps met on the way: a taken store's ack with the port down
  (`st_pend` in `done`), the pointer advanced twice for a WB-presented store. `tb_dmastress` has
  TRACE_T/TRACE_N (the stream clock by clock). Build M8-r5a-R6 from M8-r4b-R6 at +0.020 (the
  accept chain is on the critical path - an incremental build with 93 % of r4b's cells in place, so
  the next island build starts from r4b or a re-rolled r5a), 95.2k LUTs; **boots on the board
  (2026-12-06 09:45) = the REF; Speedometer integer average 2.41 -> 2.44 (KWhet 7.12, Dhry 1.68,
  Towers 1.95), FPU 1.07 -> 1.10, CPU 1.73 and the colour rows flat; the unstuff 5:53 -> ~5:50 (noise).**
  History "2026-12-06: M8 round 5".
- **M8 round 5, item B: two reads in flight + LDX on (rdq2, 2026-12-06, ab859be; the whole battery with
  LDX on clean, upstream 86/86 and the programs with `DEFS=-DLDX=1` 63/63; the first build - incremental
  from r4b - did not close: placed at -5.5 ns with 78 % of the worst paths in ROUTING, the new cells
  scattered into r4b's gaps; the fresh placements closed: M8-r5b-R6 +0.154 / 96.1k LUTs in 40 min,
  M8-r5c-R6 = item B + vramfp-lutram +0.348 / 82.8k LUTs; rule: a FRESH placement when the island grows
  a structure, incremental only for small changes; two builds run side by side from a second checkout,
  `git worktree` + the QNICE submodule copied in). **r5c on the board 2026-12-06 16:34 = the REF: boots;
  Speedometer CPU 1.73 -> 2.44, integer average 2.44 -> 2.70 (every row above the Quadra 800), FPU 1.14,
  colour 0.99; the unstuff 5:50 -> 5:09.**
- **M8 round 5, item C: the line-crossing store in the stream (xst, 2026-12-06 evening, 7ee05c4;
  M8-r5d-R6 fresh at +0.182 / 82.7k LUTs, boots on the board 2026-12-06 19:13 = the REF; Speedometer integer average 2.70 -> 2.76, Permute 1.88 -> 2.00, Dhry 1.92 -> 2.01, CPU 2.45; the unstuff 5:09 -> 5:02. Round 5 complete):** `ap040_pipe_bcu.v` parameter `XST` (with ACC): a
  FIFO entry that must be split (a longword crossing a 16-byte line at 2 mod 4 -> two words; an odd
  word crossing a line or a page crossing -> bytes; `sb_np` recorded at the push) is presented as its
  pieces back to back as ordinary stream stores and pops on its last piece's ack (`st_out` counts
  pieces, `st_pres` entries, `sb_ah`/`last_ack`); before it waited for every outstanding ack and ran
  level-held pieces. A posted store's fault is fatal either way; WB's synchronous stores and reads keep
  the `sp_on` split. pipe4: the C call at 2 mod 4 54.2 -> 35.2 (aligned 34.2), the CRC call 49.7 -> 43.7,
  the bit reader at 2 mod 4 45.1 -> 40.1, the rest identical. Battery clean. Trap:
  tb_move16's TRACE_PASS counts windows from 0. History "2026-12-06 (evening)".
- **The pops: fwd-byte + walloc (2026-12-06 night; battery clean, build M8-r5e-R6 fresh running):**
  (1) **fwd-byte** `ap040_pipe_bcu.v`: the forwarding search's overlap test is byte-exact (`b_ovl` on the
  FIFO's `sb_lo/sb_hi`, WB's and EX's store) - the longword-index `f_ovl` aliased on a 2-mod-4 stack (the
  younger neighbour push stopped the search, the covering push behind it was never seen, the pop went to
  the port: 6 clocks instead of 2). (2) **walloc** `ap040_cache.v` (`WALLOC`, compat `AP040_WALLOC`, island
  `WALLOC` = 1): WRITE-ALLOCATE - a posted store missing a copyback line fetches the line over the fill
  channel (`wal_start` in C_PASS, C_FILLC, `wal_merge` on arrival, C_FILLW, C_TAGW validates it DIRTY; a
  dirty victim pushed first, C_PUSH `P_WAL` -> C_WALGO); the drain stays the fallback (write-through,
  line stores, snooped window/fill, errors). Before, every store miss drained (~5 clocks a store) and a
  line no read touched never got in: the four pushes 19.0 -> 7.1, push/pop frames 12.7 -> 8.1, the CRC
  call 49.7 -> 31.6; Speedometer's real-size CPU test (a streaming word refill) +11 % - watch the board's
  CPU figure. RULES: a program that writes code and runs it must `cpusha bc` first (the pipe*.s programs
  do now; a 68040 needs it too); during a walloc fill tag port A reads `r_row`, not the slave port's row
  (the stream has moved on - the first version corrupted tag rows, misalign.s caught it). pfstress's
  worst coherency wait 94 -> 214 bus clocks (a fill in progress delays the DMA handshake). The first
  build FAILED in synthesis (Synth 8-524: `wal_merge`'s part-selects with a loop-variable base - iverilog
  takes them, Vivado elaborates every iteration): run `elab_check.tcl` (minutes) before a build after
  any new Verilog. History "2026-12-06 (night)". **M8-r5e-R6 on the board 2026-12-07 (Steve loaded it):
  Speedometer stack rows +2-6 %, CPU 2.45 holds, Sieve 2.25 -> 1.45, the unstuff 5:02 -> 4:59.**
  **Second touch (WALLOC = 2, the island's default, 2026-12-07):** a drained copyback store miss records
  its line (`wm_a[0:3]`), only a store missing a recorded line allocates: the frames keep every gain,
  the sieve (pipe4c window 9, the Byte sieve) is one percent off the drain where first touch was +40 %.
  tb_move16 `TB_WALLOC`. **lrd-dirty (2026-12-07, 234fd2f):** a MOVE16 source read that HIT a DIRTY line
  re-fetched memory's older line when a DMA write to a neighbour line snooped the row during the four
  beats (move16line's C_LRD rule; on the board since 2026-10-30; pfstress `nopush +dma+irq` seed 0
  caught it under second touch) - a dirty way keeps its copy now. Battery clean; build M8-r5g-R6 fresh
  at +0.165 / 83.3k LUTs. Watch: the DMA coherency wait reaches ~55 us during a CPUSHA sweep (every
  allocated line is dirty now). History "2026-12-07".
- **fwd-mask (2026-12-07 afternoon; bench-identical, build M8-r5h-R6 running):** the forwarding search
  and the core's `lwol` test overlap and cover by longword-index EQUALITY and 4-bit byte masks (`bm0`/
  `bm1`, `ovl_m`, `cov_m`; the FIFO keeps index, index+1, index-1 and the masks per entry) - no adder and
  no magnitude compare on the lookup address: fwd-byte's seven carry chains sat on r5f's worst path
  (decode -> EA-fetch's address -> the search -> `fw_data`, 23.4 of 23.8 ns). History "2026-12-07
  (afternoon)". **M8-r5h-R6 on the board 2026-12-07 evening (Steve loaded it) = the REF: boots;
  Speedometer Sieve 1.45 -> 2.09, integer average 2.78 (Quadra 840AV 2.26), the rest flat; the unstuff 4:58 (r5e 4:59, r4b 5:53); a 110 MB FTP get at ~360 KB/s with no error = the SONIC under
  walloc's longer DMA waits is fine.** The band (history "the band"): 290 of 329 near-period paths start at
  the data ATC's fast-path RAM (the verdict into IF and the issue) - 45 MHz = "round 6: the clock".
- **Keyboard by labels (2026-12-07 evening, 9f33e35; needs a core build):** `mac_keyboard.vhd` maps the
  MEGA65 keys by their LABELS with the Mac's Shift synthesised (":" = Shift+";", Shift+":" = "[", "@" =
  Shift+2, "*" = Shift+8, "+" = Shift+"=", Shift+2 = '"', ...; `sh_sent`/`sh_key`/`kcode`) - until then
  by position (":" typed ";"); MegaPPC's `megappc_keys.vhd` had the labels since 2026-12-06, this never.
  Bench `tb_keyboard` (run.sh). History "2026-12-07 (evening): the keys by their labels".
- **if-room + fwd2 on masks (2026-12-07 night; battery clean, build M8-r5i-R6 fresh at +0.265, cpu_clk
  +0.335, 84.7k LUTs - with the keyboard):** `ap040_inst_fetch.v` `IF_ROOMQ`: the fetch request judges the
  queue's room from the registered count, not this clock's `consume_nf` (ID's stall carried the data
  verdict into `f_fa`/`fpc`/`m_*`); clock-identical on pipe.s/pipe4/pipe4c. `fw2_ok` through `cov_m`. The
  fetch paths are off the ten worst; what remains for 45 MHz is the data ATC's RAM -> the bus unit's
  issue (`mem_addr`). `IF_SOON` (core/compat/island, 1): 0 hung tb_dmastress - left on. RULE: the DMA
  stress is run through `run_dmastress.sh` (it runs dmastress2/4.hex; the bare dmastress.hex "hangs"
  on every build). **M8-r5i-R6 on the board 2026-12-07 night (Steve) = the REF: boots, the keyboard by
  labels confirmed ("keys are fine").** History "2026-12-07 (night)". EA-fetch keeps a second read in flight (`rq1_*`; the next
  instruction's early read in an LDX dispatch clock, a MOVEM's next register, CMPM's second load;
  `next_rd` skips issued reads, `iblk`/`rwait` replace `!rd_pend` in stepf, the LDX candidate is the
  youngest own read - CMPM's DLD dispatches late in its SLD's capture clock; MOVEM has a two-deep
  answer buffer), the bus unit a two-entry slot with per-entry lookup flags, a RE-LOOKUP of an entry
  whose verdict was lost (`relk`, the core's `lkm_*` mux) and the RAM verdict per entry (`head_ram`, so
  fwd2 serves a head with a younger behind). Parameter chain island `RDQ` (default 1) -> compat
  `AP040_RDQ` -> core/EA-fetch/bus unit. **LDX (CPU040_OPTS bit 7) is ON now: 959** in main.vhd and
  every island bench (it was off since Megamiga 0.6.0's 311). pipe4c: C call 41.1 -> 34.1, bit reader
  35.1 -> 28.1, four pops 13.1 -> 9.1, the bubble pass -20 %; nothing worse. Rules: two benches must not
  compile through `hoist_iverilog13.py` on the same `work/rtl` at once (a private copy under
  `work/rtl/<name>/` is safe); TRACE=5 prints the queue (`rq:`/`rq2:` lines). History "2026-12-06: M8
  round 5, item B". **vramfp-lutram (2026-12-06 afternoon):** the comparison of the two placements
  found `mac_vramfp` at 12-14k LUTs: its read cache's four byte arrays were written from two sites in
  one process, so Vivado dissolved them into 4,096 flops + 128:1 muxes (Synth 8-4767, since
  2026-10-27). Now one write port (`v_cwe/v_cwa/v_cwd`), LUT RAM as intended, ~14k LUTs less; rule:
  grep every build log for `Synth 8-4767` (QNICE's uart ring buffer is the one expected hit). History
  "2026-12-06 (afternoon)".
- **Finder marquee pieces (2026-12-09/10) - FOUND 2026-12-10, extension versions 21 + 22, board-confirmed 2026-12-10 evening (drags and menus clean):**
  the `_BitBlt` hook inverted a not- mode's pattern a SECOND time (hwRop, 2026-11-14): the ROM's expander
  already folds notPatCopy..notPatBic into EXPAT and the ROM's pattern path ($2A89E) takes `EXPAT[MINRECT.top
  & 15]` unchanged (INVERTFLAG serves the source path only), so every not- pattern fill the hook took was the
  complement - the gray notPatXor marquee cancelled only while BOTH calls went the same way (hook or ROM), and
  a refused half (a region call since v20, the shield, a tiny rect) left gray XOR ~gray = a solid piece; the
  menus' black bars likewise. Found by PatCheck's tiny-rect bytes (`00 FF 00` vs the ROM's `FF 00 FF`) and the
  frame's expansion `$00FF00FF...` at LOCMODE 14 (the 00:23 "FAIL at rect 1" was the test's own in-loop Keep, fixed
  first). v21: the expansion as it is; PatCheck's PaintRect cases cover the four not- modes. Also landed: v18
  the _BitBlt wrapper keeps A0; v20 refuses non-rect rgnA/B/C (the regions can come back now); the 1024-entry
  blit ring (`CORE/tools/ctxdump.py`), the monitor's version/wait/shield/class lines. **v22 = the menus' black
  bars:** the hook's copies (screen and RAM sources) and PatchBits' colour ports stay with the ROM when the port's
  foreground is not black or its background not white - CopyBits COLOURISES the source then (the MDEF's hilite: a
  black fill, the item's cached image in srcOr with white on black); `bbColor` counts them. **v27 (21:16, board-
  confirmed 21:20):** the judge is the BitBlt frame's own word at -$104 (the ROM's colour setup $2EC96 writes
  "foreground not black" / "background not white", the dispatch $2A84E colourises when nonzero), NOT GetPort -
  under the hook that is the ROM's port, and v22..26 refused every copy from a colour port (CopyBits 0 of 16 on
  the blitter). Lesson of the day: three "unknown has unexpectedly quit" crashes blamed on the INIT were
  PatCheck's own stack-line overflow; the block read over serial (`ramdump` for 'MMqd', `ctxdump`) shows where
  a run stopped - read its `xlog:` ring, not the `log:` one (history 2026-12-10 21:05). **The one-off pixel of
  PatCheck's dithers (since M9-pf, 2026-12-08) = pf-coh (84968e1, M9-pfcoh-R6 at +0.242 = the REF, board-
  confirmed 2026-12-10 23:25, four clean runs):** `mac_vramfp.vhd` validated a line without a write pushed in
  the clock its fetch was presented (no queue entry yet) or into a presented fetch's line (the mask set, the
  arrays gated on `dn > 0`) - the ROM's edge RMW read passes the store of the row's last full longword in the
  island's bus unit (the bytes do not overlap) and reaches the port first. Benches: tb_vchain (e)/(f),
  tb_vrace (the row end on the island: coherent). The lesson: a one-byte, one-in-N-runs stale read with
  garbage values = a cache line validated around a write; the tools were PatCheck's flushed re-reads and
  the repeated case (which side is wrong, which cache), then the geometry of the failing bytes (which line). v23 (18:46, board-confirmed 18:55): the pattern
  rows aligned to the port's LOCAL origin as the ROM's (`EXPAT[MINRECT.top & 15]`), not the device row - one
  row off in every window at an odd y before; PatCheck "window at an odd y" cases. Open: the fixed pixel at
  local (114,130) in PatCheck's dither cases; the region calls v20 refuses. History "2026-12-09 (night) / 2026-12-10" and "2026-12-10 (18:26)".
- **Regions as spans (QDAccel 29, 2026-12-11, board-confirmed on M9-pfcoh-R6, no core change):** the `_BitBlt`
  hook, PatchRect and PatchBits draw a non-rect region (rgnA/B/C and MINRECT; the port's clipRgn/visRgn) as at
  most 16 rectangles (`RgnRects`/`RgnSpans` in `qdinit.c`: the region's scanline inversion points) instead of
  refusing the call; the widest span first for a pattern fill, more than 16 spans / an unreadable region / a
  screen copy of several spans whose source overlaps the destination stay with the ROM; opMask bit 6 = spans on
  (the monitor's key 7; off = the version 20..28 refusal); `rgnSpans[4]` in the block, PatchText keeps T_REGION.
  Version 28's count on a Finder session: 407 of 1064 calls carried a region, 361 one rectangle, none disjoint.
  The ROM's StdRect/FillRgn/PaintRgn hand the hook plain rectangles band by band even under a window in front;
  the hook's region calls come from other painters (mask-region copies, painting behind windows). PatCheck:
  six "regions" groups + three clipped copies, counters per line (hook 1/several/ROM, patch spans/ROM); its
  report is 58 lines now. History: fantasy-mac.md "2026-12-11".
- **ROM by hardware + remote control (2026-12-11; M9-romrc2-R6 at +0.263 = the REF, board-confirmed: boots, `macmon.py` typing/mouse/menu keys/mount/eject/HDMI capture all work; the first build M9-romrc-R6 did not boot - the hold resets the IDE board and the RIPPLE board drops its first write after a reset, so the loader writes the device register twice and reads it back; a locked CD needs the Finder's Put Away, Cmd+Y, before `eject`):** `mac_romload.vhd` =
  a second ATA host on the IDE board's bus (mega65.vhd's mux while it is busy; the board's reset masked)
  reads the ROM file - mounted as engine unit 1 by the firmware's `B3_ROM_LOAD` (bank 3), started through
  the ROM device's window 0xFFFD - straight into mac_sdram's writer (`ld_*`): 1 MB in ~0.3 s instead of
  the byte-wise ~11 s; `C_CRTROMS_AUTO_NUM` is 0 (PREP_START's body is `B3_PREP_START`, the "ROM:" line
  loads the same way). Bench `tb_romload`. The remote control: QNICE device `C_DEV_MAC_RC` 0x010F (key
  events into an 80-bit "held from outside" register OR-ed over the keyboard's matrix scan; mouse motion
  and the button into mac_mouse's `ext_*` port), serial commands `k c b K N n` (bank 3 `B3_RC_CMD`), the
  client `CORE/tools/macmon.py` (type, key, mouse, mount, eject, keys, hdmi). The 'h' PC sampler moved
  to bank 3 (`B3_PCPROF`). History: fantasy-mac.md "2026-12-11 (afternoon)".
- **L1 caches to 16 KB a side (l1-size, 2026-12-11 night; build M9-l1k16-R6 fresh at +0.230, 85.9k LUTs, 186 BRAM
  tiles; bench battery at 4 and 16 KB green (dmastress 6/6, stale 8/8, misalign, dmacoh/vinv/vrace, pfstress 6/6, upstream 86/86, funimp 16/16, rand 4 seeds x 3 at both sizes; `run_rand_isl.sh` runs whatever `run_funimp_isl.sh` built last); **board-confirmed 22:02: boots, Quake demo1 139.4 -> 122.9
  ms a frame, 7.2 -> 8.1 fps, -11.8 % = the replay's prediction; Speedometer integer average 2.78 -> 3.05 (KWhet 7.12 ->
  10.27, Sieve 2.09 -> 2.43, Towers 1.95 -> 2.23), CPU 2.46 flat, FPU 1.17, colour 8 bit 1.56 -> 1.67, 16 bit 1.77 -> 2.00,
  Color Ave. 1.15 -> 1.24 - every integer row above the Quadra 840AV now; the unstuff 4:58 -> 4:54, flat as its profile
  said**; the "Finder cannot open folders after A-10" scare was the MEGA65's SHIFT LOCK key = a held Shift, not the
  core; **M9-l1k16-R6 = the REF**):** `ap040_cache.v` parameter `L1_KB` (4 / 8 / 16: 64 / 128 / 256 sets a side, 4 ways, the index inside
  the 4 KB page offset, the tags [31:10] whatever the size) through `AP040_L1_KB` (compat), `L1_KB` (island,
  mac_bus.v) and `main.vhd`'s generic `L1_KB => 16`. The per-row state (valid, round-robin, dirty) moved from
  flop arrays into block RAM for EVERY size (the atc-rows rule): `vst_ram`/`dst_ram` read with the tag row,
  a one-edge bypass `dq_eff`, ONE flop a set `dsum` for the sites that need the dirty bits in the request's
  clock (need_push, wk_push, sweep_push), the fast paths on copies of the raw valid bits fed by an ordered
  write stream (`cw_*`, a two-entry hold), a row clear no longer spares dirty ways (the lookup takes
  valid | dirty), the VRAM sweep one row a clock. Benches: `P_L1_KB` in every island bench, `L1KB=16` for
  the scripts, `run_stale.sh l1k16`. The Quake replay (README) promised 12 % of a frame at 16 KB. Fallback:
  `L1_KB => 4` is the lifted cache, clock-identical in the pipe windows. History: fantasy-mac.md "2026-12-11 (night)".
- **L2/SDRAM latency, round 2 (lat2, 2026-12-12; build M9-lat2-R6 incremental from M9-l1k16-R6 at +0.312, 86.4k LUTs, 186 BRAM;
  battery at 16 KB green: run.sh, dmastress 6/6, misalign, pfstress 6/6, stale 5 programs x 2 configurations + race, upstream
  86/86, funimp, rand 4 seeds, fwd.s; **on the board 2026-12-12 = the REF: boots, Speedometer flat (integer average 3.05
  = l1k16, CPU 2.45, FPU 1.18; colour 8 bit 1.67 -> 1.74, 16 bit 2.00 -> 2.03, Color Ave. 1.24 -> 1.27, Disk 3.06 -> 3.25),
  Quake demo1 8.1 -> 8.4 fps (~119 ms a frame, -3 %), the unstuff 4:54 -> ~4:49: Speedometer's loops fit the 16 KB
  caches, so the miss latency shows only where the data streams**):** round 1 (2026-12-11 late night) measured every clock of a miss
  on `CORE/sim/mac/run_lat.sh` (`move16_asm/lat.s` = nine windows on tb_move16, `tb_lat_trace.sv` = the chain clock by clock,
  `lat_events.py`): an L1 miss that hits the L2 was 15 CPU clocks request-to-answer, a strided SDRAM load 39, a prefetched
  sequential load 26. Round 2 = the proposal's first three items: **cwf** (`ap040_cache.v`: C_FILLC answers the request from the
  channel's payload the clock the line arrives, `r_cwf`; the tag row read `tag_ridx` follows `r_row` through every fill, because
  the core moves on after the early ack and C_TAGW's row merge read the NEXT access's row - the first version validated three
  foreign tags in the code line's set, run_stale.sh p1 caught it as an illegal instruction after an RTE), **l2now** (`ap040_l2.v`
  `l_done`/`l_hit`/`l_data` combinational on the RAM outputs, the island's `l2_hitnow`/`l2_missnow`: a hit handed over and a
  miss pushed in the verdict clock), **pfhand** (`ap040_island.v` `pf_hitnow`/`pf_cont`: a prefetch's arriving line is the
  waiting fill's answer at once). lat windows: L2 hit 19.4 -> 12.5 a turn (chain 15 -> 8), SDRAM strided 41.1 -> 37.6
  (39 -> 32), sequential 29.7 -> 24.9 (26 -> 20), code from the SDRAM 29.7 -> 25.0, from the L2 20.1 -> 18.1; MOVE16 and pipe4c
  unchanged. Next (fantasy-mac.md "round 1" proposal): the L2 store a clock + a line store (4), a MOVE16 line write as two SDRAM
  slots (5a), free-running slots (5b), open row (5c). Rule: an FSM that answers before it is done must read nothing through the
  slave port's address afterwards. History: fantasy-mac.md "2026-12-12".
- **Branch direction predictor (bp, 2026-12-12 evening; `main.vhd` 4031 since 2026-12-18 = the table AND the not-taken GUESS (bit 11) ON: M9-esp2-R6 boots to the Finder with it - the first guess-on build that does - and pays: Quake demo1 129.87 -> 124.19 ms a frame (-4.4 %), Speedometer CPU 2.41 -> 2.51, integer average 3.01 -> 3.10 (Queens +18 %, Permutations +8 %, Sieve +2.4 %, Towers -4 %), colour average 1.25 -> 1.32, FPU flat; before, 1983 = the guess OFF while every guess-on build dropped the disk at the ROM's scan, which the story below traces to two chip-side faults the guess merely exposed.
  **FOUND 2026-12-16 (eng-wait, the predictor cleared for good):** `ide_engine.vhd` FORWARDED any command to the
  firmware's ATA server while the SD host's ready flag was low (its controller re-initialising), and the firmware's
  `_AS_RDSEC` serves zeros with a driverless DDM at LBA 0 - the ROM's read of the disk's block 0 got that sector (the
  end_bpTd2 ring's data = the synthetic sector word for word, no error anywhere), the disk was dropped; the guess only
  moved the ROM's scan into the re-init window (6 of 6 with it, 3 of 3 without = the CPU's speed). Now an in-range
  READ/WRITE of a configured unit WAITS for the card (2^26 clocks, then the old forward); `tb_ideng` (run_frag.sh) has
  the cases, red on the old engine. Build M9-bpH-R6 = main + 4031 + eng-wait; bit 11 goes back on in main.vhd once it
  boots. **Same night, the board's own counters (firmware logging patches): the disk's block-0 read IS the forwarded
  command on a failed boot, but sdhost's ready flag never dropped (a 23 kHz sampler), and a GOOD boot forwards one other
  command per boot too - so the failing term of `ok` is open (a stale task-file snapshot is the lead), eng-wait is not
  expected to fix the board, and `fwd-last` (the engine's last forward: verdicts + the task file it saw, IDE device
  words 0x135/36/37/3A/3B) in build M9-fwd-R6 named it: the disk's READ SECTORS arrived with device/head 0xA0 (the
  signature value), i.e. mac_scsi's device/head write was RIPPLE's dropped first write after a board reset (`ide_enabled`),
  armed once by the boot's start-up reset (the ROM's RESET instruction) and eating the boot's FIRST task-file write:
  the disk's when the CD's and the floppy's READ(6)s are refused (CHECK CONDITION, no ATA), the floppy's on good boots. **ripple-map** (ide_board `G_RIPPLE_MAP` false in mega65.vhd: no first write eaten) + **drive-rst** (main.vhd
  `mac_rst_o`: the board follows the machine's reset alone): build M9-rst-R6 = both + eng-wait + fwd-last + 4031; on the board
  the forward is GONE (record 0000, the disk's block 0, map and driver read by the engine) but the disk is STILL dropped
  with the guess on = a SECOND fault: Apple_Driver43 is installed and opened (the install's own init, dCtlFlags $6F24)
  and queues no drive. The island bench replays the ROM's loader + the real driver + the stuck Mac's 1 MB dump + the
  disk's blocks (`tb_move16 +esp +image= +low=`, `esp_model.sv`, `bpdrv.s`/`bpdrv3.s`; the bench got the Macintosh-bus RAM
  it lacked - a misaligned store that misses the cache goes that way, 13f9dae) and PASSES guess on and off in every
  variant tried (MMU on/off, timer interrupts, reads answered 1 ms late, the SCSI level-2 interrupt through VIA2, a warm
  table); `main.vhd` stays 1983 and the next input is a board trace of the driver's init on a failing boot (Steve's slot).
  History: "2026-12-16 (night, ... FOUND)", "2026-12-16 (late night): the second fault". **FOUND 2026-12-17 (esp-tcint):**
  the ROM's blind-read loop polls the 53C96 status with TWO reads a turn (TC zero -> the pDMA path; else INT -> the
  early-end path, an error), and `mac_esp.vhd` set TC and raised the phase-change interrupt in the SAME clock at a
  transfer's last chunk (mac_scsi leaves the data phase as its last byte enters the FIFO): a turn whose TC read saw $01 and
  whose INT read saw $93 took the error path -> the driver skipped partition-map block 1 -> pmMapBlkCnt stayed 1 -> no
  drive. Fix: the end-of-transfer phase-change interrupt is held until the FIFO is drained (`pc_pend`), the order TC
  then INT as a real chip's; bench `tb_bridge2.vhd` (red at offset 20 on the old chip, 48/48 green). The guess only
  moved the ROM's reads by a clock; M9-esp-R6 (the fix + 4031) on the board 2026-12-18: the driver queues its drive, the
  ROM boots the disk to the HAPPY MAC - then a transfer whose host waits for INT before reading its last chunk hung on the
  drain-only hold; **esp-tcint2** (260be2c): the hold is released by the drain OR a status read that returned TC OR a
  1024-clock bound (tb_bridge2 has the no-drain shape); build M9-esp2-R6. History "2026-12-17 (night): FOUND",
  "2026-12-18". **pdma-fifo trace** (2026-12-16): a pseudo-DMA
  access's trace entry carries the ESP FIFO's count/2 and read pointer in its ms byte (mac_esp `dbg_o` -> mac_io
  `esp_dbg_o` -> main `trace_aux_o` -> mac_trace `aux_i`/`auxv_i`; `sonicframe.py`/`scsilog.py`-style readers: the byte
  is `f_cnt(4..1) & f_rd` for addresses $50F10100-$50F101FF and the $50F5 mirror). M9-bpT-R6
  (4031 = the guess on + the SD host fix + the hardening) dropped the disk at the ROM's scan on 2026-12-16 like bp/bpF/C/D/F2
  - 6 of 6 with the guess, 3 of 3 boots without; the guess-off table costs nothing (bpS = sdh on Speedometer/Quake). The
  bug is in the guess path's effect on the ROM's block-0 read; every bench passes with the guess on; the lead is the data
  path into the chip under real timing (sdhost engine port -> ide_engine ring -> ide_board DRQ -> mac_scsi -> ESP FIFO),
  which no bench modelled - history "2026-12-16 (night): bpT fails". ERRATUM:
  3007 is 959 + 2048 (a carry: 1983 + 1024), so M9-sdh/bpB0/bpN-R6 synthesised with BP = 0 - NO predictor, the tables
  trimmed, 186 BRAM, lat2's CPU + the SD fixes. And main.vhd holds CPU040_OPTS TWICE (the generic default and the
  instance): the bisection edits of bpS, E and F2 changed only the default, so by their synthesis logs bpS = 1983 with
  BP_NT 0 (the table in, the guess OFF = A's configuration + the SD fix), E = 959 (no predictor, RDQ 0), F2 = 1983 (the
  plain guess ON, LDX still on). The board table by the LOGS: guess on (bp, bpF, C, D, F2) FAILED 5 of 5; guess off or no
  predictor (A, bpS, E) BOOTED 3 of 3; the SD fix has never met the guess - so the SD-timing explanation of the failures
  is UNPROVEN and a guess-path bug remains the lead. M9-bpT-R6 = main + 4031 (the guess on + the SD fix + the hardening)
  decides; battery at 16 KB green). Its first builds (M9-bp-R6, the fresh M9-bpF-R6, C, D, F2)
  dropped the disk at the ROM's scan on every boot while A (the guess off) and E (RDQ 0) booted - and the agent was NOT
  the predictor: the SD host's preempted engine run (M2M exception 29 `sd-stop-after-block`, commit 8d99f95) handed the
  ROM's block-0 read zeros when the firmware's PRAM_SAVE landed inside it, and WHERE it landed depended on the CPU's speed
  over that stretch - deterministic per build, which is why every build failed or passed on every boot; bpS = main + the
  SD fix + the full predictor boots 2/2, so the two-reads-in-flight suspicion (E) is closed too. The hunt left benches:
  `CORE/sim/mac/tb_move16.sv +esp` with `esp_model.sv` (a 53C96 + disk model) and `move16_asm/bpscsi.s` = the real
  Quadra ROM's SCSI Manager on the island (`quadra800.hex` from ~/Desktop/megamac/quadra800.rom, `bpF_low.hex` from a
  256 KB low-memory dump: both gitignored); `bpbus.s` (the poll-then-burst shape, two I/O pages, `-DMMUOFF=1`);
  `tb_bridge.vhd` (nvc: mac_io + mac_esp + mac_scsi driven as the adapter drives them, the gaps swept); `+iotrace`,
  `+pctrace`, `+exctrace`, `+flttrace`, `+prog`, `+irq`. History "2026-12-16: the predictor cleared".** `ap040_inst_fetch.v` parameter `BP` (CPU040_OPTS bit 10 -> `main.vhd`
  1983; island default 1, `BP_GH` 8) - an 8K-entry x two-slot table of 2-bit AGREE counters in block RAM (two
  `ap040_dpram` 8K x 2; 0/1 = the static guess backward-taken/forward-not, 2/3 = against it; gshare with 8 history bits),
  read every clock with the `fpc` REGISTER (never fa/redirect_pc: that path is the critical band), the counters ride in
  the queue with their words (`qc/qv/qh`) and in `id_t` (`bfw/bpv/bpc/bph`) to EA-fetch, which reports every conditional
  Bcc's resolution (`bp_res_v/taken`) for a twice-registered update; a redirect's fetch carries no lookup (the static
  guess). ID guesses a predicted-not-taken Bcc through the BTFN plumbing `bnt` (no redirect; EA-fetch corrects a taken
  one, a BTB-marked word guessed not taken redirects to next_pc and loses its entry). The carried counter is corrected
  against the last four writes at the update (a short loop's previous turn resolves after this turn's fetch: without it
  the alternating pattern was wrong every time). Before, EVERY conditional Bcc was guessed taken; a fall-through cost ~4
  clocks. `move16_asm/bp.s` + `run_bp.sh` (fifteen windows): never-taken skip 9.07 -> 5.58 clocks a turn, taken 1 of 8
  10.58 -> 7.45, span body with two skips 18.08 -> 10.09, bsr/rts + skip 18.08 -> 11.08, alternating 7.59 -> 5.60,
  period-32 6.57 -> 5.60; pipe.s identical, pipe4c's Byte sieve 235 -> 194 (-18 %); `BP=0` clock-identical to the old
  RTL. Budget for the board: ~4-5 % of a Quake frame, the Sieve row. Next on the BTB: a second outstanding prediction
  (a tight loop's bne is predicted only every other turn, ~0.5 a turn). History: fantasy-mac.md "2026-12-12 (evening)".
- **Firmware watch `y`/`z` (2026-12-15):** the single-shot `g` watch takes a match count (`y` + 1 hex digit: matches
  to skip, counted once each on entries newer than the last counted match) and a PC qualifier (`z` + 4 hex digits = the
  PC low word, from the PC ring); `r` re-runs the auto-mounts (send `n0002` after it to keep the floppy's virtual blocks
  off the firmware's loop); the ROM's pseudo-DMA data port is $50F50100 (32-bit reads; filter `f50F10000FFFBE000` with
  the ESP page). With it the predictor's failure was seen: the DDM read of block 0 arrives with zeroed 16-bit halves
  through that port when the not-taken guess is on (history "2026-12-15").
- **fp-post (2026-12-12 evening; MERGED into main 2026-12-16 as c3ce00f and board-confirmed in M9-fpu-R6 = main + the
  full predictor + the chip fixes, incremental from M9-esp2-R6 at +0.111: boots to the Finder, Infini-D's "Ball and Glass"
  renders at Best with no type 1 - the REF; the original build M9-fpout-R6 was FRESH with no reference at +0.026,
  87.0k LUTs, 186 BRAM, saved with its fw/ set; battery at 16 KB green):** an FMOVE FPn,<ea> whose conversion raises an ENABLED
  exception is reported POST-instruction with the format $3 frame (the next PC, the destination's EA; 0 for Dn) and the
  unit's $4130 E1 frame with T set, CMDREG1B = the store's command, the source in ETEMP/FPTEMP - what the ROM's FPSP
  handlers (x_operr/x_snan/x_ovfl/x_unfl) read; OPERR/SNAN to b/w/l leave the destination UNWRITTEN (the FPSP stores the
  default), OVFL/UNFL/INEX and SNAN to s/d/x write first; the (An)+/-(An) update stands; disabled = the unit's own
  defaults, no trap (unchanged). Before: a memory destination's trap was DROPPED, a Dn destination's became a format $0
  frame at the next FP instruction (the pend site) - Infini-D 3.5's type 1 (the ROM read stack garbage as the EA).
  `fp_st`'s wr_go/got arms, `fp_xnw`/`fp_xea` (`ap040_ea_fetch.v`), the shadow + frame in F_STDONE (`ap040_fpu.v`).
  Bench `run_fpout_isl.sh` (`funimp_asm/fpout_isl.s`, a ROM-shaped handler, 20 cases, red on 28e2937). Open: the
  observed frame's T bit fits a FRESTOREd/unsupported-datatype frame rather than the pend arm's - if Infini-D still
  dies, ramdump the code at $03930BAE. A fresh worktree's elab_check needs the firmware generated in the container and
  main's CORE-R6.xpr. History: fantasy-mac.md "2026-12-12 (evening): fp-post". **Round 2 (2026-12-13; build M9-fpout2-R6
  fresh, no reference, re-roll 3 at +0.211 / 86.3k LUTs / 186 BRAM, saved with fw/; **board-confirmed 2026-12-15 11:31: Infini-D 3.5's
  "Ball and Glass" renders at Best, no type 1 - the candidate REF once merged): Infini-D's type 1 FOUND** -
  its fdiv.s 0/0 (OPERR enabled) answers before the instruction is released, fp_st's LIVE arm took it (format $0) with NO frame
  prepared, the ROM's x_operr got an IDLE frame from FSAVE and read stack words as T/CMDREG1B/EA. Now `fp_pcap` pulses for the
  live arm too (the unit's E1/BUSY frame from its shadow); a register source's STAG is its own tag (r_stag was set on the memory
  path only); round 1's `!fp_need_res` moved to the release-clock term (on the fp_bg term it read the NEXT instruction and a
  released op's exception in front of an FMOVE OUT hung the core - M9-fpout-R6 has that bug). Bench `PROG=fparith_isl
  run_fpout_isl.sh` (10 cases, the ROM-shaped handler checks the frame; red on 9677bd0). The upstream suite's two frame programs
  pinned the old frames: re-pinned copies in `CORE/sim/mac/upstream_exp/`. Known divergence: the live arm stacks the NEXT
  instruction's PC at once where a 68040 waits for the next FP instruction. History "2026-12-13: fp-post, round 2".
- **A/UX idle hang (2026-12-22, OPEN; third hang read with irq-dbg on M9-irqdbg-R6 = the loaded build, the night
  entry):** A/UX 3.1 idle at the Finder with the cable in hangs in 15-30 min. **This A/UX runs the CLASSIC interrupt
  levels** (`mac_io.vhd auxmode <= via1_pb_eff(6)`; the kernel's port-B writes carry bit 6 set): VIA1 1, the SONIC
  through VIA2 at 2 - the earlier "level-3 pending" was wrong. At the hang the committed SR is $2200 (the level-2
  handler's mask), the island sees no request (correct, all below 2), the ring's last cycle is gdioctl's RMW on the
  SONIC's RWP ($5000A062 - the 'G' driver uses that word as flags), the `move.w #$2000,sr` behind it never retires,
  and EX cycles through 5F372..5F392 forever - including EXTENSION-WORD PCs (5F37A/7C/90/92 = next_pc of the two
  two-extension-group moves with words missing), which the bench's sampler never produces: a front-end/queue/redirect
  fault, no memory access at all. Benches: `irqlvl.s` variant 9 (the window with an I/O-register RMW, tb_dmastress's
  scratch word at $50F3DFE0, devices at 2/1, `-DTURNS=`) PASSES 300 turns with and without DMA; `+pchist` = the PC
  sampler on the bench. **ret-ring (2026-12-23, build M9-pcring-R6 at +0.104, saved, not yet on the board):** a ring of the last 2048
  RETIRED PCs (mac_trace window 3, written at the CPU clock from the island's `dbg_ret` pulse, frozen with the ring,
  status word 39 = its write pointer; firmware `q`, `CORE/tools/pcring.py`) - on the next hang `t` then `q`. Also next: a
  replay bench with the 3.1 kernel's real code (the hung Mac could not be dumped: the board had been switched to the
  Amiga core). Evidence `~/Desktop/megamac/aux-hang-2026-12-22/` (hang3/). RULES: zsh does not word-split an unquoted
  `$a` (write plusargs out); the bench's report register is $50F3DFF8..DFFB; the `t` dump's `iq` word =
  {ph[3:0], irq_pend, irq_hold, irq_go, older_busy, i_rd, eac_v_use, rst_pending, irq_req, eaf_valid, exe_valid,
  sb_busy, held}. History: fantasy-mac.md "2026-12-22 (evening)" and "(night)".
- **Inbox volume (2026-12-23/24; "exchange" in the code: build M9-exch-R6 at +0.104 + fw/patched8.bit board-confirmed,
  then M9-exchin-R6 = the folder `/megamac/inbox` as "MegaMac Inbox", no menu line - Steve: an INBOX, read-only, card ->
  Mac; the other direction is FTP or the SD tool; a live toggle/eject needs the floppy extension's second drive, parked;
  no write-back, an "outbox image exported at restart" is noted in the history):** the card's folder as a read-only HFS
  volume for the ROM's own driver - `CORE/tools/
  hfsgen.py` (the reference builder, validated with hfsutils and on the ROM in QEMU's Quadra via `hfswrap.py`),
  `CORE/m2m-rom/exchange.asm` (the QNICE builder, byte-identical to hfsgen in `CORE/sim/exchange/run.sh`), bank 5
  `B5_EXC_MOUNT`/`B5_EXC_RDSEC`, mac_scsi's fourth target (ID 4, the floppy's scheme with a variable virtual-block count
  `u3_vcount_i`, SCSI words $12..$19) in unit 0's address space: [disk][floppy][the files' clusters][2 tail sectors]
  [vcount virtual blocks: 128 of partition map + the HFS metadata][the floppy's 128]. One allocation block = one FAT32
  cluster; the files' extents go behind the disk's and the floppy's in unit 0's map; a floppy mount/eject or disk mount
  remounts it. RULES learned: the IDE board's windows (the map, the sector buffer) are WRITE-ONLY for QNICE - keep counts
  in variables (`MAP0_N`, `MAP0_END`), build sectors in RAM (`EXC_SECBUF`) and copy whole words; an HFS B-tree header
  counts every node of the tree FILE (bthNNodes/bthFree), catalog key lengths are odd (the pad counts); QNICE `CMP a, b`
  sets N from b - a; the assembler aborts on lines over ~200 chars; after the boot nothing asks a SCSI target again.
  Serial: `X` + 8 hex digits = a volume sector as served; the `EX` report at every mount (both to go when the ROM
  needs the room: 45 words left). mac_scsi's state word carries all four targets' ejected/medium/locked bits (12).
  Limits: 200 entries / 16 folders, 64 extents a file, ASCII names. README has the user paragraph. History: fantasy-mac.md "2026-12-23 (evening)" and the board entry.
- **Transmit 1.6 registration hang + frz-trig (2026-12-23; build M9-frztrig-R6 incremental from M9-pcring-R6 at +0.104, 87.8k LUTs, 189 BRAM, saved, not yet on the board; a 502 MB FTP get and put on M9-pcring-R6 ran clean, so the SONIC path is cleared for plain transfers):**
  the reported "crashes with Transmit" = the application: after its serial dialog's thanks the Mac spins in
  PowerPlant's `LMenuBar::FetchMenu` on a garbage frame (a6 = 3, the SP set near 0 in one step, longwords 0/4 =
  40810000, the vector table intact; the loop reads unmapped FF408100 and the byte at FFFFFFFF); `q` showed only
  the loop (2048 instructions = under a millisecond), and the firmware's watches freeze a millisecond late. So
  `mac_trace.vhd` got a HARDWARE freeze trigger: status words 20..23 (value hi, mask hi, value lo, mask lo), the
  first bus cycle matching under the mask freezes the three rings in its clock (status word 5 bit 4 = fired; an
  unfreeze write re-arms it); firmware `H` + 16 hex digits (mask 0 = off, kept in `FILT_TRG` across a Mac reset),
  and `t` leaves an already-frozen ring frozen (as `q` did). To catch it: trash "Transmit Preferences", arm
  `H FE000000 FE000000`, enter the serial, then `q`. `ramdump.py` now verifies 128 words a block and retries (a
  dropped reply shifted a 1 MB dump by 0x200, unmarked). Transmit's partition dump and the hang's readings:
  `~/Desktop/megamac/ftp-2026-12-23/`. History: fantasy-mac.md "2026-12-23 (afternoon)".
- **Morning round 2026-12-24 (build M9-morning-R6 from M9-exchin-R6; the overnight A/UX idle test on M9-pcring-R6 ran
  10 h with frames arriving and no hang):** (1) `mac_scsi.vhd` target 3 (the inbox) TAKES and DROPS writes (`S_SINK_B0/B1`,
  GOOD) - A/UX's boot looped on its refused MDB-area write; the per-target sense array is 0..3 (was 0..2: target 3
  indexed past it); tb_scsi has the inbox and a 12-bit state signal. (2) config.vhd `OPTM_ROWS := (0 => 254)`: 255 =
  OPTM_G_CLOSE, so Close Menu (and the submenus' Back lines) were drawn as row options one column in. (3) the drive LED
  blinks under continuous activity (`mega65.vhd` p_hd_led: 150 ms on / 50 off). (4) firmware `B3_MNT_STEP` (bank 3, from
  HANDLE_CORE_IO): a Finder eject of the CD/floppy (mac_scsi's state word $8006 bits 5/6 rising) runs DISK_EJECT/
  FLOP_EJECT, the line to <Load>, the key to "-"; a settings text changed outside the menu is saved once the menu is
  closed - **M2M exception 30 `optm-active`** (`options.asm` HELP_MENU sets/clears `OPTM_ACTIVE` in shell_vars.asm around
  the menu run); DISK_AUTO logs "MOUNT: cannot open". **M9-morning-R6 (+0.055) on the board 2026-12-24 15:18 = the REF:
  the remembered `disk aux.img` came back after the load, Close Menu aligned, A/UX boots with the inbox on its desktop;
  a Finder eject of the CD under 7.6.1 reached the menu (`<Load>`, the log line); the LED blink looks right.**
  **inbox-ad (afternoon, firmware only, fw/patched.bit board-confirmed):** `B5_EXC_MOUNT` put the home card handle's
  directory back to the ROOT after building the volume; the file browser keeps its listing cached and opens a chosen
  name relative to that handle, and `MNT_PATHOF` scans the handle's directory for the image's entry - so since
  2026-12-23 a second browser pick after any mount/eject was a fatal "File selected in the browser not found" and every
  Disk:/CD:/Floppy: note of an image in `/megamac` failed silently (the "disk= not remembered"). Now the handle's AD
  words are saved and restored (`EXC_ADSAVE`, `_EM_ADRES`). RULE: nothing outside the browser may leave the browser's
  card handle in another directory.
  **The inbox under Mac OS 8.1 (2026-12-26, firmware only, board-confirmed on M9-rel05-R6 + fw/patched-inbox2.bit =
  the REF):** gone from 8.1's desktop while 7.5.3 and A/UX showed it - the ROM's scan (`CORE/tools/bootscan.py` +
  `scsilog.py`: the DDM, the driver's 32 blocks, the map read by the ROM and again by the loaded driver) ended at the
  inbox's HFS entry without the HFS read the disk's entry gets: the driver borrowed from the 8.1 disk (its map
  entries carry C00000B7 / 40000037, bit 30 = mount) queues only partitions with bit 30, the 7.5.3 disk's driver
  ignores it. `B3_FLOP_VBLOCK` writes pmPartStatus 0x400000B7 now (the floppy line's map too). Also: `B3_FLOP_DRIVER`
  tries every DDM driver entry (the first 68000 one of at most 64 blocks wins, at most 8 entries), and `X` with bit
  31 set reads a block of the Disk: image over serial (the DDM and the map of a disk in the Mac). The 8.1 clock that
  read 85 min behind was not the core (the seed is right at every start, the tick right: `R` of $20C against the
  log's "PRAM: clock valid" line); the writer is unknown. The ring is reset by the ROM load's hold, so a Finder
  restart cannot record the scan; the firmware's `r` can, dumped at 3.9 s. History: fantasy-mac.md "2026-12-26".
 Also that afternoon: A/UX's depth setting is not the core (A/UX never writes the
  PRAM, its `scrn` write lands in the System file; the losses were crash restarts). History: fantasy-mac.md "2026-12-24".
- **lat3 - L2 and SDRAM latency round 3, the stores (2026-12-24 evening; builds M9-lat3-R6 +0.025 and M9-lat3b-R6
  +0.090, 88.8k LUTs, 189 BRAM; bench battery green; **M9-lat3b-R6 board-confirmed on 7.5.3 = the REF: Speedometer
  8 bit 1.74 -> 1.88, 16 bit 2.03 -> 2.18, CPU 2.51 -> 2.58, integer average 3.10 -> 3.16, FPU 1.19**):** (1) `ap040_l2.v` stores are a two-stage
  pipeline, one a clock (tag read in the presentation clock, lanes written in the next; a crossing store one clock
  more; new `s_quiet` = no store in flight, which the island's lookups and allocations wait for; the store push needs
  `l2_srdy` alone). (2) the island: a line store's four pieces carry a piece bit and the bus side coalesces a RAM
  line's four into ONE fast-port line write (`fp_line` with `fp_we`, `fp_wline[95:0]` = longwords 1..3, threaded
  mac_bus -> main -> mega65 -> mac_sdram -> sdram_ctrl `fpWL`), popping the other three behind it (`b_skip`); the
  pieces stay contiguous (`ln_busy` holds the walker and the fill back) and the bus side verifies the siblings; VRAM
  pieces go one by one as before. (3) `ap040_cache.v`: a dirty push is ONE line store (p_wb 3, pbuf1..3 on
  `m_wline`). (4) `sdram_ctrl.v`: burst writes (mode register bit 9 cleared), a single write = words 0/1 + two masked
  words, a line write = two slots of ACTIVE + WRITE + four words, the ack at the second slot's CAS; other writers
  mask words 1..3. (5) `dc-mark`: the DMA coherency handshake waits for the entries queued before it (`c_dc_mark` /
  `b_dc_mark`), not for an empty queue. Benches: `tb_sdram_ctrl.sv` + `sdram_chip.sv` (the controller against a
  timing-checking chip model, in run.sh; `dpram_stub.v` for cpu_cache_new), tb_l2's pipeline cases, the island
  benches' port models take line writes, `run_lat.sh` compiles esp_model.sv (FRESH=1 for a new snapshot). Windows:
  MOVE16 from the L2 25.4 -> 16.1 CPU clocks a line, sequential cold 43.9 -> 29.7, loads unchanged, pipe4/pipe4c
  identical. RULES: an allocation must not be decided in a clock that pushes a store (the pipeline's tag read would
  read around it); entries the bus side interprets together must be pushed with nothing between them and verified
  there. History: fantasy-mac.md "2026-12-24 (evening)".
- **bp2 - a second outstanding branch prediction (2026-12-24/25 night; build M9-bp2-R6 +0.023, 89.2k LUTs, battery
  green; board-confirmed 2026-12-25 01:14 = the REF: boots 7.5.3, Speedometer integer 3.16 -> 3.18, Quicksort 2.28 ->
  2.35, Sieve 2.49 -> 2.54, 16 bit 2.16 -> 2.21; the Disk row's 3.60 -> 2.96 since the scheduler is the
  card's mode (SPI after a JTAG load, native 4-bit after a re-insert), dropped; Quake demo1 105.35 ms = lat3d's, flat):** `ap040_inst_fetch.v` keeps TWO BTB predictions outstanding (m0 the older, m1 the
  newer; `bhit` needs only `!m1_v`; the older is always the one ending, its target/fetch address are what decode
  sees; the store-into-code range behind the first jump is a superset of the two streams). A loop whose fetch ran a
  turn ahead of ID had its bne predicted only every other turn before. run_bp: 2 5.57 -> 5.07, 3 5.07 -> 4.58, 7
  7.57 -> 6.71, 13 4.56 -> 4.06, 14 7.07 -> 6.08, 15 7.14 -> 6.66; KNOWN COST 4 alternating 5.57 -> 6.07 and 5
  period-32 5.59 -> 5.92 (a data-dependent branch inside such a loop can use its BTB entry now and the BTB fights the
  direction table on the not-taken turns: ID's fix path redirects and drops the entry, the taken turn relearns). Two
  experiments did not cure it and were reverted: a speculative global history (made 5 and 7 worse) and a provisional
  BTB jump held for the counters' clock (cost far more than it saved: 9 10.1 -> 13.1, 14 6.1 -> 9.7). The cure is a BTB
  hit qualified by the direction table AT the fetch = the table read a clock earlier (fpc + 4 or the BTB's target as
  the RAM address) - a later round. History: fantasy-mac.md "2026-12-24 (late night): bp2".
- **lat3 5b/5c - the SDRAM scheduler (2026-12-24 night; M9-lat3c-R6 failed timing by 1.6 ns with the selection and
  the step in one cycle; M9-lat3d-R6 = the selection registered a cycle ahead + exact countdowns, +0.042, 89.0k LUTs,
  board-confirmed 2026-12-24 23:15 = the REF: boots 7.5.3, Speedometer flat where the loops fit the caches - 8 bit
  1.94, 16 bit 2.16, CPU 2.58, integer 3.16; Quake/unstuff not yet measured):**
  `sdram_ctrl.v`'s 16-state slot machine is an event-driven scheduler: commands in even sysclk cycles whenever the
  chip's timing allows (no 7 MHz grid; `sdram_state` free-running with a reset value, sd_clk = its bit 0), every
  bank keeps its row open (no auto precharge; a row change = PRECHARGE, ACTIVE, CAS), per-bank countdowns for tRCD/
  tRAS/tWR/tRP/the read burst out, bus countdowns (READ -> READ 4, READ -> WRITE 6, WRITE -> any 4), a two-entry read
  queue (rb0/rb1) with the captures routed to fp/dm/chipRD/the cache's fill pulse, a three-word write pipeline, a
  256-sysclk refresh timer (PRECHARGE ALL, REFRESH, tRFC). Priority: a refresh due, the access in progress, the
  chipset port (once per presentation), the write buffer, fp/dm, the cache read. Reads burst from their 8-byte half,
  single writes from the longword's column (its halves = words 0/1, 2/3 masked), lines = two CAS four clocks apart.
  `tb_move16` runs the REAL controller on `sdram_chip.sv` now (sd_load/sd_sync; run_lat.sh/run_move16.sh compile
  them); the other island benches keep the behavioural slot model. run_lat.sh: a strided SDRAM load 37.6 -> 29.8
  CPU clocks a turn, sequential loads 24.9 -> 19.0, the code stream 25.0 -> 19.1, MOVE16 cold 29.7 -> 25.9; tb_sdram_ctrl
  840 checks clean, 1552 activates for 2307. History: fantasy-mac.md "2026-12-24 (night)".
- **The clock: 45.4 MHz (2026-12-25, build M9-clk45-R6 at +0.154 = the REF, board-confirmed: Speedometer CPU 2.58 -> 2.79,
  integer average 3.18 -> 3.46, KWhet 10.49 -> 11.39, FPU 1.19 -> 1.29, colour 1.39 -> 1.43; Quake demo1 105.35 -> 97.01 ms,
  10.3 fps; the unstuff ~4:38 -> ~4:14):** `clk.vhd` CLKOUT2_DIVIDE
  27 -> 25 (1135 MHz / 25; 42.04 MHz before). What let the island close 22.03 ns: **idgather** (`ap040_decode.v`,
  `ap040_ea_calc.v`): ID gathers a completing instruction's words into wbuf under a stall, holds it (`rdone`) and does its
  redirect and the BTB's learn/fix in the completion clock (`cplt1`), so `consume`/`consume_nf`/`id_redirect_valid` no
  longer hang on this clock's stall (= the data cache's verdict: 819 of the band's 1000 paths started at the data ATC's
  fast-path RAM, now 1); EA-calc's JMP/JSR redirect fires once as soon as the target is known (`eac_rdone`); ID's
  `flush_out` (the core's `flush_eac`) keeps the output register at an EA-calc redirect (the first version lost the JSR);
  ID's `dropped` -> IF's `issued` (the benches' PROG_WORDS bound); the fetch queue is emptied by its count alone on a
  redirect (`ap040_inst_fetch.v`); **IF_SOON = 0** everywhere (the gap-clock hold carried a Bcc's resolution from EX's flags
  into the fetch request; the 2026-12-07 hang under 0 does not reproduce). Clock-neutral in every window, -3 % on the
  C-call windows. Build flow: **REF_REUSE** (`impl_margin.tcl`, `docker-build.sh`) = a `get_cells` filter reused AND fixed
  from the reference checkpoint while the rest places fresh with the margin - `IS_PRIMITIVE && (NAME =~ *i_hyperram* ||
  NAME =~ *hr_rwds*)` from M9-idg-R6 closed the HyperRAM RWDS read-capture hold (0.247) on the first placement after four
  fresh re-rolls had lost that lottery with setup met every time. What is left of the band inside 2 ns (M9-idg-R6's
  analysis): ID's decode -> the queue (407 paths), the main ATC -> the read queue (min 1.45), the early read's address ->
  the forwarding search `fw_data` (min 0.19). Two builds in parallel: a second worktree (`~/megamac-wt5`, submodules
  rsynced in, `git apply` of the uncommitted diff). History: fantasy-mac.md "2026-12-25 (night): the clock".
- **The 512 KB L2 (2026-12-25, build M9-l2k512-R6 at +0.014 = the REF, board-confirmed: Speedometer identical to clk45
  (its loops fit the L1s), Quake demo1 97.01 -> 94.26 ms = 10.6 fps, -2.8 %, the unstuff flat at ~4:13):** `mac_bus.v` `.L2_IDX(15)` (14 = 256 KB since
  2026-10-26, when the block RAM was kept for the 3D unit Steve has since dropped - "a Quadra never had one"); 259.5 of 365
  block RAM tiles now (189 before), LUTs flat. The island benches tb_dmastress/tb_move16/tb_funimp_isl follow the board
  (L2_IDX 15); tb_l2's default is 15, the stale suite's board15 configuration is it. Built fresh at 45.4 MHz with REF_REUSE
  from M9-clk45-R6 (the RWDS hold 0.247 a second time).
- **mouse-1351 + mouse-speed (2026-12-25, builds M9-mouse-R6 and M9-mouse2-R6 incremental from l2k512 at +0.034 / +0.038,
  board-confirmed: "both mice work", "mouse speed works", Marathon ~13 fps; M9-mouse2-R6 = the REF):** `mac_mouse.vhd` takes z486's `pc_mouse.vhd` detection (the PS/2 half left there): the paddle
  lines (`main_pot1_x/y_i`, POT X pin 9 / POT Y pin 5, inverted, open = 0) read mid-range for G_DETECT_MS (100 ms) = a
  Commodore 1351 or a mouSTer in c1351 mode (`c1351`), open five times as long or a step on pins 2..4 = an Amiga mouse
  again; a reading moves the mouse by the difference of the SID value's bits 6..1 (x right +, y up +; ADB's dy down +),
  the quadrature decode off in 1351 mode, pin 6 the button in both; **the speed** (z486's `faster`): every count of either
  mouse times 1, 1.5 (every other count doubled), 2 or 3 (`speed_i`), then the +/-63 clamp. **The help menu's "Mouse: %s"
  submenu** at line 31: headline, the speed radio 1x/1.5x/2x/3x (33..36, OPTM_G_MSPEED 13; `C_MENU_MOUSE_15X/2X/3X`), a line,
  " Smoothing" (38, OPTM_G_MSMOOTH 12, `C_MENU_MOUSE_SMOOTH`, on by default: a reading's counts go out a tick (~1 us) at a
  time over the time the reading before took, z486's p_smooth, at most ~16 ms, instead of landing whole in one ADB
  report), Back (40); Debug/About/Close at 41..43, OPTM_SIZE 44, OPTM_DY 16 (the main page's 15 items + the headline's
  separator: Close Menu sat on the border at 15). Threaded main.vhd `pot1_x_i/pot1_y_i/mouse_smooth_i/mouse_speed_i`;
  `MENU_HEAP_SIZE` 928 (44 items, 3 submenus; both HEAP_SIZE -160 against 2026-12-24); the settings file's signature changed
  (a one-time reset of the saved settings and mounts). Bench `tb_mouse_1351.vhd` (run.sh; the three speeds too). History:
  fantasy-mac.md "2026-12-25 (afternoon)" and "(14:00)".
- **self-loop + the 0.5 release build (2026-12-25, M9-rel05-R6 = the REF, board-confirmed: A/UX 3.1 boots again, the
  Finder, the mice):** A/UX hung at 45.4 MHz in its delay calibration - it doubles a 16-bit count until `dbra d0,*` that
  many times lasts $492 VIA ticks (1.494 ms); our self-looping dbra ran at 2.06 clocks (32768 turns = 1.487 ms), the
  count wrapped to 0, the loop never ended (at 42.04 MHz 1.6 ms, fine; a real 68040: 3 clocks). `ap040_decode.v`: a
  branch to ITSELF (`self_br`, a displacement of -2 on the raw words) gets no BTB entry AND its completion is held one
  clock (`self_hold`, `self_q`): 3.05 clocks a turn (bp.s window 10), every other window identical. Three single
  measures failed first (history 15:30-16:20): the BTB exclusion alone and either hold alone kept 2.06. Also:
  `CORE_VERSION` "0.5", `OPTM_DY` 16, `IMPL_MARGIN` through docker-build.sh; four placements with REF_REUSE (margins
  0.4 twice = +0.064 both, deterministic; 0.5 +0.016; 0.6 +0.017) - the 0.4 one is the release build (WNS +0.064, WHS
  +0.029, hr_rwds 0.247). `doc/release-0.5.md` = the release notes; README updated. History: "2026-12-25 (15:30)".
- **Mac OS VM + hlt-dbg (2026-12-26):** Mac OS 8.1's virtual memory (128 MB on a 60 MB machine) boots and runs; Photoshop
  3.0.5 at a 100 MB partition gave a type 3 once and a HALT (`h=01`, the island's double fault) while opening a picture,
  the last retired PC in the ROM's region routine carving five stack buffers ($4083D250..$4083D31A). Apple's VM holds the
  stack so a frame push never page-faults on a real 040 - the halt is the core's to explain. `hlt-dbg`: `ap040_ea_fetch.v`
  latches why it halted (`dbg_hlt` reason/x_irq/x_step/x_vec, `dbg_hlt_a` the faulting address, `dbg_hlt_sp` the frame's SP)
  into trace status words 40..44 (compat `debug_status` [175:96], mac_trace 45 words), printed by the firmware's `t` as
  ` h=`. Build M9-hltdbg-R6 (board-confirmed: boots, the record reads; the halt reproduced: `h=2002 07F7B294 07F7B294` = an access fault's frame store at a7 - 60 faulted, a7 = 07F7B2D0, 258 KB ABOVE BufPtr; who put a7 there is open). **hlt-dbg2**: + the exception's address/SSW and URP/SRP/TC/DTT0/DTT1 (words 45..58, `h=` 19 words), `CORE/tools/mmuwalk.py` decodes and walks the tables over ramdump; build M9-hltdbg2-R6 (+0.005, board-confirmed 2026-12-26 19:04: boots, the record reads, `mmuwalk.py` walks the VM tables at physical 00068000 and dumps any logical address of the running Mac). **The halt's cause (read live, no second halt needed): SCSI Manager 4.3 runs Photoshop's I/O completion at interrupt time on its 8 KB interrupt stack (07F9E000..07FA0000), which its own StackSpace patch `Mystackspace` does not cover (it knows the deferred-task stack 07F9C000..07F9E000 only); Photoshop's completion draws, the ROM's region routine asks StackSpace, gets a7 - ApplLimit = 2.2 MB, carves 150 KB off the 8 KB stack, and the frame of the first fault lands in untouched space = a double fault on any 68040. Software; the island is cleared (bench `move16_asm/vmstk.s`), and **QEMU's q800 with the real ROM and Steve's 8.1 image (`~/megamac-builds/vm-test/qemu.sh`, VM 128 MB on 64 MB) dies at Photoshop's launch with `DOUBLE MMU FAULT` 2 of 2 - the Process Manager runs the launching app's code on its system stack, a code-page fault's frame crosses into the non-resident page below.** Photoshop needs VM off. Open: the board's launch-time type 3 (not reproduced on hltdbg2).** Fixed ROM at 32766/32768: new texts go to rodata. History: fantasy-mac.md "2026-12-26 (12:45-14:00)".
- **perf counters (2026-12-27, build M9-perf-R6 fresh with REF_REUSE at +0.024 = the REF, board-confirmed: boots, `u` answers, perfstat.py end to end; first readings: Quake demo1 CPI 2.23 at 20.4 M instructions/s, EX busy 47 % / read wait 40 %, I fills 0.3 %, D fills 4.0 %, L2 65 % with 156k SDRAM misses/s; the idle Finder CPI 7.7 with 17.5 % of fetches filling a line = its code STREAMS through the 16 KB I-cache, one fill a 16-byte line - FOUND the same day: the ROM's 68040 `_HLock` patch (`$4080D634/D640` -> `$40887800/780C`) calls jCacheFlush = `cpusha bc` ($40885030) on EVERY HLock, ~5000/s at idle, each = a 512-row sweep + the working set refilled from the L2, ~60-70 % of the idle clocks; a proposal for hardware I/D coherence that makes CPUSHA near-free is in the history):** sixteen 48-bit event counters of the island
  (clocks, retired, micro-ops, store hold, read wait, pipe empty, redirects, ID redirects, Bcc, I fetches/fills,
  D accesses/fills, L2 lookups/hits, walks: `dbg_perf` through core/compat/island/mac_bus/main/mega65) counted in
  `mac_trace.vhd` at the CPU clock, snapshotted by a write into trace window 4, read as 48 words; firmware `u`
  (bank 3 `_RC_PERF`; the dispatcher's unknown-letter fall-through goes to RC_CMD now, which ignores letters it
  does not know), `CORE/tools/perfstat.py` = two snapshots and the difference (CPI, the stall breakdown, miss
  rates, L2 hit rate, per 1000 instructions). Bench `run_perf.sh`. History: fantasy-mac.md "2026-12-27".
- **icoh - the coherent instruction cache (2026-12-27 evening; build M9-icoh-R6 at +0.007, 89.3k LUTs, board-confirmed: boots 8.1 to the Finder, Quake runs; the idle Finder CPI 7.7 -> 2.76 at 2.8x the instructions, I fills 17.5 % -> 0.2 %, D fills 13 % -> 0.2 %; Quake identical (92.0 ms a frame), no HLock in its loop; Speedometer 7.5.3: B&W 0.77 -> 1.03, 4 bit 0.98 -> 1.34, 8 bit 1.94 -> 2.51, 16 bit 2.18 -> 2.30, Color Ave. 1.43 -> 1.61, CPU/integer/FPU unchanged):** `ap040_cache.v`
  `ICOH` (compat `AP040_ICOH`, island `ICOH` = 1 in every bench, `mac_bus.v` CPU040_OPTS bit 12, main.vhd 8127 = 4031 +
  4096; 0 = the lifted cache, clock for clock): the ROM's 68040 `_HLock` flushes both caches (`cpusha bc`) ~5000 times a
  second at idle and the refill was 60-70 % of the idle clocks, so the cache keeps the invariant "no valid instruction
  line is stale" itself and the maintenance instructions drop nothing: (1) the I-checker (`ic_*`) - every store the cache
  takes (`c_acc`) and every DMA snoop reads the instruction row of its set through the tag RAM's port B (unused since plan
  S1b) and clears the row on a tag match (a one-entry redo slot when a snoop takes the port, an escalation = a sweep of
  the instruction rows when the slot or the one pending clear is taken); (2) an instruction miss over a set with dirty data
  ways looks the line up in the data bank (C_WLOOK in I mode, `wl_imode`/`il_chk`) and pushes it first - a `cinva ic` after
  writing code works even with the code still dirty (a real 040 reads memory stale there), and a bypassing instruction
  read pushes like a data one; (3) CINV/CPUSH of the instruction cache = wait for the checker (`ic_busy`), of the data cache
  = push the dirty rows and KEEP them valid (256 rows, `sweep_dsel/sweep_isel/sweep_clr`). The contract is still the
  68040's: a store followed by a jump needs its CINV/CPUSH (the posted store may sit in the bus unit's FIFO when the jump's
  fetch hits the bank; P_CINV drains the FIFO, then waits for the checker) - ICOH makes the maintenance cheap, not
  unnecessary. Bench `move16_asm/icoh.s` on tb_dmastress (11 tests; `+icesc=N` forces escalations, `P_ICOH=0` runs the old
  cache, the PASS line counts the checker's events; red on the old cache at the cinva-only variant), stale configurations
  `board16`/`icoh0`. Rule found on the way: a new C_IDLE branch must gate EVERY acceptance term (`idle_go`, `rd_accept`,
  `wr_accept_upd`, `store_inv`) or a store is taken by the core and lost by the cache. History: fantasy-mac.md
  "2026-12-27 (evening): icoh".
- **2026-12-27 evening, three findings on the 0.5 board, all in the 0.5.1 candidate (M9-icoh4-R6):** (1) **the idle mouse
  hang** = the CSR's keyboard/joystick bits (M2M$CSR bits 3..5) found cleared after an idle spell - an Amiga-mode mouSTer
  dead (the framework's debouncer gates pins 1..5 by them), a 1351-mode one alive (its paddle lines bypass the gate), the
  remote control's motion alive, a help menu opened and closed (its close ORs the bits back) the cure; no firmware path clears
  them outside the menu = a stray write, writer unknown: `B3_MNT_STEP` watches them in the idle slice (off while no menu runs
  = `JOYOFF xxxx` on the serial line once, the bits restored). (2) **the garbled picture after the help menu's Monitor
  line** = `mac_dafb.vhd` took the live menu type at every CTRL write while the ROM's driver kept the registers of the type it
  SENSED at boot (8.1 at 800x600 drawn with the 1024x768 geometry); now the type is latched at the ROM's SENSE read (`m_mon`),
  the menu changes only the next sense = the restart; tb_dafb has the case. (3) the help screen's lines fit the OSM's 43
  columns (0.5's 48 were clipped); `CORE_VERSION` 0.5.1 (a new settings file). History: fantasy-mac.md "2026-12-27 (16:00)"
  and "(16:30)". Open: a "multiscan" monitor as MegaPPC's needs a multiscan entry in the Quadra ROM's DAFB driver table (to
  read with capstone) and the geometry from the DAFB timing registers.
- **Fresh 7.6.1 install crash (2026-12-27 night, NOT the core):** a "this Macintosh" install of Mac OS 7.6.1
  gets an address error at "Starting Up" on every boot - on M9-icoh4, M9-perf, M9-frztrig AND in QEMU's Quadra
  800 with the same image; every file byte-identical to the old (booting) image's. The culprit is Open
  Transport/PPP 1.0's `OpenTpt Remote Access 68K` (ASLM library, 'cd19' 2 +$868: an object's vtable slot /
  a trashed a4 in its startup); the old image runs classic networking and never loads it. Fix for a user:
  move that file to "Extensions (Disabled)" or Custom Install without OT/PPP (`doc/release-0.5.1.md`). Tool
  rules learned: the firmware takes ONE serial byte per main-loop slice (pace commands, `macmon.py raw`
  bursts and loses characters), a block reader waits for the whole `X` reply (a lost `X` turns hex digits
  into commands - `D` = the 4096-sector dummy disk), the `H` trigger sees Macintosh-bus cycles only (use `g`
  for low-memory writes), the VBL handler floods a DAFB ring unless the filter stops at $0FF. History:
  fantasy-mac.md "2026-12-27 (night)".
- **mntchk - the card's file system checked at a mount (2027-01-02, firmware only, patched into
  M9-icoh5-R6 as `fw/patched-mntchk.bit`, board-confirmed 2027-01-02: boots, disk/inbox/floppy mount):** `CORE/m2m-rom/mntchk.asm` (bank 3,
  `MAP_CHECKED` stub in DISK_PREP and FLOP_PREP in place of the plain FILE_MAP call, the unit in R11):
  after FILE_MAP a FILE_SEEK to the file's last byte and `_F32_FATNEXT` on its cluster - a data cluster
  there = the chain runs on past the file's end (`MCK_E_LONG` 0x0E11), 0/1/0x0FFFFFF7 = the FAT does not
  own the last cluster (`MCK_E_FREE` 0x0E12); and single-extent images against the single-extent images
  mounted at the time (`MCK_VAL`/`MCK_RANGE`, cleared by the ejects) = `MCK_E_OVL` 0x0E13 naming the other
  line. A verdict refuses the mount with its message (`MCK_MSG`); at the start `MCK_WARN_SHOW` puts a
  refused image's path and message on the screen until a key (after the MNT_STARTs). DISK_AUTO lives in
  bank 3 now (fixed ROM 32714/32768, bank 3 3758/4096). Bench `CORE/sim/mntchk/run.sh` (19 records x 3
  cluster sizes). For nobruinfo's recurring "Invalid sibling link" + Sad Mac 0F/7FFF (= dsSysErr at boot) on
  files mega65-ftp uploads; the SD write path was reviewed clean (data response, busy, engine error).
  History: fantasy-mac.md "2027-01-02".
- **l2-alloc-race (2026-11-05):** the pointer corruption was the L2: a PREFETCHED line allocated
  (port A) in the tag-read/write clocks of a store to an alias line (port B) got that store's bytes,
  and the L2 answered later fills with them (since move16line; every build l2pace..fprevert). Fix: the
  prefetch's allocation waits for `l2_srdy && !l2_swe` (`ap040_island.v`). Found by `CORE/sim/mac/
  run_stale.sh` (tb_stale.sv, stale_asm/gen_stale.py: self-checking programs against a byte model, one
  RTL across cache configurations, code running in RAM; `run_stale.sh race` = the minimal program) -
  run it after every change to the L2, the prefetch or the queue. M5-l2race-R6 (+0.360) passes
  Speedometer's colour run with and without the QDAccel INIT. Second half: an invalidation (DMA snoop)
  written in the clock of a fill's allocation = tag write/write on one index; `i_go` waits for `!a_we`
  (`ap040_l2.v`), which also carries simulation-only checks of both rules (a FAIL line in any bench).
  M5-l2inv-R6 (+0.360) = the next REF. History: fantasy-mac.md "l2-alloc-race".

**This file is the always-loaded summary. The full dated engineering log of
every increment (design rationale, review findings, red/green proofs,
field results, build numbers) is `doc/developers/history.md` - read the
relevant entry there before touching a subsystem.** Keep this file short:
new increments get ONE entry in the index below and their long write-up in
the history file.

### Released and working - do not re-litigate these

- **AExp `V1`** (commit `46ef60c`, 2026-07-23; `VERSIONS.md` says
  2026-07-26): ADF df0: READ AND WRITE (daily use), video (HDMI + analog,
  interlace weave, screen adjustment), keyboard (both modes), mouse/
  joystick, battery RTC, Slow RAM toggle. Authoritative list: `VERSIONS.md`;
  alpha/beta history: `doc/inofficial.md`.
- AExp tags are `V1` and `WIP-V1-*`/`WIP-V2-*`. Version numbers like
  "V2.0.1" mean the **M2M framework**, never an AExp release. M2M's own tags
  (`V0.9.0`..`V2.0.1`, `Vivado-2019.2`) were removed 2026-08-02 and
  `remote.upstream.tagOpt=--no-tags` keeps them out; if they reappear,
  someone fetched upstream tags.
- **Megamiga releases** (tags on this fork): `V0.1.1` (R3-capable line;
  0.1.2 work at `225ec4c`), `V0.2.0` (A500+ mode, everything in SDRAM),
  `V0.3.0` (68020, Z3 RAM, AGA, SuperHires, machine profiles, nested
  submenus), `V0.3.1` (floppy buffers in SDRAM, master+slave HDF), 0.4.x
  (RTG card + blitter, text/plane masks/read-ahead, PMOD serial), 0.5.0
  (network card), 0.5.1 (AmigaVision fix), 0.5.2 (32K ROM, hard disks
  on SD card partitions), 0.6.0 (68040, Megamiga.card), 0.6.1 (fast hard
  disks, both SD cards, SDCard:, explicit profiles), 0.6.2 (freezer
  cartridges HRTmon + Action Replay III), 0.6.3 (RTG native resolution), 0.6.4
  (2026-10-19: profiles as files, A4000 profile, Gayle IDE, menu rows, IDE DMA +
  SD at 50 MHz, 48 MB Zorro III, RDB-less HDFs, quick HDF, drive sound, ADFs
  straight from SD; release bit = quickhdf-b; DMA lide.rom from lide.device
  branch `megamiga-dma`). All hardware-confirmed
  by the user, the PMOD serial port by an outside tester.

### Increment index (details: `doc/developers/history.md`)

AExp Version 2 work (sy2002):

- `WIP-V2-A1` audio filters (A500 + LED), Stereo Mix, master volume.
- `WIP-V2-A2` Hardware Floppy read (the MEGA65's internal drive as an
  Amiga unit; 50 MHz flux front-end in `CORE/vhdl/physical_fdd/`).
- `WIP-V2-A3` three simulated drives df0..df2, all writable; per-drive
  FAT32 handles; `ADF_DUP_CHECK`. HW-verified. Working doc
  `.research/HANDOVER-multi-drive.md`. Three load-bearing rules: a drive is
  flushed only through ITS OWN handle; one image file never in two drives;
  no handle left FAT32-dirty across a return to the main loop (ONE shared
  sector buffer, owner tracked by ADDRESS).
- `WIP-V2-A4` HWF margin instrumentation (diag map v7).
- `WIP-V2-A5` registered diag readout + DPLL data separator (map v9).
- `WIP-V2-A6` sync-seam fix `frame_hold` (map v10; R6-built, field A/B).
- `WIP-V2-A7` hygiene: sync-anchored diagnostic word stream (map 0x000B).
- `WIP-V2-A8` Copylock read fix: real DSKBYTR observation surface in
  `paula_floppy.v`, A/B via diag 0x35 bit 8. Field-confirmed.
- `WIP-V2-A9` Hardware Floppy WRITE datapath (map 0x000D;
  `physical_fdd_writer.vhd`, trackwr EPISODE model, WGATE conjunction,
  ROM-faithful precomp, select/side hold through the post-DSKBLK drain).
  Field-proven on real Amigas; public alpha. If a write problem is ever
  reported: do not theorise - run the protocol at the top of
  `.research/HANDOVER-hardware-floppy-write.md`.
- `WIP-V2-A10` one drive by default (df0 = Disk Image), HWF docs pass,
  help-page geometry checks, `DVI (no sound)` toggle.

Megamiga fork (johansmolinski):

- 0.1.x: 8 MB Zorro II Fast RAM (`WIP-V2-A11-JS-01`), RIPPLE-compatible
  IDE board + firmware ATA server for HDF (`-JS-02`, patched lide.rom),
  rename to Megamiga 0.1.1, direct SD block I/O + HD LED (0.1.2).
- 0.2.0 (`a500plus`): A500+ mode, Minimig `sdram_ctrl.v` at 113.5 MHz,
  ALL Amiga memory in SDRAM (R3 dropped), Kickstart selector, fast ADF I/O
  + progress bar, LED colours, drive spin-up delay.
- 0.3.0: 68020 (TG68K) + 16 MB Z3 RAM, AGA (chip48), SuperHires (pixel-pair
  averaging), machine profiles A500/A600/A1200 with per-profile ROM/HDF,
  M2M exception 11 nested submenus.
- 0.3.1: floppy buffers moved from HyperRAM to SDRAM (third
  `sdram_ctrl` port; floppy path reset by `main_rst`, NEVER
  `main_reset_m2m_i`), master + slave HDF, eject with SPACE.
- 0.4.x: RTG card (Picasso96, ascal framebuffer, VRAM in HyperRAM,
  `rtg_vram`/`rtg_wcomb`/`rtg_blitter`, driver in `CORE/rtg/`), profile
  names at core start, PMOD serial port (0.4.2).
- 0.5.0: network card (own Zorro II board, RMII MAC, SANA-II driver in
  `CORE/eth/`; design in `doc/developers/ethernet.md`).
- 0.6.0 = `cpu040` (merged after 0.5.2): AP68040 pipelined core next to TG68K
  (`C_CPU040` = 2: `ap040_island.v` on its own 42.04 MHz clock, Fast RAM
  port `fp_*` into sdram_ctrl, `C_CPU040_OPTS` 311 = store-path speed-ups +
  copyback), chosen per profile by the CPU radio (68000 / 68020 / 68040; the
  68040 line replaced the blank line after the radio, no renumbering), RTG
  card also an autoconfig Z3 board for MMU systems. Licence: the AP68040
  base is GPL-2.0-or-later (Adam Polkosnik confirmed to the user on
  2026-10-11 and will update the terms in his repository), so it may ship
  next to the GPLv3 code.
- 0.6.2 = cart (released 2026-10-15, tag `V0.6.2`; worktree `cart-ar3-hrtmon`,
  rebased onto 0.6.1, Minimig branch `cart`): freezer cartridges per
  profile - HRTmon built in (`CORE/hrtmon`, image copied to `$A10000` at cold
  boot; 68000 + 68020, HW-confirmed) and the Action Replay III (bring your own
  ROM, `rtl/ar3.v`, QNICE device 0x010C, 68000 only, Zorro II board 2 MB;
  HW-confirmed);
  freeze = CTRL+MEGA+HELP or the "Freeze cartridge" menu line. No cartridge
  with the 68040: the fix for its post-Workbench hang failed timing, parked in
  `doc/developers/freezer-68040.md` (+ `.patch`).
- 0.5.1: RTG ID register `$4D01`, not MiSTer's `$5001` (AmigaVision took
  the core for a MiSTer and hung on the MiSTer shared-folder mailbox).
- 0.5.2: 32K QNICE ROM (M2M exception 15 `rom-32k`, window at
  `0x8000`; HW-confirmed) + hard disks on SD card partitions through HDF
  link files (`MEGAMIGA-PARTITION n`, MBR type `0x7F`, `HDF_LINK`).
- 0.6.1 (released 2026-10-15, tag `V0.6.1`; developed on branches `share` and
  `fastdisk`, from main without Gayle): shared folder - `/amiga`
  of the SD card as the read-only volume `SDCard:` (MiSTer's shared-folder
  protocol at `$DD4000`, `share_buf.vhd`, QNICE device 0x010B, firmware
  `SHARE_STEP`, Amiga handler `CORE/share/MegamigaFS`, removable volume);
  "SDCard: inserted" menu toggle, card-detect debounce, `C:ShareInfo`; QNICE
  code banks (M2M exception 16; the shared folder is bank 0); the FAT32
  write layer (`M2M/QNICE/monitor/fat32_write.asm` bank 1, `fat32_wfile.asm`
  bank 2, tests in `M2M/QNICE/test_programs/fat32_write`), SDCard: read/write
  (protocol 2); text in the settings file (M2M exception 17) so each profile
  remembers its Kickstart and HDFs by path; everything explicit (no
  `aNNN.rom/.hdf` defaults; `kick.rom` optional, the one fallback; no
  Kickstart = Amiga held in reset), SPACE forgets an HDF, 0x7F partitions in
  the HDF browser (`partition:N`). Fast hard disks (branch `fastdisk`): M2M
  exception 18 `sd-host` (native 4-bit SD / SPI 25 MHz) + `ide_engine.vhd`
  (READ/WRITE SECTORS in hardware, extent map from the firmware); both SD
  slots at once (`sdslots.vhd`, `sdcards.asm`, card list in the browser,
  `SDx:` paths). Next: `.uaem`.
- 0.6.3 = RTG native resolution (released 2026-10-16, tag `V0.6.3`; branch
  `rtg-native`, rebased onto 0.6.2,
  M2M exception 19): HDMI follows the RTG screenmode - 640x480 / 800x600 /
  1024x768 @ 60 Hz, 1280x720 @ 60 Hz, 1920x1080 @ 30 Hz (and their exact
  halves) shown 1:1; other sizes stay scaled. Menu `Settings > HDMI > RTG
  native resolution` (item 120, was a Line, default ON; a 0.6.2 settings file
  loads with it OFF). ascal first at the HyperRAM. HyperRAM bandwidth
  (~160 MB/s) caps 24 bit at 1024x768 and 32 bit at 800x600; ascal's 5-bit
  burst counter (31 x 128 bytes per line) is left as is because no wider line
  that needs it fits the bandwidth anyway (user decision for 0.6.3).
- 0.6.4 (on main since 2026-10-16, not released; more to come): A4000 profile (68040, AGA, 2 MB Chip,
  Zorro III RAM; radio line 13 + its separator 14, Profile Settings block
  77..94, everything after it +19, OPTM_SIZE 248, keys `a4000.*`), A600 default 2 MB Chip; fixes
  the Volume/OSM Scaling/Stereo ranges (2 lines off since 0.6.1); analog
  Standard VGA shows every hires/SuperHires pixel (upstream AExp `f4b5fdb`,
  plain line doubler instead of Hq2x, M2M exception 20).

- `floppy-direct` (merged into main 2026-10-17, HW-confirmed): ADF images straight from the SD card
  (`adf_sd.vhd`: one-track block RAM buffer, extent map from the firmware, write-back
  20 ms after the last write; mounting is instant), the SD engine port shared with the
  IDE engine (`sd_eng_arb.vhd`), IDE boot ROM in block RAM (`flp_bram.vhd`): the SDRAM
  floppy half bank (bank 0, column bit 9 = 1) is free. TBs `~/aexp-work/adfsd`,
  `fw-adfsd`, `flpbram`.
- `prism-rtg` (unreleased): `MEGAMIGA.driver` for PrismRTG, the open-source
  Picasso96 replacement (`CORE/prism/`, host fixture + blitter model).
  Works on the 68020, not on the 68040 (ScreenMode quits); paused 2026-10-16,
  next steps in the history entry.

- 0.7.0-dev (branch `dev-0.7.0`, rebased onto 0.6.3 on 2026-10-16; 0.7.0 = the Linux release, with every fix
  Linux on the 68040 needs). Gayle IDE: per-profile "Gayle IDE controller"
  toggle (default on for A600/A1200): the same drive
  (ide_board.vhd + firmware) answers at the A600/A1200 Gayle addresses
  ($DA0000-$DAFFFF, $DE1000) instead of the RIPPLE board, with ATA INTRQ on
  INT2 (commit flags IRQ/END, ide.cpp rules), for the Kickstart's own
  scsi.device; no lide.rom needed there. HW-confirmed on the 68040 (gayle-b,
  2026-10-12), the RIPPLE board with Gayle off too. Merged into main
  2026-10-16 on top of 0.6.4: the toggle is on lines 29/47/65/83 (A4000 too, off
  there by default), groups 65..68.
- `linux040` (2026-10-19, Minimig branch `linux040`): Linux 6.18 boots to a busybox
  shell on the 68040 (HW-confirmed, build linux-e). Four AP68040 fixes in `rtl/ap040`
  (MUL.L/DIV.L second-register forwarding, store-fault write in WB3, no early read in
  exception entry, store fault during exception step 5 is no double fault; reported
  upstream as ranzbak/AP68040-pipelined #1); Gayle: ATA signature after a reset
  (`ide_board.vhd`), so libata finds the disk (HW-confirmed linux040-d); kernel on
  fedora `~/linux68k` (clean kit `linux-g`), ILA flow + benches `~/aexp-work/linux/{ila,sim}`.
- `profiles` (2026-10-19, Minimig branch `profiles`, QNICE `map-progress`): machine
  profiles are files, one `/amiga/profiles/NN_<name>.prof` each (the number sets the
  order and is hidden; defaults 01_A500..04_A4000 only when the folder is missing or
  empty): one Profile Settings block, a "Profile:" line opening the firmware's selector
  (Left/Right reorder, "Add New Profile"), "Rename Profile" with a name editor (raw
  keys, FAT32-legal characters); Kickstart/HDF choices in the profile; the Graphics Card
  switch truly removes RTG; HDF mount progress bar (`FAT32$FILE_MAP_CB`) and one cluster
  walk. Firmware code bank 4 `BANK_PROF` (`profiles.asm`, B4_*), design
  `doc/developers/profiles.md`, TB `~/aexp-work/profiles` (16 scenarios + mutants).
  HW-confirmed (prof-p6), merged with vrdb (its bank 3 -> profiles' 4).
- `quickhdf` (2026-10-19): " hdf:%s" on the main page (line 7, manual load 3, device
  C_DEV_AMIGA_IDEQ 0x010E): one HDF as the only drive in place of the profile's until Space
  ejects it (the profile's come back) or the core restarts; firmware QHDF_ON, PROF_HDFS,
  bank-3 B3_QHDF_*/B3_HDF_SP*. TB `~/aexp-work/quickhdf/fw`. HW-confirmed quickhdf-b.
- `vrdb` (2026-10-19): HDF images without an RDB (UAE hardfiles, files and SD
  partitions): a virtual cylinder in front of the image (RDSK + one PART, DH0/DH1, the
  image's DosType; UAE's geometry, MiSTer's when only that one finds the root block).
  Firmware in code bank 3 `BANK_IDE` (with HDF_LINK/HDF_PART_GET moved there), sector
  engine skip register (ide_board 0x38/0x39, read back: an older board leaves such a
  drive to the firmware). TBs `~/aexp-work/vrdb/{fw,eng}`.

Out-of-repo testbenches for all fork increments live under `~/aexp-work/`
(see the "Local test setup" memory); every history entry names its TB and
mutant set.

## The emulated machine (current, Megamiga 0.5)

- **Profiles** A500 (OCS) / A600 (ECS) / A1200 (AGA), each with CPU
  (fx68k 68000, TG68K 68020 or AP68040 68040), chipset, Chip RAM 512K/1M/2M, Slow RAM,
  hard disk controller None / Gayle / RIPPLE, and a Zorro Boards section: Zorro
  II RAM 8 MB, Zorro III RAM 16 MB and 32 MB, Graphics Card, Network Card (each
  its own toggle; Zorro III and the graphics card 020/040 only, greyed out
  otherwise). `prof_decode` in
  `mega65.vhd`; firmware `PROFILE_APPLY` loads what the user chose for the
  profile (settings-file text, 0.6.1; before: `aNNN.rom`, `aNNN.hdf`,
  `aNNN-1.hdf`), else `kick.rom` (optional since 0.6.1). Changes cold-boot via
  `amiga_cold_boot`.
- **Memory**: all Amiga memory in the board SDRAM (R4/R5/R6 only), Minimig's
  `sdram_ctrl.v` at 113.5 MHz = 4x the 28.375 MHz core clock (native MMCM;
  the HDMI flicker-free fast twin is disabled in this mode). Bank 0 chip/
  slow/kick, bank 1 Z2, banks 2/3 the 16 MB Z3 board (column bit 9 = 0); the
  upper row halves of all four banks (column bit 9 = 1, the old floppy area, free
  since `floppy-direct`) are the 32 MB Z3 board (`z3-48`, 2026-10-18). HyperRAM: ascal framebuffer +
  RTG VRAM (byte `$400000`, 4 MB).
- **PAL only.** Video CE never 28 MHz (SuperHires pixel pairs averaged).
- **Floppy**: df0..df2, each Disk Image (ADF r/w; until `floppy-direct`
  buffered in SDRAM and written back by `HANDLE_CORE_IO`, since then read and
  written on the SD card through `adf_sd.vhd`'s one-track buffer) or the
  Hardware Floppy (read + write, at most one unit). Default: one drive.
- **IDE**: RIPPLE-compatible Zorro II board, master + slave HDF,
  `/amiga/lide.rom` boot ROM; READ/WRITE SECTORS by the sector engine
  (`ide_engine.vhd`, 0.6.1), everything else by the firmware ATA server.
  Or (per profile, 0.7) the same drives on the A600/A1200 Gayle IDE for
  the Kickstart's scsi.device.
- **SD cards**: both slots at once (0.6.1, M2M exception 18): SD0 = bottom
  tray (native 4-bit), SD1 = back slot (usually SPI: the boot firmware used
  it); paths in the settings file carry the card.
- **RTG**, **network card**, **PMOD serial**, audio filters/stereo/volume,
  battery RTC.

Note: parts of the sections below (hard rules 3-5, the architecture cheat
sheet, the roadmap) were written for the AExp A500/BRAM design and are
marked where the fork superseded them; when in doubt, the history file has
the dated facts.

## Repository map

- `M2M/` — the framework. **NEVER modify**, with TWENTY-ONE sanctioned
  exceptions (all testbeds for a later M2M upstream merge, tagged
  `M2M-UPSTREAM <name>` in-code, greppable): (1) `interlace` — new
  `video_fl_i` input through framework → av_pipeline → digital_pipeline
  → ascal `i_fl`, `INTER => true`; new inputs default to '0'
  (progressive cores unaffected). (2) `core-io-hook` — `HANDLE_CORE_IO`,
  an 8th mandatory core callback called from `HANDLE_IO` (shell.asm,
  at the `_HANDLE_IO_0` label): a per-iteration time slice in the main
  loop AND all blocking wait loops (OSM/browser/help), for background
  tasks like non-vdrives write-back caches; contract: preserve all regs,
  return fast, may change RAMROM selection. (3) `screen-center` — the
  screen-adjustment plumbing (issue #5): (a) four signed per-edge offsets
  threaded framework → av_pipeline (`i_qnice2video` CDC) → digital_pipeline
  driving ascal's INPUT crop (`iauto=0`, `himin/himax/vimin/vimax`) for HDMI
  (hardware-verified 2026-07-09); (b) four signed analog OVERSCAN soft-blank
  edges (hardened `p_vga_softblank`, feeds only the analog pipeline); (c) two
  signed analog PAN inputs (gp_reg words 8-9) into the new
  `analog_positioner.vhd`, a post-OSM/pre-CSYNC sync-phase shifter (2026-07-13,
  awaiting synthesis). All new inputs default to 0 = bit-identical for other
  cores.
  (4) `osm-hotkey` — three core-driven inputs (`osm_key_a_i`/`osm_key_b_i`
  default 67=Help, `osm_combo_i` default '0') threaded core →
  `framework.vhd` → `m2m_keyb.vhd` so the core picks which key(s) drive the
  menu-open bit (`qnice_keys` bit 7, the *ungated* scan); the defaults
  reproduce the classic Help-only behaviour and leave the firmware ROM
  byte-identical, so every existing M2M core is unchanged. Megamiga
  2026-10-13 added a fourth input, `osm_block_i` (default '0'): while it is
  set the menu key does nothing (CTRL+MEGA held, for the CTRL+MEGA+HELP
  cartridge freeze). Issue #8,
  2026-07-11 — implemented, awaiting synthesis; **the 4th exception still
  needs sy2002's explicit sign-off** (spec §8).
  Megamiga 2026-10-19 (profiles): `m2m_keyb.vhd` also exports the UNGATED key
  status (`key_raw_n_o` -> `framework.vhd` `main_key_raw_n_o` -> the four board
  tops -> the core), so the firmware's profile name editor can read real typing
  while the menu hides the keyboard from the core; default unconnected = unchanged.
  (5) `osm-scale` — a RAM-inference override: `tdp_ram.vhd` gains a
  `RAM_STYLE_SELECT` generic (default `"auto"` = every existing caller
  unchanged) driving the block RAM's `ram_style`; `ascal.vhd` uses it to pin its
  shallow async ping-pong buffers (`i_dpram`) to `"distributed"` LUTRAM.
  Otherwise Vivado maps them to BRAM, burning 4 RAMB36s AND absorbing `avl_dr`
  into the BRAM output, invalidating the ascal-FIFO CDC max-delay endpoints
  (`CORE/CORE.xdc`) that MEGA65 cores depend on.
  (6) `raw-joyports` — `M2M/vhdl/debouncer.vhd`: the ten `work.debounce`
  instances (1 ms stable-time) replaced by plain 2-FF synchronizers, so the DB9
  direction/fire (and mouse quadrature) lines reach the core raw — authentic (a
  real Amiga has no DB9 debouncing) and mandatory for quadrature mice, whose fast
  pulse trains the 1 ms filter swallowed (frozen-then-jumping pointer). Port-flip
  + joy on/off gating kept; `CLK_FREQ`/`reset_n` now unused. sy2002-approved
  2026-07-22, to become a framework option when upstreamed.
  (7) `floppy-pins` — the four board tops route the 11 read-path floppy pins
  (f_motora/f_selecta/f_side1/f_stepdir/f_step/f_density + the 5 inputs)
  into `MEGA65_Core` for the Hardware Floppy feature (the C64MEGA65
  issue-#90 pattern: board top → core direct, `framework.vhd` untouched);
  f_motorb/f_selectb/f_wdata/f_wgate stay tied '1'. sy2002-approved
  2026-07-26.
  (8) `osm-deps` — SMART MENU DEPENDENCIES, backported from C64MEGA65 issue
  #229 (dependency format 2): a menu line can be tagged in config.vhd with
  `OPTM_DEP`/`OPTM_DEP2` so that it is only visible while one of the items
  of a "mother" group is selected. New `M2M/rom/optm_deps.asm`, plus
  `M2M$CFG_OPTM_DEPS`, `OPTM_IR_DEPS`, the third visibility pass in
  `_OPTM_STRUCT`, the live redraw and cursor normalisation in `_OPTM_RUN`,
  the `OPTM_SELECT` carry guard, the boot validator call and the five
  `ERR_F_DEP*` strings. Every line is unconditionally visible when
  config.vhd does not serve the feature probe, so other cores are
  unaffected. AExp needs it for the per-drive twin lines: this instance
  additionally allows dependent `OPTM_G_LOAD_ROM` lines, PARTIALLY VISIBLE
  radio groups and two-level chains, which is why `OPTM_DEPS_VAL` classes
  2 and 3 are weaker here than in the C64 original (reasons in its header).
  (9) `live-text` — `OPTM_LIVE_TEXT` (+ its `_OPTM_LT_ISEND` helper) in
  `M2M/rom/menu.asm`, backported from C64MEGA65, where it drives the live
  status field of the `8:Internal 1581` line. It replaces a fixed-width slice
  of one menu item in the writable `OPTM_IR_ITEMS` heap copy and repaints just
  those characters when that line is visible; it never triggers the fatal menu
  callback. AExp uses it for the live Hardware Floppy status in the three
  `dfN:Hardware Floppy` twin lines. **Purely ADDITIVE** — nothing else in the
  framework calls it, so every other core is byte-identical. One deliberate
  difference to the C64 original: M2M V2.0.1 has no `OPTM_FOREGROUND` flag and
  introducing one would mean touching `OPTM_RUN` and the selection-callback
  path, so the "does the menu own the screen right now" question is left to the
  caller (AExp answers it with `M2M$CSR_OSM` + its own `OSM_SUB_ACTIVE` +
  `OPTM_MENULEVEL`). Getting that wrong is cosmetic, never fatal.
  sy2002-approved 2026-08-04. When this goes upstream it should grow the
  `OPTM_FOREGROUND` flag of the C64 original, so the "does the menu own the
  screen" test lives in the framework instead of in each caller.
  (10) `sdram-pins` — the R4/R5/R6 board tops route the SDRAM pins into
  `MEGA65_Core` for the 8 MB Zorro II Fast RAM (`fastram_sdram.vhd`), the
  floppy-pins pattern (board top -> core direct, `framework.vhd` untouched,
  original tie-offs kept as comments). Added in the JS fork 2026-10-06,
  NOT maintainer-approved yet.
  (11) `nested-submenus` — `M2M/rom/menu.asm` + `menu_vars.asm`: submenu
  openers inside submenus (parent table + level stack in `_OPTM_STRUCT`,
  closers return to the parent level). Flat menus are unchanged. Added in the
  JS fork 2026-10-08 for the Megamiga 0.3 Settings page, NOT
  maintainer-approved yet.
  (12) `rtg-framebuffer` — ascal's framebuffer mode driven by the core:
  `fb_*` ports (enable, size, format, base, stride, 8bpp palette) through
  top_mega65-r4/5/6 -> framework -> av_pipeline -> digital_pipeline, and
  `PALETTE2 => true`. Defaults keep every other core unchanged. Added in the
  JS fork 2026-10-09 for the RTG card, NOT maintainer-approved yet.
  (13) `pmod-pins` — the R4/R5/R6 board tops route the PMOD headers
  (`p1lo/p1hi/p2lo/p2hi_io`, `pmod1_en_o`/`pmod2_en_o`) into `MEGA65_Core`
  for the Amiga serial port (floppy-pins pattern, original tie-offs kept as
  comments). mega65.vhd keeps every pin high-Z and both headers unpowered
  unless `Settings > Ports > Serial port on PMOD` (`C_MENU_SERIAL` 204) is on;
  pin layout = MegaST's (PMOD1 lo CTS/TXD/RXD/RTS, hi MIDI OUT/IN mirroring
  the same Paula UART). Pull-ups on the three inputs in CORE.xdc. Added in
  the JS fork 2026-10-09, NOT maintainer-approved yet.
  (14) `eth-pins` — the R4/R5/R6 board tops route the Ethernet PHY pins
  (`eth_clock_o`, `eth_led2_o`, `eth_mdc_o`, `eth_mdio_io`, `eth_reset_o`,
  `eth_rxd_i`, `eth_rxdv_i`, `eth_rxer_i`, `eth_txd_o`, `eth_txen_o`) into
  `MEGA65_Core` for the network card (floppy-pins pattern, original tie-offs
  kept as comments). Added in the JS fork 2026-10-09, NOT maintainer-approved
  yet.
  (15) `rom-32k` — the QNICE 4K device window moved from `0x7000`-`0x7FFF`
  (over the top of the ROM) to `0x8000`-`0x8FFF` (the bottom of the RAM):
  `M2M/vhdl/QNICE/qnice.vhd` decodes nibble 8 for the window, enables the ROM
  on all of `0x0000`-`0x7FFF` and keeps the RAM off the window; every window
  constant in `M2M/rom/sysdef.asm` is `0x8xxx` (77, all window addresses), the
  develop-mode `.ORG` in `main.asm` is `0x9000`. The firmware gets the whole
  32,768-word ROM, the RAM gives up 4,096 words. Added in the JS fork
  2026-10-10, hardware-confirmed, NOT maintainer-approved yet.
  (16) `code-banks` — firmware code beyond the 32K ROM: `qnice.vhd` maps a
  4K-word code window at `0x9000`-`0x9FFF` in front of a block ROM of 8 banks
  x 4K (`G_CODE_BANKS`, image `CORE/m2m-rom/m2m-banks.rom` via
  `QNICE_CODE_BANKS` in globals.vhd; "" = no banks), selected by the register
  `0xFFE6` (`M2M$CODE_BANK`); the RAM starts at `0xA000` (develop-mode `.ORG`
  in `main.asm` too). Bank code is entered only through `FAR_CALL` stubs in the
  fixed ROM (m2m-rom.asm); `make_rom.sh` (`make_banks.py`) splits the banks out
  of the assembly and checks their marker words; `patch_firmware.sh` patches
  the bank ROM too. Bank 0 = the shared folder. ghdl TB `~/aexp-work/banks`.
  Added in the JS fork 2026-10-13; the user: this fork's M2M changes will not
  go upstream.
  (17) `cfg-strings` — text in the settings file: behind the `OPTM_SIZE` menu
  bytes the file may hold `key=value\n` lines (new `M2M/rom/cfgstr.asm`:
  `CFGS_LOAD/FIND/GET/SET/SIZE/WRITE`, vars `CFGS_*` in `shell_vars.asm`,
  `CFGS_MAX` 512 in `M2M/rom/sysdef.asm`). `HELP_MENU_INIT` accepts a file
  >= `OPTM_SIZE` and loads the text; `ROSM_SAVE` also saves when only the text
  changed (`CFGS_DIRTY`) and resizes the file with the FAT32 write layer
  (`FAT32$W_SETSIZE`, entry date kept). Megamiga uses it for the files a
  machine profile remembers (`a1200.hdf0=/amiga/disks/work.hdf`, keys
  `a500|a600|a1200` x `.hdf0|.hdf1|.kick`; code in bank 2: `B2_PROF_*`).
  A file with text is refused by older cores (size check). A file from a
  menu that grew at its END loads (`_HLP_CA_OLD`: its bytes end at EOF or at the
  first byte that is not 0/1, the new items get their defaults, the text is
  kept; TB `~/aexp-work/cfgold`); items inserted in the middle still need a new
  file. Also browser
  entries that are no files: core callback `BROWSE_EXTRA` (dirbrowse.asm lists
  them behind `<..>`, flag word 2 + id), `SELECT_FILE` sets `SF_VIRTUAL` = id
  + 1, `LOAD_IMAGE` hands `PREP_LOAD_IMAGE` an empty handle instead of opening
  a file (Megamiga: the MBR 0x7F partitions in the HDF browser). Emulator TB
  `~/aexp-work/cfgstr` (+ `mut.py`). Added in the JS fork 2026-10-13.
  (18) `sd-host` — `M2M/vhdl/QNICE/sdhost.vhd` replaces QNICE's `sdcard.vhd`
  (same registers + read-only register 6: native/slow/ready/retries): native
  4-bit SD bus at 25 MHz first, SPI at 25 MHz (CRC on) when the card does not
  answer in SD mode (a card used in SPI mode since power-up stays there) or
  the test read fails, 12.5 MHz after a failed transfer; an ENGINE PORT
  streams multi-block transfers for the core (QNICE commands end them at a
  block boundary). CMD/DAT3..0 with output enables through `qnice.vhd`,
  `qnice_wrapper.vhd`, `framework.vhd`; the R4/R5/R6 tops make the SD pins
  bidirectional (XDC names unchanged) and pass the engine port (`sdhost_pkg`,
  two vectors) to the core; pull-ups in CORE.xdc; the old divider clock in
  `common.xdc` is commented out. R3's top was not adapted.
  **Two slots at once** (2026-10-14): `sdslots.vhd` replaces the smart
  multiplexer `sdmux.vhd` (deleted, also from the four .xpr): one sdhost per
  slot (0 = bottom tray SD2_*, 1 = back slot SD_*), register 0xFF27
  (`M2M$SD_SLOT`) selects the one 0xFF20..0xFF26 address (CSR bit 8 reads it
  back, CSR bits 6/7 unused), the engine port's bit `C2Q_SLOT` (75) picks the
  controller (latched while a transfer runs); a slot without a card holds its
  controller in reset. Firmware: `M2M/rom/sdcards.asm` - ONE device handle per
  slot (`SDC_DEV0/1`, functions select the slot first), a card generation per
  slot (`SDC_GEN`, debounced card-detect) instead of `SD_CHANGED`/`SD_ACTIVE`;
  `HANDLE_DEV`/`CONFIG_DEVH`/`INITIAL_SD` are gone. Direct sector-buffer access
  calls `SDC$SELDEV` first. The file browser has no F1/F3: "<..>" at a card's
  root leads to the list of the cards (`DIRBROWSE_CARDS`; `BROWSE_EXTRA` gets
  R11 = slot, 0xFFFF in a directory). The settings file: back card first, then
  the tray (`SDC_HOME`, `ROSM_INTEGRITY` by its generation); auto-load ROMs
  from that card. Megamiga paths carry the card (`SD0:`/`SD1:`, none =
  invalid), partitions `SDx:partition:N` (`HDF_VPART` = slot << 8 | n; a card without
  FAT32 - four 0x7F partitions - works too: `SDC$MOUNT` tries once per card
  generation, because FAT32$MOUNT resets the card, and `SDC$BLKDEV` gives such
  a card's handle for blocks; the browser shows the card list for it), the
  shared folder is the back card only, the engine mode registers get bit 2 =
  slot. TBs `~/aexp-work/sdslots` (HDL), `~/aexp-work/sdcards` (+ `mut.py`).
  TBs `~/aexp-work/sdhost`, `~/aexp-work/ideng`. Added in the JS fork
  2026-10-14.
  (19) `rtg-native-modes` — two HDMI modes for a core that shows a framebuffer
  in its own resolution: VESA 1024x768 @ 60 Hz (`C_SVGA_1024_768_60`,
  `C_VIDEO_SVGA_1024_60`) and 1080p @ 30 Hz (`C_HDMI_1080p_30`, VIC 34,
  `C_VIDEO_HDMI_1080_30`) in `video_modes_pkg.vhd`, entries 7/8 of
  `VIDEO_MODE_VECTOR` (`framework.vhd`) and of the selectors/full-window lines in
  `digital_pipeline.vhd`. `video_out_clock.vhd` slot `011` is 65 MHz instead of
  the 148.5 MHz no mode used (M=39, D=4, CLKOUT0=3, CLKOUT1=15; DRP values from
  Xilinx's `clk_wiz_v6_0/mmcm_pll_drp_func_7s_mmcm.vh` and the unisim MMCME2_ADV
  DRP readback, xsim: 74.25 -> 65.00 -> 40 -> 25.2 MHz all lock). 1080p50/60
  stays impossible (1485 Mbit/s per TMDS lane > the -2 OSERDES, HDMI domain
  only closes at 74.25 MHz, HyperRAM ~200 MB/s). Megamiga: `mega65.vhd` picks
  the mode from the RTG registers (`C_MENU_RTG_NATIVE`). Also the scaler's
  memory bandwidth (field: 1080p30 picture briefly pushed down): `avm_arbit`
  generic `G_PRIORITY_S1` (default false = round-robin) and `avm_arbit_general`
  `G_PRIORITY_HIGH`, which `framework.vhd` sets so ascal (`hr_dig`) wins the
  HyperRAM over core and QNICE; `ascal.vhd` counts line syncs that arrive while
  one is still pending (`o_hspn`) instead of losing them, so a late line fetch
  costs a few stale lines, not a frame shifted down. TBs `~/aexp-work/arbprio`,
  `~/aexp-work/ascalcatch` (red/green on the original ascal). Added in the JS
  fork 2026-10-15.
  (20) `line-doubler` — taken over from upstream AExp (`f4b5fdb`, WIP-V2-B2,
  AExp issues #35/#36): `scandoubler.v` gets a parameter `LINEDOUBLER` and a
  plain line doubler (two-line LUTRAM buffer, one pixel per input enable, each
  line read twice) in place of MiSTer's Hq2x, which needs 4 clocks per pixel
  and at Megamiga's 2 (14.19 MHz enable on the 28.375 MHz video clock) dropped
  every second hires - and averaged SuperHires - pixel on analog Standard VGA.
  Selected by `VGA_LINEDOUBLER` in globals.vhd through framework.vhd ->
  av_pipeline.vhd -> analog_pipeline.vhd (`G_VGA_LINEDOUBLER`) ->
  `video_mixer.sv`; the default keeps Hq2x bit-identical. Needs a regular
  pixel enable during vblank (Megamiga's runs freely). The buffer is BLOCK
  RAM in Megamiga (`ram_style`, AExp: distributed): AExp's 256 RAM64M broke
  incremental builds (`REF=`) - keep it in BRAM so the REF chains carry it.
  Lowres arrives one output line (32 us) earlier. Bench
  `CORE/sim/video/run_scandoubler.sh` (upstream's, on the real Minimig raster).
  Added in the JS fork 2026-10-16.
  (21) `menu-rows` — radio groups side by side: a group listed in config.vhd's
  `OPTM_ROWS` is drawn as a ROW, the text before ": " of its first item on a
  label line, the options (" 68020", without the label) on the next line, each
  behind its marker. New `M2M/rom/menu_rows.asm`: `OPTR_PRINT` (FP_PRINT) draws
  the menu and records where each visible item is (`OPTR_LAY`, 40 ordinals),
  `OPTR_PRINTXY` (FP_PRINTXY) / `OPTR_POS` translate the classic position
  (OPTM_Y + 1 + ordinal) menu.asm still computes; `OPT_SELECT` highlights just
  the option, `OPT_PRINTLINE` uses the layout too. menu.asm: `OPTM_KEY_LEFT/
  RIGHT` (7/8; options.asm maps the cursor keys) step through a row, up/down
  skip its other options and land on the selected option of a row
  (`_OPTM_ROWSKIP`); the separator test reads bit 0 of the lines word, bit 1 =
  option of a row (HELP_MENU sets it from `SEL_OPTM_ROWS` 0x0314; index 4095 =
  probe 0x2D52, missing = classic menu). Every option stays its own item:
  line numbers, settings file, OPTM_SIZE, mega65.vhd unchanged. Rules: row items
  consecutive, radio (no SINGLESEL), the row fits OPTM_DX - 2. TBs
  `~/aexp-work/menu-rows` (`run.sh`, `cfg/run.sh` + render.py, `mut.py`). Also in
  the layout word: greyed-out rules (config.vhd `OPTM_AVAIL`: drawn dimmed, skipped
  by the cursor, redrawn when the mother changes; `_OPTM_DESEL` deselects a greyed-out
  item - a radio hands its selection to its first available option - in OPTM_SHOW and
  before the selection callback copies OPTM_IR_STDSEL to the hardware) and the
  separator line below every headline (`OPTM_HEADLINE_LINE`: those separators are no
  items, which keeps the menu below the 254 items the 256-bit settings register
  allows - 252 used); a headline right behind a row gets one above it too.
  `cfg-create` (same file set): HELP_MENU_INIT creates CFG_FILE (0xFF + zeros) when
  no card has one. `cfg-signature` (options.asm calls `CFG_SIGCHECK`/`CFG_SIGSET`,
  core callbacks; Megamiga's are in code bank 2): the text of the settings file
  carries `menu=XXXX`, a hash of OPTM_SIZE and the group words (the menu's
  structure, not its settings); a loaded file without it or with another one is
  reset to a new file (0xFF, no text: the profiles' files are forgotten), the core
  says so on the screen at the start; a new file gets it at its first save. This
  replaces the "menu grew at its end" case of cfg-strings (such a file has another
  signature). Added in the JS fork 2026-10-18/19.
  All other framework fixes
  go into `CORE/CORE.xdc` (constraints) or get documented for upstreaming.
  Git remote `upstream` = sy2002/MiSTer2MEGA65 (master = V2.0.1).
- `CORE/vhdl/` — the port (all files ours):
  - `mega65.vhd` — BRAM lanes (2×256K×8 chip, 2×256K×8 slow, 2×128K×8
    kick), banked-address decode, QNICE devices 0x0100 (kick) + 0x0103
    (ADF), HyperRAM plumbing (avm_fifo CDC + 2-master arbiter →
    hr_core_*), OSM wiring
  - `main.vhd` — wraps minimig_m65 + cpu_wrapper + amiga_clk; fx68k phase
    enables, frame-locked video CE, sync inversion, interlace field
    export (`video_fl_o` ← minimig `field1`), reset mapping, host
    bus mux (amiga_config ↔ adf_track_engine) + avm_cache
  - `amiga_config.vhd` — FSM replaying MiSTer's HPS config via the userio
    protocol after every reset (0xF1=0x07 halt+reset, 0xF3=OCS,
    0xF4=68000, **0xF5=0x04** = 512K+512K, 0xF6/0xF7/0xF8/0xF9/0xF2=0,
    0xF1=0x00 release)
  - `adf_mount_wrapper.vhd` — QNICE device 0x0103: byte-window bridge
    into HyperRAM + M2M CSR (window 0xFFFF) + ADF size validator
    (160–166 tracks × 5632 bytes; "mounted"+track count → cdc_stable)
    + write-back CSR "WBC" (window 0xFFFE: WR_EN, 166-bit dirty bitmap
    W1C, anti-thrash ms countdown, dirty-event receiver)
  - `adf_track_engine.vhd` — Paula floppy host service (MiSTer HandleFDD
    in hardware): 1 ms poll + drive-status re-announce, per-sector MFM
    streaming with status-bit-8 flow control, MFM write decoder
    (drain-and-commit: verified sectors → HyperRAM via avm writes,
    dirty-track events → wrapper via two-phase cdc_stable toggle
    handshake); since WIP-V2-A2 also the Hardware Floppy backend (per-unit
    dispatch on the status sel bits, real-flux word streaming, dsksync
    export, drain-discard for physical writes); the protocol contract is
    documented in its header
  - `physical_fdd/` — the Hardware Floppy 50 MHz read front-end (pkg,
    input conditioner, runt-filtered gap stage, adaptive quantiser,
    raw-bit rebuild + DSKSYNC aligner, dual-clock word FIFO, top, QNICE
    diag device 0x0104); codec stages adapted from the C64MEGA65
    physical-1581 bring-up (hardware-proven at exactly this clock)
  - `keyboard.vhd` — MEGA65 keys → raw Amiga scancodes (kms_level toggle)
  - `clk.vhd`, `globals.vhd`, `config.vhd` (OSM menu — bit = line number,
    must match `C_MENU_*` constants in mega65.vhd; exception: the HDMI
    Filter radio, lines 19–26, is read by the firmware (`OSM_FLT_*` in
    m2m-rom.asm must mirror them), not mega65.vhd; VGA radio lines
    32/36/37)
- `CORE/m2m-rom/` — core QNICE firmware (`m2m-rom.asm`): ADF size guard
  + ADF write-back (`HANDLE_CORE_IO` + `FLUSH_ADF_STEP`: FDH snapshot,
  SD-change + SD-slot guards, per-chunk fflush, force-flush + disarm in
  `PREP_LOAD_IMAGE` — the §5a arm-state invariant of the write spec)
  + HDMI Filter dispatcher `LOAD_HDMI_FILTER` (C64MEGA65-V6 port;
  `ASCAL_USAGE=1`, includes a backported `M2M$LOAD_POLYPHASE` — delete it
  when M2M is upgraded to V2.1+; coefficient blobs in `video_filters/`).
  OSM menu constants are autogenerated: `make_rom.sh` scrapes `C_MENU_*`
  (mega65.vhd) and the core `OPTM_G_*` (config.vhd) into `osm_const.asm`
  (`AEXP_OSM_*` / `AEXP_OPTM_G_*`, gitignored) — no hardcoded menu
  indexes in the firmware. The OSM settings file (72 bytes = OPTM_SIZE;
  SD name `/amiga/aexp-<CORE_VERSION>.cfg`) is generated by
  `make_release.py` at packaging — no tracked master. `CORE_VERSION` in
  config.vhd is the single version source (welcome/help
  screens, CORENAME, CFG_FILE all derive from it; `make_release.py`
  validates it and packages releases, alpha rows live in
  `doc/inofficial.md`).
- `CORE/Minimig_MiSTerMEGA65/` — git submodule, upstream
  MiSTer-devel/Minimig-AGA_MiSTer. Branch **develop** carries all
  Xilinx/MEGA65 changes; **MiSTer** mirrors upstream; **master** is the
  released state (= `develop` at each AExp release). Every change to
  original files has a dated provenance comment with original code kept
  commented out. `rtl/minimig_m65.v` is our VHDL-friendly rename shim
  (minimig.v has leading-underscore ports = illegal VHDL identifiers).
- `M2M/QNICE/` — git submodule, the QNICE-FPGA fork
  johansmolinski/QNICE-FPGA, branch **fat32-fastseek** (based on the commit
  M2M V2.0.1 pins, `2eb27dd`). It adds a fast `FAT32$FILE_SEEK` (cluster
  stepping, FAT sector cache, forward from the current position, exact EOF,
  `FAT32$ERR_CHAIN` on damaged chains), extent maps (`FAT32$FILE_MAP` +
  `FAT32$FILE_SEEK_MAP`, syscalls `f32_fmap`/`f32_fseekm`) and fixes
  `FAT32$FLUSH` returning a stale R9 for R8 = 0. Tests:
  `M2M/QNICE/test_programs/fat32_seek/run.sh` (emulator + generated FAT32
  images, `--compare REV`, `--mutants`). The firmware assembles this library
  from source but takes constants from the generated `dist_kit/sysdef.asm`,
  which `CORE/m2m-rom/make_rom.sh` therefore refreshes on every build.
- `CORE/CORE-R{3,4,5,6}.xpr` — one Vivado project per board.
- `doc/` — the knowledge base. `.research/` — untracked local research
  notes (integration specs, review reports); never committed.

## Hard rules (each learned the expensive way)

1. **Keep all four .xpr files in sync** — every file-list or file-type
   change goes to R3+R4+R5+R6 in the same commit. Expected per-board
   deltas (do NOT "fix"): board top, board XDC, R3 `max10.vhdl` +
   `pcm_to_pdm.vhdl` vs R4+ `audio.vhd`.
2. **.xpr SFType tokens**: only `VHDL2008`, `SVerilog`, or *no attribute*
  (extension-inferred). Anything else (e.g. "Verilog", "SystemVerilog")
  makes Vivado **segfault on project open** (hs_err with
  `HDDASrcFileType::getId`).
3. *[AExp era - since Megamiga 0.2.0 the Amiga memory is in SDRAM and BRAM
   is ~61/365; the rule still holds for the AExp upstream.]*
   **BRAM is at 363.5/365 tiles — full.** All future buffers (ADF images,
   sector buffers, monitor ROMs) MUST live in HyperRAM. Re-enabling
   IDE (+8 tiles) does not fit. The 320 Amiga tiles are an exact mapping,
   nothing left to squeeze.
4. **No QNICE ports on die-spread BRAMs.** QNICE reads/writes RAMs on the
   falling clock edge = half-period (10 ns) budget; the address bus
   cannot reach 256 spread tiles in time (cost us WNS −0.757). Only the
   kick ROM (64 tiles) has a QNICE port.
5. *[Number is AExp-era; the Megamiga builds close at +0.02..+0.3 ns, so
   the rule matters even more.]* **Timing margin is thin (+0.387 ns).** Check the timing summary after
   every build. The ascal FIFO CDC constraints in `CORE/CORE.xdc`
   (set_max_delay -datapath_only) are load-bearing — they cut phantom
   ps-requirement inter-clock paths AND the hold-fix router detours.
6. **Video into the framework**: active-HIGH syncs (minimig outputs are
   active-low — inverted in main.vhd), blanks must cover syncs, video CE
   is frame-locked 7.09/14.19 MHz and **never** 28 MHz (M2M line buffers:
   video_mixer LINE_LENGTH=768, ascal IHRES=1024; the analog line doubler
   needs two clocks per pixel). 14.19 MHz is only 2 clocks per pixel, which
   MiSTer's Hq2x cannot double (it drops every second pixel): keep
   `VGA_LINEDOUBLER` in globals.vhd `true` (M2M exception 20),
   `qnice_scandoubler_o='1'` (15.625 kHz core!).
7. **OPTM_PAUSE stays false** — pause_i is not implemented in the core.
8. Commit as **sy2002 <code@sy2002.de>** (repo-local git config is set).
   Do NOT add a `Co-Authored-By: Claude` trailer — Claude is credited in
   the `AUTHORS` file instead.
9. Do not delete `/tmp/claude-501` task outputs (deny rules in
   `.claude/settings.local.json`); tell workflow subagents not to run
   cleanup commands.
10. `CORE/m2m-rom/make_rom.sh` scrapes globals.vhd (`C_VDNUM`/
    `C_CRTROMS_*_NUM`), mega65.vhd (`C_MENU_*` → `AEXP_OSM_*`) and
    config.vhd (core `OPTM_G_*` → `AEXP_OPTM_G_*`) via awk into generated
    .asm files — keep all those constants single-line; the Vivado
    pre-synth hook rebuilds the firmware, so menu changes need a
    synthesis (or VM-side make_rom.sh) to reach the ROM. Changing
    `OPTM_SIZE` ⇒ `make_release.py` generates the matching settings file
    at packaging (no tracked master; manual for dev SD cards:
    `M2M/tools/make_config.sh <name> auto` from inside `M2M/tools`).
11. **Every OSM growth needs a QNICE heap rebudget.** `OPTM_SIZE` is not
    only the settings-file length: `HELP_MENU` copies the item string plus
    three `OPTM_SIZE` arrays into `MENU_HEAP_SIZE`, then uses the remainder
    as `OPTM_HEAP` for one `SCR$OSM_O_DX`-wide (`OPTM_DX + 2` frame
    characters) buffer per vdrive, submenu and manual ROM, plus one scratch
    buffer. After changing `OPTM_SIZE`,
    `OPTM_ITEMS`, `OPTM_DX`, or any of those counts, verify both
    `LOG_HEAP1`/`LOG_HEAP2` budgets (a fatal naming `MENU_HEAP_SIZE` or
    `OPTM_HEAP_SIZE` is the corresponding failed check). If
    `MENU_HEAP_SIZE` changes, normally subtract the identical delta from both
    debug and release `HEAP_SIZE` constants so the combined heap totals stay
    unchanged. Only raise a combined total after the assembled `HEAP`/stack
    addresses prove that `STACK_SIZE` still fits. Keep `MENU_HEAP_SIZE` tight:
    every extra word directly reduces
    file-browser capacity (a file entry costs three list words plus its name,
    terminator and directory flag) - `FB_HEAP` literally starts at
    `HEAP + MENU_HEAP_SIZE` (`M2M/rom/shell.asm`). **Round the calculated
    demand up to the next 32-word boundary and no further.** This rule used to
    say 128, which was harmless while it happened to cost 6 words at 146 items
    but would have left 107 dead words at 148. Allocating tight is safe
    because a shortfall is LOUD rather than silent: `HELP_MENU` checks the
    permanent structure against `MENU_HEAP_SIZE` (`ERR_FATAL_HEAP1`) and the
    `OPTM_HEAP` demand against the remainder (`ERR_FATAL_HEAP2`), so the core
    stops with a fatal screen at boot and on every menu open, and
    `check_osm_menu.py` recomputes the demand statically long before that.
    The demand is fully static: every term comes from config.vhd constants,
    and `SCR$OSM_O_DX` is latched once at screen init from `M2M$CFG_OPTM_DIM`
    (OSM Scaling scales the overlay in hardware, not the character grid).
    The exact demand
    formula (from `HELP_MENU` in `M2M/rom/options.asm`): 20 (menu struct) +
    `OPTM_ITEMS` string chars (`\n` = 2 chars) + 1 (terminator) + 4 ×
    `OPTM_SIZE` + 1, plus (vdrives + submenus + manual ROMs + 1) ×
    (`OPTM_DX` + 2) for `OPTM_HEAP`. The struct is 20 words and there are FOUR
    per-item arrays since the menu-dependency backport (M2M exception 8); the
    boot-time dependency validator transiently needs 20 + 3 × `OPTM_SIZE`,
    which is always far below the permanent demand. Since the A10 DVI item,
    the 148-item menu needs exactly 2325 words and uses `MENU_HEAP_SIZE` 2336,
    headroom 11 (it was 146 items / 2298 / 2304 / headroom 6 from WIP-V2-A3 up
    to that point, so the A10 edit moved both `HEAP_SIZE` constants down by 32,
    not by the 128 the old rounding rule would have cost) —
    `.research/check_osm_menu.py` recomputes all of this from
    `config.vhd`. WIP-V2-A11-JS-01 (Memory submenu with the Fast RAM toggle)
    grew the menu to 154 items: demand 2434, `MENU_HEAP_SIZE` 2464 (headroom
    30), both `HEAP_SIZE` constants -128 (debug 4576, release 27616).
    **Firmware VARIABLES count too**, even though this rule is about the menu:
    they sit below the heap, so every word added there pushes `HEAP` up and
    comes straight out of the stack. The per-drive write-back and the live
    Hardware Floppy status line added 66 variable words, so the combined total
    was lowered from the C64 figure of 30208 to **30080** to buy the margin
    back: `HEAP=0x8280` + 30080 = `0xF800` against `VAR$STACK_START 0xFEE0`
    leaves 1760 words for a `STACK_SIZE` of 1536. Recheck both live heap
    budgets and the `HEAP`/`VAR$STACK_START` symbols in `m2m-rom.lis` manually
    whenever the menu or the firmware variables grow.

## Build & verification workflow

- **No Vivado on this Mac.** It runs in the user's Parallels Ubuntu VM on
  a shared folder. Prepare everything, then ask the user to synthesize
  and return: `CORE/CORE-R3.runs/synth_1/runme.log`,
  `impl_1/*_utilization_placed.rpt`, `impl_1/*_timing_summary_routed.rpt`,
  `impl_1/*_route_status.rpt`. Per-module BRAM: ask for
  `report_utilization -hierarchical`.
- **Build incrementally wherever feasible - do not rely on placement luck.**
  Builds run on the Fedora host (`~/aexp-work/remote/rbuild.sh`, README there).
  Firmware-only change: patch the firmware into the last good build
  (`CORE/patch_firmware.sh`, below), no synthesis at all. HDL change: start from
  the last build that met timing with the most similar sources
  (`REF=<build> rbuild.sh start ...`, `REF_DIR` for `build_all.sh`): incremental
  implementation from its routed checkpoint, and incremental synthesis from its
  `synth_1` checkpoint (since 2026-10-19). Vivado decides whether that synthesis
  reuse applies: it declines when the change is too large ("Incremental synthesis
  run: no ... Change is too high" in `synth_1/runme.log`, e.g. any edit of
  `mega65.vhd`, 2026-10-19) and runs a normal synthesis - accept that, do not force
  `-incremental_mode aggressive`. The less the reference's netlist changes, the more
  of its placement survives: hmenu-f reused 84.5%.
  Prefer a reference with positive slack - one that met timing at exactly 0.000
  passes little on. A fresh placement only when no similar passing build exists
  or the change is large; then it re-rolls (`REROLL_MAX_MISS`, `IMPL_MARGIN`).
  Vivado is deterministic: the same sources, reference and settings give the same
  result, and firmware (block RAM contents) does not change placement, so
  re-running a failed build unchanged is pointless - change the margin, the
  reference or the design.
- **Firmware-only changes need no synthesis** (Megamiga, 2026-10-12): after a
  full build run `CORE/patch_firmware.sh save <dir>` (keeps the routed
  checkpoint + the firmware images of that build); later
  `CORE/patch_firmware.sh patch <dir> [out.bit]` assembles the current
  firmware and writes that build's bitstream with it in ~2.5 minutes (it
  first verifies the checkpoint holds the saved images). HDL changes,
  config.vhd included (menu, help texts, version), still need a build.
- **QNICE firmware**: the Vivado pre-synth hook rebuilds it inside the
  VM on every build — the VM works directly in this (mounted) folder,
  which is why `M2M/QNICE/assembler/qasm`/`qasm2rom` are Linux ELF
  binaries. Never overwrite them, and NEVER run
  `CORE/m2m-rom/make_rom.sh` on the Mac: the `asm` wrapper deletes
  `m2m-rom.out`/`m2m-rom.rom` BEFORE assembling, then dies on the Linux
  binaries. For Mac-side sanity checks compile temporary native tools
  into a temp dir (`cc -O2 -o "$TMP"/qasm M2M/QNICE/assembler/qasm.c`,
  same for `qasm2rom`), then from `CORE/m2m-rom`: `cc -xc -E
  m2m-rom.asm | sed '/^#.*/d' > __t.asm && "$TMP"/qasm __t.asm
  m2m-rom.out && "$TMP"/qasm2rom m2m-rom.out m2m-rom.rom` (verified to
  produce a `.def`-identical ROM vs the VM build).
  **Megamiga since 2026-10-10: the ROM ends below `0x8000` (32768 words) -
  M2M exception 15 moved the window to `0x8000`-`0x8FFF`; `make_rom.sh` checks
  that limit, exports rodata labels as `0x8000` + offset and expects the
  variables at `0x9000`+. The AExp text that follows describes the old
  layout.** The firmware ROM must end below `0x7000`: M2M maps the 4K RAMROM/device
  window at `0x7000`-`0x7FFF`, so only 28672 words of the 32K-word QNICE ROM
  are usable; `make_rom.sh` enforces this (ported from the C64 core): it
  derives the image size from the serialized addresses rather than from
  the `.rom` line count, which qasm2rom inflates with the zero words of the
  RAM variables, cross-checks it against the `END_OF_ROM` label (which must
  stay the last ROM item before `.ORG 0x8000`), trims the variable words
  off the image and fails the Vivado build loudly on overflow or on a
  layout qasm2rom cannot serialize. `WIP-V2-B1` uses 27533 words, 1139
  free; the VM log line to look for is `Shell ROM: N/28672 words.`
  **Megamiga (fork):** the fork's firmware had grown past `0x7000` before this
  guard arrived (0x75D5 - ADF tables in the window silently broke ADF
  filtering, SPACE eject and the fast load), so the long texts and the core's
  three filter tables live in `m2m-rodata.asm`, a read-only QNICE device
  (`C_DEV_AMIGA_RODATA` 0x0109, 4K-word preloaded block RAM in mega65.vhd);
  `make_rom.sh` assembles it first and exports its labels as window addresses
  (`rodata_sym.asm`). Texts are used through `RODATA_STR`/`RODATA_PUTS` (RAM
  copy), filter tables through `M2M$LOAD_POLYPHASE` (any table >= 0x7000).
  After the upstream merge: 28211/28672 words. Move more constant data there
  when the ROM fills up again - never reference a rodata label directly.
- **The QNICE submodule tracks `dev-V1.61`** (upstream AExp; in the Megamiga
  fork it is the branch `fat32-fastseek` of johansmolinski/QNICE-FPGA, which
  merged `dev-V1.61`/`2541cce` on 2026-10-08 on top of the fast seek;
  `.gitmodules` `branch`, update with `git submodule update --remote
  M2M/QNICE`, the pre-synth hook reassembles the firmware against the new
  monitor). That branch carries two FAT32 library fixes under the ADF
  write-back: the sector buffer is written back before `DIR_OPEN`/`FILE_OPEN`
  re-fill it (`a937af2`, the single-buffer-owner hazard the firmware also
  guards against itself, see hard rule 11 and the write spec) and the 32-bit
  sector-address overflow check (`2541cce`). The M2M V2.0.1 template pins the
  2024 commit `2eb27dd`, 13 commits behind; a template sync must never drag
  the pointer back there.
- **Headless QNICE menu regression**: `M2M/rom/menu_percent_test.asm` runs
  the real `OPTM_SHOW` scanner and guards the C64 `%`-at-end-of-label fix.
  The pinned QNICE (`dev-V1.61`) ships the emulator's headless batch mode
  (`-b`, one or more `.out` images), so build the POSIX terminal flavour
  from `M2M/QNICE/emulator` and use it as `$QNICE_HEADLESS`. Assemble the
  test with the native/VM assembler, then run `$QNICE_HEADLESS -b 0x8000
  M2M/QNICE/monitor/monitor.out M2M/rom/menu_percent_test.out`. Expected:
  `PASS: percentage labels preserve later %s indices`. Run this after every
  change to `M2M/rom/menu.asm` or percentage-bearing `OPTM_ITEMS` labels.
- **Local static checks before any Vivado round-trip** (installed:
  nvc 1.21, ghdl 5.1, iverilog). Two Python checkers live in `.research/`
  (untracked, like the rest of it): `check_osm_menu.py` recomputes
  `OPTM_SIZE`, the submenu balance, the `OPTM_DEP` rules, the worst-case
  visible height per menu view and the `MENU_HEAP_SIZE` demand from
  `config.vhd`, and cross-checks every `C_MENU_*` constant in `mega65.vhd`
  against the TEXT of the line it addresses - run it after ANY menu change.
  `check_firmware.py` checks the per-drive tables and arrays against
  `ADF_DRIVES` and requires every `ADDC`/`SUBC` in `m2m-rom.asm` to take its
  carry from a producer that writes the same storage class; on QNICE only
  `ADD`/`ADDC`/`SUB`/`SUBC`/`SHL`/`SHR` write Carry and `MOVE` does not, so
  inserting address arithmetic between a 32-bit `ADD` and its `ADDC` silently
  eats the carry (this exact slip once made the ADF write-back address every
  chunk past a 64 KB boundary 64 KB too low). Then analyze all CORE VHDL with
  `nvc --std=2008` in dependency order (M2M packages first: tools.vhd,
  types_pkg, video_modes_pkg, tdp_ram, 2port2clk_ram); clk.vhd/mega65.vhd
  need stub `unisim`/`xpm` vcomponents packages (recipe in memory).
  iverilog `-g2012 -t null` over the kept
  Verilog set with stubs for `dpram` and `fx68k`. Known noise to ignore:
  forward references, fx68k unpacked structs, zero-width-concat
  follow-ons.
- Synthesis log checks: `microrom.mem`/`nanorom.mem` "read successfully"
  (silent failure = dead CPU with no error), Amiga RAMs as block RAM,
  `Synth 8-5835` (BRAM over-utilized, "Will try to implement using LUT-RAM")
  now fires routinely — BRAM sits at 365/365, so Vivado spills the excess to
  LUT-RAM and the build still fits; it is a real failure only if implementation
  then cannot place/route. Vivado OOM in the VM: close the implemented design in
  the GUI before relaunching a run.

## Architecture cheat sheet

- **Fast RAM bus** (R4+, when enabled): Zorro II cycles leave the chip bus in
  `cpu_wrapper.v` (`ramsel`, DTACK from `ramready`) and go to
  `fastram_sdram.vhd` on the core clock; everything else is unchanged.
- *[AExp era: the BRAM memory bus below; Megamiga serves it from SDRAM via
  `amiga_sdram.vhd` + `sdram_ctrl.v`, HyperRAM `hr_core_*` now carries RTG
  VRAM.]*
- **Memory bus**: with 68000 + no fast RAM, ALL memory traffic (CPU +
  chipset DMA) flows through minimig's single SRAM-style port
  (`ram_addr[22:1]` word address + `_bhe/_ble/_we/_oe`). The address is
  BANKED by `minimig_sram_bridge.v`: chip at `[22:19]="0000"`, slow at
  `[22:19]="1000"`, kick at `[22:19]="1111"` (bit 18 ignored = F8/FC
  mirror). 1-cycle BRAM latency meets the 7.09 MHz bus easily; read-mux
  select is registered to match.
- **QNICE device bus**: `qnice_dev_id_i` ≥ 0x0100, 4k windows, byte
  addresses; kick = 0x0100 (lane U = even byte = bits 15:8, so raw ROM
  dumps load unmodified); 0x0101/0x0102 reserved (chip/slow, unwired).
- **Host/userio channel**: `IO_UIO` carries config commands (driven by
  amiga_config.vhd); `IO_FPGA` is Paula's floppy channel (tied 0 —
  the future floppy service and the RamDump upload engine plug in here /
  via cmd 0xF0 mem_write through the halted m68k_bridge).
- **HyperRAM**: 8 MB, Avalon-MM via `hr_core_*` ports (currently tied
  off), 100 MHz, ~9 cycles latency after CDC, arbiter shared with the
  ascal framebuffer. Core address space from `C_HMAP_DEMO` (0x0200, 4kW
  units). Pattern for core→HyperRAM: avm_cache + avm_fifo CDC (reference:
  C64MEGA65 REU chain).
- **Reference port**: /Users/mirko/.dev/MEGA65/C64MEGA65 — consult it for
  every M2M integration pattern (vdrives, CRT/PRG loaders, OSM, LEDs).

## Roadmap

*[AExp roadmap as of 2026-07; the fork's work is in the increment index.]*

1. **Floppy: ADF read/write DONE and RELEASED in Version 1 (tag `V1`).**
   Read-only landed 2026-07-03, write 2026-07-05 (`WIP-V1-A4`), and both
   rode through A5..A11 and the release candidates B2/B3 into the Version 1
   release. This is a working, shipped, daily-driven feature - do NOT
   re-open it as "unverified". The only thing still unrecorded is the
   formal write test matrix
   (`.research/INTEGRATION-SPEC-floppy-adf-write.md` §8: WB rename
   persists across power cycle, format, write+verify, swap-while-dirty,
   wprot regression). Before touching floppy code, read BOTH specs in
   `.research/` — the read spec is authoritative on three verified points
   (DEVICE-type mount, bit-8 flow control not
   IO_WAIT, disk_present re-announce per poll); the write spec's §5a
   arm-state invariant closed three review-confirmed critical bugs
   (stale FDH across re-mounts, stale-READY re-arm, F1/F3 slot switch).
   Future increments: df1 (HyperRAM window `C_HMAP_ADF_DF1` reserved),
   mount-status OSM feedback (`<Saving>` needs an M2M options.asm
   generalization, noted in the write spec §7).
2. **DiagROM test round** — zero code: 256 KB DiagROM as /amiga/kick.rom
   exercises slow RAM, keyboard, audio, CIAs (diagrom.com).
3. **RamDump loader** — run deft's demo without floppy (possibly obsolete
   now that ADFs boot — confirm with deft whether .A5R is still wanted):
   the `.A5R` format (192-byte header with full CPU context
   D0-D7/A0-A6/USP/SSP/SR/PC, segment table, RTE-based launcher entry) plus the
   German delivery contract for deft. Loader = OSM manual-load → QNICE→main CDC FIFO
   → upload engine drives userio 0xF0 → launcher ROM replaces kick.
   Hardware state deliberately NOT restored (V1); brief color flicker OK.
4. Pending decision: publish to GitHub as sy2002/AExp (plan exists:
   fork Minimig upstream → sy2002/Minimig_MiSTerMEGA65, fix .gitmodules
   URL, add origin, push master+develop).

## Key documents (read before working)

User-facing docs (also the source for the a500.mega65.org website, built by
`doc/make_doc.py`; see `doc/make_doc.md`):

- `doc/keyboard.md` — full keyboard mapping guide, both modes, per-key tables.
- `doc/retrotubes.md` — connecting real 15 kHz CRTs (BNC / SCART / DB9 RGB) to
  the analog output, including the wiring-safety cautions.
- `doc/audio.md` — end-user guide to volume, stereo mix and the A500/LED
  filters (including the power-LED/filter story).
- `doc/screen_adjust.md` — HDMI crop + analog position/overscan, the
  `aexp_screen.cfg` format and the `aexp_screen_cfg.py` tool.
- `doc/RTC.md` — real-time clock setup and the Kickstart 1.3 quirks.
- `doc/developers.md` — build the core from source (clone → `*.cor`).

Internal engineering notes:

- `doc/developers/floppy-adf.md` — ADF floppy (read/write) design.
- `doc/developers/audio.md` — audio path.
- `doc/developers/hdmi_latency.md` — HDMI latency analysis.
- `doc/developers/research_df1.md` — second-drive (df1) research.
- `doc/inofficial.md` — alpha/beta build history (shipped only in WIP releases).
- `.research/` (local only, untracked) — integration specs and agent review
  reports from the porting sessions.

## People & communication

- The user IS sy2002 — author of the M2M framework and co-author of
  C64MEGA65. Expert level; framework questions can be asked directly.
- deft — MEGA65 project lead and Amiga demo author; provides test
  content (RamDump deliveries). Communication with deft is in German;
  documents intended for him: German, PDF via pandoc + xelatex
  (both installed; strip the English context header first).
