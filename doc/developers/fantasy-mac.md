# Fantasy Mac on Megamiga - plan (2026-10-20)

This fork (`Megamac`, Steve Hanff / Tiwaz) turns the Megamiga Amiga core for
the MEGA65 R6 into a 68040 colour Macintosh that Apple never built. Johan
Smolinski's Megamiga stays the `upstream` remote: CPU, SDRAM, RTG and IDE
fixes are pulled from there; nothing merges back.

Status: plan agreed, decisions below taken. M0 and M1 are done; M2 (VIAs, interrupts, I/O slice, trace) builds; first ROM run on the board in progress.

## Goal

- One CPU: the AP68040 pipelined core already in this repo
  (`CORE/Minimig_MiSTerMEGA65/rtl/ap040/`, wrapped by `rtl/ap040_island.v`
  on its own 42.04 MHz clock). MMU, 68040 FPU subset, 4 KB split caches,
  copyback. 40-50 MHz is the target; 42 MHz is what closes today.
- One hardware profile. Working choice: **Quadra 800** (ROM checksum
  `0xF1ACAD13`, 1 MB), because QEMU's `hw/m68k/q800.c` boots Mac OS 7.1-8.1
  from that ROM with a documented minimal chip set and no Cuda/Egret
  microcontroller. Alternatives if the 800 fights back: Mac IIci (68030-class
  ROM, RBV video, 5380 SCSI; Basilisk II's favourite) or Quadra 605 / LC 475
  (68LC040, but Egret ADB and more exotic video).
- **System 7.5.5 is the first-release target**: the release is done when a
  stock 7.5.5 install boots from the SD card, in colour, with keyboard, mouse,
  sound and PRAM working. Earlier systems (7.1) are bring-up steps, later ones
  (7.6, 8.1) come after the release.
- Colour framebuffer from day one; Color QuickDraw with the full set of pixel
  formats (1-32 bit) at the release; QuickDraw acceleration by the blitter
  (fills, copies, scrolling) after it.
- Storage from the SD card, SCSI-compatible to the OS.
- Fantasy GPU in whatever is left of the XC7A200T.

## What Megamiga already provides (keep)

| Piece | Where | Notes |
|---|---|---|
| 68040 CPU island | `CORE/Minimig_MiSTerMEGA65/rtl/ap040_island.v`, `rtl/ap040/` | Bus side is TG68K-shaped 16-bit on the 28 MHz clock; `fp_*` port does 32-bit / 16-byte line fills straight into `sdram_ctrl.v`. Cache windows (`cache_z2_ena`, `cache_z3_*`, `cache_rom_ena`, `cache_slow_ena`) are Amiga-shaped and must become Mac-shaped (RAM cacheable, I/O never). |
| SDRAM path | `CORE/vhdl/amiga_sdram.vhd`, Minimig `sdram_ctrl.v` at 113.5 MHz | 64 MB. Mac RAM at `$00000000` goes here. Bank layout notes in AGENTS.md "The emulated machine". |
| RTG framebuffer + blitter | `CORE/vhdl/rtg_vram.vhd`, `rtg_wcomb.vhd`, `rtg_blitter.vhd`, Minimig `rtg` module, driver sources in `CORE/rtg/` | VRAM 4 MB in HyperRAM at byte `$400000`; 8/16/24/32 bpp; HDMI native modes 640x480 .. 1920x1080@30 (M2M exception 19). Blitter does fills, copies, text. This is the fantasy GPU seed. |
| Disk engine | `CORE/vhdl/ide_engine.vhd`, `ide_board.vhd`, `sd_eng_arb.vhd`, `sdslots.vhd`; firmware ATA server | READ/WRITE SECTORS in hardware from SD partitions / image files, both SD slots. ~15 MB/s. |
| Framework | `M2M/` (NEVER modify beyond the numbered exceptions in AGENTS.md), QNICE firmware, OSM menus, settings files, profiles-as-files | ROM loading via QNICE device windows (kick = 0x0100 today). |
| Keyboard / mouse | `CORE/vhdl/keyboard.vhd`, raw joyport quadrature (M2M exception 6) | Mac mouse is quadrature like the Amiga mouse: reuse the raw DB9 path, feed VIA/ADB instead of Denise. |
| Build flow | `CORE/build_all.sh`, `patch_firmware.sh`, incremental builds, re-roll | Vivado runs in the user's Docker container with a MEGA65 patch (replaces the Parallels/Fedora notes in AGENTS.md). |

## What goes (Amiga only)

Minimig chipset (Agnus/Denise/Paula/CIA, Gayle, Akiko), `amiga_config.vhd`,
`amiga_cold_boot.vhd`, `adf_*`, `physical_fdd/`, `hrtmon/` + AR3 cartridge,
`audio_filters.vhd`, Amiga profiles and their menu blocks. `eth/` (RMII MAC)
and the PMOD serial port are worth keeping for later (SONIC-compatible or
custom network, SCC printer/modem port).

## What is new (Mac glue)

Addresses below are the Quadra 800 map as modelled by QEMU `q800.c`, from
memory - **verify against the QEMU source and the MAME `macquadra700`/`q800`
drivers before wiring anything.**

| Block | Address (Quadra 800) | Plan |
|---|---|---|
| ROM 1 MB | `$40800000` (24-bit alias at `$800000`) | Loaded by QNICE into SDRAM or BRAM (1 MB = 32 BRAM tiles; BRAM is ~61/365 used, so BRAM is fine and keeps ROM off the SDRAM bus). Optional patch pass at load time (below). |
| RAM | `$00000000` .. | SDRAM, cacheable, copyback. |
| VIA1 | `$50F00000` | Timers, 1 s tick, ADB shift register, RTC/PRAM bit-bang via shift register lines. Port from MacPlus_MiSTer `via6522`, Mac SE ADB path exists there. |
| VIA2 | `$50F02000` | Slot/NuBus interrupts incl. the video interrupt, SCSI IRQ/DRQ, power-off. MacLC_MiSTer has a VIA2. |
| SCC (Z8530) | `$50F0C020` | Stub first: registers readable, no serial. PMOD serial later. |
| SCSI 53C96 (ESP) | `$50F10000`, PDMA `$50F10100` | Two options, see Storage. |
| ASC/EASC sound | `$50F14000` | Stub (silence, FIFO never full) first; real stereo later into M2M audio. |
| SWIM floppy | `$50F1E000` | Stub: no disk present. Possibly never. |
| SONIC ethernet | `$50F0A000` (+PROM `$50F08000`) | M2: a register model of the DP83932 (command register semantics after QEMU, no DMA) and the address PROM, because the ROM polls the command register and hung on $FFFF. Later (Steve, 2026-10-22): a real SONIC on the MEGA65's Ethernet PHY - Megamiga's RMII MAC (`CORE/eth/`) behind the SONIC's descriptor DMA - gives the Mac native Ethernet. |
| Video (DAFB) + VRAM | DAFB `$F9800000`, VRAM in slot 9 space `$F9001000` | Either emulate DAFB enough for the ROM's built-in driver, or (simpler) patch in our own `.DRVR` that points QuickDraw at RTG VRAM (Basilisk II does the latter). VIA2 video interrupt per frame. |
| Interrupt glue | - | Level 1 VIA1, 2 VIA2, 4 SCC, 7 NMI; Quadra "A/UX mode" alternate mapping exists, check which the ROM uses. |
| PRAM / RTC | via VIA1 | 256-byte PRAM persisted to the SD card through QNICE (settings-file text, like the profile paths). Battery RTC from the MEGA65 RTC. |
| ADB | via VIA1 shift register | Keyboard from `keyboard.vhd` with a MEGA65-to-ADB keycode table; mouse from the raw joyport quadrature. |

## ROM strategy

Two layers, use as little of the second as possible:

1. **Honest boot**: real Quadra 800 ROM, MMU on, 53C96 and DAFB emulated well
   enough. Reference: QEMU q800 (boots 7.1-8.1 with VM on or off).
2. **Basilisk II-style patches** applied by QNICE while loading the ROM
   (`rom_patches.cpp` in Basilisk II lists them): skip MMU setup, replace the
   SCSI Manager with our own block driver, replace the video driver with ours,
   fake the sound chip, no FPU probe if we ever drop the FPU. This is also the
   fallback if the AP68040 MMU has bugs (`AP040_SB_MMU` corruption is an open
   item upstream).

The ROM is never modified on the SD card.

## Storage

- Option A (fast path to a booting Mac): a tiny "Megamac block device" at a
  free I/O window, served by `ide_engine.vhd` + the firmware ATA server, with a
  patched-in ROM driver that the ROM's boot code finds as a SCSI disk.
  Little new HDL; the Mac side is one small `.DRVR` and a ROM patch.
- Option B: a 53C96 subset (select, command, data in/out, status, message,
  PDMA) in front of the same engine so the unmodified ROM and `.Sony`/SCSI
  Manager work. Needed anyway for "honest boot". QEMU `hw/scsi/esp.c` is the
  reference.
- Disk image format: raw HFS with Apple partition map (`.hda`/`.img` as
  Basilisk II and QEMU use). Reuse the HDF browser and partition links.

## Milestones

| # | Done when |
|---|---|
| M0 | Stock Megamiga 0.6.4 builds for R6 in the Docker Vivado and runs on the board (proves toolchain, timing margin baseline, incremental build reference). |
| M1 | Fork skeleton: Amiga chipset removed, CPU island + SDRAM + RTG + IDE + M2M still build and meet timing with a dummy bus. New `mega65.vhd`/`main.vhd` menu with one "Macintosh" profile. |
| M2 | ROM + RAM + VIA1/VIA2 + interrupt glue + stubs: the ROM runs to the point of probing video/SCSI (visible in a QNICE debug trace or simulation). **Done 2026-10-22**: RTC/PRAM, SONIC and 53C96 register models, the ADB transceiver; the ROM sits in its boot-device scan. |
| M3 | Framebuffer: happy Mac / "?" floppy icon on HDMI (ROM video driver via DAFB emulation or our patched driver on RTG VRAM), 8-bit CLUT at 640x480 to start. ADB keyboard and mouse move the cursor. |
| M4 | Boots Mac OS from an SD-backed disk image. PRAM persists. The disk is a raw image with an Apple partition map and driver, SCSI ID 0 behind the 53C96 model: selection, command, data through the pseudo-DMA window, status, message; sectors from Megamiga's SD sector engine. The image is made *on the core*: Apple's install CD boots as the CD-ROM target, HD SC Setup formats a blank image file, the installer fills it (no QEMU needed; a ready-made image works too). **CD-ROM** (Steve, 2026-10-22): a second target (type 5, 2048-byte blocks) serving an `.iso`/`.toast` from the SD card, answering INQUIRY as an Apple CD 300/600 so Apple's CD-ROM extension accepts it; HFS CDs mount directly, ISO 9660 through Foreign File Access. |
| M5 | **Done 2026-11-01 (Steve: "I think M5 done"; System 7.5.3 stays the system under test, the 7.5.5 update deliberately deferred so the test conditions do not change). The plan as written:** **Release 1: System 7.5.5** boots and runs from a stock install on the SD card: sound, PRAM, keyboard, mouse, colour video; MMU on (done 2026-10-25: with 32-bit addressing the ROM runs the Mac on its page tables; Virtual Memory itself is still untested). **Color QuickDraw** sees a real colour display, **the Quadra 800's own table as the floor** (Steve, 2026-10-25: like the real machine, no 32-bit, but 16-bit at 1024x768 welcome): 512x384, 640x480, 800x600 and 832x624 up to 16-bit, 1024x768 and 1152x870 up to 8-bit with 1 MB VRAM - the DAFB model reports 2 MB to the ROM's VRAM probe so that the ROM's driver may offer 16-bit at 1024x768 (1.5 MB, 94 MB/s from the HyperRAM at 60 Hz) and 1152x870 (2 MB, shown as 1080p at 30 Hz) if its table allows, honours the ROM driver's mode registers for the six resolutions, and presents 1/2/4/8-bit through the expander and the palette and 16-bit (the Mac's 1:5:5:5 big-endian words) through the scaler's 16-bit mode; 640x480/800x600/1024x768 as native HDMI modes, 832x624 and 1152x870 scaled. The Monitors control panel switches depth and resolution live. This comes first in M5. **Ethernet** (Steve, 2026-10-25): the built-in SONIC (DP83932, stubbed at `$50F0A000`) modelled on the MEGA65's PHY through Megamiga's RMII MAC (`CORE/eth/`), for AppleTalk over Ethernet and MacTCP/Open Transport. **Files from the SD card** (Steve): browsing the card from the Mac, not only images on the Disk:/CD: lines - Megamiga's shared-folder half exists (`share_buf.vhd`, the MiSTer protocol, firmware `SHARE_STEP`); the Mac half is new: first a small application that lists the card and copies files, then an external file system through System 7.5's File System Manager so an "SDCard" volume sits on the desktop read-only. The order Steve wants: the SD card application first, then the **System 7.5.5 update** and a round of real use (install applications, find the bugs that are left) before anything else. Also: the machine identity (About says "Macintosh", not "Quadra 800": the Gestalt machine type), sound input (a stub so recording fails cleanly). SCC serial over PMOD, Virtual Memory, 7.6 and 8.1 come after the release. |
| M6 | **QuickDraw acceleration by the blitter**: a Mac-side driver/INIT replaces the QuickDraw bottleneck procs (StdRect, StdBits, CopyBits, ScrollRect) and hands rectangle fills, bitmap copies and scrolling to `rtg_blitter`, with the CPU path as the fallback for what the blitter does not do (depth conversion, masks). Measured with a QuickDraw benchmark before and after. |
| M7 | **The fantasy GPU**: grow the blitter into a 2D engine in the leftover fabric (lines, pattern fills, transparency / alpha, colour-key copies, hardware cursor) and, if the XC7A200T still has room, a small 3D unit reached through a QuickDraw 3D / RAVE driver. Steve's model (2026-10-22): **3dfx Voodoo 1 inspired, Glide compatible** - no geometry stage (the 68040 does the transforms, as the Pentium did), a triangle setup unit, one texture mapping unit (perspective-correct, bilinear, Gouraud, 16-bit Z, alpha blending, fog), a 16-bit 5:6:5 render buffer in the HyperRAM, register interface in the RTG slice; the driver is a Macintosh Glide library (3dfx shipped Voodoo cards and Glide for the Mac in 1998/99, so Glide games and the Mesa-on-Glide OpenGL exist) with RAVE on top of it. The command queue and VRAM path are the blitter's. |
| M8 | **A better, faster 68040** (Steve, 2026-10-23): the Mac ROM and System 7 must keep seeing a 68040 (no Mac ever had a 68060 and Mac OS has no 060 support software), so the fantasy "060" is AP68040 with its bottlenecks opened - a higher clock with the island's timing paths fixed, a bigger data cache, a branch target cache. After M7, unless M7 needs the fabric or the speed earlier. |

## Risks

- AP68040 open items upstream: store-buffer MMU corruption, `AP040_XC7` boot
  stall, write-allocate prototype. Keep `C_CPU040_OPTS` as Megamiga ships it.
- Timing margin is thin (builds close at +0.02..+0.3 ns); the island's
  critical path is memory ack into the stall chain. Any new bus logic on the
  28 MHz side must stay small.
- HyperRAM bandwidth (~160 MB/s) caps 24 bpp at 1024x768 and 32 bpp at
  800x600; 8/16 bpp are fine to 1920x1080@30.
- Mac OS requires the 68040 to look like a 68040 at the supervisor level
  (MOVEC CACR/TC/TTRs, CINV/CPUSH, MOVE16). Confirm the island exposes them
  all; the Amiga `68040.library` uses most but not all.
- Unknown: how the Quadra 800 ROM reacts to no NuBus, no SONIC, no SWIM
  media, and to the FPU subset (a real Quadra 800 has a full 68040, so the
  ROM may install FPSP-like handlers itself or not). QEMU proves the subset
  question moot for 7.x since its 68040 FPU is also partial.

## References

- QEMU: `hw/m68k/q800.c`, `hw/display/macfb.c`, `hw/misc/mac_via.c`,
  `hw/scsi/esp.c`; cover letter "q800: add support for booting MacOS Classic".
- Basilisk II: `src/rom_patches.cpp`, `src/slot_rom.cpp` (how a fake video
  driver and disk driver are installed into ROM).
- MAME: `src/mame/apple/` (`macquadra700.cpp`, VIA, ASC, DAFB models).
- MacPlus_MiSTer (VIA, SCC, IWM, 5380, ADB for Mac SE) and
  danifunker/MacLC_MiSTer (TG68K tweaks, VIA2, colour work in progress).
- AP68040-pipelined: github.com/ranzbak/AP68040-pipelined (test status,
  bus contract); base: github.com/apolkosnik/AP68040 (GPL-2.0-or-later).
- Megamiga history: `doc/developers/history.md` entry `cpu040` for the island
  design and its CDC constraints in `CORE/CORE.xdc`.

## Decisions (Steve, 2026-10-21)

1. ROM: **Quadra 800**. IIci and Quadra 605/LC 475 stay as fallbacks only.
2. Storage first step: **patched block driver** (option A). A 53C96 subset
   later, for an unpatched ROM boot.
3. **Mac-only core.** The Amiga chipset and profiles go; Megamiga stays a
   separate core on the SD card.
4. Name: **MegaMac** (menus, releases, `CORE_VERSION` branding), repo
   github.com/TiwazM/MegaMac.
5. First release target: **System 7.5.5** (decided 2026-10-21). It is the
   last System 7 that runs on every 68040 Mac, needs no 68040 FPU, and is the
   version QEMU q800 and Basilisk II are most exercised with.

## M1: the skeleton (2026-10-21)

The Amiga is gone; what remains is a Macintosh-shaped machine that builds, with
one profile and a dummy bus. New and changed files, all in `CORE/`:

| File | What |
|---|---|
| `rtl_mac/` | Verilog taken out of the Minimig submodule (see `PROVENANCE.md`): the AP68040 island and core (`ap040_island.v`, `ap040/`), `sdram_ctrl.v` + `cpu_cache_new.v` + `bram.vhd`, `rtg.v`, `amiga_clk.v` (the 7 MHz phase the SDRAM controller is slotted on). The submodule stays for reference only; nothing in the project points into it any more. |
| `rtl_mac/ap040_island.v`, `rtl_mac/ap040/ap040_pipe_tg68k_compat.v` | parameter `MACBUS` / `AP040_MACBUS` (default 0 = Amiga as before): one flat cacheable, fast-path, fill-channel window for RAM `$00000000-$03FFFFFF` and the ROM `$4xxxxxxx` (copyback RAM only), no chip-RAM instruction bypass; the fp port translates CPU -> SDRAM (RAM + 1 MB, ROM into the first MB, ROM writes with no byte enabled); `mac_overlay` output: the ROM answers at 0 from reset until the first access to `$4xxxxxxx`. |
| `vhdl/mac_bus.v` | the Macintosh bus around the island, in place of `cpu_wrapper.v`: decode of the 16-bit (misaligned / I/O) side, registered RAM answer, IDE select-drop, dummy ack for everything unmapped, 2^24-clock watchdog, `ipl` registered twice. Instance names `i_cpu_wrapper` / `cpu_inst_p` are kept so `CORE.xdc` keeps matching. |
| `vhdl/mac_sdram.vhd` | `amiga_sdram.vhd` without the chipset: 16-bit CPU port, fp port, dm port, and the ROM loader (1 MB, word address = file offset, through the controller's chipset port). |
| `vhdl/mac_video_timing.vhd` | PAL-like 50 Hz timing at 7.09 MHz CE with the Macintosh desktop grey, for the framework's analog output and OSM (HDMI shows the framebuffer). The real 60 Hz Macintosh video comes with M3. |
| `vhdl/main.vhd`, `vhdl/mega65.vhd` | rewritten on the M2M template's shape; the `MEGA65_Core` entity is Megamiga's verbatim (the board tops with their fork exceptions are untouched), unused ports tied off. |
| `vhdl/config.vhd`, `vhdl/globals.vhd` | a 17-item menu (ROM line, HDMI mode, DVI, native resolution, help), devices `C_DEV_MAC_ROM` 0x0100 / `C_DEV_MAC_IDE` 0x0107, one manual ROM, `/megamac/quadra800.rom` auto-loaded when present, settings in `/megamac/megamac-M1.cfg`. |
| `m2m-rom/m2m-rom.asm` | the template's firmware (every callback a stub) plus what the fork's framework needs: the FAT32 write layer in code banks 0/1 with Johan's `FAR_CALL` stubs, `CFG_SIGCHECK` = always matches, `BROWSE_EXTRA` = none. 26797/32768 words. `make_rom.sh` exports `MAC_OSM_*`, `MAC_OPTM_G_*`, `MAC_DEV_*`. |
| `CORE-R4/R5/R6.xpr`, `CORE.xdc`, `build_bitstream.tcl`, `elab_check.tcl` | file lists (112 Amiga files out, 33 in), constraints without the chipset/PMOD/Ethernet lines, the sign-off gate looks for the island instead of a TG68K; `elab_check.tcl` = a minutes-long RTL elaboration (`BUILD_CMD='vivado -mode batch -source elab_check.tcl -tclargs R6' CORE/docker-build.sh`). |

Memory map of the M1 bus (the island's fp port serves RAM and ROM, the 16-bit side the rest):

| CPU address | What | Where |
|---|---|---|
| `$00000000-$03BFFFFF` | RAM, 60 MB in four banks (M4 `ram60`, below; M2..M4-slot: 32 MB flat; M1: 63 MB, see below) | SDRAM bytes 1 MB .. 61 MB |
| `$40000000-$4FFFFFFF` | ROM, 1 MB mirrored | SDRAM bytes 0 .. 1 MB; also at 0 while `mac_overlay` |
| `$50F20000-$50F3FFFF` | IDE board (RIPPLE registers) | `ide_board.vhd`, sector engine on the SD card |
| `$F9000000-$F93FFFFF` | RTG board memory, 4 MB | HyperRAM byte `$400000` (`rtg_vram.vhd`), bytes swapped like the Amiga driver |
| `$F9800100`, `$F9800800` | RTG registers, blitter | `rtg.v`, `rtg_blitter.vhd` (the Amiga's `$B80100` / `$B80800`) |
| everything else | answers `$FFFF` the next clock | no bus error (the island raises none for data) |

**Build (R6, Vivado 2026.1)**: elaborates (`elab_check.tcl`), synthesis 7.5 min with no
critical warnings, implementation first pass OK, WNS +0.056 / WHS +0.036, 20 min in all,
63.0k LUTs (47%), 89.5 BRAM tiles, 81 DSPs - about a third less than Megamiga. Reference
build `~/megamac-builds/M1-R6` (+ `MegaMac-M1-R6.cor`). **Hardware-confirmed 2026-10-21** on the R6 over JTAG: the grey checkerboard on HDMI, Help opens the MegaMac menu with the ROM: line.

Not in M1: interrupts (`ipl` = none), VIA/SCC/ADB/ASC/SWIM, Mac video, sound, keyboard,
mouse. Known Megamiga/AP68040 warnings carried over: `sdram_ctrl.v` -> `cpu_cache_new`
port widths 25/28.

## M2: VIAs, interrupts, the I/O slice and the trace (2026-10-21)

The Quadra 800's I/O, modelled on QEMU's q800 (`hw/m68k/q800.c`, `hw/misc/mac_via.c`,
`q800-glue.c`, `djmemc.c`, `iosb.c`, `include/hw/misc/mac_via.h`), lives in
`CORE/vhdl/mac_io.vhd`; `mac_bus.v` hands it every access to the 256 KB I/O slice
(`$50000000-$53FFFFFF`, repeated every 256 KB, so `$50F00000` lands there too) by its
slice offset; the IDE board keeps slice offset `$20000-$3FFFF`.

| Slice offset | Device | M2 behaviour |
|---|---|---|
| `$00000` | VIA1 (6522, reg at reg*512) | `rtl_mac/via6522.vhd` (Gideon Zweijtzer, from MacPlus_MiSTer) on a 783.36 kHz E clock; accesses wait for E falling. PA reads carry the Quadra 800 ID (bits $56 = $12), PA7 SCC WREQ = 1; PB0 RTC data = 1 (no RTC yet), PB3 ADB int = 1 (no ADB); CA1 = 60.15 Hz VBL pulse, CA2 = 1 Hz pulse. |
| `$02000` | VIA2 | PA = $7F (no slot IRQs), PB6 sound jack = 1; CA1 (slot), CA2 (SCSI DRQ), CB1 (ASC), CB2 (SCSI IRQ) idle. |
| `$08000`/`$0A000` | SONIC PROM / SONIC | none: reads $FFFF |
| `$0C000` | SCC | stub: reads $04 (RR0 Tx empty), writes ignored |
| `$0E000` | djMEMC | 14 x 32-bit registers, written values read back (QEMU does the same; the ROM sizes RAM by itself) |
| `$10000` | SCSI 53C96 (+ PDMA `$10100`) | stub: reads 0 |
| `$14000` | ASC/EASC | stub: VERSION $B0 (EASC), FIFO IRQ status $0F (both FIFOs empty), other registers $800-$81F stored, FIFO writes swallowed |
| `$18000` | IOSB | 7 x 32-bit registers at $100 stride, CONFIG resets to 1 (BCLK 33 MHz) |
| `$1E000` | SWIM | stub: reads 0 |
| `$5FFFFFFC` (not in the slice) | machine ID | `$A55A2BAD` |

Interrupt glue (`q800-glue.c`): VIA1 -> level 1, VIA2 -> level 2 in classic mode; with
VIA1 PB6 (vMystery) driven 0 the glue is in A/UX mode and VIA1 -> level 6. Highest
pending wins; `ipl` registered twice into the island.

**The trace** (`mac_trace.vhd`, QNICE device `C_DEV_MAC_TRACE` 0x0108): a ring of the
last 1024 16-bit bus cycles (address, data, read/write, strobes, the low byte of the
fp-access counter) in 2 BRAM tiles, plus the fp access counter, the last fp address
(SDRAM long address), the overlay flag, the RESET-instruction state and a bus-timeout
counter. The menu line "Debug: CPU trace" (firmware `TRACE_PAGE`) freezes the ring and
shows the counters and the last 30 cycles on a full-screen page; any key closes it.
With the ROM in SDRAM nearly every fetch goes through the fp port, so "how far the ROM
gets" reads as: the fp counter grows (the CPU runs), and the I/O side shows which
device the ROM is talking to - VIA1 first, then djMEMC/IOSB, VIA2, ASC (the chime),
then the slot probe and SCSI.

**Build (R6)**: elaborates, implementation first pass OK, WNS +0.260 / WHS +0.036, 63.8k LUTs,
91.5 BRAM tiles. Reference build `~/megamac-builds/M2-R6` (+ `MegaMac-M2-R6.cor`).

Lesson from the first trace page: the Shell's SCR$ routines print through the RAMROM
window with their own device, so a page that reads a device must re-select it after
every print (it showed its own screen text as "trace" data). `CORE/patch_firmware.sh`
(firmware into a built bitstream without synthesis) still expects Megamiga's
`m2m-rodata.rom` and has not been adapted; a firmware-only change is rebuilt with
`NO_REF_SYNTH=1 REF=<build>` instead: Vivado 2026.1's free BASIC licence refuses incremental
SYNTHESIS ("doesn't cover the feature"), so synthesis is always fresh; the incremental
implementation is gated too, so on this licence every build is a plain one (~20 min). A failed
`REF=` attempt leaves `IncrementalCheckpoint` in the `.xpr` (Vivado saves the project on exit) and
every later build fails the same way: `git checkout CORE/CORE-R6.xpr` first.

**Second run (32 MB)**: VIA1/VIA2 init as on a real Quadra (DDRB $F7/$C0, ORB $FF = classic
interrupt mode; VIA2 PA $7F, DDRB $99, ORB $D1), SONIC probe ($FFFF = none), then sequential
long reads through the ROM on 2-mod-4 addresses (checksum / resource walk), then no I/O at all
while the fp counter keeps climbing (~1 M/s, uncached): most likely the RAM test. The trace now
also writes a sample entry (flag bit 12, "F..") every 65536th fp access with its SDRAM address.

**First ROM run (trace)**: the CPU ran 115 M aligned accesses with no bus timeout and the overlay
cleared, then sat in a byte read-modify-write loop at `$03FFB67F/680`: the ROM sizes RAM by
writing and reading back, the 64 MB window's top megabyte wrapped onto the ROM's own SDRAM
copy (reads back what was written = "RAM"), so the ROM found 64 MB, put its boot stack at the
top and wrote it into its own image. Fix: RAM is 32 MB (`$00000000-$01FFFFFF`), a clean power
of two; everything above answers as no memory (reads $FFFF).

**Third run (32 MB, 2026-10-21/22)**: the ROM runs 61.3 M aligned accesses deterministically
(fp counter `0x03A81757`/`60` on every run), serves VBL (Ticks at `$16A` counts) and the VIA
timers, then stops with no bus activity right after `$40800490` computed the boot stack
`a7 = ((MemTop + SysZone) / 2 & ~1) - $400` with SysZone = `$38000000`, i.e. a stack at
`$1CFFFC00`, above the RAM - the next exception stacks into "no memory" and the island
halts on the double fault (`P_HALT`; the ROM's `_SetApplBase` A-line at `$40800266`).
SysZone was no bug: the ROM has two `_InitZone` parameter blocks, `$2000-$3800` at
`$4080050A` and `$38000000-$38001800` at `$40800518`, and picks the second when bits 2
and 4 of the low-memory byte `$1EFC` are set (`$408004B0`). `$1EFC` is the ROM's copy of
**PRAM byte `$8A`**, read through `_ReadXPRam` at `$4080CC60` (via `$408011A0`, the first
thing the `$408001DC` boot path does) over the RTC chip's serial line on VIA1 PB0..2.
With no RTC, PB0 read 1 and every PRAM byte came back `$FF`: bits 2/4 moved the heap,
bit 7 (`$40804414`) also switched the caches off. A copyback-and-CINVA theory was ruled
out first: the island's copyback applies only where the MMU/TTR says CM = 01, and the
ROM runs the boot with the MMU off and DTT0/DTT1 (`$807FC040`/`$500FC040`) marking the
I/O areas noncacheable.

Fix (commit `f500e07`): `CORE/vhdl/mac_rtc.vhd`, the RTC/PRAM chip after QEMU's
`mac_via.c` (bits in on the rising clock edge while DDRB0 = 1, bits out on the falling edge,
MSB first; seconds registers 0..3, test/write-protect, the 20 classic bytes, the extended
sector commands with the address byte, write-protect bit); 256 bytes of PRAM starting as
zeros (the ROM finds byte `$10` is not `$A8` and writes its defaults), seconds from a
constant 2026-10-22. nvc testbench (scratch `rtc_tb/tb_rtc.vhd`: 13 checks) passes; the
ROM's own primitives (`$dd8` table + `$34`, hardware-specific) were not needed to confirm
the bit assignment because QEMU boots this ROM with exactly this model. M3 sets the time
from the MEGA65 RTC and keeps the PRAM on the SD card through the firmware.

Tools for reading the ROM on this Mac: capstone in the scratch venv (`romdis.py`
start-end, `romwords.py`, `xref.py` target... for bsr/bra/jsr(pc) and the ROM's
`lea abs.l,a0 ; jsr (d8,pc,a0.l)` idiom - the target is lea address + value). The
low-memory write capture (commit `95c1f24`, bitstream kept as
`~/megamac-builds/M2-capture-R6.bit`, WHS -0.056 on the HyperRAM RWDS input path) was not
needed in the end.

**Fourth run (RTC build, 2026-10-22 00:40, WNS +0.156 / WHS +0.029)**: past the PRAM.
The fp counter goes on to `0x03B208E8` (10 M accesses further, last fp access in RAM at
`$308030`), then the CPU sits in a loop reading the word at `$50F0A000` = SONIC register 0
(the command register) and getting `$FFFF`, with no memory traffic at all (the loop runs
from the instruction cache; the fp byte in every ring entry is the same). The ROM's
hardware table at `$40803590` lists the SONIC at `$50F0A000` and its PROM at `$50F08000`;
the ROM resets the chip and waits for a command-register bit to clear, which $FFFF never
does. Fix (commit `0456505`): a register model of the DP83932 in `mac_io.vhd` (64
registers at a 4-byte stride, command register after QEMU's dp8393x.c, ISR write-1-to-
clear, SR = 4) plus the address PROM; no DMA, no packets, no interrupt. The trace page
pages through the ring with Up/Down now (1024 entries, 30 per page). The ROM's own
polling code was not located (47 candidate loops; the driver's C code at `$408D0AF6`
addresses registers at base + 2 + reg * stride, the loop reads base + 0).

**Fifth run (SONIC build, 2026-10-22 01:12, WNS +0.129 / WHS +0.036)**: past the SONIC.
The morning's trace page: fp `0x0523F461`, Ticks (`$16A`) = `0x001809D9` = 7.3 hours of
60.15 Hz VBLs served since the load; the ring holds one VBL handler and one Timer 1 handler
per frame (IFR `$C2`, IER `$A7`, the Lvl1DT entries `$4080A296` / `$40809F4A`, Ticks
incremented through the fp port, the flag cleared), and nothing from the main code: no
memory, no I/O. IER `$A7` has the shift-register interrupt enabled, and on the Quadra the
shift register is the ADB transceiver. The ROM's ADB manager (`$40814912`, interrupt
driven; init handshake at `$40814CC8`, the byte sender at `$408148D8`: write SR, then
change the state bits PB5..4) waits for shift-register interrupts that nothing produced,
and the boot spins on the ADB busy flag (`$DE0` bit 0) - a RAM variable, cached, invisible.

Fix (commit `040079e`, the start of M3): `CORE/vhdl/mac_adb.vhd`, the ADB transceiver after
QEMU's `mac_via.c` (every state change is one transfer, completed at once: shift out takes
the byte from the VIA's register, shift in puts the next reply byte there and sets the
flag where QEMU raises adb_data_ready; the NetBSD case; the autopoll in IDLE every 20 ms).
No devices on the bus yet: every command gets a bus timeout, as with nothing plugged in.
`via6522.vhd` got transceiver ports (`sr_o`, `sr_load_i`, `sr_done_i`) and, like QEMU's VIA,
keeps the shift-register flag on a write (the 6522 clears it; the ROM's handshake at
`$40814DB4` writes the register and then waits for the flag that the state change before
set). A first version clocked the real shift register bit by bit on CB1/CB2; it lost
state changes the ROM makes 2 us apart and was dropped. Benches `CORE/sim/mac/run.sh`
(nvc: tb_rtc 13 checks, tb_adb 23 checks against the real VIA, driven like the ROM's code).

**The trace over the serial port (2026-10-22, commit `f59014c`)**: the QNICE UART (115200
8N1) sits on the MEGA65's USB serial, the second FTDI channel next to the JTAG one
(`/dev/cu.usbserial-101` on Steve's Mac). `HANDLE_CORE_IO` watches it: a `t` freezes the
ring and prints the status line and all 1024 entries, oldest first (`TRACE_DUMP`; the
screen page and the dump share `_TR_STATUS`/`_TR_FMT`); `CORE/tools/tracedump.py` sends
the `t` and saves the text. No one has to be at the board any more. **And the PC**
(commit `adab5ae`): the island's debug view (`debug_status[31:0]`, the WB-stage PC, and
`debug_halted`) is fetched into the trace over a toggle handshake from the CPU clock,
written next to every ring entry (window 2, hi/lo) and into the status (words 8..10);
the page and the dump print it. With the code in the caches the bus shows only I/O - the
PC says where the ROM is.

**Sixth run (ADB build, 2026-10-22 10:00)**: past the ADB. Two serial dumps 8 s apart: the
fp counter climbs (`0x287329` -> `0x29AAAA`), the ring holds nothing but one loop: a long
read of `$50F03A00` (VIA2 IFR, all four mirrored bytes), then a byte read of `$50F10040`
(53C96 register 4, STATUS) = 0, over and over - the SCSI Manager's wait for the chip's
interrupt or status after it configured it (CFG1 <- `$47` at `$408D1602`, the IFR pointer
`$50F03A00` stored at `$408D1610`; VIA2 CA2 = SCSI DRQ, CB2 = SCSI IRQ as in QEMU). The
53C96 stub reads 0 and never raises anything. Next: the 53C96 register model after QEMU's
`hw/scsi/esp.c` (commands RESET/BUSRESET/NOP/FLUSH/SEL*/DISSEL/ENSEL, RSTAT/RINTR/RSEQ/
RFLAGS, interrupt into VIA2 CB2) - with no targets every selection times out, which is
what the ROM expects from an empty bus; the disk comes behind it (M4).

**Seventh run (SCSI build, 2026-10-22 11:50, WNS +0.248): M2 is done.** The dump with the
PC column shows the SCSI Manager's selection (`$408D1948`: TCLO <- 1, CMD <- `$C1` = DMA
select), VIA2's flags `$48` (CB2 = the SCSI interrupt), the chip's STATUS `$80` and
INTERRUPT `$20` (disconnected) - QEMU's sequence - and then the ROM racing on: 15 M fp
accesses in 8 s. Three dumps 15 s apart give the same six PCs in the same proportions:
`$408D1668` (the Manager's register restore), `$408D1750`, `$408099B2`/`$408099CE`/
`$40809A76` (the A-trap dispatcher, `$1E00`/`$400` tables) and `$40807470`: the ROM calls
the SCSI Manager through traps in a loop, i.e. it is in its **boot-device scan**, the state
of a real Quadra behind the blinking question mark. "The ROM runs to its video and SCSI
probes" was M2's bar; it is past both. What the ROM did with the video (the DAFB at
`$F9800000`, our RTG registers) happened long before the ring's 1024 entries: the next
build adds an address filter to the trace (status words 11/12, serial commands `v`/`i`/
`m`/`a`) and a serial `r` that resets the Macintosh, so the boot's video accesses can be
captured from here - the start of M3 (Mac video).

Not in M2: ADB devices (keyboard, mouse), real SCC/ASC, Mac video (M3), bus errors.

## M3: the Macintosh video, ADB devices (started 2026-10-22)

**What the ROM does with the video**, captured with the filtered trace (`v`, then `r`,
freeze 3 s after the reset; the whole boot to the SCSI scan is ~2.6 M fp accesses, a few
seconds): the ROM copies its DAFB driver into RAM (`$6D3E..$788C`; in the ROM at
`$408F8F90..`, mode tables at `$408F9DBC`/`$408F9E04`), runs a walking-bit test on the
CLUT through byte writes at `$F9800303`/`$F9800313` (612 + 14 writes, no reads), writes
the mode registers (`$04` W/R/W, `$00`, the low words at `$0A` and `$12`, `$10` R/W, `$122` R,
`$16A`, `$100`, the timing registers `$126..$166` from the mode table, `$20` x5, `$104`),
probes the VRAM size with signatures at the end of each 512 KB (`$F907FFFC`, `$F90FFFFC`,
`$F917FFFC`, `$F91FFFFC`, write, read back), then `$120`/`$100` again and the monitor
sense dance on `$1C` (write, read, 11 rounds). With our RTG registers answering, `$1C` read
0 = "21-inch colour" and the driver programmed and abandoned a mode nobody could show.
QEMU's `hw/display/macfb.c` has the register semantics (VADDR1/2 `$00`/`$04`, CTRL1/2
`$08`/`$0C` with the mode table on their low bytes, SENSE `$1C` with the extended sense
for VGA = code 7 / ext 5, INTR MASK/STAT/CLEAR `$104`/`$108`/`$10C`, LUT INDEX `$200`,
LUT `$210`, VBL 60.15 Hz) and boots this ROM, so that is the model.

**`CORE/vhdl/mac_dafb.vhd`** (commit after `1178d96`): QEMU's registers (128 longs stored,
sense computed for a VGA monitor, CTRL writes look the VGA rows up: 640x480 / 800x600 at
1/2/4/8/24 bit, LUT with the triplet going to the framework's palette, VBL into the status
register, interrupt = status & mask) in place of Megamiga's `rtg.v` on the same bus and
framebuffer ports (`main.vhd` `i_dafb`); the picture is on for 8 bit (ascal format 3, base =
VRAM + the mode's offset, stride from the table), off for the other depths until they get a
path (1/2/4 bit need an expander; 24 bit a format). The interrupt is VIA2's slot 9 line
(CA1 and port A bit 0, low). `rtg.v` left the projects. Bench `tb_dafb` (21 checks).
What the ROM picks with a VGA monitor (depth from PRAM?) is the next capture.

**ADB devices (plan, Steve 2026-10-22)**: the mouse is a USB mouse behind a mouSTer, i.e.
an Amiga quadrature mouse on the DB9 port - Megamiga's raw joyport path (M2M exception 6)
delivers the lines, the counting (Paula's JOY0DAT) is gone with the chipset: a small
quadrature decoder in the core (signed X/Y deltas + button) feeds an ADB mouse device
(address 3, Talk register 0: button, Y, X, 7 bits each) on the transceiver's bus in
`mac_adb.vhd` (device side after MacPlus_MiSTer's `adb.sv` / QEMU's adb-mouse). The
keyboard: the MEGA65 matrix from the M2M keyboard module, a table to Apple Extended
Keyboard ADB codes, an ADB keyboard device at address 2 (key transitions, register 2 LEDs);
Help stays the framework's menu key.
**Done 2026-10-22 (commit `3b6e7b9`, untested on the board)**: `mac_mouse.vhd` (the
quadrature decoder on the raw DB9 lines, deltas clamped at +/-63, cleared when the device
takes them), `mac_keyboard.vhd` (the 80 MEGA65 keys to Apple key codes through a table, a
16-entry FIFO of transitions; Caps Lock from the latched key 72; MEGA = Command, ALT =
Option, CTRL = Control, RUN/STOP = Escape, RESTORE = forward Delete, CLR/HOME = Home;
HELP sends nothing) and the devices in `mac_adb.vhd`: Talk 0 (one key transition + $FF /
button + dy, 1 + dx), Talk 2 ($FF $FF), Talk 3 ($6x address, handler 2 / 1), Listen 3
(address moves $FE/$FD/$00, handler changes 1..3 / 1..2), bus reset to the defaults,
service requests when the other device has data, the autopoll's Talk 0 with data. The
mouse's sign conventions are a guess until the pointer moves on the board.

**DAFB build (2026-10-22, WNS +0.040 after the XDC fix: the false path for the
framebuffer registers named `i_rtg`, which is gone - `i_dafb` now; two builds before it
failed by 4 ns on 59 ps "requirements" into the scaler's clocks)**: the ROM takes the DAFB
and **draws**: the ring 3 s after a reset is full of VRAM writes of `$AAAA`/`$5555` rows
(the gray desktop dither) at a 1024-byte stride from `$F9072830` on (PCs `$75B2..$75D2`,
the driver in RAM), the palette it loads has two entries (`$200` <- 0, then `$213` <- FF FF FF
and 00 00 00: white, black), and 10 s in it redraws a shape at `$F9040xxx` every blink (byte
patterns `E7`/`DB`/`D3`, PC `$4080251A`): **the question-mark disk**. So the ROM boots in
**1-bit mode** (640x480, base VRAM + `$1000`, stride `$400`), which the scaler cannot show.
Hence `CORE/vhdl/mac_vexp.vhd` (commit `db58235`): between main.vhd's VRAM port and
`rtg_vram`, every CPU write into the packed screen (the DAFB says depth, base, height) is
followed by its pixels expanded to a byte each into a shadow screen at VRAM + `$200000`,
same stride; the DAFB hands the scaler the shadow (8 bit, the DAFB palette) for 1/2/4 bit
and the packed screen for 8 bit. One write costs 1 + 8/4/2, a byte write expands its byte,
reads pass through. Bench `tb_vexp` (14 checks). The firmware patch flow works
(`patch_firmware.sh`, 3 min); serial `V` filters the trace to the DAFB registers alone.
With `V` (1024 DAFB accesses, 4 s after a reset): CTRL1 low word <- `$0100`, `$12` <- `$0030`,
CTRL2 low word <- `$061E` (low byte `$1E` = QEMU's VGA 1-bit row), `$0C`/`$10`/`$18` written 0,
`$16A` <- `$2A`, the timing registers `$126..$14A` <- 026E 0190 0030 031F 005F 006B 007E 0088
0308 031E (640x480), `$200` <- 0 and `$222` <- `$80`, INTR CLEAR / INTR STAT, `$20` x5, then
the 256-entry default palette (the 6x6x6 cube, the ramps) and later the two-entry one. The
model's decode (depth 1, 640x480, base `$1000`, stride `$400`) matches. A command sent
within ~10 s of a JTAG load is lost (the firmware is still loading the ROM): send it later.

**Expander build (2026-10-22 14:40, WNS +0.074 / WHS +0.016, `~/megamac-builds/M3-vexp-R6`)**:
the ROM boots and draws as before with the expander in the VRAM path (the gray fill's packed
writes at 3 s, the boot scan after it - every write's 1 + 8 expansion completed, or the CPU
would have stalled). The shadow writes go from the expander to rtg_vram and are not on the
traced bus, so the picture on the HDMI output is unverified until Steve looks: expected the
Macintosh gray desktop with the blinking question-mark disk at 640x480, shown 1:1 (the RTG
native-resolution switch sees 640x480 from the DAFB).

**The first screenshot (2026-10-22 15:1x, no camera)**: the firmware's serial `s` / `S` dump
the packed 1-bit screen / the expander's shadow out of the HyperRAM through QNICE's
`M2M$HYPERRAM` window (device 4, 8 KB windows), `CORE/tools/screenshot.py` makes a PNG.
The shadow shows a **Sad Mac**, `0000000F` / `00000033`: system error 51, "unserviceable
slot interrupt". The DAFB's VBL interrupt was put on VIA2 port A bit 0 = NuBus slot 9; on
the Quadra 800 the built-in video has its own line, port A **bit 6** (QEMU
`VIA2_NUBUS_IRQ_INTVIDEO` = 6; bits 0..5 = slots 9..E), so the ROM's slot dispatcher
(`$40806EF4`) found no handler and raised 51. Fixed in mac_io.vhd, building. The shadow
also proves the expander: the whole Sad Mac screen (black, the icon, the codes) is in it,
identical in shape to the packed screen. The ROM's earlier "boot scan" was this Sad Mac's
loop, which still services SCSI through traps.
With the dump's row addressing fixed (the packed screen starts half a HyperRAM window in):
packed screen vs shadow, **0 of 307,200 pixels differ** - the expander mirrors the 1-bit
screen exactly.

**Interrupt on PA6 (2026-10-22 16:5x, first pass WHS -0.019 on the HyperRAM RWDS lane, tested
anyway)**: no Sad Mac - the screenshot is the gray desktop, the whole screen, no icon yet. The
trace: the CPU in a tight loop at RAM `$8CEE` (the video driver): word write `$10C` <- 0,
word read `$108`, forever - the driver waits for the VBL status bit in the WORD at `$108`.
QEMU's device answers any access with the register's low bits, i.e. the DAFB's registers are
16 bits wide and both word addresses alias them; the model held the bit in the long's low
half and gave the high word (0) at `$108`. The same rule silently dropped the LUT index the
ROM writes as a word at `$200`. Fixed (commit `5839130`): every word access is the
register's bits 15..0. Building.
That build still spun at `$8CEE`: the loop is `$408FCBEA`, `clr.l $10C` then wait while
status bit 2 is SET - the driver clears the VBL by writing ZERO to INTR CLEAR, as QEMU's
device does on any write; the model cleared only 1-bits. (The trace shows one half of each
long access to the DAFB: a cycle that completes within the 4 clocks the ring needs per entry
is dropped - the low word with the bit was invisible. A FIFO in the trace, later.) Fixed:
any write to `$10C` clears the VBL bit. **Built (16:4x, WNS +0.165, `~/megamac-builds/M3-vbl-R6`): the driver is through.** The fp
counter races (90 M accesses in a few seconds), the PCs are the SCSI Manager's selection loop
through the trap dispatcher - the genuine boot-device scan. And the screen changed depth: the
rows read `FF 00 FF 00 ...`, i.e. the desktop dither as **8-bit pixels** (0 = white, $FF =
black in the standard CLUT) - with the VBL working, the driver finished its setup and runs
the screen at 8 bit (PRAM's default for a colour monitor), which the scaler shows directly
(the 1-bit expander served the ROM's startup screen before that). Serial `P` dumps the
packed screen as 8-bit pixels for the screenshot.
**17:0x, 2026-10-22: the question-mark disk.** The 8-bit dump of the packed screen shows the
Macintosh "no boot disk" screen as Apple drew it: the 50% gray desktop, the floppy icon with
the blinking "?" in the centre, the arrow pointer in the top-left corner - 640x480 at 8 bits
with the standard CLUT, the DAFB model, the ROM's own driver. M3's first bar ("the happy
Mac / ? icon on HDMI") is reached in the framebuffer; the HDMI output itself is Steve's to
confirm this evening (the scaler shows this very buffer 1:1 through the native 640x480
mode). Next: keyboard and mouse on the board, then M4's disk.

## M4: the disk (started 2026-10-22)

**The plan changed on 2026-10-22 (Steve: "can't we install from the core later?")**: no
bootable image made with QEMU. The Quadra 800 ROM boots from a SCSI CD-ROM, so the core
boots Apple's **System 7.5.3 install CD** (an `.iso`/`.toast` on the SD card) as a CD-ROM
target, Apple HD SC Setup / Drive Setup on that CD formats a **blank image file** (a
zero-filled file of the wanted size, `mkfile 500m disk.img` on a Mac or `dd`) as the SCSI
hard disk, and the installer puts the system on it. Both targets are therefore built at
once, and QEMU is not needed at all. A ready-made bootable image (the emaculation /
QEMU q800 ones) works as the disk image too, as long as it has an Apple partition map and
driver.

**What was built (2026-10-22, benches pass, Vivado elaboration OK, first build running):**

- `CORE/vhdl/mac_scsi.vhd`: two SCSI targets on a byte-level bus to the 53C96 model - the
  hard disk (ID 0, IDE unit 0) and the CD-ROM (ID 3, IDE unit 1). It is also the **ATA host
  of Megamiga's IDE board** (`ide_board.vhd` + `ide_engine.vhd`, now driven by this block
  instead of the CPU's $50020000 window): READ(6/10/12) and WRITE(6/10/12) become READ/WRITE
  SECTORS in LBA mode, up to 256 sectors per ATA command, the sector engine streams the SD
  blocks, the data register's words go to the 53C96 FIFO byte by byte (D15..D8 first: the
  board hands sector byte 0 on the upper byte). Commands after QEMU's `scsi-disk.c` with the
  q800 quirks: TEST UNIT READY, REQUEST SENSE, INQUIRY (` SEAGATE ST225N` / `MATSHITA CD-ROM
  CR-8005`, the strings QEMU's q800 uses because Apple's tools know those drives), MODE SENSE
  6/10 (pages 1, 4, 8, $30 `APPLE COMPUTER, INC`, 0; CD: 1, $E, $2A, $30; $3F; block
  descriptor), MODE SELECT 6/10 (the block descriptor switches the CD between 2048 and 512-byte
  blocks, as Apple's CD driver does), READ CAPACITY, READ TOC (one data track), VERIFY/SEEK/
  START STOP/PREVENT ALLOW/RESERVE/RELEASE/FORMAT/REZERO/SEND DIAGNOSTIC/SYNCHRONIZE CACHE as
  no-ops, CHECK CONDITION + sense for the rest (invalid opcode, LBA out of range, write
  protected on the CD, medium error from the board, hardware error after a 2.4 s ATA timeout).
  LUNs other than 0: INQUIRY type $7F. The target enters the data phase only when the board
  has the first sector (or takes data), so an error goes straight to STATUS, and it polls the
  board's final status before it hands over the last word, so STATUS follows the last byte at
  once.
- `CORE/vhdl/mac_esp.vhd` rewritten as an initiator: SELECT with/without ATN (and "stop"),
  the message and command bytes out of the FIFO (or through the PDMA window, as the ROM does
  with TC = 1 + CDB length and CMD $C2), TRANSFER INFORMATION with the counter (STATUS.TC, bus
  service when the target changes the phase, or when the counter is spent and the FIFO drained
  - after a 63-clock grace so the status register already shows the new phase), PAD, ICCS
  (status + message byte into the FIFO, FC), MESSAGE ACCEPTED (DC, FIFO cleared), ILLEGAL for
  an initiator command without a target, bus reset drops the target. PDMA accesses are 16-bit
  (two bytes, the first on D15..D8) or 8-bit; one the FIFO cannot serve yet gets wait states
  (`wait_o`, mac_io holds the bus cycle, 74 ms timeout) - the real Quadra holds the bus until
  DRQ too. DRQ as in QEMU (2 bytes free / 2 bytes there, DMA commands only). Found by the
  bench: a byte the host pushes and the target takes in the same clock is not in the FIFO
  array yet - the target may only take bytes that were there before.
- `mega65.vhd`: QNICE device `C_DEV_MAC_SCSI` ($0109): per unit flags (present, CD-ROM,
  write-protected) and the image's sectors, through `cdc_stable` into the core clock; the
  IDE board answers `C_DEV_MAC_IDE1` ($010A) too, the "CD:" line's device.
- Firmware: `" Disk:%s"` / `" CD:%s"` menu lines (manual loads 1 and 2; OPTM_SIZE 20, menu
  heap 512, the settings file gets a new signature); `DISK_PREP` mounts the image: extent map
  (`FAT32$FILE_MAP`, up to 511 extents) into window 1 of the IDE device, engine registers
  (sectors, cluster base, shift, mode = file + slot), the board's present bits, the SCSI
  words, the handle moved to EOF so the Shell streams nothing (Megamiga's trick), then the
  Macintosh is reset so its ROM scans the bus again. Errors: not a whole number of sectors,
  too fragmented, FAT error.
- At start (`PREP_START`) the firmware mounts `/megamac/disk.img` and `/megamac/cd.iso` from
  the card of the settings file when they exist (`DISK_AUTO`: `f32_fopen` + `DISK_PREP`), so a
  prepared card boots without the menu; the menu lines replace them.
- Bench `CORE/sim/mac/tb_scsi.vhd`: a stand-in for the IDE board (task file, READ/WRITE
  SECTORS with a per-sector pattern, BSY between sectors, ERR above sector $FFFF) and the
  host's register sequences: empty ID, TUR, INQUIRY x2, READ CAPACITY x2, READ(10) 2 blocks,
  READ(6) on the CD (2048 -> 4 ATA sectors), WRITE(10), WRITE on the CD (DATA PROTECT), bad
  opcode + REQUEST SENSE (then NO SENSE), out of range, MODE SENSE(6) $3F / (10) $2A, MODE
  SELECT to 512-byte blocks and the capacity/read after it, READ TOC, a medium error, the
  non-DMA (FIFO) selection, a bus reset mid-command. `run.sh` runs all six benches.

**First build on the board (M4-scsi, 2026-10-22 17:20, WNS +0.189 first pass).** Without
images the ROM's boot scan is as before: IDs 6..0 selected, all disconnect. A serial command
`D` announces unit 0 (4096 sectors, no image behind it) and shows the ROM's real dialogue
(disassembly at `$408D1930`, the SCSI Manager's select): BUS ID, FLUSH, TC = 1, CMD `$C1` =
DMA SELECT WITHOUT ATN, then a loop on VIA2's IFR (the SCSI DRQ bit) and STATUS.INT with a
timeout: **DRQ means "selected"** (the chip asks for the command byte it was promised), an
interrupt with DC means nobody there. The command itself comes later (`$408D19E4`, SCSICmd):
TC = 1, CMD `$90` (DMA TRANSFER INFORMATION), the first CDB bytes **into the FIFO register**,
a wait until the FIFO is empty while the phase is still COMMAND, the LAST byte through the
PDMA window (the one DMA byte), then the phase is checked. So in the Quadra's PDMA glue, FIFO
writes are command bytes too and TC only counts the PDMA bytes - which is how the model
already moved them. What it missed: with the first build the ROM then sat in a STATUS.INT
poll (`$40899704`); the model kept the selection open waiting for the rest of the CDB, while
the real chip, when the target asks for a byte the initiator does not have (FIFO empty,
counter spent), stops with INTR BS, SEQ 3 (2 in the message phase). Added (benches pass),
second build running. Also added: 32-bit include/exclude filters in `mac_trace.vhd` (words
13/14, 15..18) and the serial commands `f`/`x` + 16 hex digits, because the ROM's status
poll floods the 1024-entry ring and a 16-bit filter cannot separate the SCSI registers.

**Second build (M4-sel3, 2026-10-22 18:10, re-roll 2, WNS +0.070) and the first command
on the board.** With the selection-stop rule the ROM gets past its probe. The next hang was
mine: the firmware's trace watch was spinning instead of serving the disk, so the target timed
out (HARDWARE ERROR) - once the zero-sector ATA server ran inside the spin, the **whole first
command went through**: SELECT ID 0, READ(6) of block 0 (the ROM pushes the first five CDB
bytes into the FIFO register and the sixth through the PDMA window), the data in 32 chunks of
16 bytes - TC = 16, CMD `$90`, wait for STATUS.TC, check VIA2's IFR bit and FIFO count 16,
four MOVE.L from the PDMA window **at `$50F50100`** (the slice repeats every 256 KB; the ROM
reads from the second copy, writes to the first), wait for BS - then FLUSH, ICCS, status 0
+ message 0 from the FIFO, MESSAGE ACCEPTED, DC. Steve saw the question-mark screen on HDMI
at the same time (the first photo of the core's video, 19:00). The hang after it: the ROM
selected ID 6, got the disconnect, and went on as if selected: its SCSISelect returns at once
when **VIA2's IFR shows the DRQ flag**, and the flag was left over from the data transfer -
the ROM never clears it. QEMU's VIA2 (`mac_via.c`, `via2_irq_request`) sets and clears IFR
bits 0 (DRQ) and 3 (IRQ) with the level of the lines, so `mac_io.vhd` does the same now (the
6522 no longer sees those lines; an IER shadow feeds bit 7 and the interrupt). Also found:
FIFO register writes into a full FIFO ran the count past 16 (dropped now, as QEMU does), the
mouse axes were backwards (mouSTer in Amiga mode on port 1; MEGA65 mode is not read), and
`Ticks` does advance (60/s, checked over 83 s). Firmware bench tools from this session:
serial `D` (announce unit 0, 4096 sectors), `d` (print the SCSI words, IDE_CTRL, the trace's
write pointer/flags/watch), `f`/`x` + 16 hex digits (include/exclude filter), `w` + 12 hex
digits (an address and a data word), `W` (reset the Macintosh and spin on the watch while
serving the disk: the ring freezes at the first such access, so a flooding loop no longer
hides what led into it - the main loop is too slow for that). Third build running.

**Third build (M4-via2, 2026-10-23 03:12; the first pass's router ground for 3 h on a
congested placement and was stopped, a re-roll with ExtraPostPlacementOpt closed at WNS +0.031
/ WHS +0.049 after 279 min).** With VIA2's SCSI flags following the lines the ROM does what a
Quadra with an unbootable disk does: scan 6..0, select ID 0, READ(6) block 0 (512 bytes through
the PDMA window), GOOD, MESSAGE ACCEPTED, then the scan again - for ever, behind the
question-mark floppy, waiting for a bootable device. **The SCSI path is proven end to end on
the board** (with the firmware's zero-sector server; the sector engine behind a real image is
the next test, which needs an image on the SD card). Steve confirmed the mouse (mouSTer, Amiga
mode, port 1) moves the right way now. The firmware patcher prefers a re-roll's checkpoint
(`mega65_<b>_reroll.dcp`): the first pass's own routed checkpoint is the one that missed
timing. Build time: the re-roll ladder tries new placements before the slow route-only
directives now; a bad placement can still cost hours in the first pass's router - the next
thing to try is stopping a first pass whose router reports a congestion warning and
re-placing at once.

**M4 reached, 2026-10-23 ~20:50: Mac OS 7.5.3 boots from the CD image.** Steve put a blank
500 MB `disk.img` and the System 7.5.3 install CD as `cd.iso` on the card; the firmware
mounted both at start (unit 0: 1,024,000 sectors; unit 1: 522,248 sectors, CD-ROM). The ROM
read block 0 of the blank disk (no driver descriptor, as expected), found the CD bootable,
loaded its driver (code running from `$800BFxxx` reads the PDMA window directly) and the
screenshot over serial shows the Finder with the CD's window open: "System 7.5 Version 7.5.3",
176.9 MB, the six folders. The sector engine streams the real image, the CD target answers
Apple's driver, and the screen is the 1-bit Finder through the pixel expander. Next: Steve
runs Apple HD SC Setup / Drive Setup from the CD on `disk.img`, installs the system, boots
from the disk - the M5 path begins.

**The disk formats (2026-10-24, builds M4-asc3 / M4-nodma / M4-wrst, all 2022.2 incremental,
15-30 min each).** Apple HD SC Setup 7.3.5 from the CD on `disk.img`, what it took:

- ASC: the register window is at `$800` of the slice (bits 12..6 = `0100000`), the registers
  are bytes, the FIFO status at `$804` reads `$0F` (both FIFOs empty). HD SC Setup's first
  beep hung the Mac in the Sound Manager before that (the mouse "froze" at "Waiting for
  confirmation of Initialize").
- 53C96: bus service after a non-DMA data-out TRANSFER INFORMATION (QEMU's
  `esp_nodma_ti_dataout`): HD SC Setup writes a block as 32 x 16 FIFO bytes + TI and waits for
  that interrupt after each; the partition map's first write hung without it.
- The format and the verify passed, "Updating driver" failed with "Unable to write to the
  disk" and the cursor stood still. Traces: the CPU was in the alert's event loop, the ADB bus
  polled (the ROM polls the last active device itself with an explicit Talk 0 after every
  reply - that is its design, `408B2C82`, not an error), the mouse's data reached the ROM,
  but no cursor update - the trace records low-memory writes only up to `$3FF`, so where the
  data stops is unknown; the trace window is `$0000-$0FFF` now (MTemp `$828`, RawMouse
  `$82C`, Mouse `$830`, CrsrNew `$8CE`). The write failure: after a WRITE's last byte the
  target stayed in DATA OUT while the board put the sector on the card (tens of ms), and a
  target still in DATA OUT after all its data is one that wants more to the SCSI Manager.
  Now the phase is STATUS at once and the status byte follows when the board is done (the
  READ path pre-polls the board before its last word for the same reason). Bench: the ATA
  stand-in is BSY 3000 clocks after the last written sector, red before / green after.
  **On the board: Initialize completes, the volume mounts (named "System7"), the mouse stays
  alive** - the freeze was a consequence of the failed write, not a second bug.
- The volume was 18.6 MB on a 500 MB image: the disk's INQUIRY said ` SEAGATE ST225N` (QEMU's
  string), Apple's 20 MB HD20SC drive, which HD SC Setup knows from its table of Apple drives
  and sizes from there, not from READ CAPACITY. A made-up name (`MEGAMAC SD DISK`) got
  "Unable to locate a suitable drive connected to the SCSI port": HD SC Setup 7.3.5 accepts
  only the 44 drives of its `drvs` resource (112-byte records: INQUIRY vendor + product, the
  compare length, flags, a block count - 0 = ask the drive - and mode-select parameters; read
  out of the install CD with `machfs` + `macresources`, the known "patched HD SC Setup" makes
  the last entry `x` match everything). The disk is `CONNER  CFA540S` now (Apple's 540 MB
  OEM drive, 15 characters compared, block count 0); the CD keeps QEMU's MATSHITA CR-8005
  for the Apple CD-ROM driver. Still refused: HD SC Setup's drive-selection routine (CODE 1
  `$2086..$2376`, capstone on the CD's copy) runs, for every table entry with bit 7 of its
  flags (all but the oldest drives - the ST225N skips everything): MODE SENSE(6) page `$30`,
  34 bytes, and a 19-byte compare of `APPLE COMPUTER, INC` at byte 14 of the reply = right
  behind the 4-byte header, i.e. the page must come **without a block descriptor** (QEMU
  omits it for the Apple page too; ours had one, so the string sat at byte 22); then MODE
  SENSE(6) page 3 (format device), 32 bytes, bytes 22..23 = sectors per track pick the
  interleave, and a failing page 3 ends the search (the target did not serve page 3); then
  READ CAPACITY. The one-byte resource `wfwr` 67 (0 on the CD) skips the Apple check when
  set - the "patched HD SC Setup" switch. The target now serves page 3 (in `$3F` too) and
  never a descriptor before page `$30`. **Build M4-page3 (2026-10-24, WNS +0.007): HD SC
  Setup accepts the drive and Initialize gives a 497.8 MB volume** - the whole image.
- **System 7.5.3 installed onto the disk from the CD (Easy Install, 2026-10-24):** the
  installer's "Preparing" phase reads the CD a block at a time (hundreds of READ(10) of 1-2
  blocks), slow but steady; the copy went through, "Installation was successful", the
  Startup Disk control panel took System7. Drive Setup 1.0 is not usable here (above).
- **Booting from the disk hung at "starting up"** (the happy Mac, then nothing): the disk's
  own driver (Apple's Driver 4.3 that HD SC Setup wrote, code at `$800A4xxx`) does INQUIRY,
  MODE SENSE `$30`, then a MODE SELECT with 8 FIFO bytes (empty header + vendor page `$31`)
  and a non-DMA TI, and then SET ATN (`$1A`) for ever, polling the status register for a
  MESSAGE OUT phase. The trace (watch on the first `$1A` + `W`, include filter on the FIFO
  and command registers only, so the poll loop does not flood the ring) showed the whole
  dialogue. Cause in `mac_esp.vhd`: the empty-FIFO bus service of a non-DMA data out was
  raised in the clock the last byte went out (`tx_stb` is a signal; the "no strobe this
  clock" test saw its old value), before the target switched to STATUS, so the driver read
  DATA OUT with the interrupt and took it for a phase mismatch. The chip raises that
  interrupt on the target's NEXT REQUEST: another byte in the same phase (HD SC Setup's
  16-byte chunks) or the new phase. Bench: the driver's sequence, STATUS in the status
  register at the interrupt (red/green). ATN itself is still ignored by the target (no
  MESSAGE OUT after a status, no ABORT message) - noted for later.
- **Still "Starting up" (build M4-nodma2, 2026-10-24):** the CPU in the Device Manager's
  synchronous wait loop (it calls the ROM's cursor routine between polls), nothing on the
  bus but the ADB and VBL interrupts - the same loop, at the same offset to its variable,
  that Eric's Solitaire sat in. A trace with the include filter on the SCC and ASC regions
  only (`f50F04000FFFB4000`, armed right after the Mac reset - a reset clears the filters)
  held nothing but SCC channel B accesses: the LocalTalk driver (`ltlk` 0 of the System
  file, found by matching the trace's PC distances against the eight `ltlk` resources, read
  with capstone) initialises the chip over and over - WR15 $88/$08, RR1, WR3 $DD (Rx 8 bits,
  hunt, Rx enable), drain the Rx data, error reset, reset ext/status - and in its send path
  tests RR0 bit 4 (SYNC/HUNT) before the first frame: 1 = hunting = the line is idle. The
  stub answered $04 to every read, so the line was "busy" for ever and AppleTalk never came
  up. (The CD's stripped System has no Chooser to turn AppleTalk off, and a fresh PRAM has it
  on.) `mac_scc.vhd`: the Z8530 after QEMU's escc.c plus the SDLC status bits - WR0..15 per
  channel with the pointer, WR2/WR9 shared, RR0 with TBE/DCD/SYNC/CTS = 1 and the Tx
  underrun/EOM latch, RR1 all sent, RR2 modified vector (VIS, status high/low), RR3 pending
  bits, RR10/12/13/15; the transmitter takes a byte at once and is busy one LocalTalk byte
  time; Tx and ext/status (EOM) interrupts per channel, MIE, the reset commands and the
  channel/hardware resets; `irq_o` on level 4 in `mac_io`'s glue (both modes). Bench
  `tb_scc.vhd`: the driver's init and transmit sequences, the interrupt machinery, the
  resets (33 checks). The serial `D` stand-in now switches the engine off and keeps the CD
  on the board: the way to boot the CD while the disk holds a system.
- **Build M4-scc (2026-10-24 ~18:00, WNS +0.370): the Mac boots from the installed disk** -
  "Starting up" completes, the Finder rebuilds the desktop file of the new volume and comes
  up from System7 (473 MB free, the CD as the second volume, the clock in the menu bar).
  Format, install and boot from the installed system all happen on the core: M4's goal.
  Still open from this round: the SCSI target ignores ATN after a status, the menu overlay
  is drawn too large in the 720p mode (PRAM persistence: done below).
- **Sound (2026-10-24 evening):** with AppleTalk out of the way Eric's Solitaire opens and
  stops at its first sound, and the Sound control panel stops at a click on an alert sound,
  both in the Device Manager's synchronous wait - and a trace on the ASC region recorded NOT
  ONE access to the chip. VIA2's IER reads $3F = CB1, the ASC's interrupt, enabled: the
  Sound Manager set the chip up at boot and, asked to play, waits for the chip's next
  interrupt before it streams (a real EASC in FIFO mode interrupts all the time while idle;
  QEMU's asc.c grew an "idle keep-alive" for exactly this). The stub never interrupted.
  `mac_asc.vhd`: the EASC after QEMU's asc.c - two 1 KB FIFOs (A = left, B = right) in
  block RAM, FIFO mode with the half-empty (if the EASC's INTCTRL at $F09/$F29 allows),
  full and empty status bits and interrupts, the keep-alive (both FIFOs empty for 1024
  sample times: all four bits, interrupt), FIFOIRQ read clears, MODE change / FIFOMODE
  bit 7 reset, VOLUME bits 7..5, the wavetable mode (four voices, 9.15 phases written back
  to the registers - the ROM's chime), 22257 Hz from the 28.375 MHz clock, 8-bit unsigned
  samples scaled into the core's 16-bit audio outputs (main.vhd -> the framework's audio
  CDC); a word write into a FIFO pushes two bytes over two clocks (busy_o), a window read
  takes three. The interrupt is a level on VIA2's CB1 (IFR bit 4 follows it, like the SCSI
  lines; IER bit 4 gates it). mac_io: S_ASC_WAIT until the model answers. Bench
  `tb_asc.vhd` (31 checks, among them the Sound Manager's feeder loop as traced: status
  read, a byte into each FIFO, again, until FIFO B shows full without half = `$08` in
  bits 3..2). First build (M4-asc, WNS +0.073): a stuck tone and a hung alert - every ASC
  register read 0 on the board (VERSION too: the Sound Manager took the chip for the old
  ASC) because the access sat in mac_io's one-clock chain, whose common tail acknowledges
  in the strobe clock; dispatched next to the VIA/ESP waits now. **Build M4-asc2 (WNS
  +0.014, 2026-10-24 late): the startup chime, the alert beep and the Sound control panel's
  alert sounds play (heard on the analog output; HDMI carries the same stream), and Eric's
  Ultimate Solitaire Sample runs with its sounds**
  (its first sound was the original stall). Measured on the board: the status register is
  read 22 times a second in the idle Finder = the keep-alive, as designed, no storm.
- **Open: the pointer froze once** (build M4-asc2, the first boot after the bitstream load =
  fresh PRAM): the ADB replies carried real deltas and the button worked, the cursor task
  ran (CrsrNew set and cleared), the cursor stayed at the top-left where the ROM puts it;
  the position globals cannot be read from the trace (low memory sits in the 040's
  copy-back cache, only line evictions show). A plain reset of the Mac (PRAM kept) booted
  with a working pointer through the same alert and beep. This morning's freeze during HD
  SC Setup's alert looked the same. Cause unknown; candidates: the ROM's longer ADB init
  with fresh PRAM against the ADB model's autopoll, something pinning the cursor
  (CrsrPin/MouseMask), the Sound Manager's level-2 handler timing. Next time it happens:
  the ADB command stream (Listen 3 / bus reset?) with the SR filter, and PRAM persistence
  first, which removes the fresh-PRAM boot from daily use.
  **Third freeze (2026-10-25, Steve: in the Chooser after clicking AppleShare), examined
  live on the board:** the Mac is alive - the menu bar clock advances, the Finder draws,
  the ASC keep-alive interrupts are serviced 22 times a second (VIA2 IFR read `$D0`, `$90`
  written back), the LocalTalk lookup ran and ended normally, and the mouse's ADB replies
  carry real deltas while the pointer stays put. But in three seconds of recording the ROM
  made NOT ONE access to the video registers (`$F98xxxxx`), only frame-buffer writes:
  the slot VBL interrupt, which drives the cursor task on a Quadra (the built-in video is
  a slot device; the 60 Hz VIA1 VBL moves nothing), is no longer serviced. VIA2's IER
  reads `$9A` - CA1 (the slot line) still enabled - and IFR never shows bit 1. So the
  video's VBL is either masked (INTR MASK, the driver's SetInterrupt) or asserted without
  the VIA ever seeing another edge: the VIA model's CA1 is edge-triggered (QEMU's
  mos6522 too), the ROM's slot handler reads ORA (which clears the flag) before the card
  is acknowledged, and an edge lost in that window is permanent. Two changes, build
  M4-slot: the slot line is a LEVEL in VIA2's IFR read and the level-2 request (like the
  SCSI and ASC lines, `mac_io.vhd`), and a debug word (`main.vhd` `dbg_o` -> trace status
  word 11, the firmware's `d` prints it after the flags: 9..7 INTR STATUS, 6..4 INTR MASK,
  3 VIA2 irq, 2 IER CA1, 1 the slot line, 0 level 2) tells masked from lost next time.
  Build M4-slot (WNS +0.189, 2026-10-25): boots, `d` shows `0044` in the running Finder
  (mask on, CA1 enabled, nothing pending); whether the freeze is gone only time tells.
  The same build seeds the clock right (E702E432 against E702E425 expected) and shows
  black instead of the checkerboard while the ROM loads.
  Drive Setup 1.0.x refuses
  the Quadra 800 outright ("cannot be launched on this computer"): it supports only the
  630/660AV/840AV, PowerBooks and Power Macs; Drive Setup 1.3+ (7.6/8) would run.
- **PRAM persistence (2026-10-25):** the 256 PRAM bytes and the clock survive a bitstream
  load. `mac_rtc.vhd` grew a host port in the core clock (read/write a byte, set the
  seconds, clear a dirty flag; the flag rises on every PRAM write the Mac makes, classic or
  extended, not on the seconds). `mac_pram_bridge.vhd` is the firmware's window
  (`C_DEV_MAC_PRAM` 0x010B, window 0: word 0 command = operation << 8 | address, busy
  bit; 1 the byte; 2 dirty; 3/4 the seconds; 5..9 the MEGA65 clock vector `main_rtc_i`
  for the log): a request crosses as a toggle and comes back as one, the registers stay
  put meanwhile. Operation 4 seeds the Mac seconds from the MEGA65's battery clock
  (BCD, local time) in hardware: a year loop from 1904 (leap every 4th year, right until
  2100), the months, the day, then days x 86400 + h x 3600 + m x 60 + s; nothing when the
  framework's clock is not valid. Firmware: `PRAM_LOAD` in `PREP_START` reads
  `/megamac/pram.bin` from the home card into the chip (a missing or short file is
  logged, the rest stays), clears dirty and seeds the clock (one serial line with the
  MEGA65 clock and the Mac seconds); `PRAM_STEP` from `HANDLE_CORE_IO` arms a timer
  on dirty (and clears it, so every further write re-arms) and one second
  (`PRAM_QUIET` 763 ticks of `IO$CYC_MID`) after the last write `PRAM_SAVE` writes the
  256 bytes (the file created with Johan's write layer - `f32_cd` to `/megamac`,
  `FAT32$W_CREATE`/`W_FDH`/`W_SETSIZE` - when it is missing) and flushes: no handle
  stays dirty across a return to the main loop. The Mac's own clock set in Date & Time is
  not kept (the seconds are not PRAM); the MEGA65's clock is the source at every start.
  Benches: `tb_rtc.vhd` (the host port, dirty rules), `tb_pram.vhd` (the QNICE protocol,
  the seed against Python's `datetime` for 2026-10-25, a leap day, the day after one,
  2000-01-01). **On the board (build M4-pram, WNS +0.069):** load and save work; the
  framework's clock vector is NOT what its comment suggests - bits 7..0 are the seconds
  (15..8 minutes, 23..16 hours, 31..24 day, 39..32 month, 47..40 year, 55..48 weekday,
  63..56 $40), one byte lower than assumed, so the first seed was off (fixed, bench
  layout corrected). And "PRAM: saved" came every second for the whole System boot: the
  Mac writes PRAM bytes with their OLD values then (traced: `$35 $55` unprotect, `$38
  $2C $CC` = byte $0B := $CC, `$35 $D5` protect; plus reads `$B8..$BB`), so the dirty
  flag was honest and the file writes redundant - the firmware keeps a copy of the 256
  bytes (`PRAM_COPY`) and writes the file only when a byte differs (the changed bytes go
  to the log as `aa:vv`). Serial `p` prints the window words 0..9, armed, mark, tick.
- **27 MB "System Software" (2026-10-25):** not memory in use - the Memory control panel had
  32-Bit Addressing OFF (a fresh PRAM's default here), and in 24-bit mode the Mac can use only
  the first 8 MB; About This Macintosh shows the rest as System Software. Switched on (it is
  PRAM, so it now persists) the system takes 2,251K and 30,456K are free - and the ROM's
  page-table MMU setup for 32-bit mode runs fine on the island.
- **60 MB RAM (`ram60`, 2026-10-25):** the Quadra 800 ROM sizes RAM per bank, each in its own
  fixed 64 MB probe window (bank n at n x 64 MB: the reset value of its base register),
  accepts only 4/8/16/32/64 MB per bank (any other size spins for ever at `408A022A`,
  before the chime), probes top-down in 4 MB steps for the first address that holds a
  write, then up for its alias, and afterwards writes every bank's base = the sum of the
  sizes before it, so RAM is contiguous from 0, and its bank list at total - $5C. A flat
  63 MB window therefore hangs, 64 MB would need the ROM's megabyte elsewhere; done
  instead: four banks on the 64 MB SDRAM behind the ROM's MB, 32 + 16 + 8 + 4 = 60 MB.
  Two ROM paths exist (subagent analysis from the disassembly, `history` of this entry):
  with no machine-ID register the ROM probes the hardware and lands in the MEMC family of
  the Quadra 700/900/950 (controller at `$5000E000`, one bit per register); with the ID
  `$A55A2BAD` (ours) it takes the ProductInfo table keyed by the ID's low word and VIA1
  PA bits 6,4,2,1 (`$12` = Quadra 800, as mac_io forces them) = decoder kind 13, the
  djMEMC at `$50F0E000`: `$004 + 4n` = the base of bank n in 4 MB units (low byte;
  `$100 + $10 n` before sizing), `$02C` the top, ten windows ($00000000 .. $1C000000
  and $20000000/$24000000), read-modify-written after sizing. The first attempt modelled
  the MEMC path (the sizing passed, then the ROM wrote its bank list at $03BFFFA4 where
  the core still had nothing, and died in the address-line test with the chimes of death
  and a black screen - a RAM failure before the video init). `mac_rammap.v`
  (combinational) turns a CPU address into hit + the SDRAM 4 MB unit from the four base
  bytes mac_io.vhd keeps (its djMEMC stub: 64 long registers, read back as written,
  reset = the windows); the island (fp port, bases synchronised into the CPU clock) and
  mac_bus (16-bit port) both use it. Bench `tb_rammap.v` (iverilog): the probe sequence
  in the windows, the unused windows, the packed layout. Also from the analysis: XPRAM
  `$AF` = RAM disk size in 1/256 of RAM (the ROM carves it at boot), `$8A` bit 0 =
  32-bit addressing. The HDMI output stays on the black classic path until the CPU's
  first write into the board memory after a reset (`mac_dafb.vhd` `vram_seen`, under
  the i_dafb false path - a register in main.vhd for it failed timing by 7.8 ns): the
  frame buffer held random HyperRAM content between the ROM's video init and its screen
  clear - **a misunderstanding**: the "white noise at start" Steve reported was the SOUND,
  not the picture (the gate is harmless and stays). Serial: the trace filters survive a
  Mac reset now (`TRF_RESTORE`), `m` dumps the 256 PRAM bytes.
- **The boot chime (`M4-xa`, 2026-10-25): white noise instead of the chime.** The ROM's
  sound player (`408BD2CE`) reads the 'snd ' resource header: the chime is a COMPRESSED
  sound (cmpSH, compression 6 = CD-XA ADPCM); for an EASC (VERSION `$Bx`) it writes the
  rate to `$F04/$F24` (`$812F` = 22254 Hz), FIFOCTRL `$F08/$F28` = `$82` and reads it back:
  equal = the chip decompresses, each byte once; not equal = the fallback, each byte two or
  three times by the sample rate. Our chip never stored `$F08` (only `$F09` INTCTRL via the
  odd lane), the readback gave 0, the ROM took the fallback and fed the compressed bytes
  three times each (`D0 D0 D0 FE FE FE EF EF EF 2B 2B 2B A1 ...` in the trace) as raw
  samples: noise. The Sound Manager's sounds are raw PCM, which is why alerts worked.
  mac_asc.vhd now keeps all 32 extended registers per FIFO (read back as written) and
  decodes CD-XA BRR like QEMU's `generate_fifo`: a flags byte (shift in bits 3..0, filter
  pair in 7..4, the four pairs from `$F10..$F17`: the ROM writes `00 00 00 3C CC 73 C9
  62`), then 14 bytes = 28 nibbles, low first; sample = (nibble << 12 >> shift) +
  ((last0 * f0 + last1 * f1 + 32) >> 6), clamped, played as its high byte (/256 towards
  zero, as the C does). The sampler takes two FIFO bytes in one sample time at a packet
  start (steps 3/4). Bench `tb_asc.vhd`: the ROM's feeder pattern (poll until B half
  empty, a byte into A and B, three times) and two CD-XA packets against values computed
  with QEMU's arithmetic in Python. Whether the chime also needs the rate register (we
  sample at a fixed 22257 Hz; the chime is 22254 Hz) is moot. The first build with the
  decoder crashed Vivado (a segfault in "Cross Boundary and Area Optimization"); a
  standalone synthesis of the model (`CORE/synth_asc.tcl`, minutes) showed why the ASC
  was expensive all along: its two 1 KB RAMs as an array in the process synthesised to
  14,700 LUTs of registers and multiplexers (10 % of the chip, since M4-asc), never block
  RAM. They are M2M's `tdp_ram` now (port A the host's writes and readback, port B the
  sampler's), the write port driven from the access itself so a byte is in the RAM in the
  clock the FIFO count says so (a registered write let the decoder read a flags byte one
  clock before it was there - caught by the bench). Block RAM starts at 0, not `$80`: the
  wavetable bench clears the voices it does not use. **A resource audit with the same
  tool** (`synth_io.tcl -hierarchical`, `synth_dafb.tcl`, `synth_rtc.tcl`): the I/O
  slice was 16,035 LUTs, of which the RTC/PRAM chip 7,757 (its 256 PRAM bytes as
  registers, a 256-way multiplexer per read path), the SCSI targets 2,703 (a 256-byte
  buffer), the ASC 2,516 after the fix; the DAFB is cheap (1,110 LUTs: Vivado prunes
  the registers the ROM never writes). `mac_rtc.vhd`'s PRAM is a tdp_ram too now
  (`M4-pramram`): port A the serial protocol (a read takes two clocks, `p_rd`), port
  B the firmware's host port (the bridge's address is stable while a request is
  pending, so the read is already there at the request; a write is one clock later). **Build M4-xa on the board (WNS
  +0.181, 94.6k -> 83.3k LUTs): the chime plays** (Steve, 2026-10-25). Open: on the first
  boot after the bitstream load it played a few times with a screen flicker, once on a
  plain reset; a counter watch over a second bitstream load saw the Mac started exactly
  once, but it sampled too late. **Solved (firmware, 2026-10-25):** the Mac started three
  times at power-up - after the ROM load, and PREP_START's two start-up mounts (disk, CD)
  each end in a Mac reset so the ROM re-scans SCSI. Holding the whole core in reset across
  the mounts (M2M$CSR_RESET) stalled the firmware: the mounts' accesses to the IDE board
  wait for the core's acknowledge. PREP_START now holds the Macintosh alone through the
  ROM loader's request register (`CRTROM_CSR_ST_LDNG` = mega65.vhd's `main_rom_hold`;
  `MAC_HOLD`/`MAC_RELEASE`, `MAC_RESET` is a no-op meanwhile) and releases it once the
  mounts are done: one chime, one video init (Steve confirmed).
- **Display modes (M5 `video`, started 2026-10-25):** a ROM analysis (subagent, from the
  disassembly; notes in the scratchpad's `ramsize/dafb/`) of the DAFB driver, which decides
  the design: (1) the ROM's driver offers ONE resolution per monitor type it senses on the
  DAFB's sense lines ($1C; raw code = the lines tied to ground, or for code 7 the extended
  code from three drive/read rounds) and changes only the depth at run time - no
  multiple-scan codes, no cscSwitchMode: VGA (7/$17) 640x480 60 Hz, 16-inch (7/$2D)
  832x624, 19-inch (7/$3A) 1024x768, 21-inch (code 0) 1152x870, 12-inch RGB (2) 512x384,
  Hi-Res (6) 640x480 66.7 Hz; SVGA 800x600 only as VGA's alternate sResource, which the
  init leaves disabled. So the monitor is a core menu setting (`Monitor:` submenu, radio
  group `OPTM_G_MON` 9, items 18..23, `C_MENU_MON_*`; one setting at the Mac's restart);
  mac_dafb answers the sense with QEMU's macfb_sense_read for (code, ext) = VGA (7,5),
  16-inch (7,3), 19-inch (7,6), 21-inch 0, 12-inch 2, Hi-Res 6 (the ext values found by
  brute force against the ROM's procedure). (2) The registers, generically: VADDR1 $00 =
  base >> 9, VADDR2 $04 = (base >> 5) & $F (base = VRAM + minorBase: $1000 for 640x480,
  512x384, 1024x768; $80 for 1152x870 and the 1 MB 832x624; $E00 for the 2 MB ones; $A00
  for 1152x870 16-bit); CTRL1 $08 low word = the row stride in LONGWORDS (the same at
  every depth of a monitor: $100 = 1024 bytes at 640x480, $D0 = 832 at 832x624/800x600,
  $90/$120 = 576/1152 at 1152x870, $80/$100 = 512/1024 at 1024x768, x2 for 16 bit, x4 for
  32); CTRL2 $0C low byte = bits per horizontal counter unit (depends on the pixel clock,
  not a depth code); the depth comes from the RAMDAC command byte written through the
  indexed register $220 (index from $200): $80/$88/$90/$98/$9E/$9C for 1/2/4/8/16/32 bit at
  640x480 (bits 4..3 = log2 depth, bits 2..1 = 11 for 16, 10 for 32), $A0.., $C0.. on the
  others. (3) 16-bit ("Thousands") exists only when the driver's RAMDAC probe finds the
  AC842a: $200 = 0, $220 = 6, $200 = 1, $220 = 0, $200 = 0, read $220 & $F = 6 (index 1
  must read 0 for the simpler variant); QEMU ignores $220, hence no 16-bit there. (4) The
  VRAM probe writes signatures at +$7FFFC, +$FFFFC, +$17FFFC, +$1FFFFC and reads them
  back: 2 MB when all hold; with 2 MB the driver offers 16-bit at 1024x768 and 1152x870 and
  32-bit at 640x480/800x600/832x624 (none above), with 1 MB 16-bit up to 832x624 and
  32-bit only at 512x384. (5) The driver's VBL: $108 bit 2 must set at every blank, clear
  on a $10C write; $120, $1C and $220 read back. Pixel formats: 16-bit = 0RRRRRGG GGGBBBBB
  big-endian words, 32-bit = xRGB bytes.
  The implementation: `mac_bus.v` limits the CPU's VRAM window to 2 MB (the expander's
  shadow is above); `mac_dafb.vhd` decodes the mode generically (width/height from
  `mon_i`, stride from CTRL1, base from VADDR, depth from the RAMDAC command; the indexed
  $220 register file; the sense per monitor) and hands the scaler format `000011` (8 bpp
  palette) / `101100` (16 bpp 1:5:5:5, bytes swapped: the Mac's big-endian words through
  this VRAM path = the Amiga driver's R5G5B5PC + swap, Megamiga.card.asm) / `000110` (32
  bpp xRGB = the Amiga's A8R8G8B8); the scaler's format path is six bits wide now
  (`main.vhd`, `mega65.vhd`); `mac_vexp.vhd` takes the row stride and the screen size from
  the DAFB (a 13-step restoring divider finds the row of a write; the pass-through select
  drops once the memory acknowledged, or the memory took the write twice). 32-bit is
  implemented only so that no mode the control panel offers with 2 MB is dark (a depth
  is remembered in PRAM); 832x624 x 32 at 720p60 reads 125 MB/s from the HyperRAM, the
  one to watch. HDMI: 640x480/800x600/1024x768 native, the others scaled to the menu's
  mode. Benches: `tb_dafb` (the probe, the generic decode at 640x480 and 832x624, the
  sense of three monitors), `tb_vexp` (stride 832). Heap: OPTM_SIZE 30, MENU_HEAP_SIZE 672.
  **On the board (M4-video, 2026-10-25):** the Monitor submenu + a restart gives 1024x768
  (Monitors > Options shows "Display, 1024 x 768"; the 640x480 VGA entry offers 640x480
  60 Hz and 800x600 56 Hz there); the depth list is Black & White, 4, 16, 256, Thousands;
  256 Colors and Thousands right (the 16-bit byte order confirmed by the colour bar and a
  red desktop pattern). 4 and 16 colours showed the screen TWICE side by side: the ROM
  packs the 1/2/4-bit rows of 1024x768 at 512 bytes (1152x870 at 576, as the analysis
  said), the expander laid its 1024-byte shadow rows at that pitch, each row overwrote the
  right half of the one above and the scaler read two half rows per line - hidden at
  640x480 by the ROM's 1024-byte stride there. Fix (`e6f1b1b`, build M4-video2-R6 +0.181
  ns): the shadow rows at their own pitch, 1024 bytes or 2048 above 1024 pixels
  (`exp_pitch_o`; row x pitch from the divider's quotient), the scaler reads the shadow at
  that pitch below 8 bit, and a byte beyond the shadow row is not expanded; the width and
  height are latched when the ROM writes CTRL1/CTRL2 (a menu change no longer moves the
  picture before the restart). Steve, 2026-10-25: 4 and 16 colours at 1024x768 right (one
  picture, the 16-colour bar, the four greys). **Thousands was wrong all along** (the first
  photo had fooled me): the 16-bit words read out of the VRAM over the serial port (`P`,
  the words as the HyperRAM holds them) were right - white `$7FFF`, the standard grey
  desktop dither `$318C`/`$5294` - and the scaler decoded them in ITS order: ascal's
  "1555" is the pixel word little-endian (`GGGBBBBB 0RRRRRGG` in memory, the Amiga's
  R5G5B5PC) and its 32 bpp the bytes R, G, B, x; the "swap bytes" bit 5 of the Amiga
  driver's table was never implemented (`shift_opix` ignores format(5), Megamiga's
  framework path was five bits). A Mac grey 12 thus came out as (17, 1, 3) dark red, white
  as (31, 27, 31) pink - exactly the photos (the red "desktop pattern" was the grey one).
  Two fixes considered: the VRAM adapter storing 16-bit words and 32-bit longwords
  reversed (byte address xor 1 / xor 3, benched), or the scaler reading big-endian. Steve
  chose the latter (the VRAM then holds the Mac's words as written: dumps, a future
  blitter): M2M exception 22 `fb-bigendian`, format bit 5 in ascal's `shift_opix` (16 bpp =
  the word in memory order, 32 bpp = x, R, G, B); the DAFB sends `101100` / `100110`.
  Build M4-video3-R6 (+0.158 ns), Steve, 2026-10-25: Thousands at 1024x768 right (grey
  desktop, white windows, the Monitors bar a smooth spectrum), and Black & White too (the
  same packed 512-byte rows as 4 and 16 colours: it had shown the doubled screen before the
  pitch fix). So 1024x768 works at every depth, Steve went through all five.
  **832x624** (Steve, 2026-10-25): colours right at every depth, but the picture has no
  HDMI mode of its own and was scaled into the menu's mode (800x600 drops one pixel in 26,
  720p stretches 1.15x). 1280x1024 as a mode is out: 108 MHz pixel clock, the HDMI domain
  closes at 74.25 MHz (hence 1080p at 30 Hz), and 30 Hz is below a monitor's range. So M2M
  exception 23 `fb-1to1`: in zoom/crop (native) mode a framebuffer smaller than the HDMI
  mode, and not exactly half of it, is shown 1:1 in the middle (`digital_pipeline.vhd`
  output window = the framebuffer's size, centred); mega65.vhd maps 832x624 to 1024x768
  and 1152x870 to 1080p30 (`C_RTGV_832`/`C_RTGV_1152`). A 1280x1024-only monitor like
  Steve's Dell P1917S may refuse 1080p30; "Native resolution" off keeps the scaled picture.
  **512x384** (Steve, 2026-10-25): right, 2:1 in 1024x768, colours fine; the ROM senses the
  12-inch RGB code (Monitors > Options offers "512 x 384"). **640x480 66 Hz** (the Hi-Res
  sense code 6): loads and shows fine on the 640x480 HDMI mode (Steve, 2026-10-25).
  **Millions** at 640x480 (the 32-bit path, big-endian x, R, G, B through ascal's format bit
  5): right, the Monitors bar's red/green/blue/grey ramps smooth (Steve, 2026-10-25). Millions
  is the sixth row of the depth list, behind the scroll arrow. **800x600** (VGA's alternate
  timing, chosen in Monitors > Options as on the real machine): works, shown 1:1 on the
  800x600 HDMI mode (Steve, 2026-10-25) - needs a hint in the Monitor submenu and the docs.
  Build M4-video4-R6 (+0.199 ns, the 1:1 window): 832x624 shown pixel for pixel in the
  middle of 1024x768 with a border, crisp (Steve, 2026-10-25). Next: the HDMI menu gets a
  manual 1024x768 entry (the Dell's fallback for 1152x870) and the Monitor submenu a text
  line pointing to Monitors > Options for 800x600.
  **Millions at 832x624 breaks up** (Steve, 2026-10-25): garbled text, half-drawn windows -
  the predicted bandwidth wall: 125 MB/s of scan-out with the scaler winning the arbitration
  leaves the CPU almost no HyperRAM slot during an active line, its VRAM reads hit
  rtg_vram's watchdog ($FFFF instead of the pixel) and QuickDraw's read-modify-write draws
  garbage. Millions at 640x480 (74 MB/s) is fine; 800x600 (115 MB/s) untested, probably the
  same. Left as is and documented in the help page ("Millions is for 640x480"); the clean
  fix is a load-time ROM patch that drops the two table entries (the ROM checksums itself,
  to be checked first) - M5 or later. Thousands at 832x624 (62 MB/s) is fine.
  **Menu (build M4-video5-R6, +0.022 ns - a thin one, M4-video4 stays the HDL reference):**
  the HDMI submenu gets " 1024x768 60 Hz" (item 11, `C_MENU_HDMI_1024_60`, the fallback for
  1152x870 on a monitor without 1080p), the Monitor submenu the text line " 800x600: Mac
  Options" under the VGA entry (item 20, `OPTM_G_TEXT` = group 0, which the cursor skips -
  Steve: "how will other users know"), the help page is rewritten for M4/M5 (it still said
  M1), the README gets a Display section. OPTM_SIZE 32, demand 701, MENU_HEAP_SIZE 704,
  HEAP_SIZE 6464/19776; the settings file is reset once (menu signature). Steve, 2026-10-25:
  the entry works, the cursor skips the hint line. **1152x870 on the Dell P1917S** (Steve,
  2026-10-25): "input timing not supported" - 1080p30 refused, as feared, and the core's menu
  is on that signal too. Recovery without blind typing: load a bitstream with another menu
  layout (M4-video4), whose start resets the settings file and shows the notice in the
  menu's own HDMI mode before the Mac runs, Space, then the current build again (its start
  resets the unsigned file once more): Monitor back at VGA. On such a monitor: Native
  resolution off + HDMI 1024x768 before choosing 1152x870. Open: a safer behaviour, e.g. the
  core falling back to the menu's mode when a 1152x870 framebuffer meets a Native setting
  on a monitor that never showed 1080p (no EDID is read today). The fallback (Native off,
  HDMI 1024x768, 1152x870 scaled 0.89x) works but "looks ugly" (Steve): on a 1280x1024
  monitor 1024x768 is the mode to live with, 1152x870 is for a Full HD screen (1:1 in
  1080p30). **Recovery: Help held at the core's start** (firmware only, patched into
  M4-video5): `CFG_SIGCHECK` reads `M2M$KEYBOARD` (the low-active snapshot, bit 7 = Help)
  and treats the file as made for another menu (`CFGS_RESET` = 2); `CFG_SIGWARN` shows its
  own text, waits until every key is released and drops what the scanner queued, then waits
  for a key. The notice is drawn before the Mac runs, in the menu's HDMI mode. The firmware
  starts only at power-up, a core load or a LONG press of the reset button (reset_manager:
  1.5 s restarts the framework, a short press resets the core alone - Steve's first try with
  a short press did nothing). Steve, 2026-10-25: Help + long reset shows the notice, the
  Monitor is back at VGA. Bandwidth note (Steve asked
  whether to offer 32-bit at all, for a future blitter): scan-out 640x480x32 = 74 MB/s,
  800x600x32 = 115, 832x624x32 = 125 against ~160-200 MB/s HyperRAM with the scaler
  winning the arbitration; kept, since it only costs while selected and removing it means
  patching the ROM driver's table (or reporting 1 MB VRAM, which also drops Thousands
  above 832x624) - to revisit with the blitter's numbers. Not yet seen: 1152x870, 832x624, 512x384, and the 32-bit modes.
- **SD card tool (M5, started 2026-10-25; Steve's first M5 item):** the bootstrap question
  ("we need to get the tool on there too") is answered by the core's own CD line: the tool
  ships on `megamac-tools.iso`, a bare HFS volume (hfsutils `hformat`/`hcopy -m`) that the
  Mac's CD driver mounts like any HFS CD; later tools and a file-system extension arrive
  the same way. Core side: Megamiga's shared folder, nearly verbatim - `share_buf.vhd`
  (8 KB dual-port memory, MiSTer's request-flag protocol: word 0 the request number
  `(n+77)<<8|n`, word 1 `$A55A` pending / the number when answered, the request/response
  at +4 as 32-bit big-endian fields, the 4 KB data buffer at +$800, status 'MS' at +$FF8)
  at `$50F3C000-$50F3DFFF`: mac_bus.v's IDE port, which main.vhd had left open (the SCSI
  model drives the IDE board through another path), now decodes slice offset
  `$3C000-$3DFFF` - inside the I/O slice, so the ROM's page tables keep it uncached. QNICE
  device `C_DEV_MAC_SHARE` ($010C). Firmware: Megamiga's bank-0 code (2,730 lines, every
  AmigaOS packet handler incl. the write ones through the FAT32 write layer stubs) becomes
  code bank 2 `BANK_SHARE` (3,839 of 4,096 words): the volume is `/megamac` of the HOME card
  (`SHR_SLOT`: SDC_HOME, or sdcards.asm's fallback), always inserted (no menu toggle;
  PREP_START clears `SHR_INSW` after the start-up mounts, the first SHARE_STEP mounts a
  second later), lock/file tables 16/4, `SHR_COREUSE` protects the two mounted SCSI images
  (their first clusters recorded by DISK_PREP in `DISK_CLUS`) and the settings file instead
  of Megamiga's floppies and hard disks. Variables ~960 words: HEAP 0xA736 -> 0xAAF8,
  HEAP_SIZE 18624 (release) / 5312, 2136 words left for the 1536-word stack. Native
  assembly check: `cc -xc -E -DRELEASE m2m-rom.asm | sed '/^#.*/d'` + the native qasm
  (the AGENTS recipe), bank sizes from the .out (a section restarts at 0x9000).
  Mac side: `CORE/sdtool/sdtool.c` (Retro68, `ghcr.io/autc04/retro68` in Docker, the
  multiversal interfaces: one umbrella header `Multiverse.h`, `LSetDrawingMode` for
  LDoDraw): a window with a List Manager list of the folder, Open/Up/Copy to Mac...,
  double-click; LOCATE/EXAMINE/EXNEXT for the listing (folders first, case-insensitive),
  FINDINPUT/READ (4 KB chunks straight from the data buffer into FSWrite)/END for a copy,
  StandardPutFile for the destination, MacBinary decoded on the way (header check bytes
  0/74/82, data fork, padding, resource fork, type/creator/Finder flags), a type by
  extension otherwise, the Amiga DateStamp as the Mac date (27029 days from 1904 to
  1978). 32-bit addressing required (the shared memory is above 16 MB). `build.sh` builds
  the app and `make_cd.sh` the 2 MB image; `.gitignore` keeps both out of git.
  Build pending; nothing on the board yet. Steve, 2026-10-25, while it built: "what if I
  want two fixed hard drives plus a CD" - a THIRD SCSI UNIT is the next M5 item after the
  tool: the SCSI target model (mac_scsi.vhd, units 0/1) and the sector engine (two extent
  map slots at fixed offsets, two mode register sets) both grow a unit, a third SCSI ID, a
  third auto-mount file (`/megamac/disk2.img`), a "Disk 2:" menu line (settings reset),
  DISK_PREP/DISK_CLUS for three units. Until then the CD: line is the read-only second
  image: any HFS volume made with hfsutils (`hformat`, `hcopy -m/-r/-t`) mounts there.
  Steve's next test: a 4 GB image (4000 MB: FAT32's 4 GB - 1 ceiling; HFS allocates a
  4 GB volume in 64 KB blocks, so HD SC Setup partitions are the efficient "two disks"),
  then the 7.5.5 update through the tool (Apple ships it as MacBinary, which the tool
  decodes; BinHex is not decoded - StuffIt Expander on the Mac).
  **On the board (M5-share, 2026-10-25, the fresh 64 GB card with a 4000 MB disk.img):** the
  firmware came up (the old M1 settings file reset), the file browser showed the card. Two
  things seen while installing from the 7.5.3 CD: (1) **the menu overlay is cropped at
  640x480**: the firmware lays the menu out on 80 columns of 16-pixel characters (1280
  pixels), so on a native 640x480 HDMI mode it hangs over both edges; Megamiga has an "OSM
  Scaling" menu for that, MegaMac now derives vga_osm.vhd's scale index from the HDMI mode
  (`qnice_osm_cfg_scaling_o`: 50% = 8-pixel characters at 640x480, 63% at 800x600, 100%
  above; mega65.vhd reads its own `qnice_video_mode`). (2) **a stuck key**: "4" typed into
  HD SC Setup's size field kept repeating, and keys were sometimes swallowed. Cause: the
  key-event FIFO of mac_keyboard.vhd held 16 transitions and the ADB keyboard handed the Mac
  ONE per Talk 0 (a real keyboard two), so while the Mac stops polling (disk work) the
  queue filled and later events, releases included, were dropped - a dropped release is a
  key the Mac holds for good. Fix: 64 entries, a release never dropped (it replaces the
  newest entry when full), two transitions per Talk 0 (`ev2_*`/`ev_pop2`, `kbd2_*`/
  `kbd_pop2` through mac_io.vhd and main.vhd). Workaround until then: press the key again.
  HD SC Setup on the 4 GB image: its own ceiling is 2 GB per volume at "Initialize"; the
  rest becomes an "Additional Mac Volume" (up to the ~3 GB left here; no name in HD SC
  Setup, the Finder names it), which is Steve's "two fixed disks" without a third SCSI
  unit. Build M5-kbd-R6 on the board (Steve, 2026-10-25): the menu fits at 640x480, the
  Mac boots from the new 1 GB System volume. Two more findings from this round: (1) the
  "Disk:"/"CD:" lines stay at "(Load)" when the file was mounted automatically at start
  (DISK_AUTO does not write the name into the line; the ROM line likewise) - a firmware-only
  cosmetic for a later patch. (2) **every mount resets the Mac** (DISK_PREP step 6: the
  SCSI Manager finds its targets only at boot), so mounting the tools CD restarts a
  running System. The real fix mirrors a CD drive: the CD target always present, TEST
  UNIT READY "medium not present" (sense 02/3A) without a disc, "unit attention, medium
  changed" (06/28) once after a mount, the CD-ROM extension then mounts the volume by
  itself and the firmware skips the reset for unit 1. Done the same evening (Steve: "can
  we do something about that?"): mac_scsi.vhd keeps a medium flag per unit (present and
  sectors /= 0 and not ejected); without a medium, TEST UNIT READY, READ, READ CAPACITY,
  READ TOC and SEEK answer CHECK CONDITION with NOT READY / 3A (INQUIRY, REQUEST SENSE,
  MODE SENSE still work); a medium that arrives arms UNIT ATTENTION, which the first
  command other than INQUIRY/REQUEST SENSE collects (sense 06/28, status 02); START STOP
  UNIT with LoEj and Stop ejects (no medium until the sectors change). Firmware:
  PREP_START announces unit 1 present + CD-ROM with 0 sectors before the mounts, DISK_PREP
  takes the CD unit's disc away with sectors 0 instead of clearing its flags, and skips the
  reset for unit 1. tb_scsi: the no-disc, insert, eject, re-insert sequence. A hard disk
  mount still resets the Mac (the SCSI Manager finds disks only at boot).
  **The SD Card Tool on the board (M5-share/M5-kbd, 2026-10-25):** the shared folder
  answered on the first try: the tool listed /megamac from the card. Steve's findings:
  a stray character and a missing bracket after each name (the Pascal string's length
  byte copied along), the 4 GB image shown as -98303 KB (signed), no way to the card's
  root (the firmware rooted the volume at /megamac like Megamiga's /amiga: now "/", a
  firmware patch), one file at a time (now shift/command-click and one folder dialog
  for all; the List Manager's selFlags 0). **Keys still went missing on M5-kbd** (shift
  not taken, an "a" skipped, Command+N worked once): the scan is not it (matrix_to_keynum
  visits all 80 keys in ~1.1 ms, key number and status change in the same clock), the
  queue is not it any more; the remaining suspect is the keyboard's ADB register 2, the
  held modifiers (bit 15 reserved, 14 Delete, 13 Caps Lock, 12 Reset, 11 Control, 10
  Shift, 9 Option, 8 Command, 7 Num Lock, 6 Scroll Lock, 2..0 the LEDs; 0 = down), which
  the model answered with a constant $FFFF = nothing held; QEMU and MAME fill it, so the
  Mac's driver reads it. mac_keyboard now exports the held modifiers (mods_o from its
  state array: MEGA, ALT, both shifts, CTRL, Caps Lock, INS/DEL), mac_adb answers Talk 2
  with them (build pending). A trace of VIA1's shift register ($50F01400, the byte on
  both lanes) is the next diagnostic if that is not it.
  **The CD drive on the board (M5-cd, 2026-10-25):** a mount with no disc in the drive came
  up without a restart, the new tool ran from it. But switching the image while a CD was
  mounted "did nothing", and after a Finder eject and a second mount two volumes sat on the
  desktop. Cause: a real drive locks its tray while a disc is mounted (the driver's PREVENT
  MEDIUM REMOVAL), so a disc never changes behind the driver's back; our model took a new
  disc at any time, the Mac kept a stale volume with a UNIT ATTENTION pending, which failed
  its eject, and the next mount came up beside it. Fix, like the tray: mac_scsi.vhd keeps
  `locked` per unit (PREVENT ALLOW MEDIUM REMOVAL, $1E; an eject or a reset unlocks),
  exports locked/medium/ejected (`state_o`) through mac_io and main to word 6 of
  C_DEV_MAC_SCSI (cdc_stable), and DISK_PREP refuses a CD mount while the Mac holds the
  disc: "eject it in the Finder first" (DISK_E_LOCK). After the Finder's eject the next
  mount writes sectors 0 then the new size, which clears the eject and arms the attention
  (the same image again included). Also seen: "Copy to Mac..." on an .iso puts the image
  FILE on the desktop (a document icon), which is right - images are mounted on the CD:
  line, not copied; the tool could say so. Build pending (with the modifier register).
  **The keyboard, found (M5-lock on the board, 2026-10-25):** the modifier register did
  not help (Command+I worked once in six). The serial trace of VIA1's shift register
  (`f50F01400FFFFFFFE`, a `w` watch on the Command release $B7B7) showed the Mac reading
  five presses and releases of the I key, ONE Command release and NO Command press: the
  letter arrives, the modifier does not. Cause in mac_adb.vhd: every request - the Mac's
  own Talk or the model's 11 ms autopoll - first wipes in0/in1 to $FF and then pops the
  next event into them; an event popped for a reply the Mac had not read yet (the Mac's
  Talk crossing an autopoll, or SRQ handling) was gone. The event sitting there is the
  modifier of a shortcut, the letter following a moment later, hence "sometimes". Fix:
  Talk 0 OFFERS the queue's head (take0/take1) and the event is popped only when the Mac
  reads its byte (adb_via_receive in_idx 0/1); a restarted request offers the same event
  again. Lesson: with a queue behind a transceiver, pop on the consumer's read, never on
  the request. Build M5-adb-R6 (+0.242 ns), Steve, 2026-10-25: eight Command+N in a row,
  eight new folders - the keyboard works. (Earlier on M5-lock: with Command held a shortcut
  nearly never worked, with a fresh press every second time; a lost Shift release made
  every click extend the selection - all the same lost event.)
  **The tool's copies were corrupt** (Steve, 2026-10-25: StuffIt called the copied
  Speedometer-4-02.sit corrupted, the MacBinary mb40.sea_.bin came out as a plain
  document): sdtool.c read the data buffer at byte offset $800 - the QNICE WORD address of
  share_buf's buffer (SHR_W_DATA 0x8800 = word $800) - instead of byte $1000, so every
  4 KB chunk was 2 KB of the empty request area followed by half the data; the 128-byte
  MacBinary probe read zeros and never matched. Fixed (third image). The CD path was never
  involved: a 13.5 MB copy from the CD took 3 s, a duplicate 2 s.
  **Arrow keys (M5-adb on the board, 2026-10-25):** Up opened the Shut Down dialog (the
  Power key's), Right did nothing - the trace of a Right press showed nothing because the
  2-second ring had rolled on, but the symptom gave it away: the ADB keyboard's RAW codes
  differ from the Mac's virtual codes for a few keys, and the map sent the virtual ones.
  The Apple Extended Keyboard sends the arrows as $3B/$3C/$3D/$3E (left/right/down/up) and
  Control as $36; the Mac's KMAP turns them into $7B..$7E and $3B. So raw $7E (our Up) sat
  next to the Power key $7F, raw $7C (our Right) was the right Option key, raw $3B (our
  Control) a left arrow. mac_keyboard's map now holds the raw codes; every other key's raw
  code equals its virtual one. Build M5-keys-R6 (+0.242 ns), Steve, 2026-10-25: the
  arrows work; the third tool image copies whole: MB40.SEA arrived as the self-extracting
  application and runs on a double-click. The SD card tool is DONE for M5. (The Memory
  control panel of 7.5.3 Revision 2 calls itself v7.5.5 - About This Macintosh is the truth;
  the 7.5.5 update, its three Disk Copy images copied with the tool, is still to do.) On the
  fresh card the PRAM started blank (32-bit addressing and the disk cache had to be set
  again); the fresh System chose 256 colours on its own (the depth lives in the System
  file's 'scrn' resource, not in PRAM). To do (Steve, 2026-10-25): the clock is one way -
  the Mac's seconds are seeded from the MEGA65's battery clock at every start, a time set
  in Date & Time lasts until the next start; the framework's rtc_wrapper has the I2C write
  path, so the firmware can write the Mac's time back (mac_rtc exports a set-seconds event
  already for the dirty flag). Also from MacBench's System Information: the Gestalt machine
  is "Macintosh Quadra 800" (only the About box says "Macintosh"), and the Mac believes in
  a built-in FPU (the island has the 68040 subset, AP040_HAS_FPU).
- **Performance (MacBench 4.0, 2026-10-25): Processor 4, Floating Point 2, Disk 89** against
  the Power Mac 6100/60 = 100; a real Quadra 800 scores about 20 / 15 / 60 there, so the CPU
  runs at a fifth of a Quadra's speed while the disk beats one, and Steve's "feels laggy"
  was right. Diagnosis by sampling the island's fast-port access counter (the trace status
  line's `fp=`, `tracedump.py` every ~10 s): ~0.3 M/s idle, 0.6..1.0 M line fills/s during the
  Processor test, 1.8 M/s while StuffIt unpacks. The caches are on and hit (an uncached CPU
  would show 10+ M/s); the cost is the LATENCY of a fill: CPU (42 MHz) -> async FIFO -> the
  28 MHz bus domain -> fp toggle -> sdram_ctrl's fixed 16-cycle slots at 113.5 MHz (two per
  16-byte line) -> toggle back -> FIFO -> CPU, about 25-35 CPU clocks per line against ~7 on
  a real Quadra 800. 1 M fills x 30 clocks = 30 of the 42 M clocks a second spent waiting.
  Megamiga never saw it: Dhrystone fits in the 4 KB caches. The lever: a second-level cache
  in block RAM in the CPU's clock domain (268 of 365 tiles free: 256 KB direct-mapped,
  16-byte lines, ~3-4 clocks per hit, write-through so the SDRAM stays the truth for the
  video/DMA paths), which should put the CPU at or above Quadra 800 speed. A design item
  of its own (M5/M6, "L2"). Also: MacBench shows the CPU clock as "unknown" on every 68K Mac
  (the Gestalt selector is a Power Mac one).
- **The L2 cache (started 2026-10-25, Steve: "lets do L2 cache next", 512 KB):**
  `CORE/rtl_mac/ap040/ap040_l2.v`, in the island's CPU clock domain in front of the fill
  channel. Direct-mapped, 2^15 lines of 16 bytes, physically tagged (the L1 is), in block
  RAM: 16 byte-lane data RAMs (ap040_dpram 32K x 8, ~128 tiles) + a tag RAM (32K x 14, ~16
  tiles) = ~144 of the 268 free tiles. Write-through, no write-allocate: every store still
  goes to the SDRAM through the queue, a store that hits a line updates its bytes (byte,
  word, long, a crossing store both lines, 2..4 clocks with s_rdy holding the island
  back), so the SDRAM stays the truth; nothing but the CPU writes the Mac's RAM (SCSI is
  PIO, the VRAM is in the HyperRAM), so no snooping. A reset sweeps the tags (2^15 clocks,
  ready = 0 meanwhile: no hits, no allocations - the ROM loader writes the SDRAM while the
  core is held). The island (`L2`/`L2_IDX` parameters, mac_bus.v sets 1/15): a fill looks
  the line up first (l2_go -> l2_look, 3 clocks to f_ack on a hit); a miss sets l2_miss and
  the fill takes the queue as before; the answer is allocated (l2_alloc, one clock later)
  unless a store to that line was queued while the fill was pending (l2_poison: the
  SDRAM's answer may predate the store - the two are exclusive branches of the sequencer,
  so no clock is uncovered) or the ROM overlay is on (c_ovl_s: lines at $0000xxxx would
  be ROM). Stores to RAM ($00000000-$03FFFFFF; ROM stores are dropped by the bus and must
  not touch the cache) go to the L2 at their enqueue (walker writes too). Only the fill
  channel consults the cache: with CACR off (the ROM's memory sizing) there are no fills,
  so the sizing's alias reads see the SDRAM. Bench `CORE/sim/mac/tb_l2.v` (IDX 6: the
  sweep, miss/allocate/hit, byte/word/long/crossing stores, an absent line, a conflict,
  the reset). Expected: 1 M fills/s at ~3 clocks instead of ~30 - the CPU at or above a
  Quadra 800's speed. Build M5-l2-R6 (+0.102 ns, 238.5 of 365 BRAM tiles): the Mac booted
  (the fast-port rate at idle fell from 0.3 M/s to 7 K/s - the cache hits), then **bombed
  with error 97 in MacBench** (Steve, 2026-10-25). The hole: a lookup could read a line
  (port A) in the clocks in which a store to that line was still in the cache's pipeline
  (port B: tag read, then the lane write) - the dual-port RAM returns the old bytes on a
  same-clock collision, and nothing stopped the lookup from starting; the Mac's code
  patching (store the code, CPUSH, CINV, fetch) does exactly that sequence. Fix: a lookup
  waits until the store path is idle and no store is on its way (l2_srdy, !l2_swe), so a
  fill sees every store before it; a fill answered with a bus error is not allocated.
  To do (Steve, 2026-10-25): measure 256 KB too (`L2_IDX` 14, ~71 tiles instead of 142) -
  if MacBench's Processor score holds, keep the smaller cache and the tiles.
  Build M5-l2b-R6 (+0.102 ns, the fix): boots and runs - five minutes in the trace shows
  the VBL handler counting Ticks ($16A) and the Finder alive; the fp rate at the Finder is
  ~0.5 M/s because the counter includes the write-through STORES, which the cache cannot
  absorb (fills alone fell to a few thousand a second at idle). MacBench on it: tomorrow
  (Steve's nap), next to the 256 KB build M5-l2c-R6 made from the same placement
  (+0.068 ns, 168 BRAM tiles against 238.5: the 256 KB cache costs 71.5 tiles, the 512 KB
  one 142; `~/megamac-builds/M5-l2c-R6/fw/mega65_r6.bit`, the source stays at L2_IDX 15).
- **MacBench on the L2 build: Processor 4, Floating Point 2 - unchanged (2026-10-26).** The
  cache absorbed nothing the test waited for. THE cause, found while ruling out a timer
  error: `ap040_pipe_tg68k_compat.v`'s Macintosh windows (`mac_ram_mm`/`mac_ram_stw`,
  M1) called only the first 32 MB cacheable - the fill channel (`cache_zwin`) and the
  posted stores (`mem_postok`) stop at $02000000. The Mac allocates from the top of RAM
  down: with 60 MB the Finder, every application and the stack live above 32 MB (the
  traces showed $02CF9Dxx, $03A89E8A, $03AABA3A), so every instruction fetch and data
  access there went uncached through the queue (~30 clocks each, which is the measured
  0.6..1.8 M/s), no fills, no posted stores, and the L2 - which serves fills only - never
  saw them. Until the 60 MB upgrade (M4) the Mac ran within 32 MB and was cached. Fix:
  the windows are 64 MB. The L2 stays (its own gain is to be measured again, honestly now);
  the fp counter never distinguished fills from uncached reads, which hid this for a day.
  **Build M5-64a-R6 (the 64 MB window + the 512 KB L2, +0.102 ns), Steve, 2026-10-26:
  MacBench Processor 18 (from 4; a Quadra 800 ~20), Floating Point 6 (from 2; a Quadra
  ~15).** The CPU is at a Quadra's speed now; the FPU is the next gap (the island's 68040
  subset: slow operations or traps into the ROM's FPSP - to measure which). Build B
  (M5-64b: the window, the counters, the L2 OFF) decides what the cache adds to the 18.
  **M5-64b-R6 (no L2): Processor 15, Floating Point 6** (Steve, 2026-10-26) - the 512 KB
  L2 is worth 20% of the CPU (15 -> 18), nothing for the FPU. Next: M5-64c with 256 KB.
  **M5-64c-R6 (256 KB L2 + the counters, +0.102): Processor 17, Floating Point 6** (Steve,
  2026-10-26, evening). So: none 15, 256 KB 17, 512 KB 18. **Steve's decision: 256 KB is the
  default** (`mac_bus.v` `L2_IDX` 14, 71.5 block RAM tiles): the 3D unit and Ethernet want
  the other 70 tiles more than the one point. M5-64c is the reference for the next builds.
- **What the traffic counters say (2026-10-26, `CORE/tools/memrate.py` on M5-64b during
  MacBench and idle):** fills 0.2..0.5 M/s, posted stores 0.1..0.4, walks ~0.01, other
  fast-port reads 0, and **RAM reads on the 16-bit bus 0.6..1.0 M/s - even idle**. The
  trace dump of the idle Mac: 695 of 1024 bus cycles are such reads, aligned longwords
  (two 16-bit halves each) of the STACK ($03A47ACx..B0x) and the low-memory globals
  ($2B0, $160), from ROM code (`$40809A0A`.., `$6F0C6`). Those reads never see the data
  cache: the island's data fast path (`dfp_hit`/`dfp_ram` in the compat wrapper) needs
  `cacr_out[31]` (data cache on), an aligned size, `da_win` and the MMU's `dfp_ok` - the
  translation transparent (TC.E = 0 or a DTT hit) or an ATC hit - and one of them fails
  for every data read while instruction fetches fill fine. That is the "path, not size"
  the accelerator developer meant, and the remaining gap to the Quadra's 20 (and some of
  the FPU's 6: an FPSP trap is mostly stack and memory traffic). The 68040's own
  registers decide between "data cache off" and "translation": **the CPU Info app**
  (`CORE/sdtool/cpuinfo.c`, on `megamac-tools.iso` next to the SD card tool) shows
  CACR, TC, ITT0/1, DTT0/1, URP, SRP and a PTEST of its stack from the running system
  (Mac OS runs applications in supervisor mode, so MOVEC works). To run next.
  **Resolved the same evening (CPU Info on the board, 2026-10-26):** CACR $80008000
  (both caches on), TC $0000C000 (MMU on, 8 KB pages), ITT0/DTT0 $F900C060 (the VRAM
  window transparent and uncached), ITT1/DTT1 $807FC040 ($80000000 up transparent,
  serialized), SRP $03BFFA00, the stack page resident and COPYBACK (MMUSR $03A4C031).
  So nothing is off or inhibited - and the trace dump then showed the real thing: all
  1024 bus cycles of the idle window were stack accesses, 347 longword reads and 329
  longword writes, EVERY ONE at an address of 2 mod 4 (`$03A47AD2`, `$03A47ACE`..),
  pushes and pops of MOVEM-style prologues. **Mac OS keeps its stack word-aligned, not
  longword-aligned**, and the island serves only an access that fits one aligned
  longword: the cache's `fits_long` sends anything else to C_PASS (the 16-bit bus, two
  cycles each), the data fast path demands `dfp_addr[1:0] = 00`, the store buffer does
  not post it. A real 68040 splits a misaligned operand itself and caches it (M68040UM
  7.x). The island has the machinery - `ap040_pipe_bcu` `MISPLIT`: a longword at 2 mod
  4 becomes two word accesses (the page-crossing byte split's state machine, `sp_w`),
  each served by the cache and postable - but it was never switched on and the island
  did not expose it. **Build M5-misplit: `MISPLIT` plumbed through `ap040_island.v`,
  on in `mac_bus.v`**; the gain is to be measured (the counters' `br` should collapse,
  MacBench Processor and FP both; the FPSP's exception frames and the FP test's own
  stack traffic are the same misaligned longwords).
  **M5-misplit-R6 (+0.049 ns, 6979f72) on the board, 2026-10-26 late:** `memrate.py`
  while the Mac boots and idles - fills 0.26 M/s, posted stores 0.30, walks 0.02, L2
  hits 0.55, **16-bit-bus RAM reads 0.000** (0.6..1.0 M/s before). The splash build
  M5-splash-R6 (+0.102) showed the logo at the start, colours right, first try.
  **But MacBench's Floating Point test hangs on it** (the Processor test before it
  completes; under the test's "cannot cancel" dialog the CPU idles - a few thousand
  fills a second, only VIA interrupt traffic on the bus, the cursor still moves, clicks
  do nothing). The Finder, launching, drawing all work. CPU Info's timing section also
  showed nothing - but it had shown nothing on the 256 KB build either (Steve), so that
  is the app (rewritten: a line per loop as it finishes, aligned/misaligned read and
  write loops, FMOVE.D from aligned/misaligned memory, integer maths, a progress word
  at $50F3DFF0 the serial trace can see). Next build M5-misplit2: `MISPLIT` = 2 =
  reads split, stores whole (commit "reads only") - if the FP test runs there, the
  store half is the culprit (suspects: a split posted store next to the FPU's operand
  or FSAVE/FRESTORE frame traffic, or a locked/misaligned RMW).
  **Found the same night, and it was not the split.** The rewritten CPU Info (a line per
  loop) showed, on the split core and on the no-split core alike: ALU add 91 ns, read
  long aligned 116, at 2 mod 4 333 (split) / 1008 (no split), write aligned 150, at 2
  mod 4 300 / 358, push+pop 383, FADD 366 / 333, FMUL 233 - and **FDIV never finishes,
  on both cores.** The unit alone divides 1.0 / 1.0000001 in 28 clocks ten times over
  (`CORE/sim/mac/tb_fpu_fdiv.sv`); the divider is a fixed 23 rounds. The core alone
  with the real FPU and a level-1 interrupt every N clocks (`tb_fdiv_irq.sv`, the
  upstream `tb_ap040_pipe_fpu_bg.v` idea with interrupts) hangs at N = 61 exactly like
  the board - `fp_bg` stuck at 1, the unit idle, the handler running round the stuck
  instruction - and the monitor shows why: the FDIV is RELEASED at `accepted` (clock
  47), its `done` comes at clock 72 in the clock the interrupt entry redirects EX
  (`flush` = 1), and `ap040_ea_fetch.v`'s clause that clears `fp_bg` on `done` sat in
  the normal-path branch below `else if (flush)`. A 4-clock FADD or FMUL almost never
  has its `done` in such a clock; a 28-clock FDIV in a loop meets the Mac's interrupts
  within milliseconds. Fix (commit "released FP operation's done"): the flush and the
  store-fault branches take the `done` (and a released operation's exception) too. The
  bench passes at every period tried (41..131 clocks and none). So MacBench's FP test
  "hung only with the split" because the split made the test's instructions between
  two FDIVs faster, not because of the split: `MISPLIT` is back to 1. The reads-only
  build M5-misplit2 is moot. Icarus 13 refuses the core's forward references and two
  enum assignments: `run_fdiv_irq.sh` copies the sources to `work/rtl` and
  `hoist_iverilog13.py` hoists the declarations (the repo files stay as they are).
  **M5-fpfix-R6 (+0.085, 2c2efbc) on the board, 2026-10-26 late: every loop finishes.**
  CPU Info (ns per iteration, subq + bne included, 42 MHz = 23.8 ns a clock): ALU add 91,
  read long aligned 116, at 2 mod 4 333, write aligned 150, at 2 mod 4 300, push+pop 383,
  FADD 333, FMUL 233, FDIV 750, FSQRT 916, FMOVE.D aligned 366, at 2 mod 4 800, FSIN
  (the ROM's FPSP) 22500. Reading: FDIV and FSQRT are the unit's 28 and 35 clocks; but
  FADD takes 14 clocks and an aligned FMOVE.D 15 where a 68040 needs 3 - the cost is
  the core's hand-over per FP instruction (dispatch, the request pulse, `accepted` two
  clocks later, the release; an operand's two longword reads one after the other), not
  the arithmetic. That overhead, ~10 clocks per FP instruction, is where MacBench's FP
  6 against a Quadra's 15 comes from, and the next FP item (the M8 territory: release
  earlier, overlap the operand fetch with the previous operation).
  **MacBench 4.0 on M5-fpfix (Steve, 2026-10-26, 22:00): Processor 28, Floating Point
  9, Disk 160** (the 6100/60 = 100; a Quadra 800 scores about 20 / 15 / ~90). The day:
  Processor 4 -> 18 (the 64 MB cacheable window) -> 15/17/18 (no L2 / 256 KB / 512 KB)
  -> 28 (the misaligned split, 256 KB L2) - past the Quadra 800 whose ROM this runs. FP
  6 -> 9 with the split (the FPSP's and the test's stack traffic); the remaining FP gap
  is the per-instruction hand-over above. Disk 89 -> 160 (the split; the sector engine
  was never the limit). Speedometer 4.02 (Quadra 605 = 1.0): CPU 1.578, Graphics 0.369,
  Disk 3.891, Math 12.729 (the 605 has no FPU: its SANE software against our unit), PR
  0.889. **Graphics 0.37 is the next bottleneck**: every QuickDraw pixel write goes to
  the VRAM ($F9xxxxxx, DTT0 = transparent, not cached, serialized) over the 16-bit bus
  into the HyperRAM - no posting, no cache; a write buffer / posted path for the VRAM
  window is the lever. The FP lever is the core's ~10-clock hand-over per FP
  instruction (FMOVE.D 15 clocks vs 3 on a 68040).
- **The FP hand-over, first cuts (2026-10-26, 23:00, commit 28a759c; build M5-fpspeed
  pending).** `tb_fdiv_irq.sv` grew `PROG` (FDIV / FADD / FMOVE.D (A0) loops) and a
  clock-by-clock `TRACE`; it reproduces the board's numbers (FADD 13 clocks an iteration,
  FMOVE.D 14, FDIV 31). The trace of one FADD: the request leaves the clock EA-fetch
  enters P_FPU, the unit's `accepted` comes SIX clocks later (FDIV: two), and nothing
  behind the instruction moves until it is released on `accepted`. The six: F_EXEC, F_BIN,
  then the staged exponent-alignment shift F_SHR (a 30-bit shift for 1.0 + 1e-9 = four
  steps) before F_ADDX, where `accepted` was first raised. Cut 1 (`ap040_fpu.v`):
  `accepted` also during F_SHR with `sh_ret = F_ADDX` - F_BIN made every destination-
  datatype decision before it - so the release comes with the shift's first step: FADD
  13 -> 11. Cut 2 (`ap040_ea_fetch.v`): a plain multi-longword operand's next beat is
  issued in the clock the current one answers (`fp_bnext`/`fp_kn`, `rd_go` allows
  `rd_pend` with it), not the clock after: FMOVE.D 14 -> 13. Both pass the interrupt
  sweep and the 23 upstream core benches that carry their programs (run against our
  copies). What is left per FP instruction: request -> accepted 2..3 clocks (F_EXEC,
  F_BIN), the release clock, the refetch behind it ~3; the 68040 pipelines FP
  instructions at ~3 clocks. Going further means releasing at dispatch and treating a
  late unimp/unsupp like a mispredicted branch (flush the younger instructions, re-run
  the FP instruction unreleased) - a design change with benches, not a cut. The misaligned
  FMOVE.D variant (PROG 3) hangs in THIS bench only: its L1 memory stand-in has no bus
  unit to split the access (the board does it, 800 ns). The upstream `fpureal*.s`
  result programs need `vasmm68k_mot`, which the session could not download (policy):
  install vasm to run them (`tb/run_pipe_tests.sh`'s fpr legs against our rtl).
  Steve built vasm (ibaug.de) the same night: `CORE/sim/mac/run_upstream.sh` runs the
  whole upstream suite against this fork's core - 23 inline benches + 63 assembled
  programs in their legs (integer with the stub unit, the LC040 frame programs without
  one, `fpureal*` with the real unit): **86 of 86 at 28a759c**. Run it after every core
  change (~3 min). **M5-fpspeed-R6 (+0.047) on the board, 23:00:** CPU Info FADD 300 ns
  (333), FMOVE.D aligned 333 (366), at 2 mod 4 766 (800), FSIN 21.7 us (22.5), the rest
  unchanged; **MacBench unchanged: 28 / 9 / 160.** The FP test lives in the FPSP (a
  transcendental is ~900 of our clocks), whose code is FP instruction after FP
  instruction: a clock or two off each is a few percent. The Quadra's 15 needs the
  hand-over at ~3 clocks - release at dispatch, late unimp/unsupp as a flush-and-rerun -
  a design item, parked.
- **The VRAM through the fast port (M5 `vramfp`, 2026-10-27 00:30, build pending).**
  Speedometer's Graphics 0.37 (the Quadra 605 = 1) and MacBench: every QuickDraw pixel
  longword was two 16-bit cycles through the island's slow bus path (~12 CPU clocks
  each: the queue, the 42 -> 28 MHz crossing, the handshake), reads the same, while the
  VRAM side was already posted (`rtg_vram` acks in a clock) and write-combining
  (`rtg_wcomb` gathers 16-word HyperRAM bursts). Now an aligned access to the 2 MB VRAM
  window takes the island's fast port like RAM: `ap040_island.v` `e_mvram` sends it with
  `fp_addr[25]` set (reads and writes, never fills - DTT0 keeps the window uncached);
  the compat posts the writes (`mem_postok` / `stw_ram` include the window although
  DTT0 says serialized: nothing reads it but the CPU, which the island's ONE ordered
  queue keeps behind them, and the scan-out; the DAFB registers at $F98xxxxx stay
  synchronous). `CORE/vhdl/mac_vramfp.vhd` sits between the port, `mac_sdram` and the
  pixel expander: a RAM request passes in its own clock (the request and the ack are
  toggles: sd_req = fp_req xor the parity of VRAM requests, fp_ack = sd_ack xor the
  parity of VRAM completions), a VRAM request becomes one or two 16-bit accesses of
  `mac_vexp` -> `rtg_vram` (so the 1/2/4-bit shadow stays right), and the CPU's own
  16-bit VRAM port shares that path (never at the same time). `main.vhd` counts the
  fast write words for the DAFB's 4096-write gate (`vram_fastwr_i`). Bench
  `CORE/sim/mac/tb_vramfp.vhd` (the block with the real expander and adapter and a
  HyperRAM model: byte lanes, a skipped word, a fast read in every lane, a RAM request
  passing in its clock, the CPU's port between, a mix): PASS. CPU Info got "VRAM write
  long" / "VRAM read long" loops (1.9 MB into the window, nothing displays there) for
  the before/after. Expected: a pixel longword at ~3-5 clocks instead of ~25.
  **M5-vramfp-R6 (+0.079) on the board at 01:00: the chimes of death, black screen** -
  the ROM's RAM test fails. The trace: the CPU in the ROM's error loop polling the SWIM
  ($50F0C022), no fast-port traffic. The cause was in the first mac_vramfp: it derived
  mac_sdram's request from the island's with combinational logic (`fp_req xor` the VRAM
  parities), and `sdram_ctrl.v` samples `fpReq` straight from its 113 MHz clock: a
  glitch between two 28 MHz edges is a phantom request there, so the RAM test read
  garbage - invisible to the bench, which samples at edges. Rework (commit "VRAM
  toggle"): the island itself gives a VRAM entry its own request/ack toggles
  (`fpv_req`/`fpv_ack`, `b_fpv`, a 32-bit `fpv_rdata` answer) on the shared data lines
  through mac_bus.v and main.vhd, mac_sdram's port is untouched and zero-latency as
  before, and mac_vramfp.vhd only serves the VRAM toggle; its reset follows the CPU's
  (`main_ide_rst`) as mac_sdram's fast-port side does, so the toggles resynchronise on
  a Mac reset. Bench PASS. Lesson: a signal that crosses into another clock domain must
  come from a register, never from combinational logic - and a bench on one clock will
  never show the difference.
  **M5-vramfp2-R6 (+0.085, 0c99798) on the board, 02:00: boots** to System 7's "not shut
  down properly" dialog (the serial screen grab: text, icons and the menu picture all
  drawn through the fast path on the 1-bit screen; fills, stores and walks advancing).
  The numbers - Speedometer's Graphics against 0.37, CPU Info's VRAM write/read lines
  (the tools CD with them is on Steve's side) - come with the next card trip.
  **Measured (Steve, 2026-10-27 morning): Speedometer Graphics 0.370 - unchanged.** CPU
  Info on the fast path: VRAM write long 366 ns (~15 clocks: two 16-bit adapter accesses
  of ~3 bus clocks each plus the queue and the 28 MHz crossing), VRAM read long 633 ns
  (~27, even as a read-ahead hit), the four alignment checks OK, the rest as before.
  So the slow bus was never the graphics bottleneck. The suspect now is the pixel
  EXPANDER in the 1-bit mode the desktop runs in: a 16-bit screen write is mirrored as
  8 shadow-screen writes and the CPU waits for the last (mac_vexp.vhd's header: "1 + 8 /
  4 / 2 writes") - nine adapter accesses per word of pixels, ~40 CPU clocks. To confirm:
  Speedometer at 256 colours (expander off). If it jumps, the lever is the 1/2/4-bit
  path: either a faster expander (its 8 shadow words as one stream into the write
  combiner, no per-word handshake) or, better, the scaler reading 1/2/4-bit framebuffers
  itself (an ascal format for low depths with the palette: no shadow, no expansion, 8x
  less scan-out bandwidth) - an M2M exception. For 8-bit and up the fast path's own
  cost (15 / 27 clocks) is next: ack writes from a small FIFO instead of after the
  adapter, a 32-bit read-ahead hit.
- **The streaming accept (M5 `vstream`, 2026-10-27; build M5-vstrm-R6, +0.085 ns from
  REF M5-vramfp2, boots System 7 - screen grab at 13:30 - and is the reference, has fw/;
  the help-corner check is Steve's tonight). Measured (Steve, 2026-10-27 evening):
  Speedometer Graphics 0.407 (was 0.370), CPU 1.580 - a tenth, the expander's row
  divider and the shadow words still cost ~36 bus clocks a 1-bit screen word; the
  256-colour run (expander off) and then the ascal 1-bit format are next.** `rtg_vram` took one 16-bit word per handshake: sel
  until a registered one-clock ready, then a forced gap clock (for TG68K), 3-4 bus
  clocks a word; the expander paid that for the packed word and its 8 shadow words, plus
  a 12-clock divider for the row - ~40 bus clocks a 1-bit screen word. Now a client that
  promises its next word in the clock after the acceptance (`strm_i`) gets the adapter's
  combinational "taken" (`ready_c_o` = S_WRITE and no waitrequest) and the adapter
  returns to S_IDLE without the gap: two clocks a word. `mac_vexp` streams its shadow
  words (and passes a streaming client through, `c_strm_i`/`c_ready_c_o`),
  `mac_vramfp` streams its one or two words; both also take a registered ready from an
  adapter that does not stream (the bench models), skipping the registered copy that
  follows a streamed accept (`skip_rdy`). The DAFB's write count now comes from the
  block's completed words either way (`wr_r`), so the 4096-write gate opens on expanded
  writes too. `tb_vramfp` grew a 1-bit case and prints the clocks: a longword write is
  acknowledged 5 bus clocks after the request (was ~8), a 1-bit screen word with its
  shadow 36 (the divider 12 of them), a read-ahead miss 24. `tb_vexp` passes unchanged.
- **The help menu in the upper right corner (M2M exception 25 `osm-corner`,
  2026-10-27, Steve's wish).** The firmware already lays the options menu at the right
  edge of its 45x36-character canvas (`SCR$OSM_O_X = SYS_DX - OSM_O_DX`), and the
  digital pipeline puts the canvas at the HDMI picture's right edge (`hdmi_shift =
  H_PIXELS - VGA_DX`), so in the 1024x768 and 1080p modes the menu was in the corner.
  In the 640x480 and 800x600 modes mega65.vhd shrinks the menu (vga_osm scale index 8 =
  50 %, 6 = 63 %) and the scaler shrinks AROUND THE WINDOW'S CENTRE (`pivot_x = dx *
  16 / 2`, which for the 23-column help window is 184 pixels from the canvas' left edge,
  while the window lies at 352..720): the help landed at 188..372 of 640. Now a generic
  `G_OSM_CORNER` (globals.vhd `HDMI_OSM_CORNER`, through framework / av_pipeline /
  digital_pipeline / video_overlay to `vga_osm.vhd`) makes the pivot (VGA_DX, 0), the
  top right corner: the canvas' right edge stays at the picture's right edge and its top
  at the top at every scale, so the help window is at 456..640 (50 %) / 490..800 (63 %)
  and the file browser (the whole canvas) fills the upper right quarter of the picture.
  The analog overlay keeps the centre pivot (its shift is 0 and its picture narrower
  than the canvas). Built with vstream (M5-vstrm-R6); the corner itself is unchecked
  until Steve opens the menu on the 640x480 screen.
- **The VRAM write queue (M5 `vwq`, 2026-10-27 evening; build M5-vwq-R6, +0.085 ns from
  REF M5-vstrm-R6 in 18 minutes, boots System 7 - HDMI grab at 19:31, the boot wrote
  582k longwords and read 96k through the fast port by the new counters - and is the
  reference, has fw/; Speedometer on it is Steve's).** The colour
  run that decided it (Steve, Speedometer 4.02 Color Benchmarks, Quadra 605 = 1.0, on
  M5-vstrm-R6): 1 bit 0.470, 2 bit 0.425, 4 bit 0.352, 8 bit 0.567, 16 bit 0.491. The
  expander is not the limit - at 8 bit nothing but the fast port is in the way and it
  still reaches 0.57, so the ascal 1-bit framebuffer format (the planned step 2) would
  have lifted 1 bit to about that and no further; it stays on the list, behind this.
  Two trace dumps during the Eight bit test showed WHY the dumps could not show the
  drawing: the ring and its counters sit on the island's 16-bit bus and its RAM port,
  and the fast-port VRAM path passes neither, so the ring held only the VBL interrupt
  handler (write $F980010C, read $F9800108, 60 Hz, RAM-resident at $ADEC6) and the RAM
  port ran at 0.84 M transactions/s - idle. The island's bus side (ap040_island.v, the
  28.4 MHz half) serves ONE fast-port transaction at a time and waited the whole VRAM
  write: pop, toggle, the adapter's two words, the ack, ~7 bus clocks a longword, ~250
  ns, ~16 MB/s. The CPU side already posts its writes (WRITE_BUF: `n_ans`) into the
  8-entry queue, so the bus side was the bottleneck. Now `mac_vramfp.vhd` takes a write
  into a 16-entry queue (distributed RAM, 56 bits an entry) and acknowledges it in the
  clock it arrives; the island pops its next entry two clocks later (3 bus clocks a
  write); the queue drains as one continuous stream into the expander / rtg_vram, a
  word every two clocks and no idle clock between entries (4 clocks a longword, the
  HyperRAM adapter's own pace), the registered-ready path (an expander-mirrored word,
  a read) keeps its gap clock. A read waits behind every queued write (`rd_pend`, the
  CPU's order) and is acknowledged with its data; the CPU's 16-bit VRAM port waits for
  an empty queue; a full queue holds the island's request. New trace counters `vw` /
  `vr` (mac_trace words 28..31, status 32 words; firmware's line 2 prints 8 counters,
  `TRACE_LINE` 112; `memrate.py` keys) count the VRAM fast-port requests, so the next
  measurement sees the mix. tb_vramfp: a write's ack 2 clocks after the request (was
  5), a 16-longword burst 48 clocks to the last ack, 120 longwords 417 (the queue fills
  and holds the island at the adapter's 4 clocks a longword), a read behind a burst
  returns the last longword, the counters count; tb_vexp unchanged. Also this evening:
  the HDMI capture card works for bench pictures - `CORE/tools/hdmigrab.sh` (MEGA65
  Studio's `--selftest-live` through the UGREEN card, 1360x768 PNG, ~5 s, the overlay
  included; ffmpeg under the Claude app never gets the camera grant). JTAG load of the
  6.6 MB bitstream: 3.9 s. Next levers after the measurement: a read line cache in
  front of the 24-clock HyperRAM miss (QuickDraw's destination reads), a 32-bit path
  into the adapter (two words a longword is the HyperRAM-side limit at 28 MB/s).
- **The VRAM read cache (M5 `vcache`, 2026-10-27 night; build M5-vcache-R6, +0.085 ns
  from REF M5-vwq-R6, boots System 7 - the HDMI grab at 21:03 caught Steve's first
  Speedometer run on it - and is the reference, has fw/). Measured (Steve, 21:10):
  1 bit 0.534, 2 bit 0.492, 4 bit 0.428, 8 bit 0.716, 16 bit 0.658 - plus 16 percent at
  8 bit over the queue alone, plus 26 over vstrm; the island's own round trip per read
  (the CPU side's queue, the pointer's two-stage sync, the pop, the ack's sync back,
  ~9 bus clocks) is what a hit still pays. CPU Info on it (21:15): VRAM write long 133
  ns (was 366 in the morning: the adapter's four clocks), VRAM read long 466 (was 633):
  the VRAM block's 4 clocks plus ~330 ns of island round trip for a serialized read.
  The lever left for reads is no round trip at all: the 68040's own data cache in
  write-through mode for the 2 MB VRAM window (DTT0 makes all of $F9 non-cacheable
  for the DAFB registers' sake; a core override for e_mvram's range + a 128-bit line
  answer from mac_vramfp through the island); writes still go straight through, other
  writers (blitter, firmware) must flush. Proposed, not started.** The write
  queue alone (M5-vwq-R6, Steve, Speedometer Color Benchmarks): 1 bit 0.485, 2 bit
  0.433, 4 bit 0.360, 8 bit 0.617, 16 bit 0.535 - nine percent at 8 bit. The new
  counters during the suite (`memrate.py -i 0 -n 8`, M a second): 1 bit 0.20 writes /
  0.14 reads, 4 bit 0.31 / 0.32, 8 bit 0.90 / 0.54, 16 bit 1.14 / 0.75, the RAM port
  0.14-0.32 M (idle; 0.6 M with the Finder alone). So QuickDraw reads nearly every
  destination longword before it writes it, and at 8 bit the machine managed 1.4 M VRAM
  accesses a second - 700 ns each on average, while a streamed write costs 140: the
  reads carry the time. The adapter's two read-ahead lines hit, but a read still went
  the whole chain - the queue drained first, the expander, the adapter's two words with
  a gap each, the ack, the island's hop back - about 20 bus clocks even on a hit. Now
  `mac_vramfp` has its own read cache: 16 lines of 32 bytes, direct-mapped by
  addr(8:5) xor addr(12:9) (the same column of neighbouring rows in different lines),
  full-block tags, four 128-byte LUT RAMs (the even and the odd words of a line apart,
  two byte lanes each: a longword is one entry of each). A write updates the line that
  holds it AS IT IS PUSHED into the queue, so the cache is as new as the queue and a hit
  never waits for the drain: taken, read, acknowledged - 4 bus clocks (was 25 in the
  bench, ~20 on the board). A miss waits for the queue and the write stream to finish,
  then fetches its block as one HyperRAM burst through a new line port of `rtg_vram`
  (`lf_req_i` held until `lf_done_o`; `lf_data_o`/`lf_valid_o` a word a clock; the block
  also lands in a read-ahead line; the watchdog ends a lost burst with a short fill that
  stays invalid). A write by the CPU's 16-bit port or `inval_i` (the blitter) drops every
  line. Reads no longer touch the port or the expander at all. tb_vramfp: a hit in 4
  clocks, a miss 25, a read behind a write of the same longword 4 with the new data, a
  byte write updates one byte, the 16-bit port's write drops the lines; tb_vexp passes.
- **The screen in the 68040's data cache (M5 `vramwt`, 2026-10-27 night; build M5-vramwt-R6,
  +0.085 ns from REF M5-vcache-R6 in 45 minutes, boots System 7, is the reference, has fw/;
  Steve's go after the question whether the L1 can be kept coherent against a blitter).
  CPU Info on it (Steve, 21:53, in the HDMI grab): VRAM read long 100 ns (was 466 an hour
  earlier, 633 in the morning) - the loop's longword lives in the L1 now; VRAM write 133
  as before. Speedometer (Steve, 22:00): 1 bit 0.505, 2 bit 0.475, 4 bit 0.414, 8 bit
  0.806, 16 bit 0.780 - plus 12 / 18 percent at 8 / 16 bit over the read cache (the day:
  8 bit 0.567 -> 0.806, 16 bit 0.491 -> 0.780), while the three expander depths lost 3-5
  percent (0.534 -> 0.505 at 1 bit): there every packed write costs the expander's ~36
  clocks and the reads were already a small share; the small loss is unexplained (a
  write-through store's tag cycle in the compat, or noise). What is left at 8/16 bit is
  the write stream itself (133 ns a longword = the adapter's four clocks) and QuickDraw's
  own CPU work; at 1/2/4 bit the expander. Next: rtg_vram taking a streamed word every
  clock (writes 2x, cheap), then the ascal 1/2/4-bit framebuffer formats (no expander)
  or the blitter (M6).**
  CPU Info on the read cache: VRAM write 133 ns, read 466, and only ~140 of the read is
  the VRAM block - the rest is the island's round trip for a serialized read, which no
  VRAM-side change removes. So the 2 MB VRAM window is now data-cacheable WRITE-THROUGH
  in the core, although DTT0 ($F900C060) declares all of $F9 cache-inhibited serialized:
  `ap040_pipe_tg68k_compat.v` adds `mm_vram_d` (the window, data accesses) to the
  cacheable window (`cache_zwin`, so `fill_ok` too), masks the MMU's `mm_nocache` for it
  and lets the data fast path answer there (`dfp_vram` in `da_win`, `dfp_tci` ignored);
  `cb_win` (copyback) stays the RAM alone, so a VRAM line is write-through: every store
  goes straight out (posted, `mem_postok` already took the window) and updates the line
  if present. The DAFB's registers ($F98xxxxx, bit 21 set) are outside the window and
  keep their mode. A line fill of VRAM goes the island's fill path with the VRAM toggle
  (`b_fpv & b_fill`): new `fpv_rline[127:0]` through mac_bus.v / main.vhd / mega65.vhd,
  answered by `mac_vramfp` from its own cache (a hit: the four longwords one a clock,
  the first in the top bits as mac_sdram's fp_rdata; a miss: the block fetched first).
  COHERENCE: the CPU's writes never linger (write-through), so the scan-out, the
  expander and a future blitter always see them (once the island's queue drained,
  which a read of any blitter register guarantees). The other direction is M6's hard
  requirement: anything writing VRAM behind the CPU must either strobe the core's
  snoop port (`cache_snoop_stb/addr`, Minimig's chipset path, tied off in mac_bus.v;
  one strobe per 16-byte line would do, through a small FIFO instead of the 7 MHz
  level handshake) or the driver must CINVA DC after each operation. Today's other
  writers: the firmware's splash (before the ROM's CINVA at boot) and nothing else.
  tb_vramfp: a line fill from the cache, a line fill that misses; tb_vexp unchanged;
  the upstream core suite run against the changed compat (MACBUS = 0 there: the
  override is inert, the run guards the edit).
- **The adapter at one clock a word (M5 `vstrm1`, 2026-10-27 22:10; build M5-vstrm1-R6,
  +0.085 ns from REF M5-vramwt-R6 in 26 minutes, boots System 7 - the HDMI grab at 22:39
  caught Steve's Speedometer colour test drawing its rainbow right, the clock right too
  after the MEGA65 setup menu finally took 22:04 - and is the reference, has fw/; Steve's
  order for the evening: this, then the low-depth formats). Measured (Steve, 22:45): CPU
  Info VRAM write long 100 ns (was 133; read 100), Speedometer 1 bit 0.565, 2 bit 0.511,
  4 bit 0.434, 8 bit 0.822, 16 bit 0.797. The expander depths gained the most this time
  (+12 percent at 1 bit: the shadow words stream a clock each now), 8/16 bit two percent:
  the write is no longer the adapter's but the island's - 100 ns = ~3 bus clocks, the
  pop / toggle / ack cadence of its bus side per posted write - and the rest of the
  distance to the Quadra 605 (0.82 at 8 bit with reads and writes both at 100 ns) is
  QuickDraw's own instruction mix on this core (bit-field ops, misaligned accesses at
  333 ns), which the trace's PC ring could profile during the test. THE DAY: 1 bit 0.470
  -> 0.565, 4 bit 0.352 -> 0.434, 8 bit 0.567 -> 0.822, 16 bit 0.491 -> 0.797.** With the reads in
  the L1 the write stream is what is left at 8/16 bit: a longword cost the adapter's four
  clocks (133 ns), two a word, because `rtg_vram` went S_IDLE -> S_WRITE -> S_IDLE for
  every streamed word. Now a streamed write bypasses the FSM: while the port is idle and
  the client streams (`strm_i`, `sel_i`, `we_i`), the port's registers drive the Avalon
  write directly (`strm_wr`: address, data, byte enables, burst 1 combinational from the
  port; the FSM's own registered copies `avm_*_r` serve its other accesses) and the word
  is taken in the clock it is presented (`ready_c_o` = not waitrequest), one clock a
  word; the read-ahead line it may hit is updated as before. No registered ready follows
  a streamed take any more (the clients' `skip_rdy` only ever ignored it). The bench
  found the hole: the expander's own packed-screen word was now taken in the clock the
  expander first saw it (the client streams through S_PASS), so the expander waited in
  S_WAIT for a completion that never came and mirrored nothing - `mac_vexp` keeps an
  in-screen word off the streaming path (`v_strm_o`/`c_ready_c_o` gated with
  `in_screen`), so it goes the registered way the expander owns. tb_vramfp: the
  120-longword burst 360 clocks (was 417: the queue never fills, the island's 3 clocks a
  write are the pace now), the 1-bit packed word 34 (was 36); tb_vexp passes. Expected
  on the board: VRAM write long ~70 ns in CPU Info.
- **A PC profiler (M5 `pcprof`, 2026-10-27 23:00; build M5-pcprof-R6, +0.085 ns from REF
  M5-vstrm1-R6 in 3 minutes, boots, is the reference, has fw/; Steve's order: profile the
  Speedometer 8-bit test before choosing between the low-depth formats and the core).**
  THE PROFILE (23:25, 102,713 samples over the whole Color Benchmarks run, ~1,200 a
  second; `prof_color.txt` in the session's scratchpad, time-stamped): every test shows
  the same phases - a RAM loop at $9E32..$9E56 (64-byte bucket $9E00/$9E40: 27 percent of
  the 8-bit test's samples, 36 of the 4-bit, ~80 of the 16-bit), ROM QuickDraw loops, and
  30-60 percent IDLE seconds (the event loop $A08E and the ROM's idle code $4082A180 /
  $40829FC0: the test sleeps between its parts). The ROM hot spots, disassembled: $4082FFC0
  the masked longword fill (and (a1) / or / move.l (a1)+, then move.l d4,(a1)+ dbra - the
  solid fill), $4082CE00 the bit-field copy (bfextu (a4){6:32} + read-modify-write of the
  destination: CopyBits' unaligned case), $40829F80 a column-wise masked fill (move.l
  d3,(a4); adda.w d7,a4; dbra: one longword per ROW - every access a new cache line),
  $4083BC80 an edge sort, $40834E40 the line DDA (add/addx), $4080E180 the memory
  manager's block walk. The RAM loop is in the system heap (a System / enabler patch - the
  040 QuickDraw code with MOVE16 is the suspect) and the firmware has no way to read the
  Mac's RAM: the ROM loader writes the SDRAM only. Next: a QNICE read window into the SDRAM
  (sdram_ctrl's unused floppy port), a firmware dump command, then the loop's bytes.
  Also the Quadra 800 record in Speedometer's Comparison (Steve, 22:55): the real machine
  draws at 1.22..1.29 at every depth (that is the mark, not 1.0); CPU 1.31 vs our 1.59,
  but Dhrystone 1.45 vs 0.94, Permute 1.28 vs 0.87, KWhet 6.74 vs 3.65 - the call-heavy
  tests lose to the misaligned stack (push+pop 383 ns, Mac OS keeps SP at 2 mod 4) while
  Int. Matrix / Sieve / the sorts win 2.1..2.3 vs 1.3; FPU 0.81 vs 0.98; Disk 3.82 vs 1.90.
  The trace's PC fetch is free-running (pc_last follows the CPU every few clocks), but the
  status words cross to QNICE through `cdc_stable`, which only passes a value that holds
  still - so the old `pc=` of the status line was whatever happened to settle. Now
  `mac_trace` snapshots the PC at the freeze edge (`s_pc`, status words 8/9), like the
  counters, and the firmware's new serial command `h` samples it 256 times: freeze, wait
  ~2.5 us for the words to cross, print 8 hex digits, unfreeze - the UART paces it at
  ~0.8 ms a sample, which is uncorrelated with anything the Mac does.
  `CORE/tools/pcprof.py -t 15` sends `h` for a while and prints the share by region (ROM
  $408xxxxx, RAM, other), the top PCs and the top 64-byte buckets. No new hardware beyond
  the snapshot register; the ring is untouched (frozen for microseconds per sample).
- **A window into the Macintosh's RAM (M5 `ramrd`, 2026-10-27 23:50; builds M5-ramrd-R6 -
  reads came back constant: the controller runs a chipset slot only on ~chipDMA | ~chipRW,
  a read needs the DMA line low - and M5-ramrd2-R6 with that fixed, +0.085 ns each, the
  second is the reference, has fw/; the first serial command after a load is lost, send
  one more). THE ANSWER (00:35, 2026-10-28): $9D20..$9EFF is the "Enhanced QuickDraw" copy
  routine of the 040 System patches (the one Apple's note on the LC 475 / Quadra 605
  describes: MOVE16 for scrolls and solid copies): a computed entry into unrolled loops -
  eight `move16 (a4)+,(a5)+` and a dbra at $9E32..$9E56 (128 bytes an iteration), a
  sixteen-fold `move.l (a4)+,(a5)+` loop at $9E58, masked first/last longwords (eor/and/eor)
  at $9E18 / $9E84, the row step `adda.w d6,a4 / d7,a5` at $9E90. The profile's hot PCs are
  the MOVE16s themselves (27 percent of the 8-bit test, ~80 of the 16-bit). On this core a
  MOVE16 is four longword reads (the source line: an L1 fill when it is VRAM - now
  write-through cacheable - a hit when it is RAM) and FOUR POSTED STORES, and each store
  costs the island's bus side its 3-clock pop / toggle / ack cadence: ~400 ns of writes per
  16 bytes, before the reads. A Quadra 605 moves the line in one burst, ~480 ns all in.
  The levers, in order: (1) VRAM writes fire-and-forget at the island's bus side - a
  one-clock strobe `fpv_wr` with the queue's almost-full as backpressure instead of the
  toggle+ack per write (reads keep the toggles), so the bus side pops a write every clock:
  the queue's 8 words at a clock each become the limit, ~280 ns a MOVE16; (2) MOVE16 as one
  128-bit line store through the fast port (the core already holds the line in m16_buf),
  one pop per 16 bytes; (3) a 32-bit path into the adapter, two words a clock.
  The profile's hottest loop sits in RAM ($9E32..$9E56) and the firmware could only WRITE
  the SDRAM (the ROM loader). Now `mac_sdram.vhd` reads a word for QNICE through the
  chipset port the loader already drives: window 0xFFFE of the ROM device, word 0 / 1 =
  the SDRAM byte address (a Macintosh address + 1 MB; bits 15..1 and 24..16), a write to
  word 2 = go (a toggle crossing into the core clock), read word 2 = done (the done toggle
  back agrees), word 3 = the word. The maintenance writer's state machine gained M_READ
  (the address on the port with both strobes and the write enable off for two slots) and
  M_RDWAIT (two more, then `chipRD` - the controller reads every chip slot anyway - is
  taken); a read waits behind the ROM words in the FIFO. The firmware's `R` + 8 hex digits
  (a Macintosh byte address, collected like the filter digits, `_HCIO_RDUMP`) prints 128
  words; `CORE/tools/ramdump.py ADDR [-n blocks] [-d]` wraps it and disassembles with
  capstone. Check on the board: Macintosh $0000 is the vector table (ROM addresses
  $408xxxxx), then the loop at $9E00.
- **Fire-and-forget VRAM writes (M5 `vramff`, 2026-10-28; build M5-vramff-R6 from
  M5-ramrd2-R6):** lever (1) of the profile. The island's bus side used to run a VRAM
  write like any fast-port transaction: pop, toggle `fpv_req`, wait for `fpv_ack` (the
  adapter answered it in the same clock), see the ack, pop the next - three bus clocks a
  posted store, and a MOVE16 is four of them. Now `ap040_island.v` pops a VRAM write
  (`e_mvwr` = `e_mvram` and the entry's write bit) with a registered one-clock strobe
  `fpv_wr` next to the data lines, sets neither `b_fp` nor a toggle, and pops the next
  entry in the next clock (a write that wanted an answer - none under WRITE_BUF - gets
  `b_ack_tr` at the pop). `mac_vramfp.vhd` pushes the strobe into its queue without an
  acknowledgement (one push a clock: the strobe has priority over a toggled write in the
  same clock, which the island no longer sends anyway, and a toggled read is noted in the
  next clock - its lines hold). The backpressure is the registered `fpv_wfull_o` (14 or
  more of the 16 entries): the island holds a VRAM write while it is up, and may still
  deliver the two strobes in flight when it rises (one popped in the clock the flag was
  computed, one in the clock it reached the island), so the queue tops out at exactly 16;
  an `assert` in the adapter catches a push into a full queue in simulation. Reads keep
  the toggles, so a read behind strobed writes still waits for the queue to drain, and
  the cache-line update on a push is the same code (`v_push`). Plumbed through
  mac_bus.v, main.vhd (`fpv_wr_o`/`fpv_wfull_i`) and mega65.vhd. Bench
  (`CORE/sim/mac/tb_vramfp.vhd`, `ffburst` issues strobes as the island does, one a
  clock unless the flag was up at the edge): 16 strobes in 16 clocks (the toggled burst:
  48), 120 in 215 (was 360; the drain, ~1.8 clocks a longword, is the limit now), a read
  toggled in the clock after a strobe sees the write, a strobe updates a cached line,
  the counters see the strobes; PASS, the other benches and the upstream suite (86/86)
  unchanged. ELAB R6 OK. Build M5-vramff-R6 (incremental from M5-ramrd2-R6, WNS +0.085
  as the reference) boots System 7.5.3 to the Finder (HDMI grab 08:53, trace alive).
  MEASURED (Steve, 2026-10-28 evening, on M5-sonic2-R6, which carries it): CPU Info VRAM
  write long 66 ns (was 100 on vstrm1; the bench's forecast was ~70), VRAM read long 100
  (unchanged: the reads keep the toggles). 66 ns is two bus clocks an iteration, less
  than the plain ALU loop's 91: the posted store costs nothing any more, the loop runs
  at the pipeline's issue rate (move.l + subq + bne). Speedometer colour (same evening):
  1 bit 0.566 (vstrm1: 0.565), 2 bit 0.509 (0.511), 4 bit 0.434 (0.434), 8 bit 0.838
  (0.822), 16 bit 0.824 (0.797), average 0.634. The expander depths unchanged as
  expected; 8/16 bit +2/+3 percent only: the MOVE16 copy loop is half reads, and a VRAM
  read still pays its toggled round trip through the island's bus side, so the stores
  this removed were the smaller half of that loop's clocks. Next lever on this path: the
  reads (MOVE16's four longword reads of one line; a 128-bit line read is one fast-port
  transaction already on a cache miss, so the question is why the hot loop's source reads
  miss or wait), before any more write work.
- **Ethernet: the SONIC (M5 `sonic`, started 2026-10-28; build pending):** Apple's
  developer note for the Quadra 800 (read that morning for other reasons) lists the SONIC
  Ethernet controller at $5000A000 with its address PROM at $50008000, and the Quadra 800
  ROM carries Apple's own driver for it ("Quadra Ethernet Driver v1.0.4f1", sRsrc
  "Network_Ethernet_Apple_Sonic"), so a working chip model gives the Mac a network with
  nothing to install - Steve: "could you start that?". The model is `CORE/vhdl/mac_sonic.vhd`
  (replacing the register stub in mac_io.vhd): the 64 registers (16 bit, in the low word of
  4-byte slots - the driver reads base + 2 + 4 * reg; the high word reads 0 as QEMU's 32-bit
  read of a 16-bit register), the CAM, the PROM (the address bit-reversed per byte, IEEE
  802.5 order as Apple's PROMs; byte 7 = $FF - the XOR of bytes 0..5: QEMU q800's layout,
  which the ROM accepts; the address = Apple's OUI 08:00:07 + the FPGA DNA's low three bytes,
  `mac_eth.vhd`), and the DMA engine that walks the driver's lists in the Macintosh RAM
  through the SDRAM's second DMA port (mac_sdram `dm_*`, which the IDE board owned but never
  used - its engine refuses every transfer; the port now belongs to the SONIC, ide_board's
  ack is tied to its own request). Behaviour = QEMU hw/net/dp8393x.c, which boots Mac OS's
  ROM driver on QEMU's q800: the CR side effects (RST/leave-reset, RXEN/RXDIS, ST/STP, the
  TXP/RRRA/LCAM jobs clearing their bits when done), DCR/DCR2 writable in reset only, TCR
  and RCR keeping their config nibbles, ISR write-1-to-clear (clearing a SET RBE re-reads the
  RRA), the receive sequence (RRA entry at RRP with REA/RSA wrap and RBE at RWP, the EOBC
  last-packet test with LPKT and the RBA-full state, the EOL retry on LLFA, RBAE for a
  packet larger than the buffer, the RDA fields status/count/pointer/seq, in_use cleared and
  CRDA moved when the link goes on, RDE at EOL, RSC's low byte), the transmit sequence (TTDA,
  fields 1..6, fragments at 4+3i read byte-granular from any alignment into a 2 KB TX RAM,
  CRCI strips the data's own FCS, status written with PTX, the link at 4+3*TFC, TXDN at the
  list's end, PINT from the descriptor's config), LCAM (entries at CDP, CE read from behind
  them, LCD), the watchdog (WT1:WT0 at 5 MHz, TC). Two deliberate departures: PKTRX is
  raised with every packet when its descriptor is complete (the datasheet; QEMU raises it
  only when it moves on), and the padding bytes are not written (only the padded length
  counts). Memory format: DCR.DW picks 4- or 2-byte field spacing (the Quadra driver uses
  32-bit mode); the 16-bit field in the low half of a big-endian longword; packet buffers
  byte-exact from any even address through byte enables; Mac addresses through the djMEMC
  bank map (`f_map`, a copy of mac_rammap.v) + 1 MB; an address outside the RAM reads 0 and
  is not written. Frames come from Megamiga's RMII MAC (`eth_mac.vhd`, with `eth_clk.vhd`
  and `eth_dna.vhd`, plus the PHY management of the old eth_card.vhd: 10 ms reset, advertise
  100BASE-TX, autonegotiate, poll the link; all in `mac_eth.vhd` in mega65.vhd, `i_eth`)
  on its 50 MHz clock into an 8 x 2 KB ring in block RAM (bad FCS, runts and giants
  dropped, the length in the slot's first two bytes); the engine reads the ring a byte at a
  time (presented, read, placed: 3 clocks a byte, a DMA write per longword - ~5 MB/s, four
  times a real SONIC's wire) and the TX RAM is read by the MAC. **Coherency:** every DMA
  write is announced on mac_bus's `snoop_stb/addr` (tied off until now): the island drops
  the line from the 68040's data cache (the compat's existing snoop) and - new - from the
  L2 (`ap040_l2.v` `i_we/i_addr`: the tag at the index cleared blind through port B between
  stores, `s_rdy` low while one waits; a fill on its way to that line is poisoned). The ROM
  keeps DMA buffers on uncacheable pages (the developer note: Apple never used snooping, bus
  masters drive SC0/SC1 = no snoop), so the L1 should never hold them; the L2 is ours and
  would. Interrupt: `irq_o` = (ISR and IMR) /= 0, routed in mac_io.vhd as QEMU's glue does:
  classic mode = the NuBus slot 9 line (VIA2 port A bit 0 low + CA1, serviced as a level like
  the video's), A/UX mode = level 3 (new in `p_ipl`). Benches: `CORE/sim/mac/tb_sonic.vhd`
  (a RAM model on the DMA port with one driver and a poke port, a MAC model: PROM, reset
  state, LCAM + CAP readback, RRRA, a unicast frame into descriptor 0 with every field and
  the buffer bytes checked, a foreign frame dropped, a broadcast with BRD into the EOL
  descriptor -> RDE, the host extending the list -> in_use cleared and CRDA moving on, a
  two-fragment transmit with an odd-aligned fragment, the watchdog: PASS), `tb_l2.v` grew the
  invalidation (next to a store too: PASS), run_upstream 86/86. Bench findings worth noting:
  the bench's own frame was a byte short (a 64-byte frame as a 63-byte runt, dropped by the
  ring), the ring's read port is a 2-stage pipeline (address, RAM, register) which the
  first header reader got wrong by one, and clearing RBE must re-read the RRA only when RBE
  was set (QEMU masks the write with the ISR first) - the unconditional version fetched the
  second buffer under the second frame. Not done yet: a menu toggle (the PHY is always
  powered now, `eth_reset_o` follows the PHY reset), the PHASE register (fixed 0101, the
  MEGA65 default), loopback modes, the ISR's error bits (RFO/CRC/FAE), the ring at 100 Mbit
  bursts (8 slots; the Mac's driver cannot drain faster anyway). Same morning, for the
  second build: the loopback modes (RCR LB0/LB1: the frame goes into the ring instead of
  the wire - a copy on the MAC's clock with four bytes in place of the FCS, no size limit -
  TCR.CRSL set, the received copy's status gets LBK, as QEMU; bench case PASS) and the
  SONIC in the trace's status words 12..15 (frames sent & received, ISR, CR, the PHY's
  link; the `t` dump prints them as `eth=/isr=/scr=/lnk=`, TRACE_LINE 160 words), so the
  board can show from the serial port whether the ROM's driver initialises the chip and
  whether frames move. Build note: the first build (incremental from M5-vramff-R6) routed at
  +0.085 but `write_bitstream` failed with "Site type pointers for element PAD and routed
  site do not match" on three IOB sites - the Ethernet pins turned from tie-offs into real
  buffers (the MDIO inout above all), which an incremental implementation from the old
  checkpoint cannot re-site; the second build is a fresh placement: M5-sonic-R6 (+0.375,
  WHS +0.033, 30 minutes, saved with fw/) boots System 7 to the Finder (HDMI grab 11:42).
  Its trace words 12..15 read zero: mac_trace's QNICE read side returned zeros for words
  11..15 from before they existed (word 11 is dbg_q); fixed, third build: M5-sonic2-R6
  (+0.313, saved with fw/, THE CURRENT REFERENCE) boots to the Finder and its trace reads
  `eth=0000 isr=0000 scr=0094 lnk=0007`: the PHY's link up at 100 Mbit full duplex on the
  MEGA65's port (Steve's cable), the SONIC in its reset state (RST STP RXDIS) because
  nothing has opened the ROM driver yet, no frames. Next: Steve switches the Network
  control panel to EtherTalk; the trace then shows the driver's CR/ISR and the counters.
- **EtherTalk crashes the Finder - DMA against the copyback cache (M5 `sonic-coh`,
  2026-10-28 evening):** Steve picked EtherTalk in the Network control panel on M5-sonic2-R6
  and got "Sorry, a system error occurred. Finder, error type 10" (twice, the same way).
  The trace ring at the crash: the CPU EXECUTING DATA - the PC walking in 84-byte steps
  from $03A1E116 to $03A220A6 (the Finder's region near the top of RAM), every step a word
  write of 9A9A to $FFDD7AF0 and reads of $FFDD6AE0 (FFFF), then exception frames pushed
  at an SSP of $FFFFFFF0, then the halt (a double fault). The chip's status words: CR 0028
  (started, receiver on), ISR 1480 (CAM loaded, a packet received, the timer), 148 frames
  received, none sent. The second run, with the ring filtered to the SONIC's registers
  (`f50F0A000FFFFF000x50F0A016FFFFFFFF` - include the registers, exclude the ISR), holds
  the ROM driver's whole setup by register name (one ring entry per transaction, the
  first data word only: the driver writes longwords whose low word is the value, and the
  high word in the ring is the other half of the 32-bit address it swaps through - so TDA
  $00158FE8, RRA $00159320, RDA $00159344, CAM descriptor at $0015xxxx, the driver's code
  at $00148E2A-$00149722): IMR, CR, DCR, DCR2, SR, RCR, CTDA/UTDA, URRA/RRP/RSA/REA/RWP,
  ISR, WT0/WT1, CR (RRRA, polled), CRDA/URDA, CR, WT, ISR, CR, IMR, CR, CE, CDP/CDC, CR
  (LCAM, polled ~80 times), then ~45 identical interrupt services (ISR read, ISR clear,
  URDA read, WT0/WT1 re-armed, ISR clear: the chip's watchdog as the driver's tick) and no
  RWP write ever - no buffer refill. The RRA area in the SDRAM afterwards (`ramdump.py
  00159300`) holds no descriptors at all. THE GAP: Mac OS keeps RAM in copyback mode
  (CPU Info's PTEST), the driver writes its RRA/RDA/TDA through the data cache, and the
  SONIC model's DMA reads the SDRAM behind it - a real Quadra snoops the 68040 (an
  alternate master's read gets the dirty line, a write sinks into it). This core had no
  snoop read at all and spared dirty lines on a snoop write ("nothing but the CPU writes
  that memory" - ap040_cache.v's premise), so the chip read stale receive-buffer pointers
  and DMA'd 148 frames over live memory (the 84-byte pattern is frame-sized). Whether the
  stale RRA was the first domino or a DMA path bug is what the SONIC Test app settles
  (below); the gap is real either way.
  THE FIX - a coherency handshake before every DMA access: `mac_sonic.vhd` p_dma asks the
  island first (`dc_req_o` toggle with `dc_we_o`/`dc_addr_o` held, through mac_bus.v's new
  `dc_*` ports, main.vhd wires them) and issues the SDRAM access only after `dc_ack_i`.
  `ap040_island.v`: the request crosses into the CPU clock (2 FF), the CPU side raises the
  compat's new `cache_dma_pend/addr` and waits for `cache_dma_wait` to fall, then (a write)
  invalidates the line like a chipset write (the existing snoop path: L1 row clear + the L2
  `i_we`), then toggles `c_dc_done_t`; the bus side (3 FF) waits until the queue has
  drained to the fast port (`b_empty`, no transaction open) and toggles `dc_ack`. The
  compat (`ap040_pipe_tg68k_compat.v`): the DMA agent is a second client of the cache's
  walker port `wk_pend/wk_addr/wk_wait` (M68040UM 3.2.5: a table search pushes the dirty
  line first - C_WLOOK/C_PUSH, exactly the mechanism needed): `dma_hold` takes the port
  while no walk is pending, `dma_gap` keeps wk_pend low one clock afterwards so `wk_chk`
  clears before the walker's own request, the MMU sees `wk_wait | dma_hold | dma_gap`.
  Cost: 12-16 bus clocks per DMA access when nothing is dirty, 43-55 with a push; the
  window a real 68040's sink does not have (the CPU re-dirties the line between the push
  and the DMA write) stays - the SONIC's descriptor fields are disjoint from the driver's,
  so it is theoretical there. The old `snoop_stb` pulse of mac_sonic is gone (the handshake
  invalidates); the ports stay for a future agent (the blitter, M6, has the same need).
  FOUND ON THE WAY (the L2, `ap040_l2.v`): a store the island decided on in the clock of
  an L2 invalidation (`i_we`, the DMA write's) and presented in the next was DROPPED by
  the L2 (its s_rdy fell with i_pend one clock later than the island's decision) while the
  island believed it taken - a stale line in the L2, seen in the bench as a stale return
  address popped from a stack line (the CPU re-ran a test's prologue). Fix: a presented
  store is always taken, the invalidation yields to it (`i_go` needs !s_we), `s_rdy` falls
  in the i_we clock; tb_l2 has the case. This bug was live since the SONIC's L2
  invalidate (sonic) - every DMA write next to a CPU store could stale the L2.
  BENCHES: `tb_sonic.vhd` answers the handshake (3 clocks) and checks the address and
  that every DMA write asked first (PASS); NEW `CORE/sim/mac/tb_dmacoh.sv` +
  `move16_asm/dmacoh.s`: the real island (as tb_move16.sv builds it, below), the program
  under Mac OS's MMU setup dirties lines in copyback RAM and the bench plays the DMA agent
  through dc_req/dc_ack: a dirty line read by DMA sees the CPU's words (the push, 43
  clocks), a dirty line overwritten by DMA is read back by the CPU as the DMA's words (55
  clocks; the L2 bug's red leg), a line in the L2 dirtied then read by DMA, a clean line in
  L1 and L2 overwritten by DMA (16 clocks; the CPU reads the DMA's, not the L2's): PASS;
  in `run.sh` (needs vasmm68k_mot). ELAB R6 OK (before the L2 fix; the build checks it).
  THE SONIC TEST APP (`CORE/sonictest/`, Retro68 in Docker like sdtool, on the tools ISO
  as "SONIC Test"; written by a subagent to the register semantics of mac_sonic.vhd):
  the chip in MAC loopback with its own frame; the probe: RRA entry 0 -> buffer X, CPUSHA
  DC, the entry read back (the line into the cache), entry -> buffer Y (a store hit, dirty
  only), CR=RRRA, then CRBA0/1 say which pointer the chip read - X = the SDRAM copy (no
  coherency), Y = the cache's (coherent); the frame is sent only if the pointer is one of
  the app's buffers; two runs with the roles swapped; prints PTEST of its block, the TDA/
  RDA fields and ISR. On M5-sonic2-R6 it should say X; on the sonic-coh build Y, and the
  frame must land in the buffer. Needs a card trip for the ISO.
  BUILD: M5-sonic3-R6 (incremental from M5-sonic2-R6: no I/O change), WNS +0.088 / WHS
  +0.033, saved with fw/, the reference. FIRST FIELD RESULT of the SONIC Test app, still on
  sonic2: "the chip read neither pointer" with every DMA read returning 0x33333333 - an app
  bug, not the hardware: it programmed RSA/RRP/REA/RWP/CRDA/CTDA/CDP and the descriptor
  links as offsets from the descriptor area instead of the low 16 bits of the address (the
  chip's address is URRA:RRP), so the chip read from $00150000 on (fixed, 034cb98). ALSO
  LEARNED: `ramdump.py` ('R') resets the whole core before it reads, so the Mac reboots and
  the ROM's RAM test overwrites memory during the dump - every SDRAM dump above (the "junk"
  at the RRA, the descriptor "shift") is void; the ring and the Mac-side app are the
  observers (memory file). THE PROOF (the fixed app, 2026-10-28 ~21:50): on sonic2 run 1
  "chip read ptr = X (SDRAM copy) - DMA does NOT see the data cache" (and the chip received
  a 558-byte LAN broadcast into X, wrote the descriptor back: both DMA directions work; run
  2 read Z, a sequencing effect of run 1's packet having moved the RRA on); on sonic3 both
  runs "the chip read the cache's copy - DMA coherent with the data cache", run 2 "frame in
  X (120 bytes match)" with the four zero FCS bytes: the looped frame went TX DMA -> MAC
  loopback -> RX DMA into the buffer the CPU's cache named.
  ETHERTALK ON SONIC3 (22:00-23:00): no crash any more, but "Switching your AppleTalk
  connection. One moment, please." for ever. The ring, filtered to the SONIC's registers
  (the value halves: include `f50F0A000FFFFF000`, exclude the CR's first half
  `x50F0A000FFFFFFFF` - a longword access is logged as ONE entry with its first half's
  address and data unless that half is excluded, then the second half is logged with the
  real value), the loop watch on the poll (`w50F0A0020024`, armed AFTER the reset: `r`
  rebuilds the filters through the watch's own buffer and wipes the pattern; the firmware's
  'w' now arms at once as a loop detector - the newest 8 entries must match, 83bf01a - the
  old 'W' spin gave up after 10 s): the ROM driver's whole sequence with values - DCR 8023,
  RCR E000, one RRA entry at $00159334, RDA $00159344, TDA $00158FE8, CAM $00159320, IMR
  66F1, a 10 s watchdog re-armed on every tick (WT 02FA F080), LCAM polled 178 times
  (CR 0228 -> 0028), timer ticks with PKTRX from the LAN, RCR rewritten to 0281 (MAC
  loopback), a transmit (CR 0028 read, TXP written, TXDN), the looped packets received,
  RCR back, then `CR = 0004` (RXDIS), CR read 0024, `CR = 0001` (HTX), CR read 0024, and
  the poll of the CR at $00148E00 for ever with ISR's TC pending and the handler never
  running. THE BUG: the model cleared HTX the moment it was written; the datasheet samples
  HTX "after writing to the TXpktstatus field" (so it stays set while nothing transmits),
  QEMU never clears it but by reset, MAME clears it at the next TXP command - and the
  driver polls the CR until it reads HTX back. The DP83932C datasheet (TL/F/10492, fetched
  as `dp83932c.pdf`): RXDIS "The RXEN bit is reset when the receiver is disabled" (RXDIS
  stays; Linux's sonic_init saw CR 0024 on real hardware, the 2020 "Fix command register
  usage" patch), ST/STP reset each other, TXP cleared at the end of the list / after a halt
  / on abort, the watchdog "rolls over from 0000 0000h to FFFF FFFFh" and continues (clocked
  at TXC). FIX (mac_sonic.vhd): HTX stays set in the CR until the next TXP (MAME) or a
  reset; tb_sonic checks it. Build M5-sonic4-R6 (incremental from M5-sonic3-R6, WNS +0.175 /
  WHS +0.033, saved with fw/, THE REFERENCE). **ETHERTALK SWITCHES (2026-10-28 23:35):** the
  Network control panel shows "EtherTalk Built In", EtherTalk version 2.5.7, "Current Zone:
  < No zones available >" (no AppleTalk router on the LAN - right), and the chip's
  counters right after: 37 frames sent, 149 received, CR 0028 (receiver on, timer
  running), ISR 1000. The ROM's own Ethernet driver runs on the SONIC model end to end:
  init, CAM, loopback self-test, AARP/NBP on the wire. Next: an AppleShare server
  (netatalk 4 on a Pi/VM with the TrueNAS share) to see in the Chooser.
  Also seen: the SONIC's slot interrupt line in main.vhd's dbg word read 0 while ISR had only
  LCD (not in IMR) - consistent; and the island's fast-port counter stood still during the
  poll (the loop and the VBL run from the caches).
  MACTCP PING ON SONIC4 (Steve, 2026-10-29 00:40): replies, but with holes - seq 1-3 lost,
  seq 6-13 answered in one burst 8.7 .. 0.7 s late (a second apart: queued), then 7-200 ms.
  The ring over a ping run (the value halves of all registers): every received packet is
  serviced at once (ISR 1400 -> clear PKTRX -> URDA read -> watchdog re-armed -> ISR 1000
  twice = the dispatcher's loop), but in 88 services NOT ONE CR access: no TXP, no TXDN -
  the driver had a transmission it believed in flight and queued the replies; the burst is
  AppleTalk's next periodic packet issuing a fresh TXP that sent the whole chain. THE BUG:
  the datasheet's dynamic append (3.5.4: the host appends to a list in transmission, clears
  the last link's EOL and re-sends TXP; the SONIC re-reads the link when it reaches the end)
  - the model's ES_TX_DONE cleared j_tx, so a TXP written while the engine was between its
  link read and the end was lost, and the appended descriptors waited for the next command.
  FIX: a TXP during a transmission sets j_txr; at EOL with j_txr the link is read once more
  (the host may have cleared EOL behind the first read); at the end CTDA = the link's target
  (QEMU) so the next TXP starts at the appended slot instead of re-sending the last frame.
  tb_sonic: TXP twice while the list runs = one frame and CR.TXP clear; a descriptor at the
  EOL link's target then TXP = it goes alone. Checked against the datasheet (3.5.4): on the
  real chip a TXP during a transmission "has no effect" - nothing queued, nothing kept; the
  appended packet is reached through the link the host cleared EOL on, or by the next TXP
  from CTDA = that link (3.5.3.1: "CTDA <- TXpktlink, loaded after all fragments have been
  read and successfully transmitted", not when HTX halted it - 76fe8b1); the chip's gap
  between the final link read and the TXP reset is a few clocks, the model's is a DMA
  through the coherency handshake, hence the one re-read. BUILD M5-sonic5-R6 (the TX fix,
  the Ethernet toggle - config item 29, OPTM_SIZE 33, MENU_HEAP_SIZE 736, mac_eth enable_i
  = the PHY in reset and no frames - and the Disk/CD lines with the auto-mounted names;
  incremental from M5-sonic4-R6 after Vivado's incremental SYNTHESIS segfaulted in "Cross
  Boundary and Area Optimization" - always NO_REF_SYNTH=1): WNS +0.175 / WHS +0.033, saved
  with fw/, THE REFERENCE; without the HTX/CTDA corner (76fe8b1, the next build). ON THE
  BOARD (00:10-01:30): the Ethernet toggle works (ticked: link 0007 and the frame counters
  moving; unticked: link 0000 and the counters frozen across dumps). The Disk/CD lines still
  say "<Load>": HELP_MENU_INIT zeroes OPTM_HEAP ("calculated and activated inside
  HELP_MENU"), so the heap exists only after the menu was opened once - DISK_AUTO_NAME at
  PREP_START finds 0 and skips; needs a hook when the heap is ready (a small M2M exception
  in HELP_MENU, or a deferred fill from HANDLE_CORE_IO). MacTCP's control panel now opens
  with error -39 (eofErr reading the cdev) - its file was probably damaged by the reset I
  gave the Mac while Steve was configuring it (the earlier EtherTalk-trace 'r's); Disk
  First Aid from the CD boot refused the startup volume, a reinstall of MacTCP from the CD's
  Installer is the next step, and if a fresh one also fails the disk path is suspect. The
  ping retest on sonic5 is therefore still open (01:30, Steve to bed).
- **What a MOVE16 costs (M5 `move16bench`, 2026-10-28 evening):** after vramff the
  Speedometer gains were +2/+3 percent at 8/16 bit only (the copy loop is half reads), so
  before another lever: a bench of the whole island. NEW `CORE/sim/mac/tb_move16.sv` +
  `run_move16.sh` + `move16_asm/move16.s` (vasm): the real `ap040_island` with MegaMac's
  parameters (CPU040_OPTS 311, MISPLIT, WRITE_BUF, FASTRAM, MACBUS, L2 IDX 14) on its two
  clocks (42.037 / 28.375 MHz, 1 ps units), a model of sdram_ctrl's fast port (the 16-state
  slots at 113.5 MHz, a line read = two consecutive slots, a write one, a refresh every
  16th) and of mac_vramfp (the 16-entry queue drained two clocks a longword, the 16-line
  read cache, a block fetch of LF_LAT=24 + 16 clocks); the program sets the machine up as
  Mac OS does (caches on, DTT0 $F900C060 / DTT1 $807FC040, the MMU on with 8 KB pages, RAM
  copyback, the ROM write-through, I/O serialized), copies Speedometer's loop (8 x MOVE16
  (a4)+,(a5)+ an iteration) to RAM at $9D00 and runs 256 iterations (32 KB) three times;
  the window is a word write to $50F3DFF0. RAM -> VRAM, source cold (pass 1): 55.1 CPU /
  37.2 bus clocks a MOVE16 (12 MB/s), 2052 fills at 25.5 CPU clocks each, 39 percent of
  the clocks waiting for an answer, SDRAM toggle-to-ack 8.2 bus clocks; source warm in the
  L2 (passes 2/3): 32.3 CPU / 21.8 bus clocks a MOVE16 (20 MB/s), every fill an L2 hit at
  3 clocks, 0 percent waiting. SO: with no memory wait at all a MOVE16 still costs 32 CPU
  clocks in the core - the MOVEM sequencer that runs it (four reads through the load path
  one a clock, four stores) is the floor, the SDRAM fill adds 23. The levers, in order: the
  core's MOVE16 (a line read as one 128-bit fill into the buffer instead of four loads,
  the stores as one line store), then prefetching the next line on a sequential fill
  (the L2 or the island: the fill round trip is 25 clocks, of which the SDRAM's own two
  slots are ~8). THE OTHER CASES (same bench): VRAM -> VRAM 77.4 CPU clocks a MOVE16 in
  every pass (8 MB/s) - the source lines are VRAM line fills through mac_vramfp (49 CPU
  clocks each, 60 percent of the clocks waiting; the adapter's read cache serves every
  second line, the other fetches a 32-byte block: 1024 hits + 1024 misses, 25.9 bus
  clocks toggle-to-ack on average; VRAM lines never enter the L2, l2_ok). RAM -> RAM 66.3
  cold / 36.3 warm: the destination stores miss the copyback L1 (no write-allocate in
  this core) and go to the SDRAM one longword each (8193 writes at 2.3 bus clocks: the
  queue absorbs them, four extra CPU clocks a MOVE16 over the VRAM strobes). So a
  CopyBits from an offscreen RAM buffer onto the screen (Speedometer's case) sits at
  55 clocks a MOVE16, a screen-to-screen scroll at 77, both memory-bound on the SOURCE
  fills; with the source warm the core's 32 remain.
- **The boot picture (M5 `splash`, 2026-10-26, build pending):** the start used to be a
  black screen for the ROM load (1 MB through M2M's byte-wise `f32_fread` loader, seconds)
  and the mounts; Steve asked for the MegaMac logo there. `/megamac/splash.bin` (256-byte
  header "MMSP" + version + width + height, then 16-bit 1:5:5:5 big-endian pixels;
  `CORE/tools/make_splash.py` makes it from a PNG with its own decoder, no Pillow;
  `CORE/splash/` holds the logo and the file) is read by the firmware right before the
  ROM auto-load: **M2M exception 24 `pre-autoload`** - `shell.asm` calls a new core
  callback `PREP_AUTOLOAD` between `HELP_MENU_INIT` and `CRTROM_AUTOLOAD` (the card is
  mounted, the settings file read; other cores would need a `PREP_AUTOLOAD RET`).
  MegaMac's `SPLASH_LOAD` (code bank 3 `BANK_MAC`, `B3_SPLASH_LOAD`) copies the pixels
  into the HyperRAM behind the VRAM's first 256 bytes through `M2M$HYPERRAM` (4K-word
  window 0x200 = byte $400000; a word per two file bytes, the first byte low, which is
  the HyperRAM order of the Mac's own 16-bit writes - if the board shows swapped colours,
  `make_splash.py --swap` makes a file in the other order, no core change), then writes
  the new QNICE device `C_DEV_MAC_SPLASH` 0x010D (word 1 width, word 2 height, word 0 bit
  0 on; bit 1 reads back "on the screen"). `mac_dafb.vhd` (`spl_*`): while on and the CPU
  has not drawn (`vram_seen`, which the Mac's reset clears), the framebuffer outputs are
  the picture - 16-bit format, base VRAM + 256, stride 2w, the expander off; the first
  4096 VRAM writes end it and `spl_done` keeps it ended across Mac resets until the
  firmware drops the bit (a later picture re-arms it). All of it registered inside i_dafb
  because CORE.xdc's false path to the scaler clocks covers only i_dafb's registers (the
  M4 lesson). `p_rtgv` in mega65.vhd picks the HDMI mode of the configured MONITOR while
  the picture shows (832x624 -> 1024x768, 1152x870 -> 1080p30, 512x384 -> 1024x768, VGA
  -> 640x480), so the Mac's own screen comes without a second mode change; the picture is
  centred 1:1 by M2M exception 23 (with Native resolution off it is scaled). A missing
  file: black as before; a bad one: a log line. 256x256 loads in ~0.7 s (a byte per
  `f32_fread`); a fast loader (extent map + the SD engine, which would also take the ROM
  load from seconds to a fraction) is the follow-up.
- **M7 note (Steve, 2026-10-25): the 3D unit should be a tile-based renderer, PowerVR
  style.** The HyperRAM gives ~160 MB/s and the scan-out takes 50..100 of it; a Voodoo-style
  immediate renderer reads and writes depth and colour in external memory per fragment, at
  640x480 with the usual overdraw more than exists. A 32x32 tile at 16-bit colour + 16-bit
  depth is 4 KB = two block RAM tiles: depth never leaves the chip, each tile's colour is
  written once, textures are the only external traffic (through a texture cache in block
  RAM). The price: binning - all triangles of a frame sorted into per-tile lists in the
  SDRAM before any tile is drawn, so the frame renders at the buffer swap (Glide games
  draw a frame, then swap; a mid-frame read-back of the colour buffer would force an early
  flush). Budget after the L2: 124 block RAM tiles.
- Open: Eric's Solitaire Sampler (CD Extras) hangs at launch - the menu bar appears, then the
  CPU loops in the ROM's Memory Manager block walk (`4080DE04`, the same block header read
  over and over, `$A6C1A`); VBL and ADB keep running. A corrupted heap, cause unknown (the
  core's cache/alignment paths or the 1-bit screen where the game expects colour).

**Open for M4** (in this order): hardware test with a CD image and a blank disk image on the
SD card; the images remembered in the settings file and mounted at start (cfg-strings, as
Megamiga's profiles do), SPACE to eject the CD (UNIT ATTENTION / media change for the Apple
CD driver), the write-protect flag; READ TOC in MSF for audio CDs is not done (data CDs only).

## M0 result (2026-10-21)

Stock Megamiga 0.6.4 (`33df1e8`) builds for the R6 under Vivado 2026.1 in the
Docker container: synthesis 16 min, implementation 39 min, no critical warnings
of ours (the 10 `IOB=TRUE` ones are upstream's). The first pass missed timing
by 14 ps setup (framework HDMI MMCM reconfiguration) and 7 ps hold
(`hr_d_io[4]` -> IDDR, the known framework HyperRAM input); re-roll attempt 2
(place ExtraTimingOpt, route Explore, 44 min) closed it at WNS +0.069 /
WHS +0.026 - the same path and the same winning attempt as in Johan's log.
Two script fixes were needed: `make_qasm.sh` (upstream keeps it local) and
reading the impl_1 status before the hooks are cleared (2026.1 marks the run
Out-of-date otherwise, which skipped the re-roll). Reference build saved as
`~/megamac-builds/M0-megamiga-R6` (synth + opt + re-roll checkpoints,
bitstream, firmware images, logs); `.cor` there too. **Hardware-confirmed 2026-10-21**: loaded over JTAG with `m65rs jtag bit`, the menu opens with Help on HDMI, keyboard works, both SD slots detected (SD0 4-bit, SD1 SPI 25). Note for the bench: with no Kickstart on the card the Amiga stays stopped behind a BLACK screen until Help opens the menu - that is normal, not a dead core (cost us an evening).
`coretool` (python, from mega65-tools) in `~/megamac-builds/tools`. Next
builds: `REF=M0-megamiga-R6 CORE/docker-build.sh R6`.

## Build setup on this Mac

Vivado 2026.1 runs in the `m65build` Docker container (x86_64 under Rosetta)
with `~/Documents/vivado-on-mac` mounted as `/home/user` and this repository
as `/core`, the same setup as mega65-core's `m65build/run-build.sh`.
`CORE/docker-build.sh [R6]` compiles the QNICE assembler inside the container
and runs `CORE/build_all.sh`. A mega65-core R6 bitstream took about 2 h 15 min
there (2026-10-20), so expect 2-4 h per MegaMac build. The `.xpr` files are
Vivado 2022.2 projects; 2026.1 opens them in batch mode (first proof: M0).

### 2026-10-29: the "fragmented image" that was a cache hole - LAN frames crash the Mac

The day started with a damaged volume (MacTCP's control panel -39, the Installer refusing
the disk) and boots that misbehaved only when disk.img sat in pieces on the card. The pieces
were a red herring, cleared by three benches and the board's own counters; the cause is in the
island's data cache and needs received Ethernet frames to bite.

**What was checked and cleared.**
- `disk.img` on the card was in 33 pieces (31 of them the first 2.4 MB: HFS's boot blocks,
  bitmap, extents and catalog trees). `scratchpad/fatext.py /dev/rdisk4s1` parses the card's
  FAT on the Mac (`sudo chmod o+r /dev/rdisk4s1` first; the raw device is root-only even
  outside the sandbox). A one-piece copy: fill the holes with a dummy file first, macOS's
  allocator takes them (`disk.old` on the card keeps the 33-piece original for benches).
- `CORE/sim/mac/tb_ideng.vhd`: ide_engine alone with that extent list, 567 random READ/WRITE
  SECTORS incl. preempted transfers: PASS. `tb_fragdisk.vhd`: the whole chain mac_esp ->
  mac_scsi -> ide_board (engine, rings, map) -> an SD engine-port model, 911 transfers: PASS
  (needs `qnice_csr_sim.vhd`, the framework's CSR with `char_index_v` allowed to be 0, and a
  firmware stand-in that answers the RIPPLE board's first, forwarded command: the board maps
  its registers in at the first write, so that command goes to the firmware - on the board
  too, `forwarded` = 1..2 per boot). The firmware's `FAT32$FILE_MAP` run in the QNICE emulator
  on a synthetic FAT32 image with the card's exact chain (`scratchpad/fmap`): the 33 extents
  exact. `run_frag.sh` runs the three nvc benches.
- The `d` serial command now prints the engine's unit-0 registers, its statistics (taken /
  forwarded / failed), both SD host controllers' register 6 (retries, native/slow) and the
  mounted images' first clusters: through a boot of the 33-piece image, 0 failed, 0 retries,
  no mode fallback. The card sits in the back slot in SPI mode (the boot firmware's).
- Automated boots (`scratchpad/bootcycles.py`, reset + 150 s + DSErrCode $AF0 + the ring's
  PCs) of sonic4 and sonic5 never crashed: every boot stops at System 7.5.3's "This computer
  may not have been shut down properly" alert, which waits for Return (every unclean stop
  brings it); the ROM self-test after a cold reset is 20..57 s (the 128 MB RAM test), a warm
  restart skips it. The one boot that reached the desktop idled fine for 10 min.
- The MacTCP file itself: its resource map ends 12 bytes past the catalog's length (`hcopy -m`
  + a header check) - the data written, the catalog's length not: an unflushed catalog node at
  a hard reset (my JTAG reload of a running Mac) explains it as well as a lost write would.

**The trigger: received frames.** A UDP broadcast flood from this Mac (`scratchpad/rxstress.py`,
200 frames/s to the subnet broadcast; the SONIC's `eth=` counter in the trace status confirms
they arrive) kills the Mac within ~30 s of EtherTalk coming up - bus error, F-line, PCs made
of stack words (27002704) - and it restarts by itself (the driver closes the SONIC, PRAM
saved, DSErrCode FFFF in the POST), five times in five minutes. Without the flood: nothing.
The SONIC model under the same overload (`tb_sonicflood.vhd`: the ROM driver's setup, small
buffers, 48 frames with and without host service, every DMA write checked against the host's
structures): PASS. The trace watch cannot catch the crash on the board: the handler's
DSErrCode write and the vector fetch are cache hits, not bus cycles (a new single-shot watch
'g' + 12 digits, any of the newest 256 entries in a tight spin, exists now for uncached targets).

**The reproduction: `tb_dmastress.sv` + `move16_asm/dmastress.s` (`run_dmastress.sh`).** The
island with the MMU on and the data cache copyback runs a self-checking loop (ATC flushed
every iteration, lines filled from a region the bench's DMA agent writes at random through
the coherency handshake, a table checksummed, a work region dirtied and verified, calls with
a pea'd value under a movem frame) while level-2 interrupts, held until the handler
acknowledges, arrive at random. Results: stack aligned, DMA + 2,800 interrupts: clean. Stack
at 2 mod 4 (Mac OS's): interrupts alone clean through 4,000, DMA alone clean, DMA +
interrupts: corrupted within 16..80 iterations - the pea'd value under the frame, or a fault
exception. Bench lessons on the way: a level interrupt withdrawn before it is served is
dropped, as on a real 68040 (and a withdrawal during the acknowledge is a spurious
interrupt), so the device must hold the line; handler addresses must be taken PC-relative
(the program is linked at $400, runs at $40800400); a `$finish` monitor must wait for the
program to start.

**The mechanism, from the event log of seed 1.** The stack line $3DFF0 is written to memory
twice: the misaligned pushes (`pea`, `bsr`, `movem` on the 2-mod-4 stack, split by MISPLIT 1
into aligned word stores) go out as individual word writes with the right values; then a
full-line push of the same line comes out with the OLD content - the two interrupt frames
pushed there before - and overwrites them. The frames (aligned stores by the exception
entry) had merged into the copyback line and dirtied it; the pieces' row invalidate was
displaced by a DMA snoop to the same set (`store_inv_lost`), the stale line stayed valid,
the next piece merged into it, dirty again, pushed later. Every ingredient is a Mac fact:
the supervisor stack at 2 mod 4, interrupts at the SONIC's frame rate, DMA invalidations
through the coherency handshake. Production has MISPLIT 1 since 2026-10-26 (`mac_bus.v`); the
hole is in every build since, the SONIC's interrupt rate made it visible. Also measured: a
coherency request can wait 365,672 bus clocks (13 ms) behind a busy table walker -
starvation of the DMA, not corruption, to look at with the fix.

**Next.** The structural fix is the open core item: a longword at 2 mod 4 inside one line
served as ONE cache access (only a line crossing split), as a real 68040 does - no split
pieces, and the 383 ns push/pop gone. MISPLIT 2 (stores whole and uncached, the setting
before 2026-10-26) fails in this bench at once with an illegal instruction in the DMA region
(marker 1, all seeds): either the bench's SDRAM model does not take a whole misaligned
longword, or that path is not clean either - to be understood before it is proposed as a
band-aid. `tb_dmastress` is the regression bench for both.

**The hole, exactly, and the fix (2026-10-30 00:30, probes into the cache in `tb_dmastress`).**
In the cycle a copyback merge commits (`st_merge`, the first C_PASS clock of an update-path
store), a DMA snoop to the SAME row clears the row's valid bits on port B. The merge's guard
looked only at the registered `st_snooped`, which is set from the acceptance window and from
that very cycle - visible one clock later. So the merge went ahead: it wrote the way and
marked it dirty while the same edge cleared its valid bit - an invalid, dirty way. The next
pieces missed (the row invalid) and drained to memory, correct; the next miss of the row
found a dirty victim and pushed it: the way's stale words (the old interrupt frames plus the
one merged piece) over the memory, then filled the line back from the corrupted memory.
`ap040_cache.v`: `snoop_st_row_now` (snoop_wr to r_row in this cycle) refuses the merge of a
clean-way hit - the store drains, the row is gone anyway, the registered st_snooped re-issues
the row invalidate as before; a dirty way, spared by the clear (vb_keep), keeps merging.
The aligned stack is not immune either (the pre-fix script run corrupted the handler's
counter through aligned stores). With the fix: `run_dmastress.sh` all six cases and seeds
1..4 of the 2-mod-4 storm (seed 1 the one that failed) PASS, `tb_dmacoh`, `tb_l2`,
`run_fdiv_irq.sh`, `run.sh` PASS. **M5-sonic6-R6** = this fix + the CTDA corner (76fe8b1),
incremental from sonic5 (NO_REF_SYNTH), WNS +0.098, saved with its `fw/`. Loaded 2026-10-30
00:50 onto a crashed sonic5; the LAN flood that killed sonic5 five times in five minutes is
the acceptance test. `run.sh` compiles tb_dmacoh through the hoisting wrapper now (it had
been failing silently). Next: the in-line misaligned access (one cache access for a longword
at 2 mod 4), the performance item, as its own change and build.

**sonic6 on the board under the flood (2026-10-30 01:00).** Three runs of the 200-frames/s
flood: the first (started right after the JTAG load, during the boot) showed the restart
cadence of sonic5; the second crashed once at 33 s and its restart hung in the ROM's startup
with Ticks ($16A) frozen - the VBL interrupt (VIA1 CA1 from the DAFB) did not come back after
the runaway code had scribbled the video registers, so the ROM's 15-tick waits never end (a
separate item: the restart path must reset the DAFB, or the ROM re-enables it only on a hard
reset); the third and fourth, after a plain `r`: 15 minutes, 150,000 frames, DSErrCode never
left 0000/0028 - no crash, but the boot crawls: 10 minutes to get four extensions in,
"Starting up..." the whole time. The flood swamps the machine (an interrupt per frame, and
the coherency handshake's 13..39 ms waits behind a busy walker starve the SONIC: RX
overruns, RBE/RBAE re-arming). Without the flood sonic6 boots and runs as before. Open:
the one unexplained restart between runs, the VBL after a crash-restart, the DMA starvation
(give the handshake a bound or priority), the in-line misaligned access.

### 2026-10-30: the in-line misaligned access (MISLINE) - one cache access for a longword at 2 mod 4

The open core item, done right after the cache fix. A real 68040 serves a misaligned access
inside one 16-byte line in a single cache access and splits only a line crossing; the
island's bus unit (MISPLIT 1, since 2026-10-26) split every one into pieces (a long at 2 mod
4 into two words, others into bytes) the cache served one by one - the 383 ns push and pop,
and the pieces were what the snoop race of the day before bit.

**Design.** `ap040_pipe_bcu.v`: `misal()` splits only when `lcross()` says the access crosses a
line (`a[3:0] + tail > 15`); a page crossing (`crosses()`) is split as before. `ap040_cache.v`:
the classification gains `acc_mis`/`in_line_mis`/`fits` (fits_long or a misaligned access
inside the line); `bypass` and the update path (`st_upd_ok`) use `fits`, so such reads and
stores take the cached paths. A hit (`C_LOOK`) of a two-word access captures the first word
(`mis_lo`) and the hit way (`r_hway`), reads the second word (`mis_rd2` on the data port,
`cd_ridx` = the next word) and answers from `C_LOOK2` with `mis_extract` (one cycle more than
an aligned hit). A fill captures the next word too (`fill_hold2`) and `C_TAGW` answers from
both. A store's merge writes the first word with `mis_merge_lo` in the merge cycle, reads the
second (`mis_rd2`, the DATA bank: a store's r_bank is stale - the first run merged an I-bank
word into the stack line and the RTE popped X) and writes it with `mis_merge_hi` from
`C_MERGE2`, after which the FSM is idle; the dirty bit, the snoop guards and the posted drain
are the first cycle's as before. A misaligned store that misses, or is to a write-through
page, drains to memory with its real size and address: the island's queue sends it through
the 16-bit adapter (the slow path every misaligned access took before 2026-10-26), the L2
merges it (it takes any alignment). `tb_dmastress.sv` therefore gained a RAM on the
Macintosh bus (the mailbox had been its only answer there; MISPLIT 2 had failed in it for
that reason, not the island's). Vivado elaboration clean.
**Results.** `run_dmastress.sh`: all six cases and seeds 1..4 of the 2-mod-4 storm PASS, and
the 2-mod-4 storm runs its 400 iterations with a third fewer storm events (18,200 DMA writes
and 3,000 interrupts against 27,000 and 4,400): the loop is that much faster, its pushes and
pops hit the cache now. `tb_dmacoh`, `run_fdiv_irq.sh` (31/36/32 clocks an iteration as
before), `tb_l2`, `run.sh` PASS. `run_move16.sh` compiles through the hoisting wrapper now
(it had been running a stale binary).

**sonic7 on the board: no boot (2026-10-30 01:00-03:00).** M5-sonic7-R6 (incremental from
sonic6, WNS +0.050) hangs after the chime with the grey screen: the ring shows the ROM
polling the SCC's channel A at $50F04002 for ever (PC 408BA0B0 = the test manager's
"get a character", the ROM's serial diagnostic monitor). Working back: the monitor is
entered at 408B9874 from 4080246E, the end of the ROM's boot-error routine (40802310,
Sad Mac), whose register save at $C30 reads d7 = 0000000F, d6 = 00000001 - an
unexpected BUS ERROR - with an ODD supervisor stack (a7 = 01DF83A7) and a format-7 frame at
01DF83A5 (SR 0000, PC 00009BF2): stack data corrupted before the fault, not a bad bus
access. The Sad Mac itself is never drawn (the Slot Manager is not up yet, so 40802354
skips the drawing: $DAC untouched, the VRAM stays grey), only the chimes of death play
(the ASC polls at the ring's start). Dead ends on the way, for the record: the misaligned
VRAM-write theory (the ROM fills the Sad Mac box with longwords at 2 mod 4 through the
16-bit path; `tb_vramfp` case 9 shows that path works, and the box never comes) and the
trace tool - an include filter sent before `r` as separate `tracedump.py -c` calls was
lost, and a dump with `wp=0000` shows the ring's STALE content, not an empty ring.
**The bug, by a directed bench.** `move16_asm/misalign.s` under `tb_dmastress` (+nodma
+noirq): a word and a longword at every offset of a line, stored and read with the line
resident and not, on a copyback, a write-through and a non-cacheable page, every byte
checked through the cache and from memory. Case 3 failed at once: a WORD at 1 mod 4
(inside one longword, odd) was classified `in_line_mis` - `fits_long` wanted an even word -
and merged/extracted with the two-word forms, which are the offset-3 layout: its bytes
landed in lanes 3 and 4 and a read returned lanes 3/4. Under MISPLIT 1 the bus unit had
split every odd word into bytes, so the cache never saw one; the ROM's byte-packed
structures read and write such words all the time. Fix: `fits_long` takes a word at
offset 0, 1 or 2 (not 3), `lw_merge`/`lw_extract` get the offset-1 lanes; the two-word
forms are for a long at 1/2/3 mod 4 and a word at 3 mod 4 only. The bench then found the
bench: `tb_dmastress.sv`'s SDRAM model wrote the whole longword for a store touching both
16-bit halves (sdram_ctrl applies dqm per byte; a word at 1 mod 4 is be 0110) - fixed, the
model honours the enables; it also gained `+tmo=<ms>` for the caches-off program
(`misalign_nc.s`, CACR 0, every access on the bus). misalign.s and misalign_nc.s: PASS, 192
cases each; `run_dmastress.sh` (all six), `tb_dmacoh`, `run_move16.sh`, `run.sh` PASS.
**M5-sonic8-R6** (2026-10-30 02:00, incremental from sonic7, WNS +0.098, saved with its
`fw/`): boots to System 7.5.3's "not shut down properly" alert with EtherTalk up. Open from
sonic6: the DMA starvation under a flood (a bound or priority for the coherency handshake),
the one unexplained restart, the VBL lost after a crash-restart.


**sonic8 under the flood (2026-10-30 morning): the "restarts" were the trace tool's own
reset.** The 200-frames/s broadcast flood started right behind a reset, 15 minutes
(`scratchpad/rxstress.py 900 200`): no crawl - the Mac boots in ~20 s to the alert, five
extensions in 10 s (sonic6's runs 3/4 took 10 minutes for four) - but it seemed to RESTART
BY ITSELF at the alert, ~10 s after reaching it, 14 times in 15 minutes (the "restart
cadence" of sonic5 and sonic6's run 1; an HDMI screenshot every 5 s, `floodshots.py`, 47
shots: welcome, splash, extensions, the "not shut down properly" alert, BLACK, grey ROM
screen, welcome ... seven cycles, never a bomb). Chasing the caller of that restart
(`catchrestart*.py`: the ring frozen by the single-shot watch, the stack read right after;
the keyboard globals; the register save at $C30) found, by elimination over nine runs, that
the restarts came only in runs whose poller used the firmware's `R` command (ramdump), with
or without the flood: flood + dumps every 6 s and no `R` - 5, 3 and 3 minutes without a
restart; no flood, `R` reads at the alert - the Mac restarted at the first batch and then
hung in the ROM's startup at $408BD3B8 after every further reset. The cause is one line:
`mac_sdram.vhd rom_busy_o` was true whenever `m_state /= M_IDLE`, and the read window
(ramrd, 2026-10-27) runs its M_READ/M_RDWAIT on that same state machine; `rom_busy` is
`main_rom_hold` in mega65.vhd, which is `mac_rst` in main.vhd - every word the firmware
read RESET the Macintosh for a microsecond, 128 pulses per block. Everything fits: a warm
restart (the fp counter never zeroed - mac_trace is on the framework reset), the devices in
their reset state (CR 0094, the DAFB blank = the black screen), no bomb, and the hangs after
such a restart (sonic6's run 2 at $408BD3B8 with Ticks frozen; today twice at $AA1E polling
the DAFB's $108, and at $408BD3B8): the pulses keep hitting the ROM's startup, whose
RAM-copied init then polls a device that was reset under it. So three of the sonic6 open
items collapse into this one: the "unexplained restart between runs" and the "VBL lost
after a crash-restart" were the tool, and the real flood result on sonic8 is: NO crash, NO
crawl, 11 minutes of flood across the runs without `R`. The DMA starvation of the bench
(13 ms behind a busy walker) is still a number to look at, but the crawl it was blamed for
is gone with MISLINE. Fix: `rom_busy_o` names the writer's states only (M_WRITE, M_GAP);
a read takes chipset slots and needs no hold. Build M5-sonic9-R6 (from sonic8). Also
learned on the way: the ROM's complete DAFB init after a reset (`scratchpad/dafbinit.txt`,
include F9800000/FFFFFE00), the driver's SONIC working set under the flood (ISR $14 reads
and acks, $A4/$A8/$34), the ROM probing the SONIC's CR 27 times at startup (40804AD4);
`R` answers sometimes one word late (anchor on a constant); the include filter sent before
`r` survives (TRF_RESTORE), one sent 1.5 s after `r` together with an exclude did not; the
DMA storm seeds 2..9 PASS with MISLINE. The three sonic6 flood runs' numbers above stand,
their interpretation ("restarts by itself", "VBL lost") does not.
**M5-sonic9-R6 on the board (2026-10-30 10:25, WNS +0.098, saved with its `fw/`):** 60 RAM
block reads on the running Mac at the alert - no restart, no hang; then the original poller's
15-minute flood (`rxstress.py 900 200`, a dump and an `R` read every 35 s): the Mac up the
whole time (the SONIC open, DSErrCode 0, no garbage PCs), Steve dismissed the alert and used
the Finder under the flood. The flood item is closed; what remains of the sonic6 list is the
bench's DMA-handshake latency, now a performance number rather than a symptom.
**The "DMA starvation" was the bench's clock (2026-10-30 12:00).** The last sonic6 item,
the coherency handshake's 365,672-bus-clock wait "behind a busy table walker", measured
2026-10-29 in `tb_dmastress`: before giving the handshake a bound or a priority, the wait
was logged (`+latlog=N`: every request that waited N bus clocks or more, with the request's
and the answer's time and PC, and the CPU clocks the handshake spent in each stage - the
toggle sync, waiting for the cache's wk_* port behind the walker, the line lookup, the
invalidate, the bus side's queue drain). Every logged wait was exactly 121,886 clocks or a
multiple: 2^32 ps / 35,240 ps. The bench kept the request's `$time` in an `integer`, 32 bits,
which wraps every 4.29 ms of simulated time; a request open across a wrap measured 2^32 ps
too long, the 365,66x of every run was three wraps (and the 609,422 / 731,300 of the
interrupt runs five and six), the "waits behind a busy walker" were requests whose walker
happened to be busy when the sample was taken. With a 64-bit `time`, all six cases PASS and
the worst waits are 53 / 50 (aligned stack, without / with interrupts) and 94 / 73 bus clocks
(the 2-mod-4 stack; 15,418 and 24,310 requests) = 3.3 us at most, spent on the bus side
draining a line push ahead of the answer; the port behind the walker costs 1 clock, the
lookup 1..51. Nothing to bound: a SONIC frame's 384 longword accesses at a few clocks each
are far below the wire rate. So the sonic6 list is empty: the crashes were
the cache hole and MISPLIT, the restarts and the frozen VBL the trace tool's reset, the
starvation the bench's integer. No core change, no build; the bench keeps `+latlog`.

### 2026-10-30: MOVE16 as a line path, and the next-line prefetch (M5 `move16line`)

The two levers the MOVE16 bench named on the 28th, done together. **Where the 32 clocks
went** (tb_move16 TRACE=2, a per-clock trace of the sequencer, the read port, the fast
path, WB's stores and the cache FSM, added for this): a MOVE16 was five port transactions
(four longword reads, four posted stores) at the port protocol's two clocks each, plus the
L1 miss: the first read waited 10 clocks for the previous MOVE16's four stores to drain
through the cache (a read goes out only with the store FIFO empty), the fill from the L2
took 12 (lookup 4, four write beats, the tag write, the ack), the three fast-path hits
interleaved with the four store dispatches another 10.

**The line path.** One `line` flag beside the size on every port, never size code 3 (most
consumers treat anything but B/W as a longword; a flag reaches only the paths built for
it). The sequencer (`ap040_ea_fetch.v`) issues ONE line read (`rd_line`; the answer is
128 bits in one ack: `rd_data` + `rd_dline[95:0]`) and dispatches ONE line-store micro-op
(`ex_t.st_line`, `st_data` = longword 0; the line rides the side port `m16_line` from
`m16_buf` into the bus unit's FIFO when WB commits it, and the next MOVE16's read waits
while a line store is still in EX or WB - `m16_st_busy`, free in practice since the read
waits for the store to drain anyway). The bus unit (`ap040_pipe_bcu.v`) carries the flag
and the 96 extra bits through its FIFO (`sb_ln`, `sb_dx`), never splits a line, keeps a
line out of the fast read path and the forwarding (a line store forwards nothing: a read
that meets it waits), and compares longword INTERVALS for the overlap checks (`lwol`,
`f_ovl_ln`, the FIFO lookup: a line covers four longwords, the end-point equalities of
the longword version are not enough). The MMU and the compat pass the flag and the extra
longwords through. The cache (`ap040_cache.v`): a line read HIT is read out of the hit way
over three more clocks (C_LRD, `line_rd` issuing longword r_beat + 1; a snoop to the row
meanwhile re-reads the line from memory), a MISS is answered straight from the fill
channel's payload WITHOUT allocation (`r_noalloc`: a copy's source is streamed once and
would evict useful lines; the dirty-victim push is skipped, there is no victim), a
bypassed (cache-inhibited) line read takes the four-beat adapter loop into the answer
registers; a line STORE takes the update path: a hit updates the line in place over four
clocks (C_MERGEL; dirty under copyback, memory untouched), a write-through hit or any miss
drains as ONE master transaction (`m_line`, `m_wline`). The island's CPU side
(`ap040_island.v`) unrolls that into four queue entries (`c_lk`, address + 4k, longword k)
and acknowledges with the fourth: the bus side, the SDRAM and VRAM ports, the L2's store
update and the SONIC coherency see four longword writes as before. Also: a channel fill of
ANOTHER line no longer waits in C_LOOK for a draining store (it cannot overtake what it
reads; the drain owns the master, a channel fill does not touch it) - the MOVE16 source
miss stopped waiting for its predecessor's destination line to leave the island.
`ap040_pipe_l1.v` (the benches' stand-in) takes line reads and writes too.

**The prefetch** (the island): a fill that goes to the SDRAM and follows the previous one
in sequence (its line = the last fetched + 1) queues a second fill of the line after it
right behind itself - a "prefetch" entry (a third flag in the queue entry) the bus side
answers on a toggle of its own (`b_pf_tr`, `b_pfdata`), which the CPU side allocates into
the L2 when port A is free (an answered prefetch has priority over launching a lookup:
without that a fill waiting for its own line's prefetch looked up for ever - the first
version hung). A store or a DMA write to the line meanwhile poisons it (`pf_poison`, as
`l2_poison` for a fill); one prefetch is in flight at a time; a fill that misses the L2
while its line is being prefetched waits for it (the lookup repeats) instead of fetching
twice; a hit on the prefetched line continues the stream (the next line is prefetched),
so a sequential copy finds every line but its first in the L2.

**tb_move16** (now verifies the destination against the source, longword for longword;
`+TRACE=2/3` per-clock traces), CPU clocks a MOVE16, before -> after: RAM -> VRAM
(Speedometer's loop) cold 55.1 -> 29.9 (2047 of 2048 lines prefetched; now bound by the
island's bus side serialising the SDRAM line read and the four VRAM strobes, ~13 bus
clocks), warm 32.3 -> 18.3 (the line store's drain at the island, the fill's L2 lookup,
four clocks of sequencer overhead); RAM -> RAM cold 66.3 -> 44.2, warm 36.3 -> 25.3 (the
destination lines miss the copyback L1 and write through, four SDRAM writes each, as the
longword path did); VRAM -> VRAM 77.4 -> 66.3 (the VRAM source lines come through the
adapter at ~52 clocks each, no prefetch: the L2 holds no VRAM). The upstream suite's
MOVE16 program counts each source byte read once by the access's size: `run_upstream.sh`
teaches the bench the line (16 bytes on `rd_line` / `wr_line`).
Regression on the final sources: `run_upstream.sh` 86/86, `run.sh`, `run_frag.sh`,
`run_fdiv_irq.sh`, `run_dmastress.sh` (all six cases, worst handshake wait 85 bus clocks)
and the directed misalign programs all PASS; Vivado's RTL elaboration (`elab_check.tcl`)
clean. Build M5-move16line-R6 from M5-sonic9-R6 (NO_REF_SYNTH; the sonic9 copy in
`~/megamac-builds` had been made one directory too shallow and without its routed
checkpoint - fixed from the working tree's run directory).
**M5-move16line-R6 (2026-10-30 15:48, from sonic9, NO_REF_SYNTH; 40 % of the nets fully
reused): WNS +0.018 after the post-route physical optimisation (the route itself ended at
-0.123: EA-fetch's class register fanning out to IF's fetch address enables and the MMU's
TTR hit register, the CPU's 23.8 ns period - not the line path's logic, placement),
saved with its `fw/` (the post-route physopt checkpoint). Not loaded yet: Steve has
another core on the board. Timing this tight is the case for a pblock around the island
(Steve's 486 core gained ~0.8 ns from one) at the next non-incremental build.**

**Pblock experiment (2026-10-31, on the PC, not committed): a HARD pblock of the island
(`CORE/i_main/i_cpu_wrapper/cpu_inst_p`, 42,439 LUTs = 44 % of the design, 14,044 FFs, 93
BRAM tiles, 20 DSPs) into `CLOCKREGION_X0Y0:CLOCKREGION_X1Y1` - the four regions where the
unfenced build (M5-move16line-pc-R6, a plain build on the PC, +0.018) had already put most of
it (cells X0Y0 11,477 / X0Y1 24,684 / X0Y2 7,881 / X1Y0 13,343 / X1Y1 8,125) - made it WORSE,
not better: post-placement WNS -5.425 vs -3.825, after the physical optimisation -0.589 vs
0.000, and the router reported "Congestion is preventing the router from routing all nets"
(the unfenced route never did) and was still at -1.07 in its fourth global iteration after
42 minutes (the unfenced route took 32 in all), where it was stopped: no final number. The
fence packed the island to ~79 % LUT fill of the four regions and the placer's own spread
over five was the better one. The worst path is deep, not far: 44 logic levels from EA-fetch's
instruction-class register (`u_eaf/eaf_o_reg[cls]`, replicated) to IF's PC / fetch-address
enables, 6.0 ns of logic + 17.3 ns of routing over 44 nets (0.39 ns a net, ordinary), both ends
in neighbouring regions; only 14 cpu_clk endpoints are within 0.25 ns, all fed by that one
register. So the lever is the RTL (a registered copy of the class decision one stage earlier,
or fewer levels between it and the fetch address), not the floorplan. The framework's own
small pblocks (`M2M/MEGA65-R6.xdc`: hyperram, keyboard driver, sd card, VGA phase registers;
the sd card one matches no cell since sd-host) lie inside or outside the island's regions
without conflict. Data: `~/megamac-builds/pb_probe*.tcl` on the PC (clock-region histogram,
worst-path properties on the routed checkpoint).**

**trapcc (2026-10-31, the RTL lever): the full path report (`report_timing -path_type full`
on the unfenced checkpoint) showed what the 44 levels were, and it was not a fetch-address
fanout: `eaf_o_reg[cls]` is EX's input register, the class selects the ALU operation, the
ALU's carry chain gives the result and the flags (12.5 ns), EX forwards the flags to EA-fetch
(`fw_ccr` -> `ex_ccr`), EA-fetch evaluates the condition of the instruction behind
(`br_cc`), and TRAPcc's `trap_n = CL_TRAPCC && br_cc` decides `st.fin`, i.e. `eaf_stall`
(3.3 ns more, 8 LUT levels - the "trap_n as the last gate" arrangement at `trapn_ov`, the
author's earlier fix for this very chain, did not survive synthesis as one gate); from there
EA-calc's `ea_stall`, ID's `stall_in` and `consume`, IF's `redirect_valid`, `after_c`, the
fetch request, the BCU's grant and the fetch PC's carry chain (7.2 ns). Fix in
`ap040_ea_fetch.v`: a TRAPcc waits one clock while EX leaves a CCR (`cc_hold = CL_TRAPCC &&
ex_ccr_v`, in `ops_done` beside `vhold`, the hold CHK/DIV/DBcc already take for register
values) and `trap_n` decides from `sr_in` (WB's commit written through), so EX's ALU is out
of the stall chain; branches keep the forwarded CCR (their outcome goes into the redirect
register `rdz`, not into fin). Cost: one clock on a TRAPcc right behind a flag-setting
instruction. Proof: upstream suite 86/86 (chk.s puts a MOVE to CCR in front of every
TRAPcc); the mutant without `cc_hold` fails chk (`d0 = 8580, expected 858c`), so the suite
sees the forwarded case; run.sh, run_fdiv_irq, run_dmastress (all six), run_frag PASS.
M5-trapcc-R6 (a plain build on the PC, 24 minutes, route 8:43): WNS +0.276 (qnice_clk ->
clk, the framework's video_out_clock CDC), cpu_clk +0.804 (was +0.018; its worst path now
IF's `qcnt` -> `fpc`), hr_rwds +0.418, qnice_clk +0.922, hr_clk +1.016, WHS +0.012. Saved on
the PC as `~/megamac-builds/M5-trapcc-R6` (runs, routed dcp, `fw/`); the bitstream on the
Mac at `~/megamac-builds/M5-trapcc-R6/fw/mega65_r6.bit`. Not loaded: still the 486 core on
the board. The next island lever, if ever needed: `eaf_redir_soon` (a not-taken Bcc's
correction holding IF's request in the gap clock) still carries the forwarded CCR into IF's
fetch request.**

**l2-store-pace (2026-10-31, the move16line boot regression): M5-trapcc-R6 was loaded in the
afternoon (the 486 core came off the board) and did not boot: a grey desktop with the pointer,
the trace ring in the ROM's boot-device scan (`408073AE`: `_SCSIDispatch` Get/Select per ID,
the SCSI driver at `408D19xx` polling the 53C96), the sector engine idle after exactly 28 reads
and one forwarded command per reset (a normal boot issues ~1,700 up to the alert) - the
partition map and the driver partition, then the ROM moved on to the next ID for ever. No
Sad Mac, DSErrCode FFFF, the register save at $C30 clean. A few purple pixels in the grey
desktop as well. The same card on M5-sonic9-R6 booted, on M5-move16line-R6 (no trapcc) not:
move16line's. The ROM uses MOVE16 only in BlockMove (`40884482..96`, two a turn), nowhere
for the SCSI pseudo-DMA (the MOVE16 absolute forms do not occur with an I/O target), so the
suspects were the three things the commit changed for every access: the channel fill no longer
waiting for a draining store, the L2 prefetch, and the unrolled line store. Two bisection
builds were started (the drain wait restored on the Mac, the prefetch disarmed on the PC) and
a directed bench written meanwhile, which found it before either finished:
`CORE/sim/mac/move16_asm/pfstress.s` under tb_dmastress (`run_pfstress.sh`) runs the ROM's own
patterns - a 4 KB buffer filled by longword stores and byte-checksummed back with the ROM's
pmBootCksum loop (sequential fills, prefetches), the ROM's BlockMove loop into a second buffer
and the copy's checksum, an in-place transform, a forward overlapping copy (stores one line
ahead of a sequential read stream) - at varying line offsets, the data cache flushed every
other turn. Check 5 (the BlockMove copy) failed in the SECOND turn, deterministically, flush
or no flush: longword 1 of the copy's first line held the destination's OLD value (the
previous turn's copy at that address), longword 0 was right. The trace of that line store:
the cache posted it, the island unrolled it into four queue entries with the right data one
clock apart - and the L2 dropped the second. `n_go` let a store in when `l2_srdy` said idle,
but a store handed over in the previous clock (`l2_swe`) reaches the L2's state machine only
now (its `s_rdy` still reads idle in that clock: "decided on s_rdy a clock ago: always
taken"), the machine is in its tag read when the next one arrives, and `case (s_st)` has no
ear for `s_we` there. Ordinary stores never came two clocks apart (the cache's drain needs
more), the walker waits for its ack: move16line's unrolled line store was the first
back-to-back store the island ever issued. Every line store to a line the L2 held left that
line with a stale longword 1 (and 3), later fills from the L2 returned it: the ROM's
BlockMove of the loaded SCSI driver came out wrong (the driver's checksum, or the driver
itself), and the desktop's stray pixels were the same thing in QuickDraw's copies. The first
turn passed because the destination was not in the L2 yet (the SDRAM, written correctly,
served it) - and sonic9 never saw it because it has no line stores. Fix: `n_go` takes a
write only when `l2_srdy && !l2_swe` (one line in ap040_island.v) - the same condition `l2_go`
already used for lookups; an unrolled line store now paces at the L2's two clocks a store.
Red/green: pfstress check 5 at turn 2 on the committed island, all six cases (alt/never/
always flush, with and without the DMA storm and interrupts) PASS with the fix; the upstream
suite 86/86, run.sh, run_frag, run_fdiv_irq, run_dmastress PASS, tb_move16 unchanged (18 CPU
clocks a warm MOVE16). Noted, not acted on: under pfstress a DMA coherency handshake waited up
to 358 bus clocks (12.6 us; dmastress: 94) - a MOVE16 loop's back-to-back line reads and
stores keep the island's queue fuller than anything before. The two bisection builds
were stopped. Lesson: the move16line benches copied RAM -> VRAM and RAM -> RAM with the
destination never resident in the L2 (a fresh bench, the first touch); a regression program
has to run its pattern TWICE, the second time into warm caches. M5-l2pace-R6 (the Mac, incremental
from M5-trapcc-R6's placement, 17 minutes): WNS +0.381 (qnice_clk -> clk), cpu_clk +0.962,
qnice_clk +0.922, hr_clk +1.016, hr_rwds +0.418 / WHS +0.012; loaded 17:22, System 7.5.3 up
(2,175 sector reads by the desktop), Steve: "woot it booted and I see no flicker". So the
flicker of trapcc and the control build (a "bad VGA cable" look on the grey desktop; the
Mac-built move16line showed none) was the same corruption in the display path's copies and
not, as suspected for half an hour, the trapcc placement's 12 ps of hold slack on hr_rwds:
this build keeps that placement and that slack and is clean. The prefetch-off control (M5-nopf-
R6, the PC, +0.350) failed exactly like the others, as predicted. Saved as `~/megamac-builds/
M5-l2pace-R6` (runs, `fw/`). The ROM's own trace at the failure, for the record: at reset + 5.5 s
the ring is full of the ROM's video routine at $A4E0 (RAM) polling the DAFB at $F9800108 - not
the SCSI driver; the scan loop takes over by 6 s. Speedometer 4.02 Color Benchmarks on the
line path (Steve, 17:40, Quadra 605 = 1.0): 1 bit 0.580, 2 bit 0.523, 4 bit 0.447, 8 bit
0.909, 16 bit 0.895, average 0.671 - against the last run (vramwt, 2026-10-27: 0.565 /
0.511 / 0.434 / 0.822 / 0.797) the two chunky depths, whose CopyBits is the MOVE16 loop,
gained 11 and 12 percent, the expander depths 2-3 (their time is the shadow writes, not the
copy). The 68040 Quadra 605 is within a tenth at 8 and 16 bit now.**

**The FP hand-over, second round (2026-10-31 evening, "fphand"; Steve: "maybe time to do that
fp handover", after Speedometer put the FPU average at 0.82 of a Quadra 605 against the
Quadra 800's 0.98, Math 15.2 against 19.8, KWhet 4.27 against 6.74).** The parked design item
was "release at dispatch, a late unimp/unsupp as a flush-and-rerun". Measured first
(`tb_fdiv_irq.sv` grew `W0..W3`: any one- or two-instruction loop body, and the unit's state
in the TRACE), the dispatch hand-over turned out NOT to be the lever: in a loop the three
accept clocks hide behind the integer work, and FP-after-FP waits for the unit's `done`
anyway. Clocks per loop turn (FADD 11, FMUL 10, FMOVE FPm,FPn 9, FCMP/FTST 11, FMOVE.L
Dn,FPn 11, FMOVE.L FPn,Dn 19, FMOVE.D (An),FPn 13, FMOVE.X FPn,-(An) 14, FDIV 31) came apart
as: the unit's own chain (FADD: F_EXEC, F_BIN, three F_SHR clocks for a one- or two-bit
alignment shift, F_ADDX, F_ROUND, F_WB, done = 9), two clocks between a `done` and the next
FP instruction's request (the latched background flag, then the P_FPU entry), a clock of
latched `done` on FCMP/FTST/stores, a clock between a memory operand's last beat and the
request, and seven staged-shift clocks on an integer store. Five cuts, each measured:
(1) `fpu-shift`: F_SHR is one clock - a 67-bit barrel shift by the count with the sticky bit
from a mask of the dropped bits, bit-identical to the chained power-of-two steps (the staged
version was AP68040's timing choice; the unit sits on the 42 MHz CPU clock with +0.96 ns);
(2) `fpu-accept`: `accepted` in the clock of the last datatype decision (F_EXEC for the
monadic classes, FCMP's destination checked there; F_BIN for the dyadic ones) instead of the
state after - only while fpcr enables no exception (fpcr[15:8] == 0, how Mac OS and the FPSP
run): with one enabled, an operation that leaves those states straight for the writeback
(FCMP/FTST, a zero or infinite operand, a divide by zero) is still reported post-instruction
while the core holds it, as the reference did, which the upstream `fpureal_frames` program
pins (its cases 35/36 failed with 17 mismatches, the deferred frame and PC, before the guard);
(3) `fpu-next`: the unit exports `last` (F_WB with no enabled exception pending: `done` next)
and EA-fetch's P_START enters P_FPU on it as on `!fp_bg`, so the next command reaches the
unit in the clock it goes idle and an FBcc reads the condition codes the clock after they
were written - two clocks off every FP instruction behind another (FSAVE/FRESTORE excluded);
(4) `fpu-done`: the release on the raw `done` as on the raw `accepted`, `fp_res` taking the
result from the unit's port in that clock (fp_rv) and from the latched copy after it;
(5) `fpu-mem`: a memory operand's request goes out in the clock its last beat answers
(`fp_req_e`, combinational beside the register `fp_req_r`; the beat merged into `fp_din`),
and neither request in a flush clock (an abandoned instruction's command would write a
register nobody asked for - a hole the registered pulse had too). After: FADD 9, FMUL 9,
FMOVE/FABS/FCMP/FTST 8, FMOVE.L Dn,FPn 10, FMOVE.L FPn,Dn 12, FMOVE.D (An),FPn 11,
FMOVE.X FPn,-(An) 13, FDIV 29; two FADDs in a row 16 a turn with the second one's request
in the first one's done clock (the unit's seven-state chain is what is left: F_EXEC, F_BIN,
F_SHR, F_ADDX, F_ROUND, F_WB - the next lever is that chain, F_ROUND+F_WB or F_EXEC+F_BIN
merged, a timing question). The serialisation of CL_FPU (decode) and `eaf_blk` (EA-fetch
holds EA-calc's output while it is out of P_START) mean the instruction after an FP
instruction re-enters from ID: two to three clocks, visible in "FADD; NOP" 11 - a structural
item, not touched. Proofs: run_fdiv_irq.sh (PROG 0/1/2 with interrupts every 61/97 clocks
PASS; PROG 3, the misaligned FMOVE.D, hangs in this bench as before - its L1 stand-in has no
bus unit to split the access), tb_fpu_fdiv, the upstream suite 86/86 (the `fpureal*` legs
with the real unit), run_dmastress, run_pfstress, run_move16, run_frag.**

**fphand on the board (M5-fphand-R6, 2026-11-01):** built on the PC overnight (`NO_REF_SYNTH=1
REF=M5-l2pace-R6`, Vivado 2022.2): the first pass missed by 0.023 ns on cpu_clk (routed -0.440,
twelve endpoints in EA-fetch's operand/store-data output register, a 27-level, 86 % routing path
from EA-calc's register-kind field through the register-file read - a placement, not a new
logic depth; post-route phys_opt -0.023), re-roll 1 (phys_opt AggressiveExplore on the kept
placement) stayed at -0.023, re-roll 2 (place ExtraPostPlacementOpt, route Explore) PASSED:
WNS +0.257, cpu_clk +0.257, WHS +0.036. Loaded 2026-11-01 15:20 after the 486 core left the
board: boots to System 7.5.3 (DSErrCode 0, trace counter climbing, 0 disk failures/retries),
no flicker. Speedometer 4.02 (Quadra 605 = 1), Steve's first run on it, a Benchmark Mix still in
progress on the screenshot: KWhetstones 1280.257/s = 4.353 (l2pace 4.27), Dhrystones 19788.6
= 1.145, Towers 0.470 s 1.359, Quick Sort 1.709, Bubble Sort 1.715; the standard tests Disk
4.418, Graphics 0.529, Math 15.541 (l2pace 15.2), PR 1.147. The FP gain on the board is a few
percent, as the clock counts predicted for the FPSP-bound KWhet (its FP work is mostly the
transcendental library, not the unit's loop turns); the full Benchmark Mix and MacBench FP
follow when Steve posts them. Also noted: the HDMI capture card sometimes shows its own
splash with the Mac running (Steve: "hdmi bugs out sometimes for capture"), a second grab a
minute later worked; the Mac's VRAM screenshot over serial (`screenshot.py -S`) is the
independent check.**
**The full Speedometer comparison on fphand (Steve, 2026-11-01 15:3x, Quadra 605 = 1;
the Quadra 800 record in brackets):** CPU 1.58 (1.31), Graphics 0.53 (1.22), Disk 4.42
(1.90), Math 15.54 (19.78), PR 1.15 (1.51); KWhet 4.35 (6.74), Dhrystone 1.14 (1.45), Towers
1.36 (1.35), Quicksort 1.71 (1.32), Bubble Sort 1.72 (1.33), Queens 1.22 (1.31), Puzzle 1.51
(1.35), Permute 1.02 (1.28), Int. Matrix 2.28 (1.34), Sieve 2.10 (1.37), benchmark average
1.84 (1.88); FPU FFT 0.78 (1.00; l2pace 0.72), FPU KWhet 0.91 (1.00; 0.84), FPU Matrix 0.98 (0.94;
0.90), FPU average 0.89 (0.98; 0.82); B&W 0.58, 2 bit 0.52, 4 bit 0.44, 8 bit 0.90, 16 bit 0.89, colour
average 0.67 (1.22..1.29). So the hand-over took the FPU average from 0.82 to 0.89 of the
605 - the unit's loop-turn work (FPU Matrix now beats the Quadra 800, FPU KWhet is within a
tenth), while the FFT (0.78) and the integer-side KWhet/Dhrystone/Permute still carry the
FPSP and call overhead of the 2-mod-4 stack. The integer average matches the Quadra 800
(1.84 vs 1.88) with the opposite profile: the array tests at 2.1..2.3 against its 1.3,
the call-heavy tests behind it. What is left for the FPU: the unit's seven-state chain
(F_ROUND+F_WB or F_EXEC+F_BIN merged), the CL_FPU serialisation / eaf_blk re-entry (two to
three clocks after every FP instruction), and the FPSP's own exception frames on the
transcendental calls - the FFT's territory.**

**The FP hand-over, third round (2026-11-01, "fpu3"; Steve: "sure have a look at those").**
Measured first again, with the bench's trace grown an EX column (`tb_fdiv_irq.sv` prints
EX's and WB's input pc beside EA-fetch's): the lone FADD loop's 9 clocks were the unit's
chain of 7 (request, F_EXEC, F_BIN, F_SHR, F_ADDX, F_ROUND, F_WB) plus two in front of the
request - the loop's BNE sitting in EX while the FP instruction waited at P_START for
"everything older committed", and the clock from that decision to the request register's
pulse. Two MOVEQs behind an FADD cost exactly two, so the "FADD; NOP 11" of the second round
was the NOP (a serialising instruction on the 68040), not a re-entry penalty: the CL_FPU
serialisation / `eaf_blk` item of that entry is withdrawn. Four cuts: (1) `fpu-bin`: the
dyadic hardware operations (FADD/FSUB/FMUL/FDIV families, FSQRT) take their destination
register at accept (`b_*` unpacked beside the source, `op_kind` from the opmode, `grs`
cleared) and start in F_BIN; F_SRC/F_NORM hand a converted memory source there too
(`x_next`); F_EXEC remains the monadic classes', FCMP/FTST's, the deferred-unimplemented
path's and a resumed frame's state. F_BIN records a signalling-NaN source itself and
captures the source QUIET in a datatype frame and the shadow (`a_mq`: F_EXEC had set bit 62
a clock before F_BIN captured it - `fpureal_frames` caught the raw value, 85/86, then
86/86). (2) `fpu-addx`: the alignment shift is F_ADDX's own (the same barrel shift and
sticky bit, in front of the add; F_SHR stays for the integer stores, the underflow path and
FRESTORE): an FADD/FSUB is F_BIN, F_ADDX, F_ROUND, F_WB. (3) `fpu-req0` (EA-fetch): a
register or immediate source's command goes out in the clock EA-fetch decides to enter
P_FPU (`fp_req_s`, the entry condition mirrored with the unit idle; `fp_sent` follows from
it), not from the request register a clock later; after a released operation's last clock
(fp_last) the register pulse stays, because the unit reads `req` in F_IDLE only, which it
reaches in the clock after. (4) `fpu-quiet` (pipe_core + EA-fetch): the serialisation of an
FP instruction is for safety - a redirect by an older instruction would flush it with the
unit's state changed - so it waits only for older instructions that can still redirect or
fault: `older_live` = EX's input holding anything but a register-only
ALU/LEA/EXG/shift/bit/Scc/CCR op (no store, SR write, redirect, exception or interrupt
micro-op, no stack-pointer write), WB's input holding a store (it can fault), an SR or
control-register write, an exception or interrupt micro-op, or posted stores; plus `ex_haz`
for a register the FP instruction reads that EX is about to write (the unit takes the
operand with the command). Every other serialising instruction waits for `older_busy` as
before; interrupts and the trace too. Clocks a loop turn (SUBQ/BNE and the branch bubble
included; second round -> now): FADD 9 -> 6, FSUB 6, FMUL 9 -> 7, FMOVE.X FPm,FPn 8 -> 6,
FCMP/FTST 8 -> 6, FMOVE.L Dn,FPn 10 -> 8, FMOVE.L FPn,Dn 12 -> 10, FMOVE.D (An),FPn 11 -> 10,
FMOVE.X FPn,(An) 11, FDIV 29 -> 28; FADD;FADD 16 -> 11 (five a FADD in a chain, the unit's
F_BIN, F_ADDX, F_ROUND, F_WB and the request clock), FMUL;FMUL 13, FADD;FMUL 12,
FCMP;FCMP 10, two MOVEQs then an FADD 8 (= 2 + 5 + the bubble: no wait for the MOVEQs), a
MOVEQ writing the register an adjacent FMOVE.L reads 11 (held by ex_haz, the value right).
The lone FADD's 6 is the unit's 5 plus the loop's branch bubble: the integer loop around it
is now fully hidden. Left in the unit: F_MULT's two clocks (the registered 64x64 product,
then its normalisation - a timing question at 42 MHz), F_ROUND+F_WB (the rounder's result
written straight to the register file: a deeper path into the register bank and into
`last`, which feeds EA-fetch's phase; not attempted), and the conversion of an integer
source (F_SRC, F_NORM: three clocks of FMOVE.L Dn,FPn). Proofs: upstream suite 86/86,
run_fdiv_irq (PROG 0/1/2 with interrupts every 61/97 clocks), tb_fpu_fdiv, run.sh,
run_dmastress, run_pfstress, run_move16, run_frag; every loop above ends with a
mispredicted BNE in front of an FP instruction (the loop exit), so the held case of the
quiet rule runs a hundred times a bench. Bench helper: `CORE/sim/mac/fpturn.sh NAME W0 W1
W2 W3 [TRACE]` (one loop body under tb_fdiv_irq, the clocks a turn). Not on the board yet.**
**The first build (PC, 2026-11-01 16:43) met timing (cpu_clk +0.238 after the re-roll) and
then refused the bitstream: DRC LUTLP-1, a combinational loop of nine LUTs in EA-fetch -
`fp_req_s` was gated by the step's `exc_go`, the step (stepf) reads `fp_ok`, `fp_ok` reads
`fp_live`, and `fp_live` was `fp_sent && !fp_req` with the new request inside `fp_req`. The
benches settle such a loop (its values are consistent) and never see it; Vivado's DRC runs
only at write_bitstream, an hour in. Fix (fpu-req0b): `fp_live` is `fp_sent && ph == P_FPU
&& !(fp_req_r || fp_req_e)` (the entry clock is P_START, so the previous operation's
standing `done` is never taken for this one's), and `fp_req_s` tests what exc_go can be for
CL_FPU at P_START (`!(i.priv && !s_bit)`) instead of the step itself, which also takes the
deep step cone out of the request. Same clocks; run_fdiv_irq, fpturn, upstream suite PASS.
Synthesis had said so nine minutes in - three `CRITICAL WARNING: [Synth 8-295] found timing
loop` lines (ap040_pipe_pkg.sv:367 twice, ap040_ea_fetch.v:38), none in any earlier build:
the build script should stop on that message right after synthesis.**
**M5-fpu3-R6 (PC, 2026-11-01 17:56-18:39, `NO_REF_SYNTH=1 REF=M5-l2pace-R6`, build 8 with the
fix; the script's loop stop is in since cf7b5b3):** no loop warning, first pass PASS, WNS +0.381
(the HyperRAM pad path, as l2pace), cpu_clk +0.525 (fphand needed a re-roll for +0.257: the
entry-clock request no longer hangs off the step's cone), WHS +0.012. Bitstream on the Mac,
`~/megamac-builds/M5-fpu3-R6/`.** Loaded 2026-11-01 19:05: boots to System 7.5.3 (DSErrCode 0,
the trace counter climbing, 2414 disk commands with 0 failures/retries at the alert), the desktop
and Speedometer run. Steve: "display sparkles as in bad vga cable again ... at least while
booting, seems gone when os is loaded". The builds' HyperRAM read-capture hold (`hr_d_io[4]` ->
the RWDS IDDR, path group hr_rwds, WHS +0.012) is the same in l2pace (clean on the desktop) and
fpu3 (incremental from it, the I/O placement inherited), 0.123 in sonic9, 0.036 in fphand's
re-roll: not the discriminator by itself, unless a warm board after a day's use crosses it.
Whether l2pace/fphand showed the same during THEIR boots was never watched. Open.
Steve (20:5x): the sparkles come after the logo and before the Happy Mac - the grey
screen of the ROM's self-test, where the 128 MB RAM test runs. Steve saw the same at the benchmark's resolution switches and (21:0x) at a switch from 640x480 to 800x600 by hand: both are moments the framebuffer
path is disturbed (the RAM test's SDRAM switching, ascal's refetch at a mode change), on a
static image, with no trace afterwards - read-side, not the CPU. **hr-hold (2026-11-01):**
`build_bitstream.tcl` reports a build whose hr_rwds hold slack is below `HR_HOLD_MIN`
(default 0.050 ns) as a timing miss, so `build_all.sh` re-rolls it, and
`reroll_bitstream.tcl`'s `met` demands the same (the fail/PASS lines print
`hr_rwds-hold=`). The next build tells whether the sparkles follow the margin. Steve:
"calling fpu good enough. probably blitter next and your proposed fix".
**Speedometer on fpu3 (Steve, 2026-11-01 19:1x; fphand -> fpu3, the Quadra 800 in brackets):**
FPU FFT 0.78 -> 0.82 (1.00), FPU KWhet 0.91 -> 0.96 (1.00), FPU Matrix 0.98 -> 1.03 (0.94),
FPU average 0.89 -> 0.94 (0.98); Math 15.54 -> 15.70 (19.78), KWhet 4.35 -> 4.4x (6.74),
Disk 4.42 -> 4.61, the integer and graphics figures unchanged (Bench. Ave. 1.85, Color Ave.
0.67). Three rounds of the hand-over: FPU average 0.82 -> 0.89 -> 0.94 of a Quadra 605, four
hundredths from the Quadra 800 whose ROM this runs; what is left is the FPSP (FFT, the
transcendental KWhet) and the unit's own F_MULT pair / F_ROUND+F_WB.

## M6: QuickDraw acceleration by the blitter

**The design read (2026-11-01 evening, Steve: "probably blitter next").** What is there:

- **The blitter** (`CORE/vhdl/rtg_blitter.vhd`, Megamiga's, in mega65.vhd as `i_rtg_blitter`
  on the HyperRAM clock, the registers on the core clock) does three things in the VRAM:
  a FILL (DST, DSTRIDE, WIDTH in bytes, HEIGHT, a 32-bit PAT repeated along the line, BPP
  1/2/4 = bytes a pixel), a COPY (SRC/SSTRIDE too, a line buffer so an overlap inside a
  line is free, negative strides for an overlap between lines, any byte alignment) and a
  TEMPLATE (a 1-bit bitmap in VRAM expanded to PAT/BGPAT pixels, JAM2 or transparent -
  Picasso96's text), with a plane MASK. The Mac reaches it at `$F9800800` (mac_bus.v
  `blt_sel`, main.vhd: "writes at once, reads one clock later"), 16-bit registers; CMD $16
  (1 fill, 2 copy, 3 template), busy in bit 0 of CMD; ID $1E reads $B11B. Addresses are
  VRAM byte offsets (bits 21:0), PAT is "in memory order: byte 0 = bits 31:24, what a
  move.l writes" - the same big-endian order as the Mac's framebuffer (fb-bigendian), so
  no byte swapping: for 8 bit a solid fill is the index in all four bytes, for 16 bit the
  1:5:5:5 word twice. Source and destination are VRAM only: no RAM -> VRAM copy (an
  offscreen GWorld stays the CPU's).
- **Coherence**: three caches sit between the CPU and the VRAM. (1) `mac_vramfp`'s read
  cache (16 lines) is dropped while the blitter is busy (`inval_i <= main_blt_busy`,
  mega65.vhd) - covered. (2) The L2 never holds VRAM lines (`l2_ok`: RAM and ROM only) -
  nothing to do. (3) The 68040's L1 data cache holds VRAM lines WRITE-THROUGH since vramwt
  (the 2 MB window is cacheable in the compat, DTT0 notwithstanding): a line the CPU read
  before a blit is stale after it, and QuickDraw reads back nearly every destination
  longword (the pen modes). The hardware way is the cache's snoop port (`cache_snoop_stb/
  addr`, tied off in mac_bus.v) fed one strobe per 16-byte line the blitter writes, through
  a FIFO across the clocks, or a sweep of the VRAM-window lines when a command ends with
  busy held until it is done; the cache's CINV sweep (`C_SWEEP`, 64 D-rows a clock each,
  dirty rows pushed first) is the model. The software way needs no core change: the driver
  calls `FlushDataCache` (the _HWPriv selector; CPUSHA DC on the 68040: VRAM lines are
  never dirty, RAM lines are pushed) after every blit it used. Increment 1 takes the
  software way and measures its cost; the sweep comes when the numbers say so.
- **Ordering**: the blitter starts only after the CPU's write path to the HyperRAM
  (rtg_vram -> avm_fifo -> rtg_wcomb) has been quiet for 16 HyperRAM clocks and the
  combiner flushed. The CPU's VRAM writes now go through `mac_vramfp`'s queue in front of
  that path; a start write reaches the blitter over the island's in-order queue after every
  earlier VRAM write was popped into vramfp's queue, so the only hole is vramfp's queue
  pausing 16 clocks mid-stream - to be closed by counting its occupancy into `h_quiet_i`
  (`tb_vramfp` + the blitter bench; a core change, small).
- **The Mac side.** QuickDraw calls its bottleneck procedures through the trap table when
  a port's `grafProcs` is nil (every ordinary port): `_StdRect` $A8A0 (verb frame/paint/
  erase/invert/fill, the rect), `_StdBits` $A8EB (CopyBits' worker: source and destination
  BitMap/PixMap, rects, mode, mask region), `_StdText` $A882, `_StdLine`, `_StdRgn`,
  `_StdOval`... The 1990s accelerator cards patched those (NSetTrapAddress), checked
  whether the destination is their screen and the case is one they do, and called the old
  proc otherwise. The patch code runs in EVERY application's context (A5 is theirs), so it
  takes no A5 globals: a 16-byte trampoline in the system heap (`move.l (sp)+,a1; pea ctx;
  move.l a1,-(sp); jmp patch`) hands the C function its context block as the last Pascal
  argument, the function (Retro68, `pascal`) pops it with the others. The installer is an
  application that stays resident, faceless, in the Startup Items folder (no INIT packaging,
  no code resource: Retro68 builds applications; the single CODE segment stays loaded).
  The screen test: the destination PixMap's baseAddr in `$F9000000..$F91FFFFF`, the
  depth 8 or 16 (the 1/2/4-bit screens have the expander's shadow and sub-byte pixels:
  later, with the ascal low-depth formats), the clip and visible regions' intersection
  with the rect rectangular (`rgnSize` 10), the pen mode `patCopy`, the pen pattern an
  old-style one (`patType` 0) whose rows have a period of 4 pixels (8 bit) or 2 (16 bit)
  - solid, and the desktop's 50 % dither as two fills of alternate rows - else the CPU.
  `fgColor`/`bgColor` of a CGrafPort are the pixel values already. CopyBits: same depth,
  both on the screen, `srcCopy`, no mask region, equal rects -> a blitter copy with the
  overlap direction chosen (ScrollRect, window drags). Text (`_StdText` through the
  template: the font strike's rows copied into a VRAM scratch area first) is increment 3.
- **Measuring**: Speedometer's Graphics (0.53 of a Quadra 605, the 800 1.22) and MacBench's,
  and our own `QDBench` (EraseRect / FillRect with the gray pattern / PaintRect / ScrollRect
  / CopyBits / DrawString loops timed by TickCount, printed before and after the patch is
  installed, so each case's gain is a number). A `BlitTest` first: the registers driven
  directly from an application - a fill and a copy read back and checked, the busy wait,
  the byte order, the flush - before any trap is touched.

**Increments:** M6.1 `BlitTest` + `QDBench` + `QDAccel` with `_StdRect` fills (solid, the
period-2/4 patterns) and `_StdBits` screen-to-screen copies at 8/16 bit, the flush in
software; no core build needed for the first measurement (the vramfp-queue quiet term is
the one core change, built when convenient). M6.2 the hardware sweep if the flush costs.
M6.3 text through the template. M6.4 the 1/2/4-bit screens (the ascal low-depth formats,
removing the expander and its shadow: then every depth is bytes-or-bits the same way for
the blitter and the scan-out). M6.5 patterns of any period (a pattern-row table in the
blitter: 8 PATs, row = y mod 8), InvertRect (XOR), the plane mask for `patBic`.

**M6.1 written (2026-11-01 evening, `CORE/qdaccel/`, Retro68, on `megamac-tools.iso`;
nothing run yet):** `blit.h` (the registers, BltFill/BltCopy, the HWPriv flush), `BlitTest`
(ID, a 1-byte and a 2-byte fill read back, a copy to an odd address with another stride, a
3-line overlap moved bottom-up, the cached-line check with HWPriv 2 then 1, and 256 KB fills
and copies timed against move.l loops), `QDBench` (EraseRect/PaintRect/FillRect gray and
dkGray/ScrollRect by 1 and 16/CopyBits/DrawString/LineTo, microseconds a call, and whether
_StdRect/_StdBits point into the ROM) and `QDAccel` (the patches through a system-heap
trampoline and a context block; solid fills and screen-to-screen srcCopy copies at 8/16
bit; the flush selector found at start the way BlitTest finds it; counters and the reasons
for every fall-back in its window). Found on the way: with BPP 1 the blitter's fill
pattern is ONE byte repeated (`pnext` returns 0 for bpp 1: PAT is one pixel of 1, 2 or 4
bytes), so the gray dither needs the pattern-row extension (M6.5) and increment 1 fills
solid colour only. BlitTest's copy check writes its source with the CPU right before the
command: the vramfp-queue ordering hole would show there as a failed copy.

**Native 800x600 is broken on the current builds (Steve, 2026-11-01 evening, fpu3).** The
Monitors > Options switch to 800x600 selects the 800x600 60 Hz HDMI mode (the HDMI
Settings radio shows it), the capture card decodes a full, correct 800x600 desktop - and the
Dell P1917S shows a mangled picture it calls 640x480, nothing at all after a DVI toggle, and
nothing after a cable re-plug; the mouse pointer "does not move" (the Dell's picture, not the
Mac: the trace counter climbs throughout); two capture frames minutes apart are identical.
With Native resolution OFF and the menu's 800x600 60 Hz mode (the same mode table entry) the
Dell shows the picture. So the native path emits something in this one mode that the Dell
refuses and the capture card tolerates, or the scaler's picture freezes in it (the identical
frames; not proven - the menu bar clock was under the overlay). 800x600 native was last seen
right on 2026-10-25 (M4-video4-R6); since then the HDMI path changed only in the help menu's
pivot (osm-corner, overlay arithmetic, no timing) and the DAFB in the boot picture (afa516c:
`spl_act` drives ena/stride/the mode while the logo shows). Not the pixel clock (slot 111 =
40 MHz, untouched), not the mode entry (VESA 800x600, VIC 65 - and DVI on fails too). The
A/B on M4-video4-R6 (loaded 21:08) is blocked: that build's SONIC is a stub and the System
now opens EtherTalk at boot, so the ROM's Ethernet driver spins reading $50F0A000 (CR =
$0024) for ever; Shift at boot ("extensions off") is not seen by the ROM either - a second
bug: the ADB keyboard's modifier state at boot. Next: AppleTalk set inactive in the Chooser
on fpu3 (PRAM), then video4 boots and the A/B can run; or reproduce native 800x600 on fpu3
with the capture card and the menu closed (does the Finder's clock advance?), then the
DAFB/scaler state. Also to record: the icons cut off at the right edge after the switch are
the Finder's saved positions from the 832-wide desktop, not the core.

**A stuck warm restart (2026-11-01 21:19, fpu3, right after a JTAG load):** the System boot
reached the watch cursor and crashed (DSErrCode 0 - the handler never ran), the machine
warm-restarted, and the trace ring ends with the ROM's reset code at $40800472/478 writing
its vector table (the pairs 4080xxxx/4081xxxx, one longword a cycle) to `$50F001A0..$50F001EE`
- the I/O slice - instead of RAM's $1A0.., then no bus cycle at all (the counter stood
still, the 68040 halted on a double fault, presumably). So on a warm restart the low
addresses were decoded into the I/O slice: the ROM overlay (`mac_bus.v is_rom`: the ROM
answers reads at 0 while `overlay`), or the island's MMU still holding the System's
transparent translation / page tables across the restart (the restart is not a CPU reset:
the ROM's warm path runs with whatever TT0/TT1 and the TC held) - to find out with the ring
around the restart. A firmware `r` (a real reset) booted it cleanly. Possibly the same
"warm restart hangs" of 2026-10-30 (the R-read pulses, $408BD3B8) in another guise.
**The A/B ran (21:24, M4-video4-R6 with AppleTalk inactive: it boots): the same - the Dell
shows no 800x600, the capture card decodes the native 800x600 picture with the overlay.**
So the core's 800x600 output is what it was on 2026-10-25 and the regression is not in the
core: what changed between the two dates on the desk is the UGREEN capture card in the HDMI
chain (added 2026-10-27), whose loop-through re-drives the signal to the Dell, and perhaps
the cable. 640x480 and 1024x768 pass it, 800x600 at 60 Hz (VIC 65, an unofficial code) may
not. To settle: the Dell straight on the MEGA65 for one 800x600 switch.
**Sparkles are build-dependent (Steve, 21:3x):** M4-video4-R6 showed none during its boot
on the same chain where fpu3 shows them. hr_rwds hold slack: video4 0.020, vstrm/vramwt 0.020,
sonic9 0.123, l2pace 0.012 (its boot never watched), fpu3 0.012 (sparkles), trapcc 0.012
(sparkles) - consistent with the hold theory, 8 ps apart at the edge, and with a dozen other
differences between video4 and fpu3 (the VRAM queue, fire-and-forget writes, the L1 VRAM
lines). The HR_HOLD_MIN gate decides it on the next build; the direct-cable test says what
the chain contributes.
**21:4x (fpu3, the Dell straight on the MEGA65 with another cable):** Monitor submenu
1024x768 + Restart: the Dell shows 1024x768 at 60 Hz, native mode fine. The Mac booted at
800x600 (PRAM) with Native on: the Dell reports a 640x480 signal and an 800-wide desktop
cut at the right - the core detected the boot-time 800x600 as 640x480 (the live switch this
morning was detected as 800x600, and THAT stream the Dell refused). So two defects: the
DAFB's boot-time 800x600 mode detection (a trace filter on $F9800000..7FF is armed for the
next switch's register writes), and the 800x600 stream the Dell will not take while the
capture card does. Open items from the evening: a hint on the Monitor submenu that it
applies at the next restart; "800x600" as a real Monitor line by patching the video slot's
PRAM mode byte (found by a PRAM dump before/after an Options choice); the ADB modifier
state at boot (Shift not seen); the warm-restart halt with the vector table written into
the I/O slice; BlitTest/QDAccel results still to be read.
**Menu wishes (Steve, 2026-11-01, from the 486 core):** the help menu's scrolling as the 486
core has it; a "<no disk>" choice on the Disk:/CD: lines (and the mount names persisting in
the help menu, from earlier today); a hint on the Monitor submenu that the choice applies
at the Macintosh's next restart. Firmware/config.vhd work, a build each.
**M6.1 on the board (2026-11-01 22:40 - 2026-11-02 00:20, fpu3 then fphand).** The
extension's first evening, in the order the facts came:
- *An application cannot patch QuickDraw for the others:* the Process Manager keeps an
  application's trap table private (QDAccel the application accelerated only itself:
  QDBench saw System 7's own StdRect patch at $10066 while QDAccel saw its trampoline). So
  the accelerator became an INIT (`qdinit.c`, a Retro68 flat code resource, `--mac-flat`,
  INIT 128 by `qdinit.r`), QDAccel the application became the monitor (counters, the
  reasons a call went to the ROM, the switch through Gestalt 'MMqd'), QDBench reads the
  state through the Gestalt.
- *A flat code resource has no BSS:* the first INIT build's zero-initialised probe array
  landed in low memory (the vectors) - the trace ring showed the writes and the CPU at
  $7FE82218 afterwards; it died at the next trap (Finder error 28 and junk across the top
  rows). The array went on the stack; `nm` shows no `b`/`B` symbol of ours since.
- *Retro68's Multiverse headers inline `NewGestalt` as $A1AD = plain `Gestalt`:* the INIT
  "registered" by asking for its own selector, got -5551, and the monitor said "not
  installed" for two boots although the patches were in (the ring's boot markers: resource
  detached and relocated at $105210, the data block reads 'MMqd', old StdRect/StdBits are
  System 7's RAM patches at $1DD66/$1D522, GetTrapAddress returns the patch after the set;
  only NewGestalt returned -5551). Now an inline `_NewGestalt` ($A3AD). Commit 900d845.
- *Boot markers* (`MARK(tag, value)`: three 16-bit writes into blitter registers no blit
  uses, SRC hi/lo and BG hi; the ring's include filter on $F9800800/FFFFFF00 records them
  with the PC) and a *start-up icon* in the parade (ShowINIT's $92C/$92E convention, drawn
  through the Window Manager port) are in the same commit. The icon shows every boot since.
- **The first result (23:2x, fpu3, QDBench 400x300 at 8 bit, the same calls with the
  switch on / off): CopyBits 300x200 in the window 2202 / 10345 us - 4.7 times faster on
  the blitter.** EraseRect 5976 / 5952, PaintRect 5976 / 5928, FillRect gray 7075 / 7075,
  ScrollRect 16483 / 16483, DrawString 1981 / 1986, lines 161 / 155: unchanged, because no
  fill reached the blitter: the monitor counted 4817 StdRect calls, 0 on the blitter, 2683
  "pattern not solid", 266 frame/invert verbs, 180 regions; StdBits 1338 calls, 681 on the
  blitter (QDBench's copies), 365 with a mask, 179 with a source off the screen. BlitTest
  on the same build: fill 256 KB blitter 4.16 ms vs CPU move.l 5.83 (the fill is
  write-bandwidth bound at the HyperRAM, 63 vs 45 MB/s), copy 256 KB 8.33 vs 34.16 ms (the
  CPU's VRAM reads are the slow part); all three flush candidates fresh and safe with the
  patches live.
- *The fills' refusal:* QDBench's EraseRect, PaintRect and FillRect all come in with
  patType 0 PixPats whose patXValid is -1, and the extension refuses them as "not solid" -
  the pat1Data test must read the wrong bytes or System 7.5 keeps the bit pattern elsewhere
  for those ports (the Finder's desktop erase sample read AA55AA55... = the gray desktop,
  which is right, so the field offset is right for THAT PixPat). A solid-from-expanded-
  pattern path (patXData/patXMap, as NuBusFPGA's hwblit reads QuickDraw's EXPAT) was added
  (commit e786e70) and did not help; the records live in QDBench's heap above 32 MB, which
  the serial RAM reader cannot reach (below), so build 00:21 copies the refused records into
  the extension's block (`smp[3][32]`: handle, the 24-byte PixPat, 64 bytes of the expanded
  data, the expanded PixMap). Next boot answers it.
- **Speedometer 4.02 Color Benchmarks (ratio to a Quadra 605 = 1.0):** without the
  extension (fpu3): mono 0.570, 2-bit 0.517, 4-bit 0.436, 8-bit 0.873, 16-bit 0.824,
  average 0.644. With the extension (fphand): 0.563 / 0.515 / 0.434 / **0.929 / 0.884**,
  average 0.665 - the blitter's copies (240 of them) in the 8- and 16-bit rows; the fills
  will add to that once accepted. The monitor after that run: 4388 StdRect calls, 0 on the
  blitter (2423 "not the screen" - Speedometer draws off screen at the low depths, 927
  patterns, 986 verbs, 292 regions), 1589 StdBits, 240 on the blitter (852 masks).
- **fpu3 is a regression on the board, not caught by the simulator:** three "error type
  10" (F-line) bombs in the evening on M5-fpu3-R6 - Speedometer's switch to 2 bits twice
  (the extension loaded; it did no blit during that test, every StdRect call went to the
  ROM as "not a colour port") and a plain Finder Restart with the extension SKIPPED (mouse
  button at boot). On M5-fphand-R6 the same actions pass (Speedometer through all five
  depths with the extension on, then Restart). The upstream suite passes 86/86 on fpu3's
  sources (00:10). The symptom fits the FPSP's unimplemented-instruction entry: the ROM's
  package takes the F-line vector, FSAVEs, and reports "error 10" when the frame is not the
  one it expects; the third round changed the accept/release timing of exactly that path
  (`accepted` in the last datatype-check clock, `last`, `older_live`). To do in the
  simulator before fpu3 goes back: an FSIN/FMOVECR/FINT (unimplemented on the 040) with a
  ROM-like F-line handler that FSAVEs and inspects the frame, with the instruction in every
  position of the hand-over (a loop body of W0..W3 like tb_fdiv_irq's). **fphand is the
  build on the board; the reference chain for the next build is fphand, not fpu3.**
- **The serial RAM reader stops at 32 MB:** `mac_sdram.vhd rd_addr_c` is 25 bits, so an
  `R` dump of an address above $2000000 shows the alias 32 MB lower - unused memory, the
  ROM's RAM-test pattern $6DB6DB6D. The "Speedometer's code is uninitialised memory" reading
  of the first bombs was this artefact (its heap sits at $3A8xxxx-$3ACxxxx in 64 MB), and so
  was the register block read from $C30 (that layout holds the Sad Mac's registers, not a
  system error's). To fix with the next core build: a 26-bit `rd_addr_c` (one more address
  word bit from the firmware's 'R').
- *The trace ring's `fl=0004`* in a `t` dump is bit 2 = frozen, which the dump itself sets:
  not a stuck ring. A filtered ring with few new entries keeps its stale ones: read `wp`.
- Still open from the evening: why the INIT's entry ran twice in two boots (markers 1..4
  twice, the first ending before the blitter probe, the same handle both times; `starts`
  says 1 on the later builds), the ScrollRect path (CopyBits with an update region ->
  "mask"), frames and patterns through NuBusFPGA's `_BitBlt` hook (Romain Dolbeau's
  `NuBusFPGAInit.c`, sources in the scratchpad: the ROM calls `_BitBlt` $AB00 with the
  clipped rectangle, the expanded pattern and the two PixMaps in registers and on its stack
  frame - everything the accelerator needs, after clipping; his struct `qdstuff` is the
  reverse-engineered frame). Licence (Steve, 2026-11-02 01:03, the repository's LICENSE): the
  software parts, the INIT among them, GPL v2.0, the gateware BSD 2-clause, the hardware CC
  BY-NC-SA 4.0 - so no code of his into this GPLv3 tree; the hook and the frame layout are
  knowledge (his header transcribes Apple's QuickDraw equates), ours gets written from those
  equates with a credit to Romain Dolbeau for the finding.
**The fills reach the blitter (2026-11-02 00:35, fphand, build 00:30 / commit 478afea).** The
refused records, copied by the extension into its block and read out of RAM: all three of
QDBench's PixPats are patType 0 with patXValid -1 and `pat1Data` = AA55AA55... for black, white
and gray alike - that field is not the pattern in System 7.5's records - while `patXData`, the
expansion QuickDraw made at the first draw, is exact (64 bytes of FF for the black pen, 00 for
the white background, a dither for gray; patXMap's PixMap is empty, so the expansion's depth
is its handle's size, 64 x bpp). `SolidPat` takes the expansion first, then a type-0 PixPat's
`patData` of all 0 / all 1 bits. **QDBench 400x300 at 8 bit, extension on: EraseRect 5747 ->
2351 us, PaintRect 5747 -> 2354 (2.4x; BlitTest's floor for 120 KB is ~2 ms), CopyBits 300x200
10345 -> 2202 (4.7x); FillRect gray/dkGray 6912 (dithers, the ROM), ScrollRect 16129/16667 (an
update region -> "mask"), DrawString 1976, lines 163 - unchanged.** The block after the run:
2490 StdRect calls, 1652 on the blitter (643 erase + 236 paint + the Finder's), 438 patterns
refused (the two dithers), 81 empty after clipping; 920 StdBits, 681 on the blitter. The last
blits in the log are the Finder's 460x560 white erases of the window. Steve: "dkGray shows
nothing if I saw right" - the dkGray fill is the ROM's (refused as a dither), to be watched
once more; the gray one before it shows. Four commits of the evening unpushed at this point.
**The expansion is stale after a colour change (2026-11-02 00:50, Steve: "on makes the UI
glitch").** With the 00:30 build on, Speedometer's pulled-down Analysis menu had a WHITE title
highlight with no text: the Menu Manager's title fill is a solid fill through StdRect whose
PixPat the extension read from `patXData` - the expansion QuickDraw made at an earlier draw
in the previous colour; QuickDraw redoes it only when it draws itself (patXValid read -1 on
every record seen tonight, so that flag does not say "fresh" the way the extension assumed).
Build 00:44 (commit b740881) fills only from the port's own fgColor/bkColor with a type 0
PixPat of all 1 / all 0 bits (patData), which is what QDBench's erase/paint, window backgrounds
and the menu highlight are; dithers and colour patterns stay the ROM's until the `_BitBlt`
hook (M6.2), where the ROM hands over the expansion it has just made. Unverified on the
board; the 00:30 extension on Steve's card glitches menus until replaced.
**The cursor (2026-11-02 00:55).** With the 00:44 build on, menus showed black cursor-sized
blocks where the pointer had passed and a white notch in the title highlight. The ring
(blitter-window filter) showed every fill's rectangle right - the title at x 69, y 5, 43x18
black; each item 139x16 black then white at the same place - so the geometry was not it: the
cursor's VBL task saves the pixels under the pointer whenever it moves, and with the
extension drawing without shielding it (the ROM's StdRect shields the cursor for the rect
first) it saved a half-done fill and restored that stale patch later. Build 00:57 (commit
1cc0109): `ShieldCursor` for the blit's rectangle (global coordinates, the PixMap's bounds
subtracted) before every fill / copy, `ShowCursor` after the flush. **Board-confirmed 01:10
(Steve: "menus are fine now too"): QDBench EraseRect/PaintRect 2384 us, CopyBits 2245, the
rest the ROM's - the shield costs nothing measurable. M6.1 stands: solid fills and same-size
screen copies on the blitter, the extension in daily use on fphand.**

### M6.2: the `_BitBlt` hook (2026-11-02)

**Design.** QuickDraw draws every rectangular fill and copy through one internal routine,
`_BitBlt` ($AB00, toolbox trap $300), AFTER it has clipped the rectangle to the port's
regions and expanded the pattern at the destination's depth (RgnBlt handles the region-
clipped cases and StretchBits the scaled ones, both with the same stack frame). Hooking it
instead of the bottlenecks gets the accelerator what the StdRect/StdBits patches had to
guess: the clipped destination rectangle (`MINRECT`), the pattern as an expanded block of
pixel values that is fresh for this very call (`EXPAT`, `PATROW` bytes a row, `PATVMASK` + 1
bytes in all), the depth (`DSTSHIFT`/`SRCSHIFT`, log2 of the bits per pixel), the mode
(`LOCMODE`) and the inversion flag. Romain Dolbeau's NuBusFPGA INIT does exactly this
(knowledge taken, no code: his sources are GPL v2.0); the frame layout is Apple's own, the
equates of the QuickDraw sources (`RECTFLAG EQU -2` ... ) which his header transcribes,
re-derived here by summing the fields: MINRECT at -116 (Rect), DSTSHIFT -118, RUNBUMP -120,
DSTROW -124, GoShow -128, STACKFREE -132, EXPAT -136, PATVMASK -138, PATHMASK -140, PATROW
-142, PATHPOS -144, PATVPOS -150, LOCMODE -152, LOCPAT -156, FCOLOR -160, BCOLOR -164, DSTPIX
-244 (a 50-byte PixMap + a 28-byte colour table head), ..., SRCPIX -360, MASKPIX -440,
SRCROW -444, MASKROW -448, SRCSHIFT -450, MASKSHIFT -452, INVERTFLAG -456, ..., MODECASE
-536 (the annotations in his header - "DSTPIX -292" for MODECASE, "STACKFREE -54-(50+8)" for
DSTPIX - agree with these sums). The ROM enters `_BitBlt` with the drawing routine's frame
in A6, A2 = the source rect, A3 = the destination rect (MINRECT is their clipped
intersection in the destination PixMap's coordinates; the matching source rect is MINRECT
shifted by srcRect - dstRect), A4 = the source PixMap, A5 = the destination PixMap, the
cursor already shielded by the caller.

**Implementation (commit 6db9d72, `qdinit.c`):** `BitBltHook`, an assembly entry that saves
D0-D7/A1-A6 (A0 is scratch), pushes A6, A2, A3, A4, A5 and calls `BitBltC`, which returns 0
when it did the work or the ROM's routine (`acc.oldBitBlt`) to `jmp` to with every register
restored. `BitBltC` takes two cases: a FILL (LOCMODE 8 = patCopy, no inversion, the
destination the screen at 8/16 bit, DSTSHIFT matching) when the expansion is one pixel value
- the expansion is made for this call, so the stale-colour trap of reading `patXData` from
the outside (the menu highlight of 00:50) cannot happen here - and a COPY (LOCMODE 0 =
srcCopy) from the screen to the screen at the same depth, both through the blitter with the
flush after. Dithers wait for the blitter's pattern-row fill; text (a 1-bit source with
srcOr) for the template command. The StdRect/StdBits patches stay in front of it: what
they accelerate never reaches `_BitBlt`, what they refuse now gets a second chance there
(colour-window backgrounds, the Window Manager's fills with PixPats of other types, copies
QuickDraw clipped). Counters: `bbCalls`, `bbFill`, `bbCopy`, `bbWhy[8]` (off, inversion,
mode, destination, depth, pattern, source, size) in the state block and on the monitor.
Unverified on the board: the first test is QDBench (the two FillRect rows should stay the
ROM's, EraseRect/PaintRect unchanged, the Finder's window drawing should show `bbFill`
climbing) and a session of normal use with the extension on.

### The FP hand-over, fourth round: fpu3's "error type 10" (2026-11-03)

**The board (2026-11-01/02):** on M5-fpu3-R6 three system errors of type 10 in one evening -
Speedometer's switch to 2-bit depth twice and a Finder Restart with no extension loaded -
where M5-fphand-R6 passes the same actions; `run_upstream.sh` 86/86 on both.
**The search (a subagent, 2026-11-03, notes with every evidence line in
`CORE/sim/mac/work/fline_report.md`):** the simulated unimplemented-instruction path - trap
entry and frame, FSAVE/FRESTORE, the FPSP's second FSAVE, context switches around it, with
interrupts, on the core alone and on the full island - is bit for bit the same on fphand and
fpu3; the directed shapes never reproduced it. A RANDOM instruction sequence on the island did
(`run_rand_isl.sh` seed 5): fpu3 hangs, fphand passes. The program there: `move.w #1,$50F3DFF0`
(a store to the Macintosh bus) then `fetox.x` (unimplemented, the FPSP route).
**The hole (fpu-quiet):** `pipe_core.v eaf_quiet` tests `eaf_o.st_v`, but an ORDINARY store's
`st_v` is set by EX itself (`ap040_execute.v`, from the destination kind `DK_MEM`); in EX's input
the store carries only `dk == DK_MEM`. So every MOVE/ADD/... to memory sitting in EX counted
as quiet, the FP instruction entered P_FPU and sent its command behind it (`fp_req_s`); the
store then moved to WB and could not post (a bus store: `wb_hold` -> `ex_stall` -> `stall_in`),
and the unit's ONE-clock `unimp` pulse arrived in exactly that stall clock - `fp_st()` takes it
only with `!stall`: dropped. The core then waits in P_FPU for an answer that never comes (no
interrupt is taken in P_FPU). Only `unimp`/`unsupp` are unlatched (accepted/done/exc_req are
held as fp_acc/fp_dn/fp_ae), so precisely the FPSP route suffers; fphand waited at P_START for
`older_busy`, with EX and WB empty. On the board the hole is hit by every I/O-space store (VIA,
SCC, video, SCSI) followed by an FINTRZ/FSIN/FMOVECR - the 2-bit switch and the restart are
full of both - and the F-line route is the only unlatched one, which fits the error type; what
the ROM makes of the half-taken trap (error 10 rather than a freeze) the simulation cannot
show, it stops at the freeze. Evidence: `cyc 19464 eaf_v=1 eaf_cls=1 exe_v=0 ob=1 ol=0 req_s=1`
(the MOVE.W in EX's input called quiet, the request goes out), `cyc 19466 ph=11 sent=1 live=1
unimp=1 stall=1 ex_stall=1 wb_hold=1` (the pulse in the stall clock, lost); fphand: `stall=0
taken=1 -> EXC vec=11 fmt=2`.
**The fix (fline_fix, applied 2026-11-03):** (a) `eaf_quiet` also requires `eaf_o.dk != DK_MEM`
- an ordinary store is live - which alone closes the hole; (b) `ap040_ea_fetch.v` holds the
unit's unimp/unsupp pulse in `fp_unq`/`fp_usq` when it arrives in a stall clock (cleared at the
P_FPU entry, on flush, taken through fp_st's inputs) so the one-clock pulse can never be lost
again whatever stalls EX. Verified by the subagent on scratch copies, then on the tree:
`run_upstream.sh` 86/86, `OLD=4c00666 run_funimp_isl.sh` (36 directed cases incl. the bus-store
ones 31-35, stacks 2/4 mod 4, two handler modes, interrupt seeds and none) PASS with fphand's
counts, island random seeds 1-10 = fphand's checksums and trap counts.
**New benches (`CORE/sim/mac/`):** `funimp_asm/funimp.s` + `tb_funimp.sv` + `run_funimp.sh` (the
core alone with the real unit: 31 hand-over positions of FSIN/FMOVECR/FINT/FSIN.D, an
x_unimp-style vector-11 handler that FSAVEs, logs the frame's version/size, CMDREG1B, PC,
address and FPIAR, FRESTOREs and RTEs, a Process-Manager-style FP context switch in the
interrupt handler, probes on every unimp pulse and every vector entry; `OLD=<commit>` compares
a second RTL), `funimp_asm/funimp_isl.s` + `tb_funimp_isl.sv` + `run_funimp_isl.sh` (the same on
tb_dmastress's island: caches, L2, the SDRAM model, MMU on, level-2 interrupts, stack 2 mod 4,
plus the bus-store cases; `+t0/+t1` per-clock window), `funimp_asm/gen_rand.py` +
`run_rand.sh` / `run_rand_isl.sh` (random sequences with a checksum of FP0-FP7/D0-D5 every few
instructions). Run `OLD=4c00666 CORE/sim/mac/run_funimp_isl.sh` and `run_rand_isl.sh` after
every change to the hand-over.
**Side finding (both RTLs, not the bomb):** with an interrupt request withdrawn in the clock
between EA-fetch's `irq_pend` latch and the entry, the entry goes with the latched vector but
`x_lvl <= irq_lvl` (live, now 0), so the mask is not raised; reachable only with pulsed requests
(the Mac's devices hold theirs). Fix when touched: `x_lvl <= irq_take_lvl`, or the spurious
vector. Details in the report.
**Build:** M5-fpu4-R6 from `REF=M5-l2pace-R6` (fphand's runs are on the PC, which is off) on
this Mac's Docker, 2026-11-03 evening; the test on the board: Speedometer's graphics test
through 2 bit, a Finder Restart, then the day's use.

### 2026-11-04: fpu4 on the board - pointer corruption at Speedometer's depth switch, the core cleared of the FPU rounds, the suspect moves to the software

**The build.** M5-fpu4-R6 = fline-fix (8af6aec) on fpu3's sources, built on the Mac from
REF=M5-l2pace-R6 (fphand's runs are on the PC): the first pass closed at +0.019 ns with the
HyperRAM read-capture hold at 0.012 ns (below the 0.050 gate), re-roll 2 (ExtraPostPlacementOpt
placement, Explore routing) at WNS +0.320, WHS +0.008, hold 0.238; saved with `fw/` and the runs.

**Three runs, three different endings, one spot.** Speedometer's colour run on fpu4, loaded 21:32,
at the switch from 1 bit to 2 bit every time (fpu3's error-10 spot):

1. An endless exception recursion with the stack pointer in unmapped space ($DE627Cxx, every
   read $FFFF): each round an F-line frame (vector offset $2C) pushed with the PC inside the ROM's
   FPSP unimplemented-instruction entry ($4088D9FE: `cmpi.w #$202c,6(a7)`, `fsave -(a7)`,
   `movea.l $a(a6),a0`, `move.l (a0),d0`), then a format error ($38) from the RTE reading $FFFF,
   the system error entry ($408026A0, error 10 via the `bsr` table) writing garbage to DSErrCode.
   The ring (1024 entries) held only the loop. The CPU never halted because the void gives no bus
   error, so the screen simply froze.
2. A HALT in the ROM's region-offset walk (`$408361FC`: `add.w d1,(a0)+ / add.w d0,(a0)+ / ...
   cmpi.w #$7fff,(a0) / bne`, entered through a handle: `movea.l (a0),a0`) whose master pointer
   was garbage: it walked up through $FFFFFCCC..$FFFFFFFE and died at the wrap.
3. With a new firmware watch (below): the first access outside RAM was a system routine
   (`$BD586 jsr; $BD592 move.l $7a(a4),d0`, later `cmpi.w #$DEAD,$4A(a4)`) with a4 = $FFFE03AA,
   fetched from a record; every neighbouring pointer in that path is $03A4xxxx..$03ABxxxx
   (Speedometer's heap and stack at 58-62 MB). The pointer's HIGH WORD was replaced, the low word
   kept.

**The masked watch.** The firmware's `g` (single-shot freeze) needs the exact data word, which a
crash never gives. New `G` + 16 hex digits (address, mask; any data; `_TW_M` in TRACE_WATCH,
WATCH_ANY = 2): `G C4000000 C4000000` = bits 31, 30 and 26 set = anything in $C4..$FF except the
video board's $F9 (DE and FF both match, F9 does not). The catcher `scratchpad/gcatchm.py`.
Lesson: the low-memory write entries carry the SDRAM address ($00100AF0 for DSErrCode $AF0), so
`g 00000AF0 000A` can never match - the earlier error-10 catches must have been by other means.
Patched into fpu4 with `patch_firmware.sh patch` (3 min), commit b3ae8b5.

**The fallback.** A build with fphand's three FPU files on fpu4's placement (copy of the checkout
at ~/megamac-revert, branch `fphand-rtl`, commit cc2ffe9 there; REF=M5-fpu4-R6, first pass
WNS +0.068, hold 0.238; saved as M5-fprevert-R6 with `fw/` and runs). On the board 23:30:

- extensions ON: Speedometer through all the depths, then a bomb, error 3 (illegal instruction);
  the ROM's register save at $C30: PC $03A8FE60 between A7 $03A8FD94 and A6 $03A8FE8A - the CPU
  ran INTO THE STACK, a return address replaced by a stack address; A0/A1/A3 hold what look like
  mantissa fragments (SANE at work).
- extensions OFF (Shift): Speedometer finished, no error.
- extensions ON, the accelerator's switch OFF in the monitor (the patches count and hand every
  call to the ROM; the switch is sound, only the calls count rose): a HALT in the same
  region-offset walk, this time through the low memory ($02C2..$0FFF seen, the vector table
  before it) up to $AC0C.

**So the FPU rounds are off the hook**: the fallback core carries fphand's exact FPU files and
fails the same way; the one thing that separates pass from fail so far is "extensions loaded". The
simulation agent found no divergence between fpu4's and fphand's RTL in any sequence (random and
directed, bus-RAM stacks, interrupts, F-line handlers with FSAVE/FRESTORE; report
`CORE/sim/mac/work/fline2_report.md`), which agrees. The suspect list: the QDAccel INIT of
2026-11-02 18:49 with the `_BitBlt` hook (on the card since the swap; unverified on the board;
its wrapper keeps more registers than NuBusFPGA's, and with the switch off it only reads the
frame and jumps on), any other extension, or the heap layout they produce. Next: Speedometer
with the QDAccel INIT pulled out of the Extensions folder (no card trip), then the new
**FPU Test** (CORE/fputest, on the tools ISO, a9401e1): five self-checking phases a round -
arithmetic, the FPSP instructions behind I/O stores, recursion with canaries on 4-mod-4 and
2-mod-4 stacks, pointer tables interleaved with FP operations and FP stores (the high-word
check), the depth switch with Option held - the progress word $50F3DFF0 names the phase.

Also tonight: the simulation agent ran three runners with 24 vvp jobs at once on the Mac
(load average 295); killed, limit four, the batches moved to the PC (HellPup: after a reboot its
SSH door is shut until Docker Desktop / the Ubuntu distro is started - it pings, ports 22/2222
closed).

**The simulation search, final (2026-11-05 01:30, agent report `CORE/sim/mac/work/fline2_report.md`):**
HEAD (8af6aec, fpu4's RTL) and 4c00666 (fphand's) agree in everything tried - identical
register checksums, trap counts, exception frames and, on 40 programs, the complete 16-bit
bus write sequence word for word: the directed F-line program `funimp_asm/funimp_isl2.s`
(87 cases, 136 traps; handler modes incl. the FPSP's shape with a second FSAVE and the first
frame dropped by UNLK) in 372 configurations (2- and 4-mod-4 stacks, random and targeted
interrupts at every clock of the handler, wait states, a DMA storm); the dependency shapes
`fpdep.s` (45: address registers from older loads, (An)+/-(An) hazards, quiet lea/addq on the
EA register, mispredicted branches), `fpdep2.s` (13: FMOVE.L/W/B FPn,Dn and FScc results used
as pointers), `stk.s`/`stk2.s` (17 stack sequences: LINK/UNLK, MOVEM, PEA with FP pushes,
cpusha so the 2-mod-4 pushes miss the cache and drain as two posted words); and about 420
random programs of `gen_rand2.py` (300-400 instructions, dependency and stack mixes, in the low
RAM and in a bus-only region, 2 and 4 mod 4). fline-fix's hold register `fp_unq/fp_usq` was
never set in any run: fix (a) alone (a DK_MEM store is live) closes the hole, fix (b) is dead
code on this RTL. Benches committed: `tb_funimp_isl2.sv` (+irqon/+irqafter targeted
interrupts, FRAME/HOLD/RECURSION probes, +buswait, a bus-only region, +bustrace),
`run_funimp_isl2.sh`, `run_rand_isl2.sh` (`OLD=<commit>` compares against another RTL,
`GENONLY` for a batch on the PC). Two corrections to my briefing of the agent: the island's fast
port serves ALL 60 MB (mac_rammap.v, the four djMEMC banks; only the firmware's `R` reader stops
at 32 MB), so Speedometer's heap at 58-61 MB is ordinary cached RAM; and in the bench a
cacheable page outside the RAM map fills garbage (the island sends every line fill to the fast
port) - no such page exists on the board. The agent's remaining hardware candidate, a marginal
timing path in the SDRAM/L2/bus-adapter logic of fpu4's placement, is answered by the fallback
core: it sits on that same placement and fails only with extensions on. The software suspects
stand.

### 2026-11-05: Speedometer without the QDAccel INIT still hangs - the accelerator is cleared, and the "corrupted pointer" is a STALE READ of the low-memory global $9E2

M5-fprevert-R6 loaded again (the board had lost its core with the power cord), the QDAccel INIT
dragged out of the Extensions folder, every other extension in place, restart, the masked watch
`G C4000000 C4000000` armed once the Finder was up (18:44), Speedometer's colour run.

- **The watch fired after 76 s on the same two reads as on fpu4 the night before**: `$FFFE0424`
  from PC `$BD592`, `$FFFE03F4` from `$B3AA6` - the same pointer `$FFFE03AA`, on another build,
  another day, with and without the accelerator. The Mac ran on for about half a minute and then
  HALTED in the ROM's region-offset walk (`pc=40836206 h=01`, the walk went through the low
  memory up to `$440C`, adding 1 to every word). Capture `scratchpad/gcrashm.txt`, the halt's
  ring `noqd-halt.txt`, RAM blocks `noqd_*.bin`.
- **So the QDAccel INIT is cleared** (it was not even loaded), as the FPU rounds were. What is
  left of "extensions on fails, off passes" is timing and heap layout.
- **Where the pointer comes from.** The code is the Process Manager's layer code in the system
  heap (the same bytes as on 2026-11-04). `$BD576`: `jsr $BA9C8; movea.l d0,a4; beq; move.l
  $7A(a4),d0; cmp.l $7A(a2),d0` - the update regions of two window records. `$BA9C8` is four
  instructions: `subq.l #4,a7; move.l $09E2.w,(a7); movea.l (a7)+,a4`, nil if -1. So the pointer
  is the longword at low memory **`$9E2`** (the Window Manager global behind WMgrPort; an
  address at 2 mod 4, both halves in one cache line) read through a temporary on the stack
  (also 2 mod 4, at about `$03AB1A5x`). The next routine (`$B3A9A`) checks `$4A(a4)` for
  `$DEAD`, the layer mark, and walks `$82(a4)`.
- **What `$9E2` really holds.** The trace's low-memory entries are the cache's line pushes: the
  line `$9E0` was pushed 330 entries before the trip with `$9E0 = AD20....`, `$9E4 = AC70....`,
  and the SDRAM after the halt has `$9DE = 0002AD21`, `$9E2 = 0002AC71` (the walk's +1 on every
  word). The global is `$0001AC70`, a sane system-heap pointer, before and after. **Neither
  half of `$FFFE03AA` is in it**: last night's reading "the high word was replaced, the low word
  kept" was wrong. The CPU got a longword that is in neither place it should have come from -
  a word `$FFFE` followed by the high half of a pointer into Speedometer's own memory
  (`$03AAxxxx`): OLD DATA from somewhere else. The error-3 bomb of 2026-11-04 (the CPU returned
  into the stack) is the same class: an RTS that popped something other than what was pushed.
- **The candidates**, all in the island's memory path and all in both FPU variants: (1) the
  in-line misaligned read (MISLINE, `C_LOOK2/C_MERGE2`) of `$9E2` or of the stack temporary right
  behind its store; (2) a line fill through the fast port overtaking posted stores that still
  drain through the 16-bit port (every push in the capture is a posted store: the stack lines
  are not resident after the depth switch's cache flush, the run of line pushes from PC
  `$40885030` just before); (3) the L2 answering with the line of another tag - `$9E0` and
  `$03A809E0`/`$03B009E0` share the 512 KB L2's index - or the next-line prefetch's answer taken
  for a fill's. That the value is the same in three runs says it is a deterministic sequence,
  not a marginal path.
- **Why the simulation search could not see it:** it compared two RTLs that share the memory
  path; a fault common to both gives equal checksums. The next bench has to compare one RTL
  against itself with the caches in different configurations (L1 only / no prefetch / no L2 /
  caches off) on the same random programs, with low-memory globals at 2 mod 4, stack
  temporaries, cache flushes in between and aliases of the L2 index.
- No menu switch exists for the L2 or the prefetch (`ap040_island.v` parameters `L2`, the
  `pf_*` logic): a cross-check on the board needs a build.

### 2026-11-05 (evening): l2-alloc-race - the stale read is the L2 taking a prefetched line while a store to an alias line is in its store machine

**Found in simulation, fixed with one condition, M5-l2race-R6 passes Speedometer's colour run on the
board (one run, QDAccel INIT not in the Extensions folder - the setup that hung on M5-fprevert-R6 the
same afternoon).**

The bench that found it (`CORE/sim/mac/tb_stale.sv`, `run_stale.sh`, `stale_asm/gen_stale.py`)
compares ONE RTL with computed answers: the generator keeps a byte model of everything the program
stores and every load is compared with an immediate; the same program runs in several cache
configurations (board L2_IDX 14 and 15, L2 of 64/256/1024 lines for dense aliases, no L2, no
copyback, +nopf, write-through pages) and with the caches off as the reference of the model itself.
The programs copy themselves to RAM and run there - `l2_ok()` is RAM or $400xxxxx, code at $40800000
never used the L2 or the prefetch, and on the board the instruction fills keep the next-line
prefetch busy all the time. The bench checks every fill of a code line against the memory ("WRONG
LINE") and carries the invariant "an L2 allocation while the L2's store machine is at work".

The first real failure: configuration l2s6 (the board's island with a 64-line L2), program p302, no
interrupts - the CPU ran off into $C497AEAB. The fill of the code line $0050E250 was answered with
`2f08243c 6940_67b0_27a7_243c bda9b8c1` where the memory holds `... 6940_a1a7_2f02_243c ...`: four
bytes at line offset 6..9 are the value of the program's `move.l #$67B027A7,-(sp)` to $03AB1E56, a
stack line with the same L2 index.

The mechanism (`ap040_island.v` + `ap040_l2.v`, there since move16line's next-line prefetch,
2026-10-30). A store in the L2 takes three clocks: `s_we` (address latched), `s_st` = 1 (the tag of
its index is read through port B), `s_st` = 2 (its bytes are written if that tag matched). An
allocation writes tag and line through port A in one clock. When the allocation falls into the
store's tag-read or write clock and both use one index, the store's tag compare is made against the
line that is being EVICTED and its bytes are written into the line just allocated. That needs the
evicted line to be the store's own (so the tag hits): an alias pair, 256 KB apart with L2_IDX 14.
Lookups keep away from the store machine (`l2_go` needs `l2_srdy && !l2_swe`), and a fill's own
allocation cannot meet a store (nothing is queued while its answer is outstanding, `c_busy`). The
PREFETCH's allocation had no such guard: its answer arrives on its own toggle while the CPU side is
free to queue stores. The invariant fired 20+ times in the 2 ms of p302, on any index; it corrupts
when the indices match and the old occupant is the store's line.

The result is an L2 line with up to four bytes of another line's store. The SDRAM is right, the L1
line (if resident) is right; every later L1 fill of that line the L2 answers has the wrong bytes
until the line leaves the L2 or the bytes are stored again. That is the board's picture in every
measured property: $9E2 reads $FFFE03AA while the SDRAM and the pushed L1 line hold $0001AC70, the
wrong bytes are one 2-mod-4 longword inside the line, the value is somebody's store (Speedometer's,
to an alias of $9E2 in its memory at 58-62 MB), it happens right after the depth switch flushed the
caches (stores go out posted to the island and its L2, low memory is refetched in sequence, $9E0 by
the prefetch), it depends on the heap layout and not on the FPU files, and it is in every build since
move16line (l2pace, fphand, fpu3, fpu4, fprevert). fpu3's "error 10" bombs and the error-3 bomb are
probably the same damage in a code or stack line.

The minimal program (`run_stale.sh race`, board configuration): S = C + 512 KB; `tst.l (a2)` (S into
L1 and L2), `cpusha dc` (out of the L1), `tst.l -32(a3)` / `tst.l -16(a3)` (two sequential fills: the
island prefetches line C), `move.l d5,2(a2)` (a store to S+2, an L1 miss, to the island and the L2
where S still is), `move.l (a3),d7` (C: an L1 miss, an L2 hit, must be the memory's 0). Unfixed: reads
$0000EFCA (the store's upper half in C's lanes 2-3) with "L2 RACE: allocation of 00340140 while a
store to 003c0142 is in the store machine (s_st=2, same index: 1)". Fixed: PASS.

The fix, one condition in `ap040_island.v`: the prefetch's allocation also waits for the store
machine, `pf_alloc && !l2_look && !l2_go && !l2_alloc && l2_srdy && !l2_swe && ...`. With that in the
decision clock D the store machine is idle in D+1, the allocation's clock; a store handed over in D
itself is latched in D+1 and reads its tag in D+2, the new line's. No starvation: the machine is idle
again within 3 clocks (5 across a line). Cost: a prefetched line reaches the L2 a few clocks later
when a store is in work.

Red/green and regressions on the fixed island: p302/l2s6 and the minimal program on board14, board15
and l2s6 fail unfixed and pass fixed; the PC batch (652 runs, seeds 601-640, every configuration)
stood at 131 passed, 0 failed on the fixed copy with the invariant silent when this was written (the
rest still running); `run_dmastress.sh` six of six, `run_pfstress.sh` three of six so far (the others
running). Build M5-l2race-R6: REF=M5-fpu4-R6, 22 minutes incremental, WNS +0.360, WHS +0.008,
hr_rwds hold 0.238 ns; `~/megamac-builds/M5-l2race-R6` (bit, fw/, runs) = the next REF.

Still open, found by reading and NOT tested: an L2 invalidation (a SONIC DMA write's snoop) that
arrives one clock before a FILL's answer is written through port B (`i_go`) in the clock of that
fill's allocation through port A; on one index that is a write/write on the tag RAM - undefined in a
real block RAM, hidden by the simulator (last write wins). Candidate: `i_go` also waits for `!a_we`
in `ap040_l2.v`. Side findings of the search: MISPLIT 0 fails in this bench at once (not the board's
configuration, not followed up); the multicycle constraint from the island to `sdram_ctrl` allows
17.6 ns on paths the controller samples every 8.8 ns (fp_addr[4] 9.7-10 ns in l2pace and fpu3, data
bit 15 of the 16-bit port 9.2 ns in fprevert; fpu4 has none above 7.5 ns, so it is not this fault,
but it is a fragility to constrain).

**Second board run (2026-11-05 about 21:40):** with the QDAccel INIT back in the Extensions folder
(the original failing setup of 2026-11-04) Speedometer's colour run finishes on M5-l2race-R6 as
well. Two runs, two passes, where fpu4 and fprevert failed every run. M5-l2race-R6 carries fpu4's
FPU rounds (HEAD = fpu4 + the fix), so those are back on the board with it. Simulations at that
time: 142 of 652 PC runs passed, 0 failed on the fixed copy, the invariant silent;
`run_dmastress.sh` 6/6, `run_pfstress.sh` 4/6 (the rest running).

**The second half (2026-11-05 22:30): an invalidation against a fill's allocation - reproduced and
closed.** `ap040_l2.v` now carries its own simulation-only checks (`// synthesis translate_off`): an
allocation and an invalidation writing the tag of one index in one clock, and an allocation while a
store is between its tag read and its write on that index, print a line starting with FAIL in every
bench that contains the L2. With them the write/write is not a reading any more: `tb_dmastress` with
a 64-line L2 (stack 2 mod 4) shows it twice in the DMA-only run and once with interrupts on the
unfixed L2 ("an allocation (00021000) and an invalidation write the tag of index 00 in one clock";
the runs still PASS - the simulator's last write wins, which a block RAM does not promise). Path: a
DMA write's snoop reaches the CPU side one clock before a fill's answer, `l2_inv` rises in the answer
clock, `i_go` in the allocation's; the fill's own line would be poisoned by the island, another line
of the same index is not. Fix: `i_go` also needs `!a_we` - the invalidation waits a clock and then
clears the index (the new line is lost, always safe). With it: no check line in the same two runs,
identical DMA and interrupt counts. Regressions on the tree with both fixes and the checks active:
`run_dmastress.sh` 6/6, `run_pfstress.sh` alt and push with DMA and interrupts, `run_stale.sh race`,
`run.sh` (tb_l2, tb_dmacoh), and on the mirror with the first fix `run_frag.sh`, `run_move16.sh`,
`run_pfstress.sh` 6/6; the PC batch stood at 296 of 652 passed, 0 failed on the fixed copy.
`run.sh` had never run tb_dmacoh: a clean compile made its `grep error` fail and `set -e` ended the
script before the bench - fixed. Build M5-l2inv-R6: REF=M5-l2race-R6, 99.9 % of the nets reused,
WNS +0.360, WHS +0.008, hr_rwds hold 0.238 ns (`~/megamac-builds/M5-l2inv-R6`).
A lookup that reads an index in the clock an invalidation clears it still returns the old line; that
is the first-level cache's snoop-during-fill case (`fill_snooped`), which discards the fill.

**On the board (2026-11-05 23:27):** M5-l2inv-R6 boots and Speedometer's colour run passes on it too
(Steve). It is the build on the board and the next REF. The DMA half has no board test of its own:
it needs Ethernet traffic against an alias of a line being filled.

**Network on M5-l2inv-R6 (2026-11-05 23:50, AppleTalk back on):** the Mac (192.168.50.120) answers
every ping - 39 of 39 from Steve's MacBook over Wi-Fi (6.5 to 194 ms, a sawtooth that climbs about
22 ms a ping and wraps every ~104 ms: the MacBook's Wi-Fi power save delivering at the 102.4 ms
beacon, not the Mac), 15 of 15 from the wired PC at 3.8 to 8.7 ms (one 19 ms). The multi-second
pings of the earlier builds are gone; which of today's two fixes did that was not established.

**The PC batch, final (2026-11-06):** 652 runs, 648 passed; the 4 failures are the red runs on the
unfixed RTL (the minimal program on board14, board15 and l2s6, and p302 on l2s6). No failure and no
allocation-during-store on the fixed copy in any configuration (board L2 of 256 and 512 KB, 64/256/
1024 lines, no L2, no copyback, no prefetch, write-through, with and without interrupts and bus wait
states; seeds 601-640). The mirror regressions with the first fix all passed (`run_dmastress.sh`,
`run_pfstress.sh` 6/6, `run.sh`, `run_frag.sh`, `run_move16.sh`).

### 2026-11-06: the fast port's constraint, and the RAM reader reaches all 64 MB (M5-fpcon-R6)

**The constraint.** `CORE.xdc` gave every path from the CPU island into `sdram_ctrl` two 113.5 MHz
clocks (17.62 ns) - Megamiga's rule for the 16-bit port, whose select is a 113.5 MHz register in
front of the controller (`ram_cs`), so the write buffer uses address and data from the second fast
edge on. The fast port has no such register: `sdram_ctrl` samples `fp_*` into `p_req/p_we/p_line/
p_addr/p_be/p_wr` (and `p_sel` from the live request) on every fast clock, the island toggles
`fp_req` on the same core edge that changes the others, and a request launched on the core edge that
enters slot state 15 is used for the RAS decision one fast clock later. A bit slower than 8.81 ns is
then taken stale with the new request. The stale-read search found such paths in routed builds (slow
corner): M5-l2pace-R6 `fp_addr[4] -> p_addr[4]` 9.72 ns, M5-fpu3-R6 9.97 ns - one LUT each, routing
detours the two-cycle allowance invited; fpu4 and later below 4 ns. No fault was ever traced to it
(the slow corner overstates room-temperature silicon), but it is the same class as the L2 race: a
silent, placement-dependent wrong address. Now the `-to` list of the two multicycle lines excludes
`i_sdram_ctrl/p_*_reg*`. Checked on the routed checkpoint (`~/megamac-builds/fpcon_check.tcl`): 64
island -> p_* paths, requirement 8.811 ns, worst 3.84 ns (`fp_we`), hold requirement 0 with +0.043;
the write buffer keeps 17.621 ns (worst 7.80 ns). The search's report had put the 16-bit port in the
same class; reading `mac_sdram.vhd` (`p_ram_cs`) says it is not.

**The reader.** The firmware's `R` window used the controller's chipset port, 24 address bits = the
first 32 MB of the SDRAM = the Macintosh's first 31 MB; Speedometer's heap and stack at 58 MB could
not be dumped on 2026-11-05. `sdram_ctrl.v chipAddr` is `[25:1]` now (bit 25 = column bit 9, as on the
CPU ports), `mac_sdram.vhd` carries 25 bits (`rq_addr`, `rd_addr_c`, `c_addr`; register 1 takes 10
bits). The firmware already wrote the whole high word, so `ramdump.py` needs nothing.

Build M5-fpcon-R6: REF=M5-l2inv-R6, 99.1 % of the nets reused, WNS +0.360, WHS +0.008, hr_rwds hold
0.238 ns (`~/megamac-builds/M5-fpcon-R6`: bit, fw/, runs).

**On the board (2026-11-06 10:04):** M5-fpcon-R6 boots to the Finder. `ramdump.py 3A80000` returns a
block of master pointers into $03A8xxxx (`03a833d2 03a8294a 03a82a3a ...`: a heap at 58 MB),
`3BFFF00` the system's data at the top of RAM; the same offsets 32 MB lower still hold the ROM RAM
test's $6DB6DB6D pattern, and `1F00000` (SDRAM byte 32 MB, which the old 24-bit window folded onto
the ROM's first bytes) no longer equals `FFF00000` (= SDRAM 0, the ROM). The reader reaches all of
the Macintosh's memory.

### 2026-11-06: M6.2 has never run on the board - the card holds the M6.1 extension

Back at M6.2 after the L2 fixes. Read out of the running Mac (M5-fpcon-R6, the reader's whole range;
`scratchpad/scanheap.py` scans the system heap $2000..bkLim for 'MMqd', 8.5 minutes for 1.9 MB): the
extension's state block is at $0015738C, version 1, enabled, installed (`exitWhy` 5), and it is NOT
the 2026-11-02 18:49 build: the M6.2 fields behind the log (`oldBitBlt`, `bbCalls`) are 0 followed by
code bytes, the block sits at another offset of the image and only 10 % of `build/QDInit.flt`'s bytes
match the memory at that base. So the extension on Steve's card is an M6.1 build without the `_BitBlt`
hook; the notes of 2026-11-04 that named "the QDAccel INIT with the `_BitBlt` hook" as the suspect
were wrong about what was installed (the conclusion stands: the fault was the L2). The M6.2
extension is in `CORE/sdtool/megamac-tools.iso` (built 2026-11-04 23:58, the flat image found in it
whole) and waits for the card.

What the M6.1 counters say after a boot and a little Finder use (8 bit, 640x480): StdRect 939 calls,
204 on the blitter; the rest by reason - verb 314 (frame 422 calls in all, erase 359, fill 144,
paint 14), region 221, not a colour port 120, not the screen 120, empty 13, pattern 6. StdBits 127
calls, none on the blitter: source not the screen 77, mask 4, and the 120 old-port/off-screen ones.
The last 16 blits are scroll bar and title bar pieces (14 pixels wide or high, pixel values $F5,
$F7, $00, $FF). So the Finder's drawing is mostly frames, region-clipped fills and copies FROM
off-screen or 1-bit sources (icons, text) - none of which M6.1 takes, and of which the M6.2 hook
takes only what reaches `_BitBlt` as a solid fill or a screen-to-screen copy.

### 2026-11-07: M6.2 on the board - the `_BitBlt` hook runs, takes 1,740 fills and 529 copies, QDBench unchanged

Steve put the tools ISO on the card and the 2026-11-02 17:49 "QDAccel INIT" (12,259 bytes) into
the Extensions folder; the Mac (M5-fpcon-R6, JTAG-loaded again after a power cycle) boots with it,
no bomb, the Finder and both tools run. The monitor shows the M6.2 line: `BitBlt 2458 fills 1218
copies ...`, `to ROM: 0 214 7 28 0 435 27 0` (off inv mode dst depth pat src size). Read from the
memory a few minutes later (the block is at the resource base $0015500C + `nm acc` $2A20 =
$00157A2C; the base = the monitor's "StdRect at $00155F54" - `PATCHRECT` $F48): `bbCalls` 3660,
`bbFill` 1740, `bbCopy` 529; to the ROM: invert 644, pattern 442 (dithers), mode 113, src 97, dst
95. StdRect 3125 calls / 1960 on the blitter (M6.1 after a boot: 939 / 204), StdBits 1295 / 666
(was 127 / 0: QDBench's CopyBits). So the hook takes 62 % of what reaches `_BitBlt`; what it does
not: the not-modes (`INVERTFLAG`, selection hiliting and notSrcCopy), the dithered patterns and
copies from off-screen sources, in that order.

QDBench, 8 bit, QDAccel ON, M6.2: EraseRect 2384, PaintRect 2388, FillRect gray/dkGray 6944,
ScrollRect by 1 / by 16 **5725 / 5618** (M6.1: 16129 / 16667, so 2.8x), CopyBits 300x200 2252,
DrawString 40 chars 1981, MoveTo/LineTo 400 px 157 us. The solid fills and the window copy were
already M6.1's, the dithers are expected (pattern 442 to the ROM), ScrollRect is the hook's gain. (A
first reading of the screen as "every number the same as M6.1's" was wrong: it compared against
the M6.1 fill and copy numbers, not the 16 ms scroll.)

The controlled run (the state block before and after one QDBench, read at $00157A2C): StdRect
+2045 calls / +1318 on the blitter, pattern +436 (the dithers) and verb +173 the rest; StdBits
+1229 / +666 (the CopyBits test), **mask +529**; `_BitBlt` +2235 calls, fills +823, **copies +529**,
to the ROM pattern +435, invert +214, mode +112, src +87, dst +35. So ScrollRect's CopyBits comes to
StdBits WITH the ROM's mask region (the M6.1 hook passes it on, "mask"), the ROM's StdBits reduces
the rect-shaped mask to one `_BitBlt` call, and the hook takes every one of those 529 copies. The
5.7 ms a scroll is then the blitter's own rate: 400x300 at 8 bit = 120 KB moved, the CopyBits test
moves 60 KB in 2.25 ms (26.6 Mpixel/s a copy, a fill writes 120 KB in 2.38 ms = 50 MB/s), plus the
update-region arithmetic. The next lever for scrolling is the blitter's copy throughput against the
HyperRAM's ~160 MB/s, not the software path. The 214 not-mode and 112 other-mode `_BitBlt`s of a
QDBench run are most likely its DrawString test (text is drawn through `_BitBlt` in srcOr) - not
verified, the log ring holds only the last 16 operations.

**Speedometer 4.02 Color Benchmarks with M6.2 (Steve, 2026-11-07, Quadra 605 = 1.0):** mono
12.337 s 0.560, 2-bit 14.922 s 0.511, 4-bit 20.143 s 0.431, **8-bit 8.850 s 1.197, 16-bit
11.205 s 1.212**, average 0.782. M6.1 (fphand) had 0.929 / 0.884 at 8 / 16 bit, no extension
0.873 / 0.824: the hook adds ~30 % on top of M6.1 and both colour rows now pass the Quadra
605. The low depths are unchanged (Speedometer draws them off screen).

### 2026-11-07: the first web page, and an intermittent EtherTalk start

**17:48: iCab shows http://amiga-news.de/ on MegaMac** - the first web page, text, links and
the logo, over MacTCP 2.0.6 and the SONIC. Before that, `Network error #-23044` (noNameServer):
MacTCP's name-server table had one row "Asgard -> 192.168.50.1" and no default, so MacTCP had
no server for any other domain; the row is now domain "." (every domain), the router's address,
Default on - a MacTCP setting, read at boot. Google needs HTTPS, which iCab on 7.5 has not;
sites served over plain HTTP work.

**The AppleTalk start fails on some boots:** "An error occurred while trying to start up your
AppleTalk connection. The built-in LocalTalk port will be used instead" at boot, and the
network extension's icon with an X in the parade (so the failure is the extension's open of the
Ethernet driver at INIT time). Seen after a Special > Restart and after a cold start (JTAG
load), not seen on two other cold starts: intermittent, not the warm restart. The SONIC after
such a boot (trace words): `isr=1080 scr=00A4 lnk=0007` - link up, CAM loaded (LCD) and the
watchdog's TC, the chip reset again with ST still set: the driver started it, hit something,
and reset it on its way out. Set up for the next failure: the trace's include filter on the
SONIC's register page (`f50F0A000FFFFE000`, 'f' = value 31..0 then mask 31..0; the firmware
re-applies it after a Mac reset) so the ring holds only the driver's register accesses. With the
filter armed, the Network control panel's switch to EtherTalk succeeded (702 accesses on the
ring, the chip then RXEN|ST and receiving) - the reference sequence; a failed open leaves the
ring un-overrun with the whole sequence. Note the ring shows 0000 as the data of most of the
driver's longword register accesses (the 16-bit registers sit in the low half; which half the
trace samples is to be checked in mac_trace before the data is read into a theory).

### 2026-11-07 (evening): M6.3 - dithered and colour patterns on the blitter

The blitter has no pattern-row fill: its fill pattern is ONE pixel, cycled by BPP bytes
(`rtg_blitter.vhd pnext`), so a QuickDraw pattern (8 rows, each `PATROW` bytes of the ROM's
expansion `EXPAT`, aligned to the PixMap's origin: row `y & (rows-1)`, start byte
`(x * bpp) & (PATROW-1)` of the device row) is `rows` commands, one per pattern row, each a
strided fill over every rows-th line (`DSTRIDE = rows * rowBytes`, which must fit the signed
16-bit stride). Two ways (`PatFill` in qdinit.c):
- a row that repeats within four bytes is a fill with BPP told as 4: the engine then cycles all
  four pattern bytes, byte 0 at the fill's first byte whatever the alignment (`pidx` starts at
  the last byte for an odd address). Gray, ltGray, dkGray at 8 bit, gray at 16 bit, MakeRGBPat's
  dithers;
- any other expansion (period-8 rows: diagonals, crosses; the colour desktop patterns) is written
  once by the CPU, each row repeated across the width plus one period, into a scratch area of the
  VRAM below $1F0000 (BlitTest's scratch line) and behind the screen, and each row is a copy from
  there with a source stride of 0; the cache `pc*` (the expansion, 512 bytes, its row width,
  the area) skips the writes for the same pattern and width.
The frame: `PATROW` is 0 when the rows fit a longword ("one longword per row"; the expansion is
then `PATVMASK + 1` bytes of 4-byte rows) - the first build refused exactly those (gray, ltGray,
dkGray and the red gray: 763 fills of the first run, `bbWhy2[shape]`), and PatCheck passed them
anyway because a refused fill IS the ROM's. PatCheck now reports per pattern how many fills the
blitter did (the state block's `bbPatFill`/`bbPatCopy` before and after), and the hook records the
frame's pattern locals (-152..-117) and the expansion's first 64 bytes of the last refused and
the last done fill (`psm`).

**Board (M5-fpcon-R6, 8 bit): PatCheck 8/8 patterns, 82 rects each at every alignment 0..8 plus
a 397x203 one, pixel-exact against the ROM, 0 to the ROM** - gray, ltGray, dkGray, gray-red and
the RGB dither by the strided fills, diagonal, cross, cross-red by the scratch copies. QDBench:
**FillRect gray 6944 -> 2868 us, dkGray 6944 -> 2873** (2.4x; a solid fill is 2384: the same
120 KB written, plus eight command setups), the rest as M6.2 (EraseRect 2388, PaintRect 2384,
ScrollRect 5814 / 5725, CopyBits 2252, DrawString 1978, lines 155).

Left for the pattern path: 16x16 and larger ppats at 16 bit on the wide modes (stride > 32767 ->
the ROM, `bbWhy2[stride]`), patterns with more than 64 rows, and the not-modes (patOr, patXor,
patBic: `INVERTFLAG`/mode, still the ROM's). The blitter's copy rate (26.6 Mpixel/s against the
fill's 50 MB/s and the HyperRAM's ~160 MB/s) is the next lever for scrolls and the scratch-copy
patterns.

### 2026-11-07 (night): the EtherTalk start failure is the Sonic driver's loopback self-test, failing on a clock crossing of the model (sonic-cdc)

The ring, confined to the SONIC's register page (`f50F0A000FFFFE000`), holds whole boots - the
driver polls little - and the driver's code was read out of the Mac's RAM and disassembled
(capstone; Apple's "Sonic 32 Ethernet Driver v1.2.3" of the Ethernet (Built-In) extension, the
registers accessed as longwords at base + reg * 4, the trace recording the first (high, zero)
half of each). What its open does: reset, the descriptor areas (TDA, CDA + a one-entry RRA, RDA,
the RBA ring with `RWP` = 0), RRRA, start, IMR, the station address into the CAM (LCAM), and then
**a loopback self-test** (`E60B4`): RCR's LB bits set to 0x200, 0x400 and 0x600 in turn (MAC,
ENDEC, transceiver loopback), for each a protocol handler for type 0x809B attached, a read
posted, a 0x53-byte packet (the driver's own version string) written to its own address, **3 ticks
(50 ms)** waited for the read, and the payload compared byte for byte; any of the three failing
(timeout, write error, mismatch) fails the open with -1 - the X on the extension in the parade
and "An error occurred while trying to start up your AppleTalk connection". The good boot: the
three tests each a transmit and the echo; the failed boots: one transmit, the echo (a PKTRX in
the same interrupt as its TXDN, or just after) and the close - so the echo came back WRONG, or
not at all within 50 ms. (Before that: a 10 Hz broadcast flood from the MacBook, long and
minimum-size frames, 5 boots without a failure - received frames are not the trigger; the
PC's Docker is a VM without the LAN, the Wi-Fi AP does not forward AppleTalk's EtherTypes, so
no wire capture.)

The model's part: `ES_TX_SEND` set `t_len`, `t_loop` and toggled `t_req` in ONE core clock, and
`p_mac` (50 MHz) takes the toggle through three stages (`e_req1..3`, the detect on 2 vs 3) but
the length and the flag through two (`e_len1/e_len`, `e_loop1/e_loop`): consistent only when one
50 MHz edge samples all three paths alike; whenever the edge fell between their delays the MAC
side used the PREVIOUS frame's length and loopback flag. For the self-test's first loopback
frame of a boot that means: sent to the wire (no echo, the 50 ms timeout) or copied with the
length of the last frame of the previous session (`e_len` is not reset; the compare fails). A
race per frame decided by clock phase - intermittent, two of five boots, indifferent to traffic.
The same race can give a wire frame the previous frame's length (a changed length only: pings of
one size never show it; TCP segments of varying size do, and iCab's page loads were sluggish).
Fix: `ES_TX_SEND2` toggles `t_req` one core clock after the data (stable for a full clock before
the toggle, two 50 MHz periods by the detect). `tb_sonic` passes. **M5-sonic10-R6** (REF
M5-fpcon-R6, incremental: WNS +0.360, WHS +0.008; `~/megamac-builds/M5-sonic10-R6` with fw/ and
the runs) is the build to load.

**On the board (2026-11-07, 20:50): M5-sonic10-R6 boots; EtherTalk started 10-12 times in a row
(Special > Restart and the Network control panel's LocalTalk -> EtherTalk switch, which runs the
same self-test) without the dialog** - before the fix two of five boots failed, so a run of ten
clean ones had under one percent chance by luck. The fix holds; M5-sonic10-R6 is the next REF.
Still to look at: whether iCab's page loads got faster (the wire frames with the previous
frame's length). Not proven on the board yet; the proof is boots without the dialog and the
Network control panel's EtherTalk switch a dozen times.

Also tonight: **Disk Copy 6.3.3** bombs with "error of type 1" (a bus error) with the QDAccel INIT
loaded and fails with its own -8819 ("image damaged", a checksum) without it - so the image on
the card is damaged either way (where it came from and how it reached the card is open), and the
INIT makes a failing mount a crash. A code review (subagent) found no certain bus-error line but
four unbounded/unchecked reads, now closed (commit 56ee6fb: the expansion sample never past n,
EXPAT within $1000..MemTop, `rgnRect` on a NULL region handle, PatSample by GetHandleSize), and
one structural suspect: the hook adds ~360 bytes of stack on QuickDraw's deepest path, and Disk
Copy 6 does its image work in Thread Manager threads with small stacks. The separating test: the
monitor's switch off, then the mount again - type 1 still = presence (stack), -8819 = a blit path.
And "This disk is unreadable by this Macintosh ... Macintosh 2,047.9 GB" at some boots: a SCSI
target answering READ CAPACITY with all ones - a slot without an image when the ROM's scan comes
by (three targets on the card: System7, Apps, the CD). Always Eject. An M4 engine item.

**Disk Copy, resolved (2026-11-07, 21:30):** the "error of type 1" is a bus error while the Finder
LAUNCHES Disk Copy for a double-clicked image (the dialog names the application "unknown": it died
before it had a name), with the INIT present whether switched on or off - and with the switch off
the INIT's entries are three instructions each (the assembly bypasses), so the crash is a side effect
of the INIT's presence on Disk Copy's launch with a bad image, not of its code. The images in
question are raw data-fork `.img` files (copied without type and resource fork); the same image
decoded from its MacBinary `.bin` with StuffIt Expander mounts fine, INIT on. So Disk Copy is not
the way to those files at all: **the Floppy: line in the help menu** (a raw floppy image mounted by
the firmware as a small writable SCSI disk behind a synthetic partition map, the Megamiga vrdb way;
read-only through a second CD-ROM target as the fallback) goes into the next core build, together
with the OSM key-repeat speed Steve asked for.

The INIT keeps what the hunt produced, board-tested (the Finder, the monitor's counters, patterns):
the switch off = assembly bypasses with no stack use; the switch on = the C code on a private 8 KB
stack inside the resource (BitBltHook, the Pascal trampolines RectEntry/BitsEntry; one level, nested
calls on the current stack) with the stack sniffer (StkLowPt $110) off meanwhile - the first
private-stack build halted the Finder's start with a double fault, and the sniffer (a VBL task,
SysError 28 for an SP below the application heap) was the reading that fixed it. Still to do: a
QDBench on it (nothing should be slower; the entries cost a few instructions more).
Also on the card now: the SD Card Tool with a working scroll bar (its scroll bar was tracked as a
plain control instead of handed to the List Manager).

### 2026-11-07 (late): the Floppy: line - a floppy image as a small writable SCSI disk

Steve, after Disk Copy: "nearly want to make a virtual floppy img mounter like on the 486 core"
(where he writes floppies). The Mac's floppy chip (the SWIM) is bit-level - the driver does
GCR/MFM in software - so an emulation is weeks; the 486's 82077 takes sector commands. The
way here is Megamiga's virtual-RDB trick on the SCSI side: the image becomes a small hard disk
with a synthetic Apple partition map, mounted at boot by the Mac's own HD driver, read AND write.

**How it is built:**
- `mac_scsi.vhd`: a third target, SCSI ID 1 ("the floppy"), served from UNIT 0's address space
  behind the hard disk's image - unit 0 = [the disk image][the floppy image][128 virtual blocks].
  The floppy target's blocks 0..127 map to unit 0 LBA `u2_vbase + block`, its blocks 128.. to
  `u2_ibase + block - 128` (a transfer never spans the two: the Mac reads the map and the driver
  block by block, the HFS partition starts at 128). Per-target sense, block size, medium state
  (arrays 0..2). The engine and the board are untouched. `C_DEV_MAC_SCSI` words 7..13 (flags,
  sectors, vbase, ibase); `tb_scsi` has the case.
- The virtual blocks lie BEYOND the engine's sector count of unit 0, so the engine hands them to
  the firmware's ATA server (the M4 bench server, now with the 28-bit LBA and the unit from the
  device/head register), which answers them from `FLOP_VBLOCK`: block 0 = the disk image's
  driver descriptor record with sbBlkCount = 128 + the image, one driver at block 64 (ddSize,
  ddType copied); 1 = the map's own entry ("Apple", Apple_partition_map, blocks 1..63); 2 = the
  disk's driver entry (its `Apple_Driver43` entry, found as the one whose pmPyPartStart is
  ddBlock, with pmMapBlkCnt 3, start 64, count 64 patched - pmBootSize/Addr/Entry/Cksum and the
  processor string as they are); 3 = the HFS entry ("MacOS", Apple_HFS, start 128, count = the
  image, status $40000033); 64.. = the driver's code read out of the disk image (blocks
  ddBlock..) through a kept copy of the disk's file handle; the rest zeros. Writes to the
  virtual blocks are swallowed.
- Firmware `FLOP_PREP` (menu line " Floppy:%s", manual load 3, device `C_DEV_MAC_IDE2`
  $010E; `/megamac/floppy.img` auto-mounted at start after the disk and the CD): the disk must
  be mounted and the image on the same card (one engine unit, one cluster base); the image a
  whole number of sectors; the floppy's extents go into unit 0's map behind the disk's
  (FILE_MAP's count word lands on the disk's last word - the disk's map is written once more
  from the kept handle copy `DISK0_FDH`, which restores it; word 0 = both counts); ibase = the
  disk's sectors rounded up to a cluster, vbase = ibase + the image, the engine's unit-0 sector
  count = vbase; SCSI unit 2 = present, 128 + the image, the two bases; the Mac is reset (the
  ROM scans the bus again, like a Disk: mount). A disk mount drops a mounted floppy. Unmounting
  on its own: none yet (mount another image, or restart the core). `DISK_PREP` (unit 0) now
  keeps the handle copy, the extent count and the size. Variables +31 words, MENU_HEAP 768
  (demand 757), HEAP_SIZE -64 (HEAP $AB6B + 19296 = $F6CB, 2053 words to VAR$STACK_START).
- v1 takes RAW images (1440 KB = 45 clusters of 32 KB, 800 KB = 25: whole clusters, as the
  concatenation needs). Disk Copy 4.2 files (Apple's DISKnn.IMG) carry an 84-byte header and
  their data is not sector-aligned in the file: strip it first (`dd if=DISK01.IMG of=disk01.raw
  bs=84 skip=1 count=17555` on the Mac gives the 1474560 data bytes - or `tail -c +85 | head -c
  1474560`). A firmware conversion is the next step.
- **M2M exception 26 `typematic-time`**: `M2M/rom/keyboard.asm` measures the OSM's cursor
  auto-repeat against `IO$CYC_MID` (65536 QNICE cycles = 1.31 ms) instead of counting main-loop
  iterations: `sysdef.asm` `M2M$TYPEMATIC_DLY` 305 ticks (0.4 s), `SPD` 38 (20/s). The old
  counts (0x8000 / 0x1000 iterations, "~0.5 s / ~12 per sec" on the template's loop) crawled
  in a core whose loop also runs an ATA server, a shared folder and a PRAM saver - Steve's "the
  help menu key press repeat while holding it down is too slow", Megamiga too.

**M6-flp-R6** (REF M5-sonic10-R6, a full synthesis - mega65.vhd changed - on sonic10's placement:
WNS +0.305, WHS +0.008; `~/megamac-builds/M6-flp-R6` with fw/ and the runs). On the board 2026-11-07
22:40: boots; **the key repeat in the help menu: "great" (Steve)**. The Floppy: line not yet tried.
A blank raw 1440 KB HFS test image: `CORE/sdtool/floppy-blank.img` (for `/megamac/floppy.img`).

**2026-11-07, 22:30, Open Transport (OT 1.1.2 + AppleShare Client 3.7.4 + 7.5.5 installed by
Steve): the Mac hangs when OT loads TCP/IP** - twice: the AFP-over-TCP connection to netatalk
on the MacBook, and the TCP/IP control panel's close after unticking "Load only when needed" (the
"save changes" alert half drawn). The state both times: not halted; the CPU spins at $0009AEBA
in the Device Manager's synchronous wait (`move.w $10(a0),d0; bgt` on ioResult); the fp counter
frozen - NO memory traffic at all, so not even the VBL runs: every interrupt is masked while
the call waits for an interrupt; the SONIC with `isr=14C0` (PKTRX + RDE + TC pending, its line
asserted), the ring (filter on its registers) ending with a normal receive-handler pass (the
classic Sonic driver at $126xxx: OT uses it through its ENET shim) that returned. So after that
handler's RTE the mask stayed raised, or the caller was at interrupt level already. What is
missing is the SR at the spin: **next: the SR next to the PC in the trace status (mac_trace / the
island's debug view)**, then this scenario again (reproducible: the TCP/IP panel's close with
the option change, or the Chooser's Server IP Address connect). OT 1.1 note: "Load only when
needed" unloads TCP/IP shortly after the last client closes - pings fail then (not the core).
netatalk 3 needs `uam list = uams_dhx.so uams_dhx2.so uams_clrtxt.so uams_randnum.so` for
AppleShare Client 3.7.4 ("does not use a recognizable log on sequence" = the TCP path works).
The parked bench finding (`x_lvl <= irq_lvl` at entry with a withdrawn request: the mask NOT
raised) is the opposite case, not this one by itself.

**The Floppy: line's first evening (2026-11-07, 23:00):** System 7.5.5 Update Disk 1 (a raw
copy) mounts on M6-flp-R6 and reads - the synthetic map, the borrowed driver and the Mac's HD
driver agree. "The image is not a whole number of 512-byte sectors" for the DC42 files (84-byte
header + tags) and for a Disk Copy 6 NDIF `.img` (AppleShare Client 3.7.4: compressed chunks, the
map in the resource fork - not a floppy image at all; Disk Copy 6 mounts those). Steve wants no
restart on a mount: the removable-drive version (INQUIRY RMB, the target from the disk's mount on,
the medium arriving like a CD's) is built: **M6-flp2-R6** (REF M6-flp-R6, WNS +0.305, WHS +0.008; `~/megamac-builds/M6-flp2-R6`,
its bitstream with the newest firmware patched in: the DC42 / not-a-floppy messages and the
floppy code in bank 3), untested. (`patch_firmware.sh save` wants the firmware the checkpoint
was built with: rebuild that commit's firmware, date its .rom files before the bitstream, save,
then assemble the new one and patch.) Next
firmware step: strip DC42 headers on the card (the write layer), so Apple's DISKnn.IMG mount as
they come. Then the OT hang (the SR in the trace) first thing.

### 2026-11-08: the removable floppy on the board - the Apple HD driver never looks again; the Floppy driver extension (CORE/flpdrv)

M6-flp2-R6 loaded (the core also boots from the back-slot card alone: the firmware's home card is
the back card first, Steve's test). Two faults, one cause:

1. **"Disk initialization failed!" at boot.** The floppy target had a medium from the disk's mount
   on (128 virtual blocks) whose synthetic map carried an Apple_HFS entry of 0 blocks (the image
   comes later); the ROM loaded the borrowed driver for ID 1, the driver posted that partition, the
   Finder found no volume in it and initialized it (the writes to firmware-served blocks are taken
   and dropped, nothing reached the card). First fix: no HFS entry while no image is mounted.
2. **A mount shows no icon.** The sector count went 128 -> 128 + image: `mac_scsi`'s "medium
   arrived" (UNIT ATTENTION 06/28) needs a 0 -> n step (`medium` = present AND sectors /= 0 AND not
   ejected). Second fix: FLOP_PREP sets 0 first. Patched, loaded - **still no icon**. The trace ring
   on the SCSI chip's registers (`f50F10000FFFF0000`; the 53C96 at $50F10000, registers at a $10
   stride, the data at $50F10100) fills in 8 s with polls - every one of them `Select ID 3`, the
   Apple CD-ROM driver's TEST UNIT READY / REQUEST SENSE ("medium not present", the empty CD) -
   **and not one to ID 1**: the Apple HD driver of the disk installs the partitions it finds at
   boot and never touches the target again. No transition, however shaped, can reach the Finder
   through it; CDs mount live only because the CD-ROM driver polls (and that one is read-only).

So the Mac side gets a driver of its own: **the Floppy driver extension**, `CORE/flpdrv/flpinit.c`
(Retro68, a flat INIT like QDAccel's; on the tools ISO as "MegaMac Floppy", into the Extensions
folder). What it does: a DRVR ".MegaMacFloppy" built in the system heap at INIT time (header + five
`JMP abs.l` into the resident code resource), installed in unit 33 (the ROM's slot for SCSI ID 1,
free now that the firmware serves no driver descriptor; else the first free unit from 48),
`_DrvrInstall` then the old fix-up (dCtlDriver = the handle, dRAMBased, the flags, the delay),
`OpenDriver`. Open adds ONE drive (the first free number after the queue's highest) flagged "no
disk" and asks for accRun every 60 ticks. accRun = the poll: TEST UNIT READY to ID 1; GOOD with
no disk known -> READ CAPACITY (the image = the blocks behind the 128 virtual ones), MODE SENSE
header bit 7 = write protected, drive size and flags, `_PostEvent diskEvt` with the drive number
(the system mounts, the Finder shows); CHECK CONDITION -> REQUEST SENSE: UNIT ATTENTION = the
medium changed (a known disk departs: `UnmountVol` of the VCB on this drive) and ask again; NOT
READY = no medium. Prime: READ(10)/WRITE(10) of `dCtlPosition`/512 + 128, through the old SCSI
Manager API (`_SCSIDispatch` selectors Get 1 / Select 2 / Cmd 3 / Complete 4 / Read 5 / Write 6,
a two-entry TIB scInc + scStop; Multiverse has no SCSI.h, so inline asm), wPrErr on a protected
medium, ioErr otherwise. Control: 7 eject = START STOP UNIT LoEj (mac_scsi's ejected state, the
medium gone until the next mount), 21/22 = our floppy icon + "MegaMac Floppy (SD card image)",
23 = $0401 (removable, external), 5 verify, 65 accRun; Status 8 = DrvSts. The entry stubs return
through JIODone ($8FC) for queued calls, RTS for immediate ones (noQueueBit), killCode and accRun.
No `PostEvent`/`GetDCtlEntry` glue in Multiverse either: `_PostEvent` $A02F inline, the DCE from
the unit table. Gestalt 'MMfd' = the state block (counters, the last error/status/sense/opcode,
the last Prime).

Firmware for it (same commit): FLOP_BASE brings the target up with NO medium (0 sectors), no
disk driver needed any more; the virtual blocks read as zeros (so the ROM's scan at boot skips ID
1 and the HD driver never claims it, also when `/megamac/floppy.img` is mounted before the start);
the bank-3 map/driver code (B3_FLOP_DRIVER, B3_FLOP_VBLOCK, FLOP_PMSTR, the strings, FLP_DD*) and
the "no usable driver" / "driver larger than 64 blocks" messages are gone (ROM 32158 words).
Still required: the Disk: mounted on the same card (the floppy's extents sit behind it in engine
unit 0's map). Known gap: `mac_scsi.state_o` exports locked/medium/ejected for units 0 and 1 only,
so the firmware cannot see a Finder eject of the floppy (the menu line keeps the name) - a 3-bit
widening at the next core build. Untested on the board as of this entry.

**2026-11-09, on the board (M6-flp2-R6 + this firmware = `fw/patched.bit`, Steve):** the Mac
boots with no "Disk initialization failed!" dialog; with "MegaMac Floppy" in the Extensions
folder, the first image picked on the Floppy: line ("System 7.5.5 Update - 1", 872K in disk,
543K available) appears on the desktop with the extension's own icon and opens, no restart, the
CD (ID 3) mounted beside it. Open on the board: a write, the Trash eject, a second mount.
The screen is read from the HDMI capture card now (MEGA65 Studio `--selftest-live`), no photos.

**Same evening (Steve):** a write lands on the image and survives a remount; picking another
image while the old one is still mounted swaps the volume on the desktop (FLOP_PREP's pass
through 0 sectors = UNIT ATTENTION, the poll unmounts the old volume and posts the new disk).
Reading the driver for that case found a hole (not hit in the test): an access of the File
Manager that meets the UNIT ATTENTION before the poll does consumes it - Prime returned ioErr and
the next poll found the target ready with `hasDisk` still set, so the OLD volume would have stayed
mounted on the NEW image (later writes into the wrong file). Prime now takes sense key 6 (or 2)
as "the medium is gone": `hasDisk` 0, `stale` 1, offLinErr; the poll unmounts the old volume
(not Prime: it runs inside a File Manager call) and mounts the new one. A hot swap still drops
what the Mac had not yet written to the old image (its UnmountVol gets offLinErr): Trash first is
the clean way. The extension on the ISO is the fixed one (12160 bytes); not yet on the board.

### 2026-11-09: M6.4 - text on the blitter (`_StdText` + the template command), untested on the board

The question after M6.3 was where text and inverts could join the fills and copies. Two
findings in the code first:

- **The blitter has no raster operation but "store".** `rtg_blitter.vhd` fills, copies and
  expands a 1-bit template (CMD 1/2/3) under a plane mask; there is no XOR, OR or AND with the
  destination. Inverts (InvertRect, the menu bar's flash, text selection, the `hilite` mode)
  therefore need new HDL - a job for the next core build, with `mac_scsi.state_o` unit 2.
  Until then the `_BitBlt` hook counts what it refuses ON THE SCREEN by transfer mode
  (`bbModes[64]`) and keeps the last 16 such calls (`bbRing`: reason, source shift, mode, the
  invert flag, the source PixMap, the caller's return address, the size), so the choice of
  operations for that build comes from what System 7.5 really asks for.
- **Text does not come through `_BitBlt` as a 1-bit source at 8 or 16 bit.** The ROM's text
  path renders and colours the glyphs on its own way to the screen; the hook never sees a
  1-bit strike it could hand to the template command. But `_StdText` ($A882) goes through the
  trap table like `_StdRect` and `_StdBits`, so it can be patched - by the extension alone,
  no core build.

**The text path (`PatchText`, qdinit.c).** The ROM's own StdText is called with a 1-bit
offscreen port current (`txs.port`: an old-style GrafPort opened once at install, 1280 x 48,
its regions in the system heap; device, font, face and size copied from the caller's port, so
the Font Manager picks the same strike and the pen advances by the same amount). The pen
starts at (m, ascent + 1), m = widMax + half the line height + 2 (an italic's slant, a kerned
glyph at either end). The lines the call used are copied as longwords to a staging area of
the VRAM behind the screen ($1F8000; CPU writes only, the data cache is write-through there
and nothing is read back) and ONE template blit lays the set bits onto the screen in fgColor
(srcOr) or bkColor (srcBic), clipped to clip region, visible region and screen; the cursor is
shielded, the data cache flushed afterwards as for every blit. The caller's pen moves by the
advance the ROM measured; the buffer is cleared again (only what was used).

Taken: a colour port on the 8/16-bit screen, txMode srcOr or srcBic, no scaling, no
outline/shadow, no chExtra/spExtra, no fractional pen (FractEnable 0, pnLocHFrac $8000), a
Roman font, rectangular clip and visible regions, `textMin`..255 characters, a strike of at
most 46 lines, at most 1280 pixels with the margins (the bound is widMax times the count;
when that is too much the string is measured with TextWidth). Everything else goes to the
ROM as before, counted by reason (`textWhy[16]`, `T_*` in the new `qdctx.h`); a string that
is entirely clipped only moves the pen (`T_EMPTY`, counted as done). Re-entry is refused
(`txs.busy`). The entry (`TextEntry`) runs on the CALLER's stack, not the extension's private
one: the ROM's text path may load a font.

**The template command had never run on MegaMac** (Megamiga's Picasso96 driver uses it), so
the extension tests it at install (`TemplateCheck`, blit.h): a 2-line bitmap staged in the
VRAM, blitted into two scratch lines for four cases (8 and 16 bit, even and odd source and
destination bytes, bit offsets 0/3/5/7), every byte compared with the model. On a mismatch
text stays with the ROM (`tplTest` = -(1 + case * 256 + byte), -100000 = the offscreen port
could not be opened) and the monitor says so.

**What it may NOT gain.** A string on the blitter pays a fixed price: GetFontInfo, the ROM's
rendering into the 1-bit buffer, the staging copy, the blit, and the cache flush (CPUSHA).
The ROM draws a character at 8 bit in roughly 46 us, so a short string is likely SLOWER on
the blitter; hence `textMin` (default 8 characters, + and - in the monitor). Whether the
long strings win is a board measurement, not a claim.

**State block** (`qdctx.h`, shared by the extension and the tools; version 3): `oldText`
1588, `textOn` 1592, `textMin` 1596, `tplTest` 1600, `textCalls`/`textDone`/`textChars`
1604.., `textWhy[16]` 1616, `bbModes[64]` 1680, `bbRingN` 1936, `bbRing[16][5]` 1940. Fields
are only appended; the entry code's offsets are asserted at compile time (`CTX_AT`).

**Tools** (all on `megamac-tools.iso`):
- **TextCheck** (new, `textcheck.c`): 17 cases - Chicago 12, Geneva 9, Geneva 12 bold, Monaco
  9, Times 14 italic, Helvetica 18 underline, Helvetica 24 bold italic, Courier 12 condensed,
  Geneva 10 extended, colours, white on navy, srcBic, clipped left/right, "Wjf" in a large
  italic, spaces only - each drawn by the ROM and by the blitter at five x and two y
  positions; the screen bytes and the pens are compared. A line a case: how many matched, how
  many the blitter really did, and why the ROM kept the rest (a refused string matches for
  free, as in PatCheck).
- **QDBench**: with the extension installed every case runs twice, extension off (ROM) and on
  (blitter), with the gain - no restart. New cases: EraseRect 60x16 and DrawText of 1, 5, 10
  and 43 characters (Chicago 12) and 43 in Geneva 9; the blitter column runs with `textMin` 1,
  so the columns show where the limit belongs.
- **QDAccel** (the monitor): the text lines (self-test, calls, done, characters, the reasons),
  the transfer modes `_BitBlt` refused on the screen, the state block's address; keys t (text
  on/off), + and - (shortest string), q.

Known limits, to be looked at with TextCheck's result: a glyph that overshoots the font's
ascent/descent is cut at the buffer's edge; a font with a colour strike for the screen's depth
would be drawn from its 1-bit strike; the install-time tests write a few bytes at VRAM
$1F0000/$1F8000, which is ON the screen in a mode larger than 1.94 MB (832x624 at 32 bit: a
few pixels near the bottom until the desktop is redrawn - the flush probe did that before).

Built (Retro68, no warnings), not run: the board decides. To try: the new ISO on the card,
"QDAccel INIT" over the old one in Extensions, restart, TextCheck, then QDBench.

### 2026-11-09 (night): M6.4 on the board - error 28 in TextCheck, the private stack and the stack sniffer

First run on the board (M6-flp2-R6, the new extension from the ISO): TextCheck draws several
of its font cases, then 'The application "unknown" has unexpectedly quit, because an error of
type 28 occurred.' The Mac kept running, so the state could be read with `ramdump.py`.

**Evidence.** The extension's state block: `textDone` 95, `textChars` 3376 - the text path
had worked 95 times. The nest flag `pstack[0]` was stuck at 1: the application died while the
extension was on its private stack. The top of that stack held an interrupt frame: SR $2000,
PC = resource base + $FF0, vector offset $64 (level 1, the VBL); above it the ROM's handler,
with the return address $4080A2C6 and the value 28. $FF0 in the old `RectEntry` is the
instruction `movea.l pstack+4,%sp` - the one directly after `move.l pstack+12,0x110`.

**Error 28 is the ROM's stack sniffer** (Quadra 800 ROM offset $A296.., in the VBL handler
that counts Ticks): `move.l $110,d0 / beq skip / cmpa.l d0,a7 / bcc + / move.l a7,$110 /
movea.l $2AA,a1 / cmpa.l (a1),a7 / bcc skip / moveq #28,d0 / _SysError` - with StkLowPt
($110) nonzero, a stack pointer below the end of the application zone is "stack has moved
into the heap". The private stack lies in the system heap, always below it; that is why the
entries clear $110 while they are on it (2026-11-07). But the order was wrong at both ends:
the entry switched the stack and THEN cleared $110, the exit restored $110 and THEN switched
back. One instruction each with the sniffer armed and the SP in the system heap; a VBL
interrupt in exactly that instruction kills the application that happens to be running. With
57,292 `_StdRect` calls since boot a hit was a matter of time - TextCheck was the bystander,
the text code (which runs on the caller's stack) was not involved. The bug is as old as the
$110 handling (2026-11-07), not M6.4's.

**The fix (`qdinit.c`).** All three entries (`RectEntry`, `BitsEntry`, `BitBltHook`): flag,
save $110, clear $110, THEN the private stack; on the way out the caller's stack first, THEN
$110 back, then the flag. And only this file's C code runs on the private stack now: a
refusal used to call the ROM's StdRect/StdBits from C, on the private stack - the ROM writes
$110 itself (`move.l a7,$110` at ROM $3796A after QuickDraw returns from a heap block it
borrowed as a stack, `clr.l $110` at $379B0 when it borrows one; a `_StackSpace` check with
`moveq #28 / _SysError` at $757C0), so a ROM procedure there could re-arm the sniffer.
`PatchRect`/`PatchBits` got a third argument, `long *rom`: they set it to 1 to refuse, and
the entry then jumps to the ROM's procedure on the caller's stack with the caller's
arguments untouched (an answer slot below the copied arguments; nested calls the same way on
the current stack).

Checked in the disassembly: `clr.l $110` before `lea pstack+8192,%sp`, `movea.l pstack+4,%sp`
before `move.l pstack+12,$110` in all three entries; `pea 6(%sp)` / `pea 18(%sp)` point at
the answer slot; the C procedures return with `rtd #10` / `rtd #22`. Not yet run on the board.

**Tool note.** The ROM is readable from the bench at `FFF00000 + offset` (`ramdump.py
FFF00000 -n ...`; `4080xxxx` gives no answer), which is how the sniffer was found: search the
dump for `moveq #28` followed by `_SysError` ($701C $A9C9).

**Second finding, for the next step.** Of 57,258 `_StdText` calls on this system 56,793 were
refused as `T_NOTCOLOR`: nearly everything on this system draws into OLD-STYLE GrafPorts
(no CGrafPort, portBits a BitMap), which the text path - and through the
same `PortColor` test `PatchRect` and `PatchBits` (rectDone 279 of 57,292, bitsDone 0 of
11,388) - leaves to the ROM. The rest: T_MODE 303, T_REGION 32, T_NOTSCREEN 30, T_COUNT 6.
Outside the test tools M6.4 therefore hardly engages; taking old-style ports whose portBits
is the screen (colours from the port's fgColor/bkColor fields = the eight classic colours,
mapped through the device's table) is the piece that would make it count.

### 2026-11-09 (late night): the fix on the board, QDBench says text loses - text back to the ROM, the pattern gate, old-style ports (version 4)

**The error 28 fix holds.** Steve's run with the b3f6b74 extension: TextCheck at 8 bit,
template self-test passed, all 17 cases "10 match, 10 on the blitter", ALL CASES MATCH THE
ROM, no error 28. M6.4's text path is correct on the board.

**QDBench on the same boot** (8 bit, extension version 3, microseconds a call):

| case | ROM | blitter | gain |
|---|---|---|---|
| EraseRect 400x300 | 5780 | 2386 | 2.4 |
| PaintRect 400x300 | 5714 | 2386 | 2.3 |
| FillRect gray 400x300 | 6756 | 6944 | 0.9 |
| FillRect dkGray 400x300 | 6756 | 6944 | 0.9 |
| EraseRect 60x16 | 448 | 285 | 1.5 |
| ScrollRect 400x300 by 1 | 16129 | 5747 | 2.8 |
| ScrollRect 400x300 by 16 | 16667 | 5814 | 2.8 |
| CopyBits 300x200 | 10309 | 2267 | 4.5 |
| DrawText 1 char, Chicago 12 | 308 | 771 | 0.3 |
| DrawText 5 chars | 463 | 923 | 0.5 |
| DrawText 10 chars | 669 | 1072 | 0.6 |
| DrawText 43 chars, Chicago 12 | 1988 | 2040 | 0.9 |
| DrawText 43 chars, Geneva 9 | 1526 | 1733 | 0.8 |
| MoveTo/LineTo 400 px | 159 | 159 | 1.0 |

Two things are wrong in it.

**1. Text on the blitter is slower than the ROM at every length.** The design renders twice:
the ROM's StdText into the 1-bit buffer, then staging + flush + one template blit. From the
rows: a fixed extra cost of about 460 us a call, and about 30 us a character against the
ROM's 40 - break-even beyond 46 characters, which no ordinary string reaches. The 8-bit
screen is the ROM's best case (its 1-to-8 expansion is fast); the blit's fixed cost (about
265 us: the data-cache flush is the main suspect) is what a short string cannot earn back.
Consequence: **`acc.textOn` is 0 after a start** (the patch, the self-test and the tools stay;
the monitor's `t`, TextCheck and QDBench's blitter column still switch it on). Text needs another
design to win: a glyph cache in the VRAM and template blits straight from it, without the
ROM's rendering - and a cheaper blit (a core change: invalidate the VRAM lines in the data
cache after a blit instead of the flush trap).

**2. FillRect gray/dkGray lost its gain (2868 us on 2026-11-07).** The state block of the
running Mac (`ramdump.py`, found by scanning for `MMqd`; $00251264): `bbWhy[B_PATTERN]` 2608,
`bbPatFill` 63. 2462 of those refusals came from the hook's own gate, the "expansion pointer
must be RAM" test added in the review of 2026-11-07 (56ee6fb) with **MemTop ($108) as the
bound: on a running System 7.5 MemTop is $0037E7C0** (BufPtr $03AC4790, application heaps at
$038Fxxxx..$03ACxxxx), so every application's expanded pattern was "not RAM" and only the
system heap's passed. PatCheck cannot fail on it: a refused fill matches the ROM for free,
only its "who did it" count shows the refusal. Fix: the bound is `acc.ramTop`, set
at install from BufPtr and Gestalt 'lram' (the larger); the gate counts its refusals by
reason (`bbGate[4]`: null, above, short, long) and keeps the last one (`bbGateSmp`).

**The other counters of that boot** (the Finder, TextCheck, QDBench):
rectCalls 9813 / done 5723; bitsCalls 2420 / done 681; refused: not the screen 2489, mask
region 1200, verb 1114, region 383, empty 351, pattern 298, old port 235, source 95, mode 15.
`_BitBlt` hook: 11856 calls, fills 2253, copies 678; refused: destination 4789, pattern 2608,
source 697, invert 570, mode 198; modes refused on the screen: 0 (srcCopy from elsewhere) 697,
1 (srcOr) 88, 14 (patXor: the inverts) 570. Text: 8077 calls, 5384 done, 88462 characters;
refused: count 1359, mode 714, not the screen 370, region 140, old port 73, spacing 37.
**The 2026-11-09 (night) entry's "99 % old-style ports" was one boot's picture**: in this
one old ports are 2.4 % of the rectangle calls and 0.9 % of the text calls. Which programs
draw through old ports, and how much, is not known yet; the version 4 counters will say.

**Old-style ports (version 4).** `PatchRect` and `PatchBits` take a GrafPort whose `portBits`
is the screen. What the ROM does, read from its code:
- "is this bitmap the screen": `portBits.baseAddr` equals the MAIN DEVICE PixMap's `baseAddr`
  ($F9001000 here); the bitmap's `bounds` give the origin, the device's PixMap the row bytes
  and the depth (`BitScreen`, `PortScreen`).
- the colours: `fgColor`/`bkColor` hold the classic values (blackColor 33 .. whiteColor 30);
  the index into QDColors ($8B0 -> a table of 8 entries: value, R, G, B words - black,
  yellow, magenta, red, cyan, green, blue, white) is `(c & 1) ? (c >> 6) & 7 : 7`, and the
  RGB goes through Color2Index. `OldPix`: at 16 bit the RGB is packed to 555 directly; at
  8 bit Color2Index is called (a shallow trap, allowed on the private stack) only when the
  current device is the main one, has no search procedure and its inverse table is current
  (`iTabSeed == ctSeed`), and the eight results are cached per colour-table seed (`ocPix`).
  Anything else is refused and counted (`opColor`).
- patterns: `pnPat`/`bkPat`/`fillPat` are 8-byte Patterns in the port; all 0 or all 1 bits
  = solid in bkColor/fgColor, the rest to the ROM (whose `_BitBlt` call the hook then takes
  as a pattern fill).
- copies: source and destination the screen, fgColor black and bkColor white (the ROM
  colourises otherwise), srcCopy, same size, no mask region.
Text stays refused for old ports (`T_NOTCOLOR`). Counters: `opCalls/opDone/opOff[0..1]`
(rectangles, copies), `opSmp` (the last old port that was not the screen), `opColor`.
**What it buys:** the `_BitBlt` hook already did these fills and copies after the ROM's
front end; taking them at StdRect/StdBits saves that front end and nothing more (QDBench's
old-port rows will give the number). It is a small gain on a small share of the calls.

**Tools.** PatCheck draws through an old-style port of its own (OpenPort, the screen): eight
classic colours painted and erased at shifting alignments, a large rectangle, three CopyBits
(apart, overlapping down-right, overlapping up-left), each compared with the ROM's result,
each line with the number the blitter did (`opDone` by offset 2276/2280). QDBench has three
old-port rows and says in its header that the blitter column switches text on. The monitor
shows the old-port counters and the pattern gate (the RAM bound, refusals, the last one).

**Checked in the build:** offsets asserted (`opDone` 2276, `ramTop` 2336), no warnings;
`PatchRect` frame 56 bytes, `PatchBits` 108, the traps in them are GetPort, SectRect,
ShieldCursor/ShowCursor, GetHandleSize, the flush and one Color2Index; the two indirect
calls in `PatchBits` are `ShieldRect`.

**On the board (2026-11-14, M6-flp2-R6 + the patched firmware, the version 4 extension from
the ISO).** PatCheck: every pattern line "82 rects ok" with the blitter doing all of them
(gray/ltGray/dkGray/gray-red/RGB dither as 82 fills, diagonal/cross/cross-red as 82 copies,
0 ROM in every line - the gate is fixed); the old-port lines "paint: 9 rects ok, 9 on the
blitter", "erase: 9 rects ok, 9 on the blitter", "CopyBits: 3 copies ok, 3 on the blitter".
QDBench (8 bit, version 4, text switched on for the blitter column), ROM | blitter | gain:

| case | ROM | blitter | gain |
|---|---|---|---|
| EraseRect 400x300 | 5848 | 2597 | 2.2 |
| PaintRect 400x300 | 5814 | 2597 | 2.2 |
| FillRect gray 400x300 | 6944 | 3048 | 2.2 |
| FillRect dkGray 400x300 | 6944 | 3048 | 2.2 |
| EraseRect 60x16 | 455 | 295 | 1.5 |
| ScrollRect 400x300 by 1 | 16393 | 6060 | 2.7 |
| ScrollRect 400x300 by 16 | 16949 | 5988 | 2.8 |
| CopyBits 300x200 | 10309 | 2272 | 4.5 |
| DrawText 1 char, Chicago 12 | 311 | 778 | 0.3 |
| DrawText 5 chars | 461 | 921 | 0.5 |
| DrawText 10 chars | 661 | 1066 | 0.6 |
| DrawText 43 chars, Chicago 12 | 1988 | 2016 | 0.9 |
| DrawText 43 chars, Geneva 9 | 1536 | 1754 | 0.8 |
| MoveTo/LineTo 400 px | 164 | 164 | 1.0 |
| EraseRect 400x300, old-style port | 5814 | 2564 | 2.2 |
| EraseRect 60x16, old-style port | 422 | 265 | 1.5 |
| CopyBits 300x200, old-style port | 10309 | 2304 | 4.4 |

The pattern fills are back (6944 -> 3048 us; 2868 on 2026-11-07 - this whole run is a few
per cent slower than the 11-09 one, EraseRect 2386 -> 2597 too, so the difference is the
run, not the fill). Text loses exactly as before: the default off stands. The old-style
port rows confirm the prediction: an old port's EraseRect costs 2564 us against the colour
port's 2597, the small one 265 against 295 - the ROM's front end for an old port is about
30 us, the blit itself is the same. The version 4 extension is the one on the card now.

**For the next core build** (the list so far): a blitter ROP for XOR/invert (570 patXor
refusals = every selection and caret), OR for srcOr; a D-cache invalidation of the lines a
blit wrote instead of the flush trap; `mac_scsi.state_o` unit 2 + a clean floppy hot swap.

### 2026-11-14: M6.5 - raster operations in the blitter, the cache sweep instead of the flush (blit-rop, blit-sweep)

Steve: "right lets do that" - the two core-side pieces the QDBench numbers asked for.

**Why.** (1) The `_BitBlt` hook refused 570 inverts on the measured boot (mode 14 = notPatXor:
every selection, caret and highlighted menu title) and 88 srcOr copies: the blitter had no
raster operation. (2) Every blit the extension does ends with `_HWPriv 2` = `CPUSHA DC`: the
island's CINV/CPUSH sweep pushes EVERY dirty line of the data cache (4 KB, copyback RAM
lines) and empties it, so the ROM continues with a cold cache - the ~265 us fixed cost that
made a 60x16 EraseRect 295 us on the blitter against 455 with the ROM and sank the text path.
The sweep of the 2026-11-02 design note ("a sweep of the VRAM-window lines when a command ends
with busy held until it is done") is what was built.

**The blitter's ROP** (`rtg_blitter.vhd`, register $26 `ROP`, bits 2:0: 0 the new byte
replaces the old, 1 OR, 2 XOR, 3 old AND NOT new; reads back, so the extension can tell the
core: an older one reads 0 and ignores the write). It reuses the plane-mask path: with
ROP /= 0 or MASK /= $FF (`rmw`) each destination block is read first (`E_DRD_*`), the staging
combines the old word with the new (fill pattern, copy source or template pixel), then the
mask as before; every command, every alignment, JAM1 templates included (the clear bits stay
unwritten, so an XOR template inverts only the set bits). A fill with ROP 0 and MASK $FF is
bit-identical to before. Bench `CORE/sim/mac/tb_blitter.vhd` (nvc, in `run.sh`): an Avalon
burst slave of 128 KB with a waitrequest that comes and goes, a byte model, 13 cases - plain
fill, XOR/OR/BIC fills at odd starts and widths and bottom-up, XOR with a plane mask, 2 and 4
bytes a pixel, XOR/OR/BIC copies in the three alignments, a plain masked copy, XOR and plain
templates - and the hold below. PASS.

**The sweep** (`blit-sweep`). When a command ends, the island's L1 data cache drops every
line tagged inside the VRAM window ($F9000000-$F91FFFFF: tag bits 21:11 = $7C8; those lines
are write-through since vramwt, never dirty, so nothing is pushed and RAM lines are not
touched), and the CMD register's busy bit stays set until that is done - a program that
waits for busy = 0 (BltWait) reads fresh pixels with no flush at all. The path:
- `main.vhd` `p_sweep` (core clock): the blitter's busy falls -> `vs_req` toggles to the
  island and `vs_pend` holds `blt_hold_o`; `vs_ack` toggles back -> released. A command
  that ends while a sweep is pending gets its own sweep afterwards (`vs_again`). The hold
  is `vs_pend or blt_busy_d`, so the clock in which the registered busy bit falls is
  covered too. `rtg_blitter.vhd` got `m_hold_i` (default '0': Megamiga's instantiation is
  unchanged), ORed into the CMD read's bit 0; `m_busy_o` itself is unchanged (vramfp's
  read cache is still dropped by it). `mega65.vhd` wires `main_blt_busy` into main.vhd
  and `main_blt_hold` back.
- `mac_bus.v` -> `ap040_island.v` (`vinv_req` in, `vinv_ack` out, 2-FF synchronisers as the
  sonic-coh toggles): `c_vi_pend` is the level to the compat's new `cache_vinv_req`,
  `cache_vinv_done` clears it and toggles the answer back.
- `ap040_cache.v`: `vinv_req`/`vinv_done`, a second flavour of `C_SWEEP` (`sweep_vram`): two
  clocks a row over the 64 data rows - port A reads the row's tags at `sweep_cnt`, then
  the valid bits of the VRAM-tagged, not-dirty ways are cleared (`vs_we`, a third writer
  of `vb` behind the snoop/store invalidates: a snoop in the clear clock makes the clear
  wait a clock, the row is re-read meanwhile). No tag write (`sweep_hit` is off for it: the
  CINV sweep's row clear must not fire), no push. A pending sweep goes before every other
  access (`rd_accept`, `wr_accept_upd`, `need_push` gated like `cinv_req`) and the data fast
  path refuses hits while one is pending (a VRAM line may be stale until the sweep; the
  main path then waits for idle). ~130 core clocks = 3 us: the bench measured 92..110 bus
  clocks from toggle to ack. A fill in flight when the sweep is requested ends before it
  (the FSM is not idle), so a line that was read before the blitter's last write is dropped
  and one read after is harmless to drop; a request issued before the blit's last write
  whose data arrives after the sweep cannot happen - the cache holds its FSM in the fill.
- Bench `CORE/sim/mac/tb_vinv.sv` + `move16_asm/vinv.s` (in `run.sh`): the real island, the
  SDRAM slot model and tb_move16's VRAM adapter model; the program caches VRAM lines and
  dirties RAM lines, the bench rewrites the VRAM behind the cache, toggles and waits. Five
  tests: a cached VRAM line fresh after the sweep; dirty RAM lines survive it; four DMA
  writes (the dc_* handshake, as the SONIC) during the sweep - the snooped RAM line and the
  VRAM line both fresh afterwards; lines in the window's second MB and at the end of the
  row space; a read right behind the toggle (the fast path's refusal). PASS.
- The existing benches: `tb_dmacoh` PASS (the ports added to the six island benches);
  `run_dmastress.sh` and `run_stale.sh race` run after (below). Vivado's RTL elaboration of
  the R6 project (`elab_check.tcl`) OK.

**The extension (version 5).** `blit.h`: `BLT_ROP`, `BltFillR/BltCopyR` with a ROP (the
plain ones pass 0; `BltTemplate` sets 0), `BltHasRop` (write 2, read back), `FlushBy(-1)` =
nothing. `qdinit.c`: at install `acc.hwRop = BltHasRop()`, and with it `FlushCheck(-1, ...)`
must say "fresh" with nothing flushed (then `flushSel` 0: no flush anywhere; else the old
detection). The hook reads the mode's parts - bit 3 pattern/source, bit 2 "not" (the
pattern inverted first; the ROM's INVERTFLAG must agree), bits 1:0 the operation = the
ROP - and does pattern fills (solid: the pixel inverted; dithers: `PatFill` inverts the
rows and passes the ROP) and same-depth screen copies with it; the notSrc* modes stay with
the ROM (a source the blitter cannot invert). Counters `hwRop`, `bbRop[op]` (Or/Xor/Bic).
The monitor says which core it runs on and the ROP counts; QDBench has InvertRect 400x300
and 60x16, PaintRect patXor gray, CopyBits srcOr; PatCheck compares InvertRect, the three
pattern pen modes and the three source modes with the ROM over a gray dither, with the
counts; BlitTest has the ROP register, an XOR fill read back, "fresh after busy without a
flush" and the 256 KB fill timed without the flush.

**Status.** Built: `M6-rop-R6`, incremental from M6-flp2-R6's routed checkpoint, WNS +0.208,
WHS +0.008 (saved in ~/megamac-builds with its fw/ patch directory); the tools on the ISO;
the island regressions on the changed sources: tb_dmacoh, the six `run_dmastress.sh`
cases and `run_stale.sh race` all PASS.

**On the board (2026-11-14 late, M6-rop-R6, the version 5 extension), all three tools.**
BlitTest: every check OK - the ROP register, the XOR fill, "no flush: fresh after busy" (the
sweep), the three flush candidates still fresh + safe; fill 256 KB 4.16 ms with and without
the flush (against a 256 KB fill the flush never mattered; it mattered against a 60x16
one), CPU 5.83; copy 256 KB 8.33, CPU 34.16. PatCheck: every pattern and old-port line as
before, and the new lines all matching with every call on the blitter - InvertRect 16/16,
PaintRect patOr/patXor/patBic 16/16 each, CopyBits srcOr/srcXor/srcBic 16/16 each: the
bitwise reading of the boolean modes on indexed pixels is the ROM's. QDBench (8 bit), ROM |
blitter | gain:

| case | ROM | blitter | gain |
|---|---|---|---|
| EraseRect 400x300 | 5988 | 2512 | 2.3 |
| PaintRect 400x300 | 5988 | 2518 | 2.3 |
| FillRect gray / dkGray 400x300 | 7042 | 3134 | 2.2 |
| EraseRect 60x16 | 449 | 157 | 2.8 |
| ScrollRect 400x300 by 1 / 16 | 16393 / 16949 | 6024 / 5952 | 2.7 / 2.8 |
| CopyBits 300x200 | 10309 | 2173 | 4.7 |
| DrawText 1 / 5 / 10 chars, Chicago 12 | 309 / 469 / 661 | 680 / 823 / 974 | 0.4 / 0.5 / 0.6 |
| DrawText 43 chars, Chicago 12 / Geneva 9 | 1988 / 1517 | 1934 / 1626 | 1.0 / 0.9 |
| MoveTo/LineTo 400 px | 164 | 164 | 1.0 |
| EraseRect 400x300 / 60x16, old-style port | 5848 / 416 | 2493 / 154 | 2.3 / 2.7 |
| CopyBits 300x200, old-style port | 10416 | 2183 | 4.7 |
| InvertRect 400x300 | 16949 | 4608 | 3.6 |
| InvertRect 60x16 | 507 | 536 | 0.9 |
| PaintRect patXor gray 400x300 | 16949 | 4717 | 3.5 |
| CopyBits srcOr 300x200 | 17857 | 3105 | 5.7 |

What the sweep bought: the small EraseRect 295 -> 157 us (the fixed cost of a blit is now
~150 us: the two cursor traps, the register writes over the bus, the busy poll with the
3 us sweep inside it, the ROM's front end), the large fills ~90 us each, text ~100 us a
call (1 char 778 -> 680; 43 characters now break even). The inverts: a large one 3.6x, the
small one still loses (536 against 507: the ROM's StdRect front end AND the hook's
read-modify-write blit for a 60x16 rect) - the piece to take next is the invert verb in
`PatchRect` itself (an XOR fill of $FF, no ROM front end), which should bring it to the
EraseRect 60x16's 157 us. srcOr copies 5.7x. Steve: windows and icon dragging fine.

**The invert verb in PatchRect (2026-11-14, later; built, not yet on the board).** With
`acc.hwRop` the invert verb is no longer refused (W_VERB): the rectangle is clipped as for
paint/erase and filled with all ones through ROP XOR = every pixel value complemented,
colour and old-style ports alike, no pattern involved; counted in `bbRop[2]`. The ROM's
InvertRect is assumed to complement the pixel values regardless of the port's colours -
PatCheck now checks that too: "InvertRect, red on blue" (a colour port with RGBFore/
BackColor set) and "old port, invert (colours set)" (ForeColor/BackColor pairs over a
dither). If either line fails, the verb must be restricted to black-on-white ports.

**On the board (2026-11-14, the same core):** PatCheck all lines ok - "InvertRect, red on
blue" and "old port, invert (colours set)" match the ROM, so the ROM's invert ignores the
port's colours and the verb is taken unconditionally. (The old-port lines said "18 on the
blitter" for 9 rects: CheckOne's intermediate InvertRect between the two passes ran with
the extension on and was counted; it runs with the extension off now.) QDBench: InvertRect
60x16 514 -> 133 us (4.0x; 536 through the hook), InvertRect 400x300 16949 -> 4149 (4.1x),
the rest as in the run above (EraseRect 60x16 167, CopyBits 2445, srcOr 5.4x).
 To check there, in this order: BlitTest (ROP register OK, XOR
fill OK, "no flush: fresh after busy" OK - the sweep; then the fill without flush against
the one with it), PatCheck (every line matching, the ROP lines "on the blitter"), QDBench
(the small EraseRect should fall well below 295 us; InvertRect; the text rows for the
record), then the Finder, a text selection and the caret.

### 2026-11-15: the glyph cache (extension version 6) on the board, and the VGA connector shows the HDMI picture

**The glyph cache (commit a31362c, 2026-11-14 night).** M6.4's text path rendered the whole
string through the ROM into the offscreen 1-bit port at every call and lost at every length
(a fixed ~460 us a call). Version 6 renders each glyph of a strike (font, size, face) ONCE:
the ROM draws the single character into the 256x48 1-bit port at pen (m, base), the ink box
is scanned (set bits, the underline included) and copied byte-wise into a cache in the VRAM
above the screens (two arenas, $1F0200-$1F7FFF and $1FA000-$1FFFFF) with its advance,
bearing and top; a string is one ShieldRect and one template blit (CMD 3) per glyph at the
pen plus the summed advances, each clipped to the port's clip, vis and the screen. 12 strike
records (LRU by TickCount, re-checked against FMSwapFont's fontHandle once a second: a font
added or removed under it forgets its glyphs), 1024 glyph records, everything forgotten and
started over when a record or the arenas run out (`txReset`). `textMin` 1 (a single
character wins now). Counters `txBlits/txMiss/txReset`, the monitor shows them. BlitTest got
six rows timing a blit's fixed costs in microseconds (the cursor traps, the register writes,
a busy read, a 64x1 and a 60x16 fill with the wait, the old flush alone), not yet run.

**TextCheck, first run (M6-rop-R6, the same core):** 15 of 17 match; "Helvetica 24 bold
italic" and "Times 18 italic, clipped" each one pixel short ($00 where the ROM has $FF) at the
top right of a mid-string 'f' (x 176/-18 and 112/-11 from the pen). The ROM draws a string
into a bitmap that ends at the last advance plus the style's slack and cuts the ink beyond it
(an italic's slant, the hook of an f), but keeps it when another glyph follows. A glyph
rendered ALONE gets the cut image. "Helvetica 24 italic, 3 chars" (Wjf) passed because its f
is last, where the ROM cuts it on the screen too. **Fix (58cd3ce):** at a miss the glyph is
rendered twice, alone (the ROM's end-of-string image, its width kept as `wend`) and followed
by eight spaces (no ink of their own: the whole image, as inside a string); a string's last
glyph is blitted with `wend`, every other with the full width.

**Second run:** the two italic cases match, "Helvetica 18 underline" fails at the comma's
tail (x 127, row 1 = the underline row: ink the ROM does not have). The eight trailing spaces
are underlined too, so every glyph's image carried an underline running on under the next
glyphs, and it filled the gap the ROM leaves around a descender. **Fix (89072c2):** a new
strike with an underline face renders a lone space to learn the underline's rows (`ul0..ul1`,
at most 4); at a miss those rows of the alone render are ANDed into the render with room, so
the underline ends at the advance as the ROM's does. Not yet run on the board.

Also seen: the lower half of "Times 18 italic, clipped" missing on the screen - that is the
case's own clip rect (x 60..300, 18 to 3 pixels above the baseline); both clipped cases match.

**VGA from the HDMI picture (M2M exception 27 `vga-from-hdmi`).** Steve put a VGA monitor on
the MEGA65 and saw the placeholder: since M1 the analog output carries `mac_video_timing.vhd`'s
PAL-like 50 Hz raster with the desktop-grey checkerboard and the menu on it, because the
Macintosh picture exists only as the framebuffer ascal reads for HDMI and the analog pipeline
has no framebuffer reader. z486 (Steve's 486 core, commit f8eb69a of 2026-11-06) solved the
same question for a different reason (its core video on a 64 MHz clock with a clock enable
shimmered on LCDs): the VGA DAC shows the digital pipeline's output - the scaler's picture with
the menu on it, registered on the HDMI clock, black outside the picture, the syncs in the
mode's polarity, the DAC clocked by the HDMI clock, the output registers in `pblock_vga` next
to the VGA pins. Ported verbatim: `digital_pipeline.vhd` (the six VGA ports, the `VGA_OUT_HDMI`
block after `i_vga_to_hdmi`), `av_pipeline.vhd` (the analog pipeline's VGA outputs open, the
digital pipeline's on the pins; `vdac_sync_n/blank_n` stay the analog pipeline's), the pblock
in the four board XDCs. So the VGA connector carries the HDMI mode: 640x480, 800x600 and
1024x768 at 60 Hz are standard VGA timings a monitor takes; 1080p30 is not one (a monitor
that refuses it is expected: HDMI stays the primary output). `mac_video_timing.vhd` stays
(the framework still wants a core video for the OSM overlay and ascal's input syncs).
**Build M6-vga-R6** (incremental from M6-rop-R6, 0.77 % of the cells new): WNS +0.249 / WHS
+0.008, 93,801 LUTs (M6-rop-R6: 95,297 - the analog pipeline's now-unconnected output half is
pruned). Not yet on the board. The expected first sight on a VGA monitor: the Mac desktop in the
HDMI mode's timing, the help menu on it; with the 1080p30 mode (Monitor: 1152x870) the monitor
goes blank or complains, the HDMI stays.

**TextCheck, third run (89072c2): ALL CASES MATCH THE ROM** - 17 of 17 on the blitter. The
strings Steve saw "cut in half" are the two clipped cases, drawn by the ROM and the blitter
alike inside their clip band.
**On the board (2026-11-15, 15:22):** the Mac desktop on the Dell P1917S over VGA, its menu says
"VGA, 1024x768, 60 Hz" - the HDMI picture on the analog connector, as z486 has it. M6-vga-R6 is
the reference build now.
640x480 at 60 Hz over VGA as well (the Monitors control panel's switch, the Dell's menu says 640x480 60 Hz): the mode switch follows on the analog output like on HDMI.

### 2026-11-15 (evening): "Monitor: 800x600" as a menu entry - the ROM driver's timing choice in PRAM

Steve: 800x600 "always trips me with the settings; I forget every time how to make it work",
and this time the documented way (Monitor: VGA in the core menu, Monitors > Options > 800x600,
restart) did not take either. The ROM knows no 800x600 monitor type; it is the VGA type's
SECOND timing, offered by the ROM's video driver in the Monitors control panel's Options
dialog ("VGA Display: 640 x 480, 60Hz / 800 x 600, 56Hz") and remembered in PRAM. The dialog
belongs to the monitor type the ROM sensed AT BOOT, so the real sequence was four steps:
Monitor: VGA, restart, Options > 800x600, restart - which nobody remembers.

**Where the choice lives.** The firmware has had a PRAM dump command since M4 (`M`, 16 lines of
16 bytes); `CORE/tools/pramdump.py` (new) reads it, saves it as 256 bytes and diffs two dumps.
The firmware's save log ("aa:vv PRAM: saved", the changed bytes) from Steve's attempts showed
the driver writing $49..$4C and $81 - the built-in video's slot PRAM record is at $47..$4E
(3B 83 E9 E5 08 1E ...) - and $49 toggling $E5 <-> $E9 with the Options choice: bits 3..2 =
the timing's number, 1 = the first (640x480), 2 = the second (800x600). The Mac then booted at
800x600 (the main GDevice's gdRect read through `ramdump.py`: MainDevice $8A4 -> the GDevice
-> gdRect 0,0,600,800) with $49 = $E9 in the dump, and no byte differed between the dumps
before and after the restart.

**The entry.** config.vhd line 21, the text line "800x600: Mac Options", becomes the radio
entry " 800x600" (OPTM_G_MON; OPTM_SIZE unchanged, the group word changes, so the menu
signature changes and the settings file is reset once at the first start - the core says so).
mega65.vhd `C_MENU_MON_800` = 21: the VGA sense ("000") like the VGA entry. The firmware
(`MON_PRAM`, m2m-rom.asm): bits 3..2 of PRAM $49 set to 2 for the entry and to 1 for every
other Monitor entry (a stale 2 under another sense is not wanted), written when the radio
changes (`OSM_SEL_POST`, group `MAC_OPTM_G_MON`: the Mac restarts anyway) and at every start
after `PRAM_LOAD` (`MON_PRAM_MENU` reads the entry's control bit back from `M2M$CFM_DATA`,
bank item/16, bit item mod 16), so the menu wins over the Mac's dialog at the next core
start; the PRAM copy the save compares with is updated and the log says "PRAM: $49 (the VGA
timing) = xx". HDMI follows the 800x600 framebuffer as before (`C_RTGV_800` ->
`C_VIDEO_SVGA_800_60` with Native resolution on). The help page and the README say the entry
alone does it now.

**And the core never showed 800x600 anyway.** With the choice in PRAM the Mac booted at 800x600
(gdRect 800x600) but the Dell said 640x480: `mac_dafb.vhd` took the width and height from the
sensed monitor type alone since the M4-video commit of 2026-10-25 (3d81de9, "the monitor from
the menu, generic DAFB mode decode"), whose ROM analysis "one resolution per monitor type, only
the depth changes at run time" holds for every type but VGA, the one with two timings - the
per-mode CTRL table (QEMU's VGA table) it replaced had known 800x600, and the "works" of that
day was on the build before it. So since then the core presented the top-left 640x480 of an
800x600 desktop (the row stride was right, the size not), which is what "it still doesn't work"
looked like every time. Fixed: under the VGA sense the size follows CTRL1's row stride in
longwords - 800x600 rows are 832 bytes ($0D0 at 1..8 bit, $1A0 at 16, $340 at 32), 640x480's
are $100/$200/$400 (and 832x624 at 8 bit uses $D0 too, under its own sense). `tb_dafb` has the
five cases. Steve: "why did we remove that?" - an oversight of the generic decode, not a decision.
**Build M6-mon800-R6** (incremental from M6-vga-R6; the first run, without the DAFB fix, was
stopped): WNS +0.249 / WHS +0.008 (the placement kept), 93,916 LUTs. Not yet on the board. To
see: the settings-file reset notice at the first start, then Monitor: 800x600, restart - the
Mac at 800x600 on HDMI and VGA both, and the firmware's "PRAM: $49 (the VGA timing) = E9" line
on the serial port; then Monitor: 640x480 VGA, restart - 640x480 and $E5.
**On the board (M6-mon800-R6, 2026-11-15 evening):** the Mac at 800x600 on the screen again,
"it works like it worked before we broke it" (Steve) - with the choice System 7's Monitors
dialog had stored, the core menu still at its reset default 640x480 VGA. So the DAFB fix is
board-confirmed; whether the menu entry overrides a stored choice (the firmware's $49 write at
start, or the ROM reading its second copy at $81) is NOT verified: Steve kept the running
setup. To check some day: Monitor: 640x480 VGA in the menu, restart - 640x480 expected; if the
Mac stays at 800x600, `MON_PRAM` must set bits 3..2 of $81 as well (the driver wrote $81 = $E9
with the choice, $4A = $E5 once). `pramdump.py` no longer flushes the port: the firmware's
"PRAM: $49 (the VGA timing) = xx" log line comes out ahead of the dump. M6-mon800-R6 = the REF.

### 2026-11-15 (night): "ROM: ROM:<Load>" - the framework's load-status poll against the menu lines

Steve's photo of the menu at 800x600 read " ROM: ROM:<Load>" (and he minded the shrunken 63 %
text more; the doubled word he "had not noticed"). The line's %s had been replaced by the item
buffer's own content: M2M renders a manual CRT/ROM line once into its buffer in OPTM_HEAP and
keeps the whole line there with a "replaced" flag; when the line's "loaded" flag
(`CRTROM_MAN_LDF`) turns 1 while the buffer holds the rendered default (flag 0), the next draw
nests the stored line into the template (`_OPTM_CBS_3`). Who turns it: `OPT_MENU_GETKEY` polls
every manual CRT/ROM device's CSR STATUS while the menu is open (`CRTROM_MLST_GET`) and flips the
line's flag to whatever the status says - and MegaMac's `MAC_RELEASE` (2026-10-25) leaves the ROM
loader's STATUS at OK, so at the first menu open after a boot the ROM: line (flag 0, the auto
ROM is no manual load) flips to "loaded" with no name in its buffer. The same poll explains why
the Disk:/CD: lines showed "<Load>" despite `DISK_AUTO_NAME` (2026-10-29): the three disk lines
share the IDE board and its ONE `qnice_csr`, so they read each other's STATUS, and the auto
mounts never wrote OK - the poll flipped the names away at the first menu open.

**Fix (build M6-lines-R6):** (1) `ide_board.vhd` keeps the CSR STATUS per line (`q_lst`, indexed by
the new `qnice_line_i` that mega65.vhd derives from the device id: 0 Disk:, 1 CD:, 2 Floppy:); a
STATUS read answers the line's own, the shared qnice_csr still carries the manual load's
request/response. (2) `DISK_AUTO` writes OK to the mounted line's device (`DISK_DEV`,
`CRTROM_CSR_W`; `make_rom.sh` exports `MAC_DEV_IDE2` now). (3) `PREP_START` reads the ROM loader's
STATUS before `MAC_HOLD` (OK = the framework auto-loaded `/megamac/quadra800.rom`), names the
ROM: line after it with `DISK_AUTO_NAME` (manual load 0: flag and name together, as the disk
lines) before `MAC_RELEASE`; with no ROM loaded the Macintosh now stays held (STATUS "loading",
the poll agrees with "<Load>", the ROM: line's manual load writes OK and starts it; `MAC_HELD` is
cleared so later mounts reset as before). Expected on the board: " ROM:quadra800.rom",
" Disk:disk.img", " CD:..." in the menu, no doubled word, before and after a menu close/open.
Benches: tb_scsi, run_frag.sh (ide_board's new port defaulted). Firmware 32,362 words.

**The second copy (2026-11-15, 17:00).** Steve, with the menu at 640x480 VGA: "booting like this
still gives 800x600 as System 7 is set to 800x600". The serial log (pramdump.py keeps it now):
"PRAM: $49 (the VGA timing) = 00E5" at the firmware's start, then "0049:00E9 PRAM: saved" as
the Mac booted - the ROM's driver wrote $49 back from its second copy at $81 (still $E9). So
the choice is read from $81; `MON_PRAM` now sets bits 3..2 of both $49 and $81 (the log line
"PRAM: the VGA timing, $aa=vv" per byte written). Firmware only: patched into M6-mon800-R6
(`fw/patched.bit`) for the test, and in M6-lines-R6's own firmware.
**Build M6-lines-R6** (incremental from M6-mon800-R6): WNS +0.249 / WHS +0.008, saved. Not yet on
the board. **And $49/$81 are NOT the timing:** with the patched firmware both read $E5 after the
start and the Mac still booted at 800x600 (gdRect) - those two bytes changed with something else
during the experiments (the depth, probably). The record $47..$4E reads 3B 83 E5 E5 08 1E 00 00;
$4B = $08 and $4C = $1E appeared with the first 800x600 choice and never changed since. Next: a
clean dump before and after the Options dialog without a restart (Steve's two steps).

**Hang at the logo (patched M6-mon800-R6, 17:30).** The patched firmware carried the new
PREP_START, whose "did the framework auto-load the ROM" test read the loader's CSR STATUS -
but `CRTROM_AUTOLOAD` streams the file and never writes that STATUS (only a manual
`LOAD_IMAGE` does), so the test said "no ROM" and the Mac stayed held. The 800x600 gdRect I
read after that load was the previous boot's RAM, so the "$49/$81 are not the timing"
conclusion above is void: with both at $E5 the Mac never booted at all. Fixed: PREP_START
opens `/megamac/quadra800.rom` on the home card instead (present = loaded, as the framework
goes fatal otherwise) and releases the Mac unconditionally as before; the name goes to the
ROM: line when the file is there. Patched into M6-lines-R6's firmware.

**The entry taken out again (2026-11-15, 18:00).** With the DAFB fix the Mac's own dialog does the
job: Steve picked 800x600 there while the core menu said 640x480 VGA, restarted, got 800x600, and
"I still don't see the point to have both". Right: the ROM keeps the choice in PRAM (which the core
keeps on the card), as a real Quadra does, and a second switch in the core menu that fights the
ROM for the same byte (the serial log of this boot: the firmware wrote $49/$81 = $E5 at start, the
Mac booted 800x600 and both read $E9 afterwards - whichever way round the encoding is, the ROM
writes them back from elsewhere) is confusion, not convenience. config.vhd line 21 is the hint
text again ("800x600: Mac Options"; the menu signature changes once more), `C_MENU_MON_800`,
`MON_PRAM`/`MON_PRAM_MENU` and the `OSM_SEL_POST` branch are gone (the PRAM facts stay in a
comment at the old place), README and help page say "Options button, restart". `pramdump.py`
stays. Build M6-lines2-R6 (incremental from M6-lines-R6) = M6-lines-R6 minus the entry: the
DAFB fix, the per-line load status, the ROM: line named after the auto-loaded ROM.

**Both lines doubled (patched M6-lines-R6 on the board, 17:40): " ROM: ROM:<Load>" and now
" Disk: Disk:<Load>".** The names never reached the lines: `OPTM_HEAP` is 0 until the first
`HELP_MENU` (the menu open computes it; `HELP_MENU_INIT` only zeroes it), so `DISK_AUTO_NAME`
at `PREP_START` returned before writing anything (its "no menu yet" guard) - since 2026-10-29
no auto-mounted image's name was ever shown, and now the per-line load STATUS made the poll
flip both lines to "loaded" with the rendered default in their buffers. **M2M exception 28
`auto-names`:** `HELP_MENU` calls the core callback `OSM_HEAP_READY` right after it sets
`OPTM_HEAP`; MegaMac's keeps `AUTO_NAMES[4]` (the paths of the start-up mounts: `PREP_START`
for the ROM, `DISK_AUTO` for Disk/CD/Floppy) and names each line once from there with
`DISK_AUTO_NAME` (flag and name together, the poll then agrees). Firmware only: patched into
M6-lines2-R6 when it is built.
**Build M6-lines2-R6** (incremental from M6-lines-R6, the entry taken out): WNS +0.231 / WHS +0.008, saved; the auto-names firmware patched in (`fw/patched.bit`). The patched M6-lines-R6 with that firmware booted at 18:05 (CPU running); the menu names await Steve's eyes.
**On the board (patched M6-lines2-R6, 18:30):** " ROM:quadra800.rom", " Disk:disk.img", " CD:<Load>",
" Floppy:<Load>", nothing doubled, the settings reset once, Monitor back at VGA with the hint
line. M6-lines2-R6 (+ the auto-names firmware) = the REF. Steve: "text quality is still quite
bad" - the menu at 720p on the Dell P1917S, a 1280x1024 panel that stretches 720 (or 768, or
480) lines to 1024, so every font row gets an uneven thickness; the same for every mode the
core has. Pixel-exact on that panel needs a 1280x1024 output: z486 has one (M2M-UPSTREAM
`sxga-mode`, 2026-10-31/11-15: 1280x1024 @ 59.79 Hz reduced blanking at 90 MHz, the MMCM cannot
make VESA's 108 MHz and the HDMI domain could not take it; plus a 1280x960 @ 60 variant on the
same lines) - a candidate port: the Mac's 1024x768 centred 1:1 (fb-1to1), 640x480 doubled into
1280x960, and the menu at 100 %.

### 2026-11-15 (late): the glyph cache wins - text on by default; a blit's fixed costs measured

**QDBench on the board (M6-lines2-R6, extension version 6, 8 bit), ROM -> blitter in us:**
EraseRect/PaintRect 400x300 5952 -> 2570 (2.3x), FillRect gray/dkGray 7042 -> 3154, EraseRect
60x16 454 -> 183 (2.4x), ScrollRect 400x300 by 1/16 16667 -> 6060 / 16949 -> 5988, CopyBits
300x200 10309 -> 2159 (4.7x), **DrawText Chicago 12: 1 char 317 -> 164 (1.9x), 5 chars 471 -> 213
(2.2x), 10 chars 664 -> 284 (2.3x), 43 chars 1980 -> 749 (2.6x); Geneva 9 43 chars 1510 -> 742
(2.0x)**, MoveTo/LineTo 158 = 158, old-style port EraseRect 400x300 5917 -> 2451, 60x16 433 -> 160,
CopyBits 10416 -> 2188, InvertRect 400x300 16949 -> 3937 (4.3x), 60x16 513 -> 142 (3.6x), patXor
gray 16949 -> 4464, CopyBits srcOr 17857 -> 3134 (5.6x). Version 5 lost text below 43 characters
(a ROM render per call); the glyph cache wins from the first character, so `acc.textOn` is 1 at
install now (when the template self-test passed; the monitor's `t` still switches it), the ReadMe
says so.

**BlitTest's fixed-cost rows (us, the clock's resolution ~16):** ShieldCursor + ShowCursor 8,
the fill registers written 0, a busy read 0, fill 64x1 + wait 0, fill 60x16 + wait 16, the old
`_HWPriv 2` flush alone 0 (it was dear only with a dirty cache - the ~265 us of 2026-11-14 was
the push of every dirty RAM line). All checks OK, fill 256 KB 4.16 ms with or without flush, copy
8.33 (the CPU 5.83 / 34.16). So of a small EraseRect's 183 us on the blitter about 150 are spent
before the blitter is touched: QuickDraw's entry (trap dispatch, the port, the clip) and the
extension's own checks in PatchRect/BitBltC - the next thing to measure, with `_Microseconds`
inside the extension (a per-stage profile in the state block), before any further blitter work.
**Speedometer 4.02 Color Benchmarks (Quadra 605 = 1.0), version 6 with text on:** mono 0.559, 2 bit
0.511, 4 bit 0.433, **8 bit 1.198, 16 bit 1.197**, average 0.780 - against 0.873 / 0.824 (0.644)
without the extension and 0.929 / 0.884 (0.665) with the copies alone on 2026-11-04. The 8- and
16-bit rows are above a Quadra 605 now; the 1/2/4-bit rows are untouched (sub-byte pixels: the
extension refuses them, the ROM draws into the packed screen).
**Speedometer 4.02 against its Quadra 800 record (2026-11-15 night, M6-lines2-R6, version 6, text
on), this machine / Quadra 800:** CPU 1.57 / 1.31, Graf 0.53 / 1.22, Disk 4.45 / 1.90, Math 15.68 /
19.78, PR 1.15 / 1.51; KWhet 4.34 / 6.74, Dhry 1.14 / 1.45, Towers 1.36 / 1.35, Quicksort 1.71 /
1.32, Bubble Sort 1.71 / 1.33, Queens 1.22 / 1.31, Puzzle 1.51 / 1.35, Permute 1.02 / 1.28, Int.
Matrix 2.28 / 1.34, Sieve 2.09 / 1.37, Bench. Ave. 1.84 / 1.88; FPU FFT 0.82 / 1.00, FPU KWhet 0.94
/ 1.00, FPU Matrix 1.03 / 0.94, FPU Ave. 0.93 / 0.98; B&W 0.58 / 1.22, 2 Bit 0.52 / 1.22, 4 Bit 0.44 /
1.23, 8 Bit 1.26 / 1.25, 16 Bit 1.26 / 1.29, Color Ave. 0.81 / 1.24. Reading: the integer average
equals the Quadra 800's with an uneven profile (array and loop code well above: Int. Matrix,
Sieve, the sorts; call- and branch-heavy code below: Dhry, Permute, KWhet, Queens - the
pipeline's call/return and taken-branch costs, and the FPU's hand-over), the FPU within 5 %, the
disk 2.3x, 8 and 16 bit on a par, 1/2/4 bit and the "Graf" test (1-bit QuickDraw) at half.

### 2026-11-15 (night): 4-bit screens on the blitter (extension version 7)

Steve: "1 and 2 bit meh; 256 colours with old games is what matters" - "but yes, 4 bit might be
worth fixing, it's 16-colour ops". Speedometer's 4-bit row stood at 0.44 of a Quadra 605 (8 bit
1.2): every pixel a read-modify-write of the CPU through the VRAM port. **The catch:** below
8 bit the scaler shows the expander's 8-bit shadow (`mac_vexp.vhd`: VRAM + $200000, one byte a
pixel, rows at 1024 or 2048), which the expander fills from the CPU's writes only - a blit into
the packed screen alone would be invisible. So the extension does every 4-bit operation twice,
without a core build: the packed bytes (two pixels a byte, the left one in the high nibble; a
whole byte = the pixel twice; a half byte at an odd edge through the blitter's plane mask, $0F
the right pixel, $F0 the left; `BltFillM`/`BltCopyM` in blit.h set MASK) and the shadow (a plain
8-bit fill or copy at the shadow's pitch). `Scr` got `nib` and `pitch` (PixScreen: pixelSize 4);
`NibFill`/`NibCopy` in qdinit.c; PatchRect's solid fills and inverts (XOR with 15 on both),
PatchBits' and the `_BitBlt` hook's copies when source and destination start at pixels of the
same parity (a nibble shift is nothing the blitter has; `nibOdd` counts the refused ones under
"depth"), the hook's solid fills with their raster operation (a bitwise operation on a nibble
equals the one on the shadow's byte). Dithers (`PatFill`) and text stay the ROM's at 4 bit for
now. Counters `nibFill/nibCopy/nibOdd` at the end of the block (version 7; the monitor shows
them behind the glyph cache); PatCheck compares the packed bytes at 4 bit (`RowBytesOf`).

**On the board (2026-11-15, 20:30).** The first PatCheck photo was at 256 colours (every dither on
the blitter: the giveaway; PatCheck now opens its report with "screen: N bit, extension version N").
At 16 colours: every dither line "0 fills, 0 copies, 82 ROM", the old-port fills, both InvertRect
lines and the srcCopy/srcOr copies on the blitter and matching, the parity gate at work (1 of the
3 old-port copies). PaintRect patOr/patXor/patBic at 0 on the blitter is right too: that test paints
the cross pattern, a dither. One failure, mine: `CopyBits srcXor` and `srcBic` "FAIL rect 161,121 at
+120,0 got $0F ROM $00". PatCheck's wide copy shifts a 257-pixel source by 120 pixels, so the source
overlaps the destination inside each row (60 bytes). One blitter command reads its whole line into
the buffer before writing, so that is harmless - but a packed copy is three commands a row set, and
the whole-bytes command read source byte 60 of the row = the destination's first byte, which the
left-edge command (mask $0F) had just rewritten; the high nibble matched, the masked low nibble did
not. srcCopy and srcOr hid it (the cross repeats every four bytes, OR is idempotent). `NibCopy` now
runs the three commands right to left when the destination's bytes start behind the source's, so no
command reads a byte an earlier one wrote (the other direction was safe already; a vertical move,
same column, touches different bytes). Second run: all lines ok, srcXor/srcBic 16 on the blitter
(8bcd814).

**QDBench and Speedometer at 16 colours (2026-11-15, 21:00, version 7).** QDBench, microseconds a
call, ROM -> blitter: EraseRect/PaintRect 400x300 24390 -> 3676 (6.6x), EraseRect 60x16 576 -> 253,
ScrollRect 400x300 by 1 / by 16 29048 -> 8130 / 30303 -> 8000 (3.5x), CopyBits 300x200 14493 -> 3257
(4.4x), old-style port EraseRect 400x300 24206 -> 3663 and CopyBits 14706 -> 3289, InvertRect
400x300 27778 -> 6250 (4.4x), 60x16 599 -> 224, CopyBits srcOr 16667 -> 4672 (3.5x). As designed at
4 bit: FillRect gray/dkGray 24390 both (the ROM's), PaintRect patXor gray 27778 both, lines 192 both.
DrawText 0.9x at every length (1 char 343 -> 381, 43 chars 1689 -> 1739, Geneva 9 1261 -> 1317): the
refusal costs ~40-55 us a call, more than PatchText's three checks or the `_BitBlt` hook's refusal
of the 1-bit source explain; unmeasured (the monitor's `t` turns text off - QDBench's blitter column
then shows whether the cost sits in PatchText or in the hook). Speedometer 4.02's 4-bit row:
0.44 -> 0.717 of a Quadra 605 (12.1 s).

What the 4-bit numbers say about the ROM: its dithers at 4 bit take 24 ms for 400x300 where the 8-bit
ROM takes 6.9 ms, so the dithered fills (every Finder window background, the desktop) are the
largest remaining 4-bit cost and the next step: `PatFill` for `nib` screens. The packed screen is
the easy half - a pattern row of 8 pixels is exactly 4 bytes at 4 bit, so every row is the strided
fill with BPP told as 4, with the half bytes at odd edges through the mask (the pattern rotated to
the edge byte's phase); the shadow needs the rows laid out behind the screen as at 8 bit (period-8
rows are 8 bytes there), the nibbles expanded to bytes once per pattern. Text at 4 bit needs a
nibble template mode in the blitter (a set bit = one nibble, not one byte): a core change, later.

**4-bit dithers built (2026-11-15, 20:45; on the ISO, not yet on the board).** `PatFillNib` in
`qdinit.c`: the packed screen's rows through `PatRun` - a BPP-4 strided fill with the row's byte at
the device byte's phase (`dbx & (prow - 1)`; the ROM aligns its expansion to the PixMap's origin,
assumed by device byte at 4 bit - PatCheck at every alignment decides), the half bytes at odd edges
as width-1 runs with the mask ($0F left, $F0 right), the whole bytes between; the shadow's row =
the nibbles as bytes (`NibExpand`, the inversion applied there since the shadow must hold 0..15),
a fill when it repeats within four bytes (gray and the other period-2 rows), else from scratch rows
behind the screen (packed rows at `scr`, expanded at `scr + rows * wb`; the pattern cache's
`pcRow` carries bit 15 for a 4-bit entry so an 8-bit entry never matches it). `bbPatFill` counts
a fill when both halves are fills, `bbPatCopy` otherwise, so PatCheck's gray lines should read
"82 fills", diagonal/cross/RGB dither "82 copies", all ok, and QDBench's FillRect gray at 4 bit
should come down from 24.4 ms towards the solid fill's 3.7.

**First board run (21:15): every dither FAILed at the rect's second line** ("at +0,1 got $F0 ROM $0F"
for gray, ltGray's second line all white in the ROM and row 0's $F0 in mine): each line got pattern
row 0. PatCheck got a line that prints the fill's frame under the first failure: "PATROW 0, PATVMASK
0, expansion $F0F0F0F0 ..." - one longword and NO row mask, yet the ROM draws the alternating rows.
The ROM says how (`rom.bin` in the scratchpad with capstone; the writers of the frame locals found
by their a6 offsets, `move.w dN,-138(a6)` = 3D4x FF76): the callers clear PATVMASK and set PATROW 1
before the pattern expansion vector ([$1A54]); BitBlt itself at ROM $2A87A: `move.w PATROW,d1; beq`
-> with PATROW 0 it does `moveq #15,d7; and.w y,d7; move.l ([EXPAT],d7*4),d6` - the line's pattern
is longword y & 15 of a SIXTEEN-longword expansion, PATVMASK never read (with PATROW /= 0 the row
offset is ((PATVMASK + 1) / PATROW - 1 & y) * PATROW, as the hook had it). The hook had taken
"PATVMASK + 1" as the expansion's byte count since 2026-11-07: 64 at 8 bit, where PatExpand leaves
63 there, 1 at 4 bit, where it leaves 0 (the psm sample's 16 bytes showed only the first longword
fresh, the rest stale). Now `n = 64` whenever PATROW is 0 (c73a049). **Second run: all lines ok** -
gray, ltGray, dkGray, gray red and RGB dither "82 fills" (the shadow's row repeats within four bytes
too), diagonal, cross and cross red "82 copies" (their shadow rows from the scratch), 0 ROM; the
PaintRect patOr/patXor/patBic lines (the cross pattern with a raster operation) on the blitter and
matching as well, all 16; the solid fills, inverts and copies unchanged.

QDBench at 16 colours with the dithers (21:30): FillRect gray 24206 -> 4366 us (5.5x), dkGray 24206 ->
4386, PaintRect patXor gray 27778 -> 6896 (4.0x); the rest as in the 21:00 run (EraseRect 400x300
3610, CopyBits 3508, InvertRect 6172, text 0.9x, lines 1.0x). **Speedometer's 4-bit row did NOT
move: 0.714 (12.17 s) against 0.717 before the dithers** - so its 12 seconds are spent on none of
fills, inverts, same-parity copies and dithers. What it does draw at 4 bit is the next question:
the monitor's counters right after a Speedometer colour run (bbWhy = the hook's refusals by reason,
bbWhy2, bbModes/bbRing = the modes and source depths the screen really got, nibOdd = the
odd-parity copies, textWhy = the text refusals, with T_NOTSCREEN = every string at 4 bit) name
the operations that went to the ROM. Candidates: CopyBits from offscreen pixmaps of another depth
(B_DEPTH: Speedometer's colour test is known to blit prepared images), odd-parity copies, text,
ovals/regions/arcs (the ROM's own loops, never a BitBlt). Text at 4 bit stays 0.9x (the ~40 us
refusal cost measured at 21:00, source unmeasured).

**The monitor after the Speedometer run (21:40, counts since boot, which held three PatChecks, two
QDBenches and two Speedometer colour runs): TEXT.** StdText 25060 calls, 0 on the blitter, 24978
refused as "not the screen" (= the 4-bit refusal, T_NOTSCREEN), 92 "port"; against that 7054
BitBlts in all (3832 fills, 833 copies, patterns 1514 fills + 294 copies, 0 patterns to the ROM),
StdRect 18774 calls / 15588 on the blitter (verbs: frame 1172, paint 1005, erase 10272, invert
4912, fill 1413), StdBits 1829 / 812. The hook's refusals: dst 299, src 280 (copies whose source is
not the screen: Speedometer's prepared images from offscreen pixmaps - nothing the blitter can
read, at any depth), depth 2; "BitBlt refused on the screen" srcCopy 217, srcOr 65. StdRect's: verb
1172, pattern not solid 1131 (refused before the hook, which then took them as dithers), mask 604,
region 460, empty 436, mode/pen 465, not the screen 274, source 95. So Speedometer's 4-bit second
is text, and text at 4 bit needs what the blitter has not: a template mode that paints a NIBBLE per
set bit (the template engine expands a bit to BPP bytes; the plane mask is per command, not per
byte). The core change is contained - in `rtg_blitter.vhd`'s template expansion, a BPP of 0 (or a
flag) meaning "two bits a byte": the byte's new value = PAT's nibble twice, its mask = (bit1 ? $F0 :
0) | (bit0 ? $0F : 0), through the existing read-modify-write path (JAM1: a byte with both bits
clear is skipped) - and the extension's glyph cache is depth-independent (1-bit glyph bitmaps in
the VRAM), so PatchText at 4 bit = the same shield + template blit per glyph, twice (packed with
the nibble mode, the shadow as an 8-bit template). A core build (~1 h) plus the bench
`tb_blitter.vhd` case. The offscreen-source copies (280) stay the ROM's.

### 2026-11-15 (late night): the nibble template - text at 16 colours (M6-nibtpl-R6)

Steve: "yes, build it". `rtg_blitter.vhd`: a template command with BPP = 0 is the NIBBLE template -
each staging lane (a destination byte) takes TWO template bits, the first for the high nibble, and
paints PAT's high nibble (a clear bit, JAM2: BGPAT's) into it; every byte goes through the
read-modify-write path (`rmw` is forced for the mode) and a per-byte nibble mask - $F0/$0F/$FF for
the nibbles drawn (JAM1: those with the bit set; JAM2: every nibble inside the span) - keeps the
other nibble, with the plane mask on top and the ROP before it as for every command. The span's
ends: TCTRL bit 5 (ODDS) says the first byte's high nibble is outside (the first pixel is odd), bit
6 (ODDE) the last byte's low nibble is outside (the end pixel is odd): those nibbles are never
written and consume no template bit, so the driver's bit offset is that of the first pixel INSIDE
the span. The window offset `tofs` starts two bits lower for a missing lane 0 (an odd line byte)
and one lower for ODDS, so it reaches -3 (the negative bits read as clear). The first/last byte of
a line is known from `wr_first`/`wr_last` and the lane flags. TCTRL reads back (bits 6:0) - the
extension's `BltHasNibTpl` writes $60 and reads it - and the mode costs nothing elsewhere: a BPP of
0 was never used (a fill with it cycled four bytes). Bench: `tb_blitter.vhd` `ntemplate` builds the
byte model from pixels (nibble masks through `model_put`), eight cases - even/odd starts and ends,
bit offsets 0/3/5/7, an odd source byte, an odd line byte, a single odd pixel, JAM2, XOR - all pass
on the first run, the old cases unchanged. Elaboration clean.

Extension version 8 (`hwNib` at the end of the block, from the read-back at install): `PatchText`
no longer refuses a 4-bit screen when the core has the mode; the glyph cache is depth-independent
(1-bit glyph bitmaps in the VRAM, rendered by the ROM), so a glyph at 4 bit is the shield plus TWO
template commands: the nibble template on the packed screen (destination = the byte of the first
pixel, width = the bytes from that byte to the last pixel's, TCTRL = the bit offset | ODDS | ODDE,
PAT = the index twice) and a byte template on the shadow (`Shadow()`, BPP 1, PAT = the index).
`TextCheck` compares the packed bytes at 4 bit (`StripBytes`) and says when the core or the
extension has no nibble template; the monitor's "4 bit" line names the mode. On the ISO. The core
build M6-nibtpl-R6 from the M6-lines2-R6 reference (NO_REF_SYNTH) started 20:25; not on the board.

**M6-nibtpl-R6 on the board (22:10): WNS +0.249 (the build), the firmware patched in (the error
texts rewrapped under 37 columns: the CD-held message had wrapped mid-word at 800x600, the box is
38 wide inside at 640x480). TextCheck at depth 4, version 8: ALL 17 CASES MATCH THE ROM, 10 of 10
on the blitter each - Chicago, Geneva, Monaco, Times italic, Helvetica underline and bold italic,
Courier condensed, Geneva extended, red, white on navy, srcBic, clipped, 3 chars, spaces.** PatCheck
at 4 bit on the new core: every line ok as before (the old template and fill paths untouched, as the
bench said). A first run of TextCheck and the monitor had been at thousands of colours with the
version-7 INIT (depth 16 in TextCheck's header, the monitor's 4-bit counters at 0) - the flicker
Steve saw there was at 16 bit on the old extension, not the nibble path; open. Also on the ISO:
QDBench's new last row "CopyBits 400x300 from an offscreen GWorld", a game's frame copy (Marathon
at 12 fps full screen / 21 in its default window on the board: at Quadra 800 level by Speedometer's
integer score; the 640x480 frame copy through the ROM's CopyBits, which the extension cannot take -
the blitter reads the VRAM only - is the part a RAM-to-VRAM copy engine could remove; the row
measures it).

**QDBench at 16 colours on M6-nibtpl-R6 (22:10, version 8; this run's ROM column is lower than the
21:00 run's - EraseRect 400x300 17241 against 24206 - the mode or the window's place differ, the
gains hold): text on the nibble template is CORRECT BUT SLOW** - DrawText 1 char 310 -> 249 us
(1.2x), 5 chars 417 -> 416 (1.0x), 10 chars 550 -> 635 (0.8x), 43 chars 1605 -> 2227 (0.7x), Geneva 9
43 chars 1216 -> 2127 (0.5x): about 47 us a glyph against the ROM's 31 and the 8-bit path's 14. A
4-bit glyph is TWO commands (the nibble template on the packed screen, a byte template on the
shadow) and each command carries the register writes, the quiet wait, the cache sweep's hold and,
for the nibble one, the old block's read before every chunk. So 4-bit text is OFF by default
(`acc.nibText` 0, the monitor's `n` switches it, QDBench and TextCheck switch it on for their runs)
and the nibble template stays in the core for its second half: **the blitter writing the shadow in
the same command** - a second destination (DST2/DSTRIDE2, the shadow line) to which every command
in a 4-bit mode mirrors its staged bytes as nibble pairs with byte enables from the nibble masks
(no read-modify-write there), split into aligned bursts. That makes every 4-bit operation one
command set instead of two: text 2 -> 1 a glyph (then ~20 us, 1.5x the ROM), NibFill 4 -> 3,
NibCopy 4 -> 3, PatFillNib 4 -> 3 a pattern row. Next core increment at 4 bit, if 4 bit stays
worth it. The other rows: EraseRect 6.8x, FillRect gray 4.8x, CopyBits 4.4x, InvertRect 4.8x,
patXor 3.8x. **"CopyBits 400x300 from a GWorld" (the ROM at every depth): ~16-20 ms** (the ROM
column ran into the row's name, 17857 us with the extension enabled, 0.9x - 1.8 ms slower with
the extension on, which the refusals (PatchBits' W_SRC and the hook's B_SRC, microseconds) do
not explain; unmeasured). At 2.56 of that, Marathon's 640x480 frame copy is ~40 of its 85 ms per
frame at full screen: a RAM-to-VRAM copy engine (a DMA through mac_sdram's second port with the
SONIC's coherency handshake, the extension's hook feeding it the RAM-source CopyBits) would
roughly double the full-screen frame rate. Decision pending.

### 2026-11-16: the copy from RAM (ram-copy, M6-ramcopy-R6)

Steve: "RAM-to-VRAM copy". The one copy the blitter could not take is a game's frame - CopyBits
from an offscreen buffer (the 280 "source not the screen" refusals of a Speedometer run, Marathon's
640x480 a frame, QDBench's GWorld row ~16-20 ms for 400x300). The design reuses what exists:

- **`rtg_blitter.vhd` CMD 4 "copy from RAM"**: the source is `RSRC` ($28/$2A, a 32-bit Macintosh
  byte address; the high word reads back = the capability), `SSTRIDE` apart a line, WIDTH bytes,
  HEIGHT lines, the destination, the ROP and the plane mask as in a copy. The engine's source
  read states are replaced for the command by `E_RL_WAIT`/`E_RL_TAKE`: the row's lines arrive one
  16-byte line at a time over a toggle handshake (`rl_data_i` held, `rl_req_i`, `rl_ack_o`), a
  word a clock into the line buffer (`lword`: byte b of the SDRAM line at bits 127 - 8b, the board
  memory's word order with the even byte in bits 7:0), the words before RSRC's byte skipped in a
  row's first line, as many words as the row needs taken; then the line buffer, the parity
  (`misal`/`d1` from RSRC's bit 0), the staging, the ROP, the mask and the write bursts as in a
  copy. `rline` (32 bits) steps by SSTRIDE per row. The CMD write took only values with a set low
  bit pair - CMD 4 fell through that until the bench said so.
- **`mac_ramblit.vhd`** (new, bus clock): watches the blitter's register writes (the same decode),
  starts with CMD 4, and for every row reads the SDRAM lines the row's bytes lie in - the bank
  map `f_map` as the SONIC's (`djmemc_bases`), the SDRAM's DMA port with `dm_line` = a 16-byte
  line - each behind the island's coherency handshake (`dc_*`: the data cache pushes the line if
  dirty, the store queue drains); the NEXT line's handshake runs while this line's SDRAM read is
  pending, and a line is offered to the engine while the following one is read. A line outside
  the RAM reads as zeros. Both sides compute a row's lines from RSRC + y * SSTRIDE and WIDTH.
- **`main.vhd`**: the reader, and the SONIC's two ports shared through arbiters - the SDRAM DMA
  port (`dm_line_o` new, '1' for the reader) and the island's coherency handshake - one client at
  a time, alternating when both ask. **`sdram_ctrl.v` `dmRD`**: the DMA port's own copy of the
  line, taken as `dmAck` toggles - `fpRD` is shared with the 68040 port and its next read slot
  (a VBL handler's fetches during a 10 ms frame copy) can overwrite it within a few bus clocks of
  the ack, while the reader (and, a longword at a time, the SONIC) is still sampling;
  `mac_sdram.vhd dm_data_o` -> `mega65.vhd main_dm_rdata` -> main's `dm_rdata_i`.
- **Bench** `tb_blitter.vhd`: the reader next to the blitter, a 64 KB RAM image, the DMA port
  (a line after 2..9 clocks) and the island (1..5 clocks) modelled, `ramcopy` builds the byte
  model from the RAM and checks that every line of every row got exactly one handshake: ten
  cases (aligned, odd/even starts, inside one line, across lines, one byte at a line's end,
  exactly one line a row, a 640-byte stride with an odd width, the source bottom-up, XOR with odd
  both, width 0, height 0) pass. Throughput in the bench ~0.5 us a line with its random waits.
- **Extension version 9**: `hwRam` = the read-back AND 32-bit addressing (MMU32Bit $CB2) AND no
  virtual memory (Gestalt 'vm  '), since the engine takes the logical address as physical. The
  `_BitBlt` hook takes a copy whose source is not the screen when it is a PixMap in the RAM
  (baseAddr .. baseAddr + rows * rowBytes below `ramTop`) of the destination's depth (pixelSize
  and the source shift) and, at 8 bit and below, of the destination's colour table (`ctSeed` -
  the ROM maps colours otherwise), not at 4 bit (the shadow): `BltRamCopy` top-down (RAM and
  VRAM never overlap), with the ROP; `rcCopies`, `rcWhy` (not RAM, depth, colour table, 4 bit),
  the monitor's line, PatCheck's "GWorld copy" (fifteen alignments of a cross/black/gray GWorld
  against the ROM, the blitter's count), QDBench's GWorld row then shows the gain. Committed
  94a2552 (+ the dmRD fix); the elaboration check and the build M6-ramcopy-R6 follow.

**The build (2026-11-16, 00:00):** the first M6-ramcopy build FAILED timing, WNS -5.5 - the line
handshake's crossing (rl_data/rl_req main_clk -> hr_clk, rl_ack back) was unconstrained and got a
0.044 ns requirement; CORE.xdc gives it the blitter's datapath-only bounds (20 ns the data, 10 ns
the toggles). Also -1.07 ns on the line buffer's write path from the HyperRAM's data once its
input had become a mux: the BRAM's write port now sits behind a register stage (`bw_*`), the word
lands a clock later (the staging reads two clocks later at the earliest). Second build +0.095,
the firmware patched in, loaded 00:10. **On the board at 256 colours: PatCheck "GWorld copy: 15
copies ok, 15 on the blitter"** (at 16 colours 0 on the blitter, as designed: the shadow); every
other line ok. **QDBench "CopyBits 400x300 from a GWorld": 10638 -> 6250 us (1.7x)** = 19 MB/s,
~0.8 us a 16-byte line, of which the SDRAM read is about half: the reader issues the next line's
read only after the current line's hand-over (S_RDW -> S_OFFER -> S_RD), so the SDRAM idles
during the offer's two-way synchroniser. Next: a two-line buffer in the reader so the reads run
back to back (the fetch and the offer as two machines). QDBench at 8 bit otherwise as before
(EraseRect 2.5x, CopyBits 4.5x, text 1.8-2.2x, srcOr 5.4x). Side note: QDBench's 4-bit text rows
on this core came out 1 char 184 us (1.7x), 43 chars 1345 (1.1x) against 249 / 2227 on 2026-11-15
22:10 with no change in that path - the mouse pointer over the bench's text area in the earlier
run (the ROM's cursor hiding and restoring at 4 bit) is the suspect; keep the pointer out of
QDBench's window.

Speedometer 4.02's colour run on M6-ramcopy-R6 with version 9 (00:40, every depth, no crash - the
depth switches that broke fpu4 pass): 1 bit 0.566, 2 bit 0.515, 4 bit 0.732, **8 bit 1.199, 16 bit
1.354** (1.197 on 2026-11-15: the only row the copy from RAM reaches - Speedometer blits prepared
images from offscreen pixmaps, and 16-bit ones have no colour table to match), average 0.873. The
8-bit row did not move: its images were probably refused on the ctSeed rule (the monitor's
"colour table" counter after a run says); identical tables under different seeds would need a
compare of the tables (or of their seeds' sources) to pass.

**Marathon on M6-ramcopy-R6 (00:50): no gain** - 9.2 / 11.5 fps full screen (low resolution, every
other line) against 11.8 before. The monitor after the session: "copies from RAM on the blitter:
475, refused 0 0 2 211 (not RAM, depth, colour table, 4 bit)" - the 475 are PatCheck's, QDBench's and
Speedometer's, the 211 the 4-bit runs; thousands of game frames left neither the copies nor the
refusals moving. **Marathon does not call CopyBits for its frame: it writes the screen with its own
copy loop** (Bungie's "Draw Every Other Line" is that loop's option; the greyed "Hardware
Acceleration" is the Quadra 630 family's Valkyrie pixel doubling). No QuickDraw-level acceleration
reaches it; its frame rate is its renderer's on a Quadra-800-class 68040, and the CPU's VRAM write
path (a move.l loop, ~9 ms for 307 KB at 4-6 clocks a store) is a small part of its 85 ms. The copy
from RAM pays where CopyBits is used (Speedometer 16 bit 1.197 -> 1.354).

**M6-ramcopy2-R6 (the reader's four-line FIFO, +0.249, loaded 00:50): PatCheck GWorld 15/15, QDBench's
GWorld row 6250 -> 5747 us (1.8x)** - 8 %, so the hand-over was not the wait. At ~0.75 us a 16-byte
line the pace is set by the two transactions a line that run in parallel: the SDRAM read (the
controller's slot cycle is 16 sysclk = 141 ns per `c_7m` period, a line is two consecutive fp/dm
slots, plus the request's and the answer's trips through the arbiter and the front end: ~0.45 us)
and the island's coherency handshake for the next line (the arbiter, the bus/CPU clock crossings,
the cache lookup and the queue drain: ~0.5 us). The way out of the second: the extension pushes the
data cache ONCE before the copy (`cpusha dc`, supervisor mode, pushes and invalidates the 4 KB L1;
the L2 refills it) and sets a new register bit (RCTRL $2C bit 0, reading back = the capability), the
reader then handshakes the first line only (the queue drain) and streams the rest: ~0.45 us a line,
the row ~3.5 ms, ~3x the ROM. Nothing but the benchmarks and Speedometer use the copy
from RAM yet (Marathon copies by itself).

**M6-ramcopy3-R6 (RCTRL, the one-time push; +0.249 on the ramcopy2 REF, loaded 01:40; the
version-9 INIT of 00:58 sets the bit; loaded 2026-11-16 ~22:10, the evening after the build): PatCheck GWorld 15/15, QDBench's GWorld row 5747 -> 4405 us
(2.4x the ROM; every other row unchanged).** 0.59 us a line against the 0.77 before: the per-line
handshake was ~0.2 us of the pace, not the ~0.3 the 3x estimate assumed - what is left is the
SDRAM's two slots a line plus the request's and the answer's trips (the dm port's read is the
floor, ~0.45 us, and the reader's FIFO cannot hide the first line of a row). The next step
beyond this is a wider read (two lines a request) or the controller's burst, a bigger change in
`sdram_ctrl.v`; not planned while nothing but CopyBits-from-GWorld applications use it.
M6-ramcopy3-R6 = the REF.

**The monitor (QDAccel) redrawn (2026-11-16 evening):** it flickered - the whole window erased and
redrawn once a second on the screen - and its longest lines ran off the right edge, the last one
into the key prompt. Now it draws into an offscreen GWorld at the screen's depth and copies it over
in one CopyBits (the copy from RAM, on the blitter since M6-ramcopy; without a GWorld it draws
directly), the window is 624 x 436 at (8, 42) (fits 640x480; Monaco 9 = 104 columns), the 4-bit
counters have their own line, the old-port and copy-from-RAM lines are shorter and the prompt sits
below everything; the back buffer comes from temporary memory (the application heap is too small for 272 KB). Board-confirmed from the 22:29 ISO: no flicker, the monitor's own refreshes count as copies from RAM, "one cache push a copy" on the screen.

### 2026-11-16 (evening): the shadow pass (dst2) - one command a glyph at 4 bit

Steve: finish 8 and 4 bit before the network. The 4-bit text was correct on the nibble template
(M6-nibtpl, TextCheck 17/17) but slower than the ROM - 47 us a glyph against its 31 - because each
glyph took two commands: the nibble template on the packed screen and a byte template on the
expander's 8-bit shadow (mac_vexp.vhd fills the shadow from the CPU's writes only, so a blitter
write must fill it itself). The fix named that night: the blitter writes the shadow in the same
command.

**rtg_blitter.vhd, the shadow pass:** a nibble template with TCTRL bit 7 set does every line
twice - first the packed nibbles as before, then, from the line buffer it already holds, a BYTE
template to DST2 ($2E/$30; DSTRIDE2 $32 apart a line): a byte a pixel, the high nibble of PAT
(BGPAT) as the value (= the palette index the expander would have written), the same template
bits, JAM2, inversion, ROP and plane mask, as many bytes as the packed line has pixels (two a byte
less ODDS/ODDE). Inside: `pass2` runs E_LINE a second time with `dline2`/`v_npix` and goes
straight to E_TPRE (no source read), the staging's byte branch takes `spat`/`sbg` and pixel 0
for both lanes, the old block is read for the pass only with a ROP or a plane mask (`rmw2`),
E_NEXT clears the pass and steps `dline2`. TCTRL reads back 8 bits now (bit 7 = the capability;
M6-nibtpl reads it as 0). tb_blitter: TCTRL bit 7, nine shadow-pass cases (every nibble case
with a shadow, odd shadow bytes, JAM2, XOR, a negative shadow stride) and a nibble template
without the pass after one with it - all ok on the first run.

**Extension version 10:** `hwDst2` (`BltHasDst2`), `BltTemplateX` takes dst2/dstride2, PatchText's
4-bit path sends ONE command with `BLT_TCTRL_DST2` and the shadow's address and pitch on such a
core (the second command stays for M6-nibtpl); `acc.nibText` starts as `hwDst2` (4-bit text ON
on a core with the pass, OFF with two commands a glyph). The monitor says "one command a glyph" /
"two commands a glyph (no shadow pass)". Tools ISO 22:36. Build M6-dst2-R6 on the ramcopy3 REF
started 22:37 (elab check first), restarted 22:48 with the 800x600 menu: +0.060 ns at 23:11, 23 minutes, saved with the firmware patched in, not loaded. To measure: TextCheck at 16 colours (17/17 again), QDBench's
text rows at depth 4 against the ROM (the two-command core: 0.7x..0.9x).

**The menu at 800x600 (2026-11-16 evening):** Steve: z486's help menu scales so much cleaner. The
renderer (vga_osm.vhd) is the same in both cores; MegaMac asked it for 63 % at 800x600 (10-pixel
cells for the 8x8 font: every fourth row and column doubled, the strokes uneven and soft), z486 only
ever for 50 % (the font 1:1) or 100 % (doubled), after its 75 % had looked the same way. Now
800x600 gets 50 % as 640x480 does (`mega65.vhd` `qnice_osm_cfg_scaling_o`); 1024x768 and 1080p
keep the full size. In the M6-dst2-R6 build (restarted 22:48 with it; the elab check of dst2 was
OK before). Board-confirmed 23:20 on M6-dst2-R6: Steve, "help text is way better".

**Speedometer's 8-bit images, closed (2026-11-16 evening):** the open question since ramcopy - why
Speedometer's 8-bit row did not move with the copy from RAM (the 16-bit row did). The monitor
after its colour test at 256 colours: StdText 16416 calls, 15370 refused as "screen" (a RAM port);
StdBits 643, 433 "not the screen"; BitBlt 6117, 463 refused "dst". The test draws into an
OFFSCREEN port and copies the result over; the drawing is the ROM's on the 68040 whatever the
extension does (the blitter writes the VRAM only), and the copies to the screen already go through
the engine (the copies-from-RAM count runs, one refusal for a colour table). Nothing left to take
at 8 bit short of a RAM-destination engine, which would not beat the CPU at QuickDraw's own
drawing. Not pursued.

**Baseline for dst2 (QDBench at depth 4, extension version 10 on M6-ramcopy3-R6 = two commands a
glyph, 2026-11-16 evening):** DrawText Chicago 12: 1 char 494 -> 204 us (2.4x), 5 chars 624 -> 317
(1.9x), 10 chars 782 -> 643 (1.2x), 43 chars 1818 -> 1650 (1.1x); 43 chars Geneva 9 1414 -> 1579
(0.8x). ~34 us a glyph on the blitter against the ROM's ~32 (the ROM's 4-bit text is slower than its
8-bit: 494 vs 318 for one character). Fills 5.3x..7.1x, CopyBits 4.5x, InvertRect 4.8x, patXor 4.1x,
the GWorld copy 1.0x (refused at 4 bit by design). The pass should halve the glyph cost.

**M6-dst2-R6 on the board (23:20):** TextCheck at depth 4: all 17 cases match the ROM with the pass
(the monitor: "one command a glyph"). QDBench's text rows, though, came out SLOWER than the
baseline an hour before: 1 char 204 -> 240 us, 5 chars 317 -> 648, 43 chars 1650 -> 2109, Geneva 9
1579 -> 2074 - and so did the ROM column (494 -> 561, 1818 -> 1879: nothing of the ROM's changed)
and every small blitter row (EraseRect 60x16 236 -> 279, InvertRect 60x16 202 -> 232, no change
on those paths); the 5-char row is out of line with its neighbours (a glyph cache reset during it,
after TextCheck's fonts filled the cache: resets 4). So the run, not the pass, is suspect. QDBench
now measures the question itself: at depth 4 on a core with the pass a THIRD column, the same
rows with `acc.hwDst2` cleared (two commands a glyph), in the same run; and every case runs once
untimed first (the cache's first render is not the call's cost). Tools ISO 23:21.

**The pass measured (QDBench at depth 4 on M6-dst2-R6, the 23:21 ISO, 23:30): board-confirmed, the
pass wins at every length.** ROM / one command (the pass) / two commands: 1 char Chicago 12 314 / 186
/ 201 us, 5 chars 424 / 252 / 308, 10 chars 574 / 342 / 445, 43 chars 1592 / 970 / 1408, 43 chars
Geneva 9 1201 / 951 / 1335: 1.6x the ROM (Geneva 9 1.2x; two commands were 1.1x / 0.9x). A glyph
costs ~19 us on the blitter against ~29 with two commands and ~30 for the ROM - the halving
predicted. 4-bit text stays ON by default on a core with the pass. The run itself was faster than
the 23:20 one everywhere, the ROM rows included (1 char 561 -> 314): the untimed warm-up call and
the run-to-run variance; the A/B inside one run is the proof. Fills 5.6x..7.7x, CopyBits 4.9x,
InvertRect 5.0x at 16 colours. **M6-dst2-R6 (+0.060) = the REF** (thin; a re-roll on a later
change is fine). The 4-bit work is complete: fills, copies, dithers, inverts, ROPs and text on the
blitter at 16 colours; open at 4 bit only the copy from RAM (refused by design) and the GWorld
copy with it.

### 2026-11-16/17: the EtherTalk open fails again - a slow load-CAM (sonic-dmalat)

Steve: the SONIC still "bugs out" on some boots (the LocalTalk alert); M5-sonic10's fix of the
loopback self-test's clock crossing held for a dozen boots on 2026-11-07, so this is a second
cause. **The capture** (23:30-23:40): the trace's include filter on the SONIC's register page
(`f50F0A000FFFFE000`, survives a Mac reset), a loop script (`scratchpad/sonicloop.sh`: the
firmware's `r` reset, 90 s, a `t` dump, the CR from the status words: `scr` with RXEN and
without RST = a good open; `~/megamac-builds/sonicloop/`), stopped by hand when Steve saw the
alert on boot 5 (boots 2..4 good): `isr=1080 scr=00A4` (LCD + TC pending, the chip reset with
RXDIS), the whole open in the ring (the previous boot's tail before it; the reset does not clear
the ring). The driver = the "Apple Built-In Ethernet" extension's resource `en51` ("Apple
Macintosh Sonic 32 Ethernet Driver v1.2.3", pulled out of the disk image copy on the Desktop with
hfsutils, split with a resource-map parser; loaded at ~$122A00 on that boot, the trace's PC a few
instructions behind the access). The open in the ring: IMR, CR, DCR, DCR2, SR, RCR, CTDA, UTDA,
URRA, RRP, RSA, REA, RWP, ISR, the watchdog, CR; a RRRA command waited out in THREE polls; CRDA,
URDA, CR, the watchdog, ISR, CR, IMR, CE read twice, CDP, CDC, the LCAM command - and **139 polls
of CR** before the driver's interrupt handler ran (the LCD interrupt: the load done at last);
then RCR (the first loopback mode), ONE transmit, ~2 ticks, and the close (reset, IMR 0, CE 0) =
the self-test's first frame got no echo in 50 ms. The driver's command wait (`$123EEE`: write the
bit to CR, poll CR until it clears) is unbounded - no count, no timeout - so the 139 polls ARE the
load's duration, ~100 us against the usual few, and the self-test's transmit and receive DMA
were as slow. Refuted on the way: a stalled coherency handshake while the CPU polls an I/O
register in a tight loop (`move16_asm/poll.s` under `tb_dmastress` with the DMA storm: the
longest wait 38 bus clocks with interrupts, 16 without); the register write path (the model
takes the low half of a longword write, address bit 1); the arbiters' reset (a handshake one
transaction out of phase heals after one round). Two mechanisms left: every DMA access ~30x
slow for that boot (the shared path: the arbiters, mac_sdram's DMA port, the SDRAM slots), or a
CDC of 31 - the model would read 125 junk fields (the same ~100 us) and overwrite the station's
CAM entry with junk (no echo). **sonic-dmalat:** five counters in the model, out through main
and mega65 into the trace's status words 32..36 (`mac_trace.vhd`: 37 words, a 6-bit index),
printed by the serial dump's new third line (`_TR_STATUS3`): `dmn=` DMA accesses since the
reset, `dcx=`/`dmx=` the longest coherency / SDRAM wait in bus clocks, `lcd=` the last
load-CAM's duration (clocks / 16), `lcc=` its CDC. A failed boot then says which. Build
M6-dmalat-R6 on the dst2 REF.

**The cause (2026-11-17 morning, sonic-stale):** found while the instrumentation built. Two
more facts from the ring: the driver's CR write just before the CAM setup is the receiver enable
(the helper at `$123E9E` waits for RXDIS to clear), and the model's engine takes a load-CAM only
from ES_IDLE, behind a receive in progress. And the model's MAC side commits EVERY frame from the
wire into its ring (8 slots of 2 KB) whatever the receiver's state - RXDIS, RST - dropping only
when the ring is full, while the real chip receives nothing with the receiver disabled. So a boot
(the chip reset for a minute, the LAN's broadcasts at a few a second) begins with the ring full
of stale frames; at the driver's RXEN the engine starts delivering them: the load-CAM waits
behind the first one (the 139 polls - the polls and the DMA accesses interleave one to one, the
island holds the CPU's bus access while a coherency request is open, so RRRA's 4 accesses were 3
polls and the ~140 accesses of a frame's delivery 139), and the self-test's loopback copy needs a
free slot of the same ring, which it does not get while the backlog drains and new broadcasts
arrive: the test frame is lost, no echo, "LocalTalk will be used". The odds follow the LAN's
traffic and the boot's length (Special > Restart is short; a cold boot long), which is why
November 7's dozen warm restarts passed. Fix: the MAC side drops a frame that ends while RXEN is
clear (`rxen_m`, RXEN synchronised into the MAC's clock), and a chip reset (CR RST) empties the
ring from the engine's side (`r_tail <= r_head`). tb_sonic: a frame injected before RXEN leaves
no trace after it, the live frame is the first delivered.
**M6-stale-R6** (the fix + the counters, incremental on the dst2 REF, next to two other Vivado runs
on the Mac): +0.005 ns at 09:23 (met, the thinnest yet; a re-roll on the next change), saved with
the firmware patched in, not loaded. The proof: 20 reset rounds of the loop without the alert
(the old rate one in five), the counters' line (`lcd=` short, `dmn=` small after a boot).

### 2026-11-17 (evening): the November 7 mode found - wire frames in loopback (sonic-lbwire)

M6-stale-R6 on the board: boot 0 (a fresh FPGA, the ring empty) and boot 2 of the loop FAILED
in the OTHER mode: the counters say a fast open (74 DMA accesses, the load-CAM in 80 clocks with
one entry, waits of 60 and 18 clocks at most), one frame sent, the echo delivered, the driver
closing within a dozen register accesses of the echo's interrupt - a rejected echo, not a
timeout; and the received-frame counter up by 32 for that one echo while 74 DMA accesses carry no
32 deliveries. (Boot 1 between them opened fine; a failed start switches Open Transport's
AppleTalk to "Printer Port" persistently, so the next boot does not try - the loop reports an
unopened chip apart from a failure, and EtherTalk must be re-selected by hand after each.) The
RAM dump after the failure holds nothing of the driver (its block recycled; the version string
absent from 1.19 MB). tb_sonic with the board's sequence - a session, the Macintosh's reset
(the MAC side keeps its clock), the driver's open with the loopback test - passes once the case
reopens as the driver does (DCR, the CAM again: the engine's reset had cleared CE, so the first
version of the case filtered its own echo out); the model's MAC side now resets with the
Macintosh's reset too (sonic-stale2, rst_m: t_ack with t_req, w_head with r_tail). **SONIC Test
grew the driver's self-test repeated 50 times** (reset, registers, CAM, RRA, RXEN, a loopback
frame of 83 or 120 bytes, the echo compared byte for byte): 50 of 50 ok, no timeout - the data
path is sound. **The answer was in its Run 2: buffer X held a 558-byte LAN broadcast (from
04:42:..), received while the chip was in MAC loopback, the loopback frame itself in Z.** A real
DP83932 in a loopback mode hears only its own transmitter; the model kept receiving the wire.
The ROM driver's self-test (three loopback frames to itself, 50 ms each, broadcasts accepted as
AppleTalk needs) takes what arrives for its echo: on a LAN with a few broadcasts a second a stray
frame lands in that window on every other boot - and a burst of 32 frames too big for the test's
small buffer is boot 2's counter (each refused as RBAE, counted, no DMA; the echo then without a
buffer). November 7's "the echo came back WRONG" was this, next to the clock-crossing race fixed
then. **Fix (`sonic-lbwire`):** wire frames are dropped at the MAC side while RCR LB1/LB0 is set
(`lb_m`, synchronised). tb_sonic: a wire broadcast injected in loopback mode raises nothing, the
echo is the only frame counted. Build M6-lbwire-R6 on the stale REF (the fixes stale, stale2 and
lbwire, the counters).
**M6-lbwire-R6** (stale + stale2 + lbwire + the counters, incremental on the stale REF): +0.151 ns at
23:30, saved with the firmware patched in, not loaded. The proof: 20 reset rounds without the alert
(tonight's rate on M6-stale-R6 was about one in two), AppleTalk on Ethernet first.

### 2026-11-19: M6-lbwire-R6 on the board - the open still fails; the chip is cleared, the driver's own path is next

M6-lbwire-R6 loaded (Steve: "Yes, load and loop"). **Boot 0, right after the JTAG load, failed the
open** - the purest case so far: a fresh FPGA, the MAC side's ring empty, no wire frame possible in a
loopback mode any more, `eth=0101` (one frame sent, one delivered), `dmn=004A` (the same 74 DMA
accesses as the M6-stale-R6 failure: the LCAM, the RRA, the whole frame out and the whole echo in),
`scr=00A4 isr=1080`, and the driver closed the chip. Boot 1 of the loop then found AppleTalk on the
Printer Port (the loop stops there by design: a failed start switches Open Transport over). So the
stale frames and the wire in loopback were real model errors, but not THE cause.

**The driver's self-test, read from the code** (`en51` with capstone, linear sweep; on boot 2 of the
previous run the resource sat 0x1D0 higher than on the first boot analysed, the trace's PC a few
instructions behind the access): `$124752` builds an EAttachPH (csCode $F7) for type $809B with the
DEFAULT handler, posts an async ERead ($FA) into a 270-byte buffer in its own stack frame
(a6-$10E), writes ONE 97-byte frame to itself ($F9: a WDS with a single fragment at a6-$21C, the
14-byte header and 83 data bytes copied from $122A27), then polls the read's ioResult (a6-$25A)
until it leaves 1, with a 4-tick (66 ms) limit on Ticks; on completion EDetachPH ($F8) and the 83
data bytes compared (`$12470E`); on the limit ERdCancel ($FB) + EDetachPH and fail. Three modes
in turn ($200, $400, $600; `$122EF4`), the first failure ends the open. The IMR the open sets is
$66F1 = exactly the bits its dispatcher (`$123EA0`) handles, so no enabled bit can stick (LCD is
never cleared and never enabled); the chip's watchdog is a $02FAF080 periodic timer re-armed by
the handler (`$12415E`), which is what the TC in the final ISR of a failed boot is - not the
test's timeout. **The failure routine `$123A50` tears the driver down**: the Close (`$124502`:
RXDIS, RST, IMR 0, CE 0), `_SIntRemove`, `_DisposPtr` of its own globals, dCtlStorage cleared.
The ring of the failed open (boot 2, re-read with the code): the init, the LCAM waited out in 5
CR polls, the SR read for the version string, RCR (the first mode), TXP, the dispatcher entered
with PKTRX already set, the RX handler (the descriptor read, the URDA read, the upcall, the
watchdog re-armed, TC cleared), the TXDN handler, the dispatcher's last ISR read, the close - and
NOTHING distinguishes a rejected echo (compare failed at once) from a read that never completed
(66 ms, then the cancel): neither touches a register, and the ring has no time.

**SONIC Test, two new phases.** `sonic-drv`: 50 rounds with the driver's exact frame - 97 bytes as
one fragment in a STACK buffer at 0 mod 4 (even rounds) and 2 mod 4 (odd), fresh data every round,
no CPUSHA before the chip reads it nor before the CPU reads the echo (the driver flushes nothing;
the old rounds flushed before every transmit and compare and so never tested the driver's data
path); a mismatch is re-checked after a CPUSHA (a stale L1 line vs wrong memory). **On the board:
50 ok, 0 wrong, 0 stale, 0 timeout.** The chip, its DMA and the island's coherency handle the
driver's frame; the data path is cleared. `sonic-open`: 50 x `_Open`/`_Close` of .ENET itself, the
stack shifted by 2 on odd rounds, each open timed with `_Microseconds` - all 50 failed with -23 in
1..2 ms, both shifts: that is the torn-down driver after the failed boot (no self-test ran), not a
reproduction. The phase is meaningful only after a GOOD boot with AppleTalk then switched off
(Chooser) or to the Printer Port, so that .ENET is closed but alive; it runs only while the chip
reads RST (the driver closed). The trace's filter had been lost by then (the dump held VIA1
polls and low-memory writes): verify a filter with a dump before counting on it.

**What the next failed open must show: the register VALUES and the TIME.** Two gaps in the trace:
(1) the island splits a longword into two 16-bit cycles and the I/O slice answers the second within
the 4 clocks the trace spends writing the first's entry, so every longword register access left
ONE entry, the high half (the SONIC's reads 0 and ignores writes) - the ring never held the ISR
the dispatcher read, the CR commands, the RCR modes; (2) the entry's low byte was the fp access
counter's, random between entries microseconds apart. `trace-pair`: a cycle that completes while an
entry is being written waits in a one-entry slot (the older one is written first; a third within
those clocks would replace it - a 16-bit I/O cycle takes longer than that); `trace-ms`: the byte
is a free-running millisecond counter's (28375 core clocks). Firmware and `tracedump.py` unchanged
(the byte prints as before). A rejected echo = the close 0..1 ms after the echo's handling; the
ERead never completed = ~66 ms. Elaboration OK; **build M6-trace-R6** on the lbwire REF. Then: load,
the filter, boots with Ethernet selected until a failure (one in two), the ring of that open.
**M6-trace-R6** (trace-pair + trace-ms, incremental on the lbwire REF): +0.006 ns at 22:31 (met,
thin), saved with the firmware patched in, not loaded. `CORE/tools/sonicring.py` decodes the new ring.

### 2026-11-19 (night): the failed open with values and times - a rejected echo, and everything an app can do is clean

M6-trace-R6 loaded; its boot 0 failed too (the third cold boot in a row), the filter armed after it
(verified: the ring's write pointer stays put while the Finder idles). After Steve re-selected
Ethernet the ring shows the driver's warm re-open: all three loopback modes passed and EtherTalk ran
until the loop's reset - so a failed boot's torn-down driver does come back through the control
panel, and the 50 `_Open` calls of SONIC Test had failed on the empty DCE, not on a bad call. **Round
1 of the loop failed, and `sonicloop5/boot1-mid.txt` is the first ring of a failed open with values
and the ms byte** (`sonicring.py`): the ROM's probe at reset, the driver's init (DCR $8023, RCR
$E000, the descriptors, RRRA in 3 polls, the watchdog, CR $0028, IMR $66F1, CDP/CDC, the LCAM in 4
polls), the SR read for the version string, RCR $0200 (the first mode), TXP; the dispatcher's first
ISR read is $1600 (TXDN and PKTRX together), the RX handler (PKTRX cleared, URDA read, the watchdog
re-armed, TC cleared), the TXDN handler, the dispatcher's last reads, the close (RXDIS, HTX, RST,
IMR 0, CE 0) - **all between ms 39 and 3A: the self-test and its verdict inside one millisecond.**
The ERead completed and the 83-byte compare failed; the 4-tick timeout never ran. (The loop's ram
dump of a torn-down driver is pointless; killed.)

So the chip's bytes are right (sonic-drv) and the driver rejects what it gets back. The software
path between the two buffers it compares, each piece run on the board by SONIC Test, each clean:
**sonic-copy** - the driver's own copy of the echo into the ERead buffer (`$12399C` the header as
three move.l + a move.w, `$1239C6` the data: two byte moves align the SOURCE, then move.l runs, so
with the frame at a6 = 0 mod 4 every store is a misaligned longword and every fourth crosses a line):
50 rounds, 0 wrong at either alignment. **sonic-bm** - the driver fills its data by `_BlockMove`
from the resource (`$124818`), which on a 68040 takes MOVE16 when source and destination agree mod
16 (where the resource landed that boot, a per-boot dice): frames built by BlockMove and by
BlockMoveData from a source 0..15 bytes off the 16-aligned data, and by raw MOVE16: every echo
right. The dead frame itself was looked for in RAM hours later (`ramdump.py`, 64 KB below
CurStackBase $039F6C70 and below BufPtr $03AC4790: neither holds the header or the driver's text) -
overwritten. **sonic-dead**: SONIC Test's `_Open` phase now scans 32 KB below its own stack pointer
after a failed open that really ran (> 300 us) for the driver's dead frame (the header at a6-$21C)
and shows the read PB's ioResult and ioActCount, the write PB's ioResult, the sent data against the
driver's text and the echo buffer (a6-$100) against the sent data byte by byte. It needs the driver
alive but closed: a good boot, then AppleTalk inactive in the Chooser (if OT keeps .ENET open, a
forced `_Close` is the next step). Everything committed, not pushed.

**2026-11-20, 00:30-01:50 (the hunt for the dead frame):** after Steve's Special > Restart boots (the
open fails on EVERY one of them now - 7 of 7 on the lbwire/trace cores, against one in two before)
the RAM holds nothing of the driver by the time the Finder is up: not the CAM descriptor (matched by
its low words - the driver writes the fields with garbage high halves), not the frame's header, not
the WDS (0061 + a pointer to itself + $A8) nor the read PB ($809B, $010E, a buffer pointer at PB +
$15C) in the system heap $100000-$400000 or in the 850 KB between ApplLimit and BufPtr, and the
driver's code resource is no longer at $122000 where it sat on the earlier boots: a failed self-test
releases the driver, its block and its code before the Finder starts. The other half of the night:
**the firmware's reset (and the FPGA load) and Special > Restart boot differently** - after the
firmware's `r` the extension never touches the chip (the ROM's probe, 22 CR reads and the reset
sequence, then nothing; dmn=0, scr=0094) even with Ethernet selected just before, after Special >
Restart it always tries; the AppleTalk port lives in PRAM / a prefs file and the hard reset loses
or reloads it - to be understood (pramdump.py). Tools left ready: `scratchpad/deadframe.py` (the
block by its CAM descriptor), `bootstack2.py` (watch Ticks for the reset, dump 64 KB below the boot
stack base every 6 s from 18 to 60 s and search), SONIC Test's `sonic-dead` phase (the frame below
the app's own stack after a failed `_Open`; needs a good boot with AppleTalk inactive). Method
rules: ONE serial reader at a time (the watcher's polls collided with a reset round's dump); a
Finder bomb, error 10 (F-line), came after an idle hour with ~10 MB of `ramdump.py` reads on the
running Mac - keep the reads small until that is understood; the bomb's Restart button does
nothing on this core, and after the firmware's reset the Mac showed no disk (the blinking ?) -
tomorrow starts with a JTAG load of M6-trace-R6.

**2026-11-23/24: the failed EtherTalk open, found - sonic-txcfg.** The night began with the board
back from the blinking disk: a JTAG load of M6-trace-R6, the parade watcher (`bootstack3.py`) started
first - and it misfired on the FPGA reload itself (the first readings after the load are the fill
pattern 6DB6DB6D, taken as "the reset"), while my two 64 KB `ramdump.py` reads during the boot
starved the firmware's disk service and the Mac came up with "The System file on this startup disk
may be damaged" (a dump holds the firmware's main loop, and with it the non-engine SCSI commands,
for 16 s; the next boot, untouched, was fine). Rule since: no RAM read before the Finder is up, and
the trace is armed no earlier than ~60 s after a load (an arming 12 s after it was lost: the firmware
was not up). The trace cannot see the frame either (RAM goes through the SDRAM port and the caches,
the ring holds I/O cycles), so **sonic-dmatrace** (ee3f6ac, 44c5072, build M6-dmatrace-R6 at +0.249
from M6-trace-R6): `mac_sonic` exports every completed DMA access (`dma_o`: strobe, write, byte
enables, the Macintosh address, the longword) through main/mega65 into `mac_trace`, which records it
as two entries (flag bit 9, bit 8 = the low half, R/W and the half's byte enables as UDS/LDS) while
status word 19 bit 0 is set - firmware `e`/`E`, kept in `TRC_DMA` and re-applied with the filters
after a reset - regardless of the include filter; the dump prints DRH/DRl/DWH/DWl, `sonicring.py`
pairs them, `sonicframe.py` groups them into runs of consecutive addresses and prints the frame the
chip read and the echo it wrote as hex + ASCII, marking the driver's text and the first differing
byte. tb_sonic checks one record per DMA access with its address, kind and data.

The first armed Special > Restart (`~/megamac-builds/sonicloop6/dma_fail1.txt`, 148 DMA entries =
the 74 accesses of dmn) told it in one dump: the chip read the self-test frame RIGHT (100 bytes at
$194000: header + "Apple Macintosh Sonic 32 Ethernet Driver v1.2.3 ; (c) Apple Computer, Inc.
1990-1995"), and the echo it wrote at $197424 ends "1990-" + four zeros, 97 bytes with the last 4
data bytes replaced - and its receive descriptor says 97. So the loopback copy ran with length 93 =
the frame minus 4, which the model does when TCR.CRCI is set ("the data carries its own FCS"). The
driver never writes the TCR; its high nibble comes from the transmit descriptor's config word, and
the ring shows THAT read going to $197334 instead of the descriptor's $196FEC: `ES_TX_START` set
`f_base` and issued `field_rd(1, ...)` in the SAME clock, so the read used the previous descriptor's
base - after the driver's LCAM the CAM descriptor + 16 = $197330, whose "field 1" is the next word of
the driver's block, the RRA's first buffer pointer, $7424 - and bit 13 of that address is CRCI. The
per-boot dice of 2026-11-07..23 was bit 13 of the driver's receive buffer address: one in two when
the block landed at random, 7 of 7 once the lbwire/trace cores put it at $7424 every boot. The warm
re-open through the control panel passed because its previous descriptor was a receive descriptor,
whose field 1 (the byte count) has bit 13 clear. Every other `f_base` site either changes state
before its first read or re-assigns the same value (the RX status write). The fix: `ES_TX_F0`, the
config word's read one clock after the base (be90a68). tb_sonic got the case - an LCAM right before a
loopback frame with a bit-13 word behind the CAM descriptor, the next RDA descriptor linked behind
the last one as the driver does (a new CRDA while the chip sits in its end-of-list state is NOT the
protocol: it re-reads the old last link): red on the old model (byte count 70 = 66 + 4, CRCI set),
green with the fix. Also seen in the warm dump: EtherTalk up, the live LAN's broadcasts streaming
through the ring (560-byte frames: a 554-byte UDP broadcast, padded). **Build M6-txcfg-R6** from
M6-dmatrace-R6: +0.249 (the reference's placement kept), saved with its firmware checkpoint at 01:15;
**board-confirmed 2026-12-04:** loaded by JTAG (Steve's own `~/mega65-jtag-rs/target/release/m65rs`,
the Studio volume was not mounted), the register filter and the DMA entries armed 60 s after the load,
and the very first boot - a hard boot, the kind that failed 7 of 7 times on the three cores before -
came up with EtherTalk: scr=0028 (RXEN|ST), 29 frames sent and 77 received by the time the Finder
was up, dmn=B209 from the LAN's broadcasts (the open itself long pushed out of the ring by them).
A second Special > Restart passed too (no X on the network extension, scr=0028, 58 sent / 93 received).
The failed open of 2026-11-07..23 is closed; M6-txcfg-R6 = the REF.

**2026-12-04: Disk Copy 6.3.3's "error of type 1" - Disk Copy's own bug on a raw image, not the
core.** Caught with the firmware's exact single-shot watch on the system error code (`tracewait.py`:
`a`, `E`, then `g00100AF00001` - the masked `G` watch hits at once on the ROM's routine clearing of
$AF0; the ring unfiltered, the DMA entries off). The frozen ring (`~/megamac-builds/diskcopy/
hit1.txt`) ends with the SCSI driver fetching the launch, the Process Manager's switch into the new
process (StkLowPt/ApplZone/TheZone at $110..$11E), one stack write by system-heap code at $275F22,
then the ROM's exception handler pushing registers at $039F3F22 and the system error path writing 1
three times; no bus timeout counted (`be=0`), so an MMU access error. The 68040's format-7 frame
sat right above the handler's pushes (`ramdump` 039F3E00: SR 2001, PC 4080DBD4, FA 672E71F4, SSW
0525 = an ATC fault on a supervisor byte read), and the saved A0 next to the trap word $A023 says
DisposeHandle(672E7200). The caller ($27A9CA, return $27A9CC) is Disk Copy's resident image driver
in the system heap (its code pushes the tags hdi1..hdi6, bcem/bcm#; strings "Image file DISK01.IMG
on volume Apps"), compiled C: the image-open function at $27A63E switches on the kind (DART, DC42,
hdcm, D:\>, NDIF, NDF#, raw), zeroes its error word at entry but NOT the handle local -$14(a6), sets
that local only in the DC42 branch after its allocation, and every early error jumps to an epilogue
that disposes it - an uninitialized handle. The first call ($2777A6, the header/checksum step)
returned the error, and the error word on the stack is DD8D = -8819, Disk Copy's "image damaged".
So the two symptoms of 2026-11-07 are one: -8819 with or without the INIT, and with the INIT the
stack slot happens to hold garbage ("g.r\0") instead of something DisposeHandle survives. The images:
Steve's `DISK01..03.IMG` of "MacOS 7.5.5 Update (3.5)" (winworldpc) are RAW 1,474,560-byte floppy
images (HFS "System 7.5.5 Update - 1", no DC42 header, no $0100 magic) - exactly what the core's
Floppy: line mounts, and what Disk Copy 6.3.3 cannot. `CORE/tools/raw2dc42.py` wraps a raw image in a
DC42 header (name, sizes, the rotate-right checksum, encoding 3 / format $22 for 1440K) so Disk Copy
mounts them, all three at once for the installer; the converted set is in `~/Desktop/megamac/755/`
(to be tried on the board). The Disk Copy open item of 2026-11-07 is closed; the earlier guess (the
INIT's stack use in Thread Manager threads) was the right direction for the wrong reason.
Also asked: a Finder eject (drag to the trash) of the floppy still shows it mounted in the help
menu - the known `state_o` unit-2 gap of the floppy line, a core change.
**Board-confirmed 11:43:** with the rebuilt tools ISO (the first copy to the card was 800 KB short -
the Finder's "unreadable disk ... Macintosh 1.2 MB" was the CD line's 632 blocks, found through the
drive queue: `.AppleCD` drive 4 at 2528 blocks, the floppy drive 10 at 2880 as it should be), the SD
Card Tool's copy of DISK01.IMG opens in Disk Copy 6.3.3 and "System 7.5.5 Update - 1" mounts
(Installer, About, Disk First Aid). Typed as a raw device image (rohd) Disk Copy had answered -39,
end of file: that kind wants a partition map, so a naked floppy has no kind in Disk Copy and the DC42
header on the copy is the way (5013f18). The drive queue / VCB readers of today: `ramdump` $308 and
the element's size words at +12/+14 for qType 1 (the four bytes before it are the drive flags).

**2026-12-04 (afternoon): "<No disk>" on the mount lines, and cue/bin CDs.** Steve's two asks after
the Disk Copy morning. (1) **No disk** (c00cefa, firmware only, patched into M6-txcfg-R6 as
`patched-nodisk.bit` and loaded 12:03): the framework's virtual browser entries (M2M exception 17,
`BROWSE_EXTRA`, Megamiga's partitions) give the CD: and Floppy: browsers a `<No disk>` first entry;
chosen, the Shell hands `PREP_LOAD_IMAGE` an empty handle with `SF_VIRTUAL` set, and that ejects
instead of mounting: `DISK_EJECT` (the CD's sectors 0 = MEDIUM NOT PRESENT for the AppleCD driver's
poll, the engine off, the image free for the shared folder; refused with the known message while the
Mac holds the disc) and `FLOP_EJECT` (the floppy target's sectors 0: the Floppy extension's poll finds
no disk and unmounts; the target stays for the next 0 -> n insertion). The drive-queue reading of the
morning: a disk the Finder calls unreadable is found by its drive number there, not guessed.
(2) **cue/bin** (921d9d2, 6c2a434; build M6-cuebin-R6 from M6-txcfg-R6): z486's cdimage.asm is the
model (1700 lines: cues with audio, WAVE, several files, pregaps, a track table in its CD model); the
Macintosh path has no CD audio, so MegaMac takes the data subset. `mac_scsi.vhd` gets a raw-sector
mode for the CD unit: `u1_raw` (1 MODE1/2352 with the data at 16, 2 MODE2/2352 at 24, 3 MODE2/2336
at 8) and `u1_rbase` (the image's byte of block 0); each 2048-byte block is read as the 4 or 5 ATA
sectors that hold it (its first byte = rbase + block x ssize + offset, computed in three clocks as
shifts: 2352 = 2048 + 256 + 32 + 16), the words before and after its data are taken from the board but
not sent (`S_RD_NEXT`), one ATA command a block (`S_RAW_CALC` between blocks), and the STATUS phase
is shown the moment the last block's data is out while the raw tail still drains - the firmware's
53C96 dialogue reads the phase right after its count (the bench caught the lingering DATA IN first).
The SCSI config words: $E the kind, $10/$11 the base, a 5-bit decode in mega65.vhd (the vector 203
bits through main/mac_io); `u1_sects` carries 4 x the blocks. The firmware: the CD: line goes through
`CD_PREP` in a new code bank 4 (`BANK_CD`, 658 words): the first 16 bytes by `FDH_RDW` - the sync
pattern 00 FF x 10 00 = a raw .bin (MODE2 by byte 15), else text under 32K = a cue (an ISO is 36K at
least), parsed streaming through `f32_fread` with a one-character pushback: `FILE "name" BINARY` (one;
opened by `f32_fopen` on the cue's device = its folder; a second file before the data track, WAVE or
MOTOROLA refused), `TRACK nn MODEx/size` (the first must be data), `INDEX 01 mm:ss:ff` (frames x the
kind's sector size = the base, `mulu32`), the reading stops after the data track. `DISK_PREP` exempts
a raw image from the whole-512-sectors rule (the engine gets the whole ones; the last block's tail may
sit in a partial sector - a Mac CD's last block is rarely read), writes the raw words and the SCSI
count as 4 x size / ssize (`divu32`). tb_scsi: four raw cases (a MODE1 block, two blocks = two ATA
commands, MODE2/2336, a pregap base) against the ATA model's pattern. ROM: 32737/32768 words - the
next text goes to the rodata device. `CORE/tools/iso2bin.py` wraps an ISO as a MODE1/2352 bin + cue
for the board test (`~/Desktop/megamac/cuebin/tools.bin/.cue` = the tools ISO). **Board, 14:15:** the
first try refused `tools.cue` with E_CUE - the parser read the text from byte 16: the header check's
seek back to 0 is a no-op in this FAT32 library (its FILE_SEEK only goes forward), so the first word
was BINARY and TRACK came before any FILE; fixed by replaying the 16 header bytes to the parser
(2c7282f; also the word reader's length moved from R9, which f32_fread overwrites, to R3). With the
patched firmware `tools.cue` mounts: MegaMac_Tools on the desktop out of MODE1/2352 sectors -
the cue parse, the file open in the cue's folder, the raw words and mac_scsi's block reads all
confirmed in one go. M6-cuebin-R6 (+ patched.bit) = the REF.

**2026-12-04 (afternoon, 2): why StuffIt Expander is slow - the instruction fetch path.** Steve: an
unstuff crawls and the disk LED hardly blinks. `pcprof.py` over 20 s of it (23,296 PC samples):
95.7 % in the application's own code at $03932D00-$03938400, 1.6 % ROM, 2.5 % system heap - no
trap or exception overhead; the trace's counters over 50 s: NO uncached RAM reads (`br` unchanged),
2.9 M line fills, 8 M writes, 2.7 M page walks - cached, and not memory-bound. The hot instructions
(capstone on the dumped code, the samples per instruction): loads and pushes of loaded values
(`move.l $4(a2),-(a7)` 405, `movea.l $24(a2),a1` 572, `movea.l $56(a2),a0` 862, `move.l $52(a2),d0`
403), `rts` (247, 153), a byte-shift loop's backward `bne` (1267 of the loop's 1877) and the virtual
call `move.l a3,-(a7) / movea.l (a7),a0 / movea.l (a0),a1 / movea.l $c(a1),a1 / jsr (a1)`. So a
micro-benchmark on the island bench, `move16_asm/pipe.s` (tb_move16.sv takes `+hex=` now; the
setup of move16.s, the code in RAM at $9D00, a warm-up pass, one PERF window a loop, 1024 turns,
CPU clocks a turn): the bare `subq.l / bne` loop **15.0**, `dbra` 15.1, the byte-shift loop (4
instructions) 24.1, four dependent loads + the loop 25.1, `bsr`+`rts` + the loop 35.1, eight
`addq.l` + the loop 35.1, eight `nop` 35.1, eight independent `moveq` 35.1, `subq` + four `nop` +
`bne` 25.1, the virtual call + the loop 60.1. Read: **every instruction costs ~2.5 CPU clocks and a
taken branch ~12.5 on top**, whatever the instruction (a nop = a load = an addq); the flag-to-branch
dependency plays no part (the nops between subq and bne change nothing), and the pipe's branch
options `RAS` (the return stack) and `BTFN` (backward taken, forward not) change NOTHING (RAS=1:
bsr/rts 35.1 -> 35.1), and the `BTB` (the fetch unit's branch target buffer, `AP040_BTB`, not wired
into the island's parameters today) takes exactly 5 clocks off every taken branch and nothing else
(the bare loop 15.0 -> 10.1, bsr/rts 35.1 -> 30.1, the virtual call 60.1 -> 55.1): the earlier
redirect saves 5 of the ~12.5, the fetch after it still costs ~7.5, and the 2.5 a word stays. The pipe itself is not the limit: tb_fdiv_irq's bare core
with its own 4096-line L1 ran 3-instruction loop turns in 6 clocks. In the island the pipe's L1 is
four lines (`L1_AW(2)` in the compat) and instructions come through the IFP (the instruction fast
port into the compat's cache): a redirect costs ~12 clocks until the first word, and sequential code
streams at ~0.8 bytes a clock - 16 bytes a ~20 clocks, which is exactly 2.5 clocks a one-word
instruction. The 68040 at 33 MHz issues most of these in one clock and takes a branch in 2-3: on
this kind of code (calls, returns, short loops: StuffIt, Dhrystone, every Toolbox call) the island
is 3-4 x slower than its clock promises, while Speedometer's array loops (long straight bodies,
memory-bound) hide it. **The M8 item with the biggest payoff is therefore the instruction fetch
path**: a real L1 instruction cache in the CPU clock domain (a word a clock, a 1-2 clock redirect,
coherent through CINV/CPUSHA as Mac OS flushes it: BlockMove flushes the I-cache on the 040, the
Segment Loader's code goes through it) or at least a next-line prefetch and a wider IFP answer.
The ROM-side control in pipe.s (passes 11/12) is meaningless: the bench's ROM region sits behind
the slow 16-bit model. The bench variants: `sed` on `work/rtl` copies, not the sources.

**2026-12-04 (afternoon, 3): Monkey Island's cue - two more lessons.** Steve's redump set (one .bin a
track, track 1 MODE1/2352, 24 audio tracks behind it) mounted as "This disk is unreadable ...
Macintosh 238.4 MB". The image, read on the Mac: the data track is a real Apple hybrid - block 0 a
driver descriptor (`ER`, 488,272 blocks of 512 = the 238.4 MB, the whole disc with its audio), a
partition map (Apple_partition_map at block 1, **Apple_HFS at block 3** of 512 bytes = byte 1536,
not on a 2048-byte boundary), the ISO 9660 descriptor at block 16, the HFS volume "Mono_92_3FS".
So the core read block 0 through the raw path (the dialog's size is the DDM's), and what failed is
how the AppleCD driver reads an HFS partition on a 512-byte boundary: it switches the drive to
512-byte blocks with MODE SELECT (the reason mac_scsi learned the command in M4), and the raw path
served only 2048-byte blocks - in 512 mode it fell back to plain sectors of the raw file. Fixed
(bd9f4b4): a 512-byte block is a quarter of a raw sector's data (`rw_len`, one or two ATA sectors;
tb_scsi: block 3, blocks 7/8 in 512 mode); build M6-cuebin2-R6 from M6-cuebin-R6. The second
lesson came on the second mount attempt: **"FATAL ERROR: File selected in the browser not found"**
- hard rule 11 in a new costume: the fork's FAT32 library tracks the owner of its one sector buffer
BY ADDRESS and asks it to write back before another handle re-fills the buffer (FLUSH_OWNER in
FILE_OPEN); CD_PREP's handle for the cue's bin lived on the stack, so after the mount the device
pointed at a dead address and the Shell's next open failed. Fixed (2c5a037): the handle is static
(`CD_FDH`), and the cue - the Shell's own handle - is seeked last so it owns the buffer again. The
capture method for the driver's SCSI commands (`scsiring.py`, the filter `f50F10000FFFFFF00` on the
53C96's registers, the PDMA window excluded) showed only the idle polling (TEST UNIT READY, REQUEST
SENSE, PREVENT, every second) and DMA selects whose CDBs go through the PDMA window - a mount's
commands are gone from the 1024-entry ring within ~20 s; the dump loop and the `G` freeze on the
PDMA window caught one PDMA read and no CDB. The disc's layout answered instead. Also: the
capacity the core reports for a multi-file cue is the data file's blocks (22,182 x 2048 = 45 MB),
the DDM claims the whole disc (238 MB): the driver did not mind so far; summing the cue's tracks
into the capacity is the next refinement if a disc does.

**2026-12-04 (evening): Monkey Island still unreadable - the SCSI command log.** Neither the 512-byte
raw mode (M6-cuebin2-R6) nor the whole-disc capacity (f45bab6: the cue's audio files and gaps summed,
the parser reads the whole sheet now) opened the hybrid; the Finder's dialog is the same. The CD
driver's commands cannot be read from the 53C96's registers: its CDBs travel through the PDMA window
together with the data (the register ring shows only `41`/`C1` selects, TEST UNIT READY and
PREVENT through the FIFO, REQUEST SENSE's data by PDMA), the `G` freeze on the window caught one
PDMA read, a dump loop only the idle polling. So **scsi-log** (6ce8801, 029d11a): `mac_scsi` reports
every command it decodes as a DMA-style record into the trace ring - the top byte `$C` + the target
+ its block size shift, the opcode, the transfer length, the LBA - through `mac_io scsi_log_o` and
main.vhd's mux into `eth_dma_o` behind the SONIC's records; firmware `e` switches both on;
`scsilog.py` prints disk/CD/floppy, the block size, the command, the LBA and its byte. Build
M6-scsilog-R6 from M6-cuebin2-R6 (next to a MegaPPC build in the same Docker, the evening of
2026-12-04 - the classifier refused a `docker kill` that would have hit it; good). The Monkey
Island facts so far: an Apple hybrid, DDM `ER` 488,272 blocks of 512, Apple_partition_map at block
1, Apple_HFS at block 3 (byte 1536), ISO 9660 PVD at block 16, the HFS volume "Mono_92_3FS"; the
Mac reads block 0 (the dialog's 238.4 MB is the DDM's) and fails somewhere after.

**2026-12-04 (night): Monkey Island closed - the disc, not the core.** The log of a mount (the DMA
filter `fFFFFFFFFFFFFFFFF` leaves only the records) reads: TEST UNIT READY, READ TOC x 2, READ CAPACITY,
READ TOC x 2, READ(10) of blocks 0, 16, 16, 0 (2048-byte blocks: the DDM, the ISO PVD), READ TOC,
PREVENT, INQUIRY, then READ(10) of 1, 0, 1, 1, 1, 5, 515, and after 42 ms once more 1 - every
READ(10) shown with `n=0`. Chased as a model bug for an hour: the FIFO-way READ(10) with ATN was
caught in the register ring (`j50F100202828` on the 53C96 page: IDENTIFY + `28 00 00 00 00 00 00 00
01 00`, eleven byte writes with a status read between each, `42`), replayed in `tb_scsi` (the new
"non-DMA READ(10)" case: the length decodes as 1, the data phase follows, the log says 1) - and the
answer was the trace: `mac_trace` stores a DMA record's address as `addr(31 downto 2) & "00"` /
`"10"` (the half marker), the scsi-log carried the transfer length in the address's low 16 bits, so
every length lost its two low bits (1 -> 0, REQUEST SENSE's 18 -> 16; the TOC's 4/12/20/48 survived
by luck). The log now carries the length x 4 (14 bits; `scsilog.py --v1` decodes a dump of
M6-scsilog-R6), unbuilt. Two more lessons from that hour: a `j` watch on a FIFO byte trips on the
hard disk's READ(10)s too (`1212` matched the LBA low byte of a disk read at $E412), and entries at or
above the dump's `wp` are the ring's PREVIOUS lap (a "command register reads 41 after a write of 42"
was three stale entries).

The reads themselves tell the story, against the image on this Mac (`~/Downloads/monkey_island`,
`monkey01.bin` MODE1/2352, 22,182 frames): block 1 (2048) holds the MDB at 512-byte block 5 (`BD`,
"Mono_92_3FS", 61,029 allocation blocks of 4 KB, drAlBlSt 18) and the volume bitmap at 6; the
extents tree's first allocation block is 0 -> 512-byte block 3 + 18 + 0 = 21 -> 2048-byte block 5
(a proper header node); the catalog's is 255 -> 512-byte block 2061 -> 2048-byte block 515 - exactly
the driver's sequence MDB, bitmap, extents header, catalog header. And 2048-byte block 515 holds
game data (the ISO's ENGLISH folder: `e9 a9 e9 ea ...`), the whole data track has ONE B-tree
header node (the extents') and the volume name occurs only in the MDB: the HFS half of this redump
is a mastering stub (an 'ER' map + an MDB whose trees point into the ISO file area), the ISO half
is the PC game (MONKEY.COM, MONKEY.BIN, ENGLISH/FRENCH/GERMAN/ITALIAN/SPANISH). A Quadra with the
Apple CD-ROM driver reads the same four blocks, rejects the catalog header and says "unreadable" -
which is what MegaMac did on three builds. The cue/bin path is proven only by `tools.cue` so far;
a real Macintosh hybrid or Mac-only disc image is the test still owed (the Mac Monkey Island is on
the LucasArts Macintosh archives, not on this disc).

### 2026-12-04 (night): M8 begins - the instruction read path was off below 2 MB (ifetch-2mb)

The "2.5 CPU clocks an instruction, 12.5 a taken branch" of the afternoon's measurement was not the
island's fetch path at all. The pipe's instruction read path (plan M14's `IFP`: the compat looks every
fetch up in its read-only copy of the I bank and the MMU's instruction-ATC copy, and answers a hit the
next clock) refuses the first 2 MB of the address space: `ia_chip = (ifp_pa[31:21] == 0)` in
`ap040_pipe_tg68k_compat.v`, the Amiga's chip RAM, which the I-cache must not serve (Enigma, the blitter
writing code). MegaMac took that exclusion out of the CACHE (`cache_chip` is 0 with MACBUS, M1) but not out
of the read path's verdict, so every fetch below 2 MB - the whole system heap: every ROM patch, driver,
extension, the Toolbox's patched traps - went the slow way through the BCU's fetch slot: ~5 clocks a
longword, a redirect ~12 clocks to the first word. The bench's `pipe.s` ran its code at $9D00 and so
measured exactly that case. A new front-end trace in `tb_move16.sv` (`TRACE = 4`, `TRACE_PASS`: IF's
port and queue, the read path's verdicts, ID's consumption, the stalls, retire, clock by clock) showed
`ifp try 0 hit 0` on every fetch; `pipe2.s` (the same code at $209D00, a page table for $200000) ran
3-5 x faster on the unchanged RTL; the one-line fix (`ia_chip` 0 with MACBUS) makes $9D00 equal to it.
CPU clocks a loop turn (1024 turns, the island bench, code in RAM, warm):

| loop | before | after | +BTB | +RAS |
|---|---|---|---|---|
| 5 the bare `subq.l / bne` | 15.0 | 3.0 | 2.5 | |
| 7 `dbra` | 15.1 | 3.1 | 2.6 | |
| 8 `subq` + 4 `nop` + `bne` | 25.1 | 7.1 | 6.1 | |
| 6 eight `addq.l` + the loop | 35.1 | 11.1 | 10.1 | |
| 9 eight `moveq` + the loop | 35.1 | 11.1 | 10.1 | |
| 1 the byte-shift loop (4 instructions) | 24.1 | 11.5 | 10.3 | |
| 4 four dependent loads + the loop | 25.1 | 17.1 | 17.1 | |
| 2 `bsr` + `rts` + the loop | 35.1 | 11.1 | 11.1 | 8.1 |
| 3 the virtual call (8 instructions) | 60.1 | 36.1 | 35.1 | 33.1 |

So the island runs ~1 instruction a clock and a taken branch costs ~2 where the read path serves -
68040 territory - and the pipe's own `BTB` (not in the island's parameters; the compat's `AP040_BTB`
forced to 1 in a bench copy) is worth another clock a taken branch, the return stack `RAS`
(`CPU040_OPTS` bit 3, off in 311) 3 clocks an `rts`. Both are candidates for the next round, one at a
time on the board. The virtual call's 36 clocks hold the next real target: 12 clocks of EA-fetch stall on
`movea.l (a7),a0` right after `move.l a3,-(a7)` - a load from the address just stored; the store has to
reach the cache before the load reads it (the forwarding `FWD` does not cover this case), and StuffIt's
profile is made of pushes of loaded values and this very call sequence. The afternoon's conclusion ("a
real L1 instruction cache in the CPU clock domain") is withdrawn: the path exists and is a word a clock.
What the fix buys on the board is every piece of code in the first 2 MB - the system heap; an
application's own code (above 2 MB) already had the path, so StuffIt's own loops will not change, its
Toolbox calls will. Build M8-ifetch-R6 from M6-scsilog-R6 (+0.249, incremental, 25 min), with the scsi-log's length x 4; the island
regressions (`run_funimp_isl.sh`, `run_rand_isl.sh` seeds 1-5, `run_dmastress.sh`, `misalign`) on the fix.
Also: the benches' own code at low addresses now goes through the read path too (`cache_allow_all` is 0
in the island benches), which is more coverage of it, not less.

**M8-ifetch-R6 on the board (2026-12-04, late):** boots, the full Speedometer suite runs through (the
1-bit to 2-bit switch included). Against the 2026-11-15 numbers: 16-bit colour 1.197 -> 1.39, 8-bit
1.198 -> 1.23, 4-bit 0.72 -> 0.75, CPU 1.59, integer average 1.85 (1.84), FPU 0.95 (0.93), KWhet 4.35
(unchanged, as expected: Speedometer's own loops live above 2 MB), B&W 0.58 / 2-bit 0.52 / Graf 0.52
unchanged - those rows run the ROM's own 1-bit drawing routines (the ROM window always had the read
path) against the VRAM, not system-heap code. Disk 2.83 against 4.45 on 2026-11-15 (a different day's
Finder cache and disk; not this change - it touched no data path). So the fix shows in the colour
rows and will show in Toolbox-heavy work that Speedometer does not time; the StuffIt timing is still
owed. Next M8 round: RAS (3 clocks an rts), the BTB (1 a taken branch), the push-then-load stall.

### 2026-12-04 (late night): M8 round 2 - the push-then-load stall, RAS, BTB, byte-precise overlaps

Steve: "unstuff still seems fairly slow" after ifetch-2mb (expected: StuffIt's own code had the
read path; its loops are loads, pushes of loaded values, byte copies, calls through pointers).
A second trace in `tb_move16.sv` (`TRACE = 5`: WB's store commits, the bus unit's FIFO and port,
the read slot, the fast and forwarded answers and every reason they are refused) over the
virtual call's 36 clocks found the hole: `move.l a3,-(a7)` then `movea.l (a7),a0` - the read
issues while the push is still in EX (its data unknown, so the lookup's forwarding `fw_ok`
cannot take it), the fast cache answer is refused (`st_quiet`: an older store overlaps), the slot
read waits for the store to drain - WB commit, the FIFO, the port, the cache write, then the
read's own port turn: ~12 clocks. The pipe's forwarding (`FWD`) covered only stores already in
WB or the FIFO at the lookup. Three changes:

1. **fwd2** (`ap040_pipe_bcu.v` `fw2_ok/fw2_data`, `ap040_pipe_core.v` `d_rd_fwd2`): WB's store
   is compared with the read WAITING IN THE SLOT in every clock (combinational: `f_cov`/`f_ext`,
   the same functions as the lookup's); when it covers the read whole - same function code, not
   a line, not locked - the slot takes its bytes that clock. The store that was in EX at the issue
   reaches WB one or two clocks later (a push's EX takes two: the first attempt, answer-clock
   only, changed nothing), so the lookup's RAM verdict (`dfp_ram`, a one-clock pulse) is held in
   `slot_ram` for the slot's lifetime. Ordering: the FIFO's stores are older than WB's, a store in
   EX now is younger than WB's and older than the read, so an overlapping one forbids it
   (`ex_st_ans`), as for `d_rd_fwd`. Virtual call 36.1 -> 27.1.
2. **RAS and BTB on the board**: `CPU040_OPTS` 311 -> 831 (`main.vhd`): bit 3 the return stack
   (3 clocks an `rts`), bit 9 (new: `ap040_island.v` parameter `BTB` -> the compat's
   `AP040_BTB`, `mac_bus.v`) the fetch unit's 16-entry branch target buffer (a clock a taken
   branch). bsr/rts 11.1 -> 8.1, the bare loop 3.0 -> 2.6, the virtual call -> 23.1.
3. **ovl-byte**: the pending-store overlap tests were longword-granular (`lwo`/`lwol` in the
   core, `sb_lo/sb_hi` + `lk_hit` in the bus unit: "do the accesses touch a common longword of
   the page offset"): a store to the NEIGHBOUR byte of a read's longword refused the read's fast
   answer and sent it behind the store's drain - every byte loop (pipe.s's shift, an LZ copy with
   a short distance). Now byte intervals of the page offset (12-bit compares, a wrapped interval
   meets everything). The cache's bytes a pending store does not touch are correct, so the fast
   answer is right; the forwarding's own cover test was byte-exact already. The byte-shift loop
   10.3 -> 8.8 (with RAS/BTB; 11.5 before the round).

pipe.s, CPU clocks a turn (1024 turns): 1 byte shift 11.5 -> 8.8, 2 bsr+rts 11.1 -> 8.1, 3 virtual
call 36.1 -> 23.1 (60.1 this afternoon), 4 dependent loads 17.1 -> 17.1 (3.5 a load: the cache
hit's latency, the 040's is 3), 5 bare loop 3.0 -> 2.6, 6/9 eight ALU + loop 11.1 -> 10.1, 8
subq + 4 nops + bne 7.1 -> 6.1. New: `move16_asm/gen_fwd.py` -> `fwd.s`, a self-checking
forwarding program (tb_dmastress `+nodma +noirq`): in copyback, write-through and
non-cacheable RAM every store of 1/2/4 bytes at offsets 0..7 followed by a load of 1/2/4 at
0..7, back to back and one or two ALU instructions apart, resident and not, against the same
pair run slowly (CPUSHA and a gap); the push forms on the real stack; an LZ copy with distance
1 and the byte-shift loop verified from memory.
Regressions on the final RTL with RAS and BTB on: fwd.s, the directed FPU suite (12 runs), the random
sequences (seeds 1-4), DMA stress (6), misalign (2), three generated stale programs and the L2 race -
all PASS. Build M8-r2-R6 from M8-ifetch-R6: +0.373 (incremental, 70 min next to the simulations).

**M8-r2-R6 on the board (2026-12-05, 00:xx):** boots, the full Speedometer suite runs through.
Against M8-ifetch-R6: CPU 1.59 -> 1.73, integer average 1.85 -> 1.91 (above the Quadra 800
record's 1.88 for the first time), Towers 1.36 -> 1.44, Permute 1.02 -> 1.11, Quicksort 1.71 ->
1.83, Sieve 2.10 -> 2.23, Dhry 1.15 -> 1.20 (the recursive ones gain most: the return stack),
FPU 0.95 -> 0.97, 8-bit 1.23 -> 1.25, 16-bit 1.39 -> 1.42, Graf/B&W/2-bit unchanged at ~0.55
(the ROM's drawing against the VRAM, still). Speedometer's loops are straight bodies and show
3-9 %; the push-then-load and byte-loop gains are StuffIt's to show.

**2026-12-05 (00:xx): the unstuff is page-table walks.** M8-r2-R6 takes the 4 MB archive from 10-11
to 8:20 min (EtherTalk on; ~8 KB/s, ~5,000 CPU clocks a byte: no fetch or load path explains that).
The trace device's counters sampled every 10 s during the run (two `t` dumps, the differences; the
counters count since the Mac's reset): **~250,000 table walks a second**, 200-400 k line fills,
700 k-1 M writes, 0.2-0.8 M L2 hits (idle: 24 k walks/s, 43 k fills/s). `move16_asm/pipe3.s` (the
pipe2 setup with $200000-$2FFFFF mapped in 8 KB pages; K pages 128 KB apart = one ATC set, one load
each, 256 a window): K = 4 (fits the four ways) 11.0 clocks a turn, K = 5/6/7 (a walk every load)
~101 - **a walk costs ~90 CPU clocks** (2.1 us: the walker's descriptor reads enter the island's
SDRAM queue directly, `n_walk` in ap040_island.v, never the L2); a store that walks 75. 250 k x 90 =
54 % of the 42 MHz, the fills another 15-25 %: StuffIt's decoder gets a quarter of the machine. The
data ATC is 16 sets x 4 ways (the 040's size, with a 20-clock walk behind it); the decoder's working
set aliases in those sets. The finer PC profile (`pcprof.py -b 16`, 25 s) agrees: the time sits on
the loads (`$03932D50`, `$039383F0`, `$03933270` buckets at 3-4 % each). **Round 3 = the MMU side:**
the walker's reads through the L2 (a descriptor hit ~10 clocks: 3 x; the U/M write-backs update it
too), then a 64-set ATC (x 4; the read paths' `iatc`/`datc` copies grow with it). Also noted: the
glitch of the "games" window at 256 colours (short dashes left in an erased area) does NOT happen
with the QDAccel acceleration off - the extension's fill path, to be chased with its counters.

### 2026-12-05: M8 round 3 - the MMU side (walk-l2, atc-64)

Two changes against the 250,000 walks a second:

1. **walk-l2** (`ap040_island.v`): the page-table walker's READS look the L2 up first, as fills
   do (`wl_go`/`wl_look`/`wl_miss`, the L2's lookup port shared, `l_addr` muxed on the request
   clock); a hit answers the walker in 3 clocks with the line's longword (`lw128`); a miss queues
   the read as a LINE fill - the entry's walk bit and fill bit both set, the bus side reads the
   line, the answer is allocated into the L2 (`c_wln`, `c_wlw` = the longword's place in the line)
   - so the next walk through the same descriptors hits; a read the L2 cannot serve (not ready,
   not RAM) goes the old longword way. The walker's writes (the U/M bits) updated the L2 already.
   Two bugs of the first cut, both from signals that assumed "a walker request is a walker push":
   the L2 store-update address mux (`l2_waddr = wk_req ? ...`) wrote a CPU store's data into the
   ROOT DESCRIPTOR's L2 line while the walker waited for its lookup (the root read $10020A came
   back as $21100 = the data of `move.l #$21100,$21000`; caught by the TRACE=6 walker trace,
   pipe3.s hung), and the queue's push condition (`n_go ... (wk_req || ...)`) pushed a PHANTOM
   entry (the CPU's idle request fields, a bogus bus read) on every walker read - 15 clocks each
   and a stray read of whatever address the fields held. Both keyed on `n_walk` now.
   `pipe3w.s` (pages of one ATC set whose data lines stay cached: the pure walk cost): 79.0 ->
   37.4 clocks a load, i.e. **a walk 68 -> 26 clocks** (three descriptor reads at ~6 each plus
   the MMU's state machine and the load's restart).
2. **atc-64** (`ap040_mmu.v`): `SB` set bits per bank, 4 -> 6: 64 sets x 4 ways x 2 banks = 512
   entries (the 040's own 16 sets were the value); the row RAM 32 -> 128 rows (one BRAM), the
   validity flops 128 -> 512, the round-robin pointers, the PFLUSH/PTEST sweep (128 rows), the
   read paths' `iatc`/`datc` copies 16 -> 64 rows (synchronous-read arrays: LUTRAM). The 17-bit
   tag stays (redundant over the new set bits). pipe3.s's K = 5..7 loops (pages 128 KB apart)
   no longer share a set: 75 -> 48 clocks a load with the data lines thrashing the L1/L2 in that
   layout, pipe3w 37.4 -> 10.7 = no walks at all. `pipe3v.s` = pipe3 with every load's value
   checked (page k holds k; the store loops store k too).

Benches: `tb_move16.sv` TRACE=6 (one line per walker read: address, data, L2 or memory, the
PC; the allocations, lookups and pushes) and TRACE=7 (the walker handshake clock by clock).
`run.sh` had been broken since ram-copy (tb_blitter needs mac_ramblit.vhd in the nvc list):
fixed. The regression set of round 2 plus pipe3v, the stale programs, dmacoh/vinv/l2 on the
final RTL; build M8-r3-R6 from M8-r2-R6.

### 2026-12-05 (early morning): M8-r3-R6 failed timing by 5.8 ns - the ATC's valid flops; atc-rows

**M8-r3-R6 (incremental from M8-r2-R6) came back at WNS -5.844 ns, TNS -6253, 3335 failing
endpoints**, hold -0.41 too, after the router warned "Congestion is preventing the router from
routing all nets" (86-90 % in the island's region, INT X16-31 / Y26-89). Not a slow path: the worst
failing path (`u_eac/eac_o_reg` -> the BCU's `fw_data_reg`, 31 logic levels) was 5.5 ns of logic
and 25.5 ns of ROUTE, and no failing path anywhere had more than 6 ns of logic; the failing
endpoints were spread over the whole design (the framework's resets, ascal, QNICE, the HyperRAM)
because the router gave up optimising once it could not complete the island's band.
`report_design_analysis -congestion` on the routed checkpoint (`~/megamac-builds/cong_r3.tcl`,
`r3_cong.rpt`, `r3_hier.rpt`): the level-5 windows hold the island core (46-69 %), the EA fetch
unit and the MMU (10-11 %); the MMU had grown to 3,609 LUTs. The design grew only 2.4k LUTs and
620 flops over r2 (97.6k LUTs), so it was the SHAPE, not the size: atc-64 made the ATC's validity
array `atc_v` 512 flops, read by FOUR lookups x four ways = sixteen 128:1 muxes (the request
port's pipe, the fill's way choice, the instruction and the data fast path) and written by a
512-way decode (the fill's set, the sweep's clears, the clear-all), all of it wanting to sit next
to the hot lookups that the incremental placement (high reuse of r2's cells) could not move
apart. `atc_rr` (128 x 2 flops) the same way, smaller.

**atc-rows** (`ap040_mmu.v`): the valid bits and the round-robin pointer live IN THE ROWS. An
entry is 46 bits (`EW`: V, tag, PA, attributes), a row 4 x 46 + 2 (`ROWW` 186, the RR on top),
in the same block RAMs (`atc_ram` 128 x 186 and the two copies 64 x 186 - which were block RAM
already, not LUTRAM as the round-3 entry says; 5-6 tiles each way). A hit is "V and the tag
matches" over the RAM's output register (`a_w0[45]`, `iw0[45]`, `dw0[45]`, the fill's `f_w0[45]`),
nothing else; the fill composes `fill_wrow` with V set in the chosen way and the advanced pointer
(`f_rr_new`: unchanged when the page's own entry is overwritten, `f_way_hit`). The clears: EVERY
PFLUSH variant (PFLUSHA too, whose one-clock clear-all is gone) and the PTEST pre-flush run the
sweep, which now judges the row read a clock ago combinationally (`sw_clr[w]` = V and the
variant's match: `pf_mode[1]` = every entry, `pf_mode[0]` = ignore G, `sw_pt` = the probed page)
and writes the row back with those V bits cleared through PORT B (`sw_we/sw_row/sw_wrow`, a write
only when a bit changes) - port B is the fill's, and the walker is idle in W_SWEEP while the core
is stalled behind pf_req/pt_req; `pb_we/pb_row/pb_wrow` mux the fill and the sweep onto it, and
the copies and the three poisons (`l_ld`, `i_col`, `d_col`) key on `pb_*`, so a lookup launched in
a write-back's clock is refused exactly as one in a fill's clock. PFLUSHA costs NROW + 2 = 130
clocks (~3 us) now instead of one; Mac OS flushes rarely (the ROM's MMU setup, VM). The cold-start
clear (`atc_reset_seen`) is gone: a block RAM without an INIT is all zeros at configuration, and
the entries survive a warm reset as before. For the simulation `ap040_dpram.v` zeroes its memory
in an `initial` loop under `ifndef SYNTHESIS` (the cache's tag RAM and the L2 get it too; both
have their own valid flops, so nothing changes for them).

**The simulation hole, one hour of the night:** with the new RTL `pipe3v.s` hung at the `movec
d0,tc` after its PFLUSHA (the bench's TRACE=8, written for this: the flush handshake, the PC with
the MMU's state from the TC enable on, the request port's hold, the cache's state, the island's
bus flags - and the same build against the OLD MMU, `git stash` of the two files, to diff the
routes). The sweep ran its 130 clocks and finished; the first translated fetch ($40800520) went
through the request port, the hold latched it, the cache filled it from the ROM and acknowledged
- and then the core issued NO further request, ever. The next fetch had gone to the instruction
fast path, whose copy `iatc` is a plain `reg` array inside the MMU: unwritten rows are X in
iverilog, so `iw0[45]` was X, `ihit` X, `ifp_ok` X, and the fetch unit's decision never resolved.
Before, the validity came from `atc_v` flops reset to zero and masked the X. In hardware the copy
is a block RAM and starts zeroed; the copies now get the same simulation-only `initial` zero as
the dpram. Then pipe3v runs its ten windows with the SAME clock counts as the old RTL (pass 10:
4431 vs 4433), and ends the way it always did (the eleventh window from the ROM copy outlives the
60 ms limit, old pc $944c / new $93cc, no $BAD9).

Regression on the final RTL: `run.sh` 16/16 (dmacoh and vinv included this time), the three
stale programs and the race, pipe3 (walk cost unchanged: pass 1..10 = 3005/12633/12533/12337/
3406/4170/2773/3677/3616/3923), pipe3v; `work/run_rb.sh` (funimp directed 12, rand seeds 1-4,
dmastress x 6, misalign x 2) and `run_upstream.sh` running while the build ran (the upstream
suite's first run had failed in the hoister because two scripts refreshed `work/rtl` at once - a
tooling collision, not a core problem). Build **M8-r3b-R6** from M8-r2-R6: **+0.271 ns**, 95.0k LUTs (r2: 95.2k - the MMU is smaller than before atc-64), 172 BRAM tiles (+1.5), 92.6 % of the nets reused, no congestion warning.

**M8-r3b-R6 on the board (2026-12-05, 10:15):** boots at the first JTAG load, the Finder up (the
HDMI capture through MEGA65 Studio shows it; the serial `screenshot.py` assumes 640x480 and turns
the 832x624 8-bit desktop into stripes - capture first, next time). Speedometer runs through and is
flat against r2, as expected (its loops never walk): CPU 1.73 / 1.73, integer average 1.91 -> 1.92,
FPU 0.97 -> 0.96, 8-bit 1.25 -> 1.27, 16-bit 1.42 -> 1.45, Graf 0.54, B&W 0.59, Disk 2.85. **The
unstuff: 8:20 -> 8:06 min** (network off both times) - three percent from a round that cut the
walk from ~90 to ~26 clocks and quadrupled the ATC, after the counters had put the walks at half
the machine. So either the 250,000 walks a second were not the cost they looked (the time sits
elsewhere, the walks were a symptom), or they are still there (a flush between them - a PFLUSHA
empties all 512 entries as it emptied 128, and the OS flushes on every MMU mode swap - or
descriptors that the walker must write back on every visit), and the ATC size never mattered.
The trace's `wk` counter cannot say: since walk-l2 the walker's misses enter the queue as line
fills (`fp_walk` 0 on this core). Next: the unstuff rerun with the counters sampled (fills,
writes, L2 hits per 10 s against r2's 200-400 k / 0.7-1 M / 0.2-0.8 M) and `pcprof.py` at 16-byte
buckets, then the ring on the RAM filter during the run (the access pattern of the hot loop, and
whether PFLUSH or TC writes appear - a `movec` to TC is a supervisor instruction the ring does not
see, but the walks it causes are).

### 2026-12-05 (midday): where the unstuff's time really is - the call frames

The probe (`CORE/tools/runprobe.sh`: the trace counters around 25-second `pcprof.py -b 16` profiles)
during the unstuff on M8-r3b-R6: fills 37-71 k/s, writes 140-224 k/s, L2 hits 42-95 k/s - a quarter of
r2's (200-400 k / 0.7-1 M / 0.2-0.8 M), the walks gone, the SDRAM nearly idle - and the CPU 98.4 % in
StuffIt's decoder in RAM ($03932xxx-$03938xxx), 1.6 % in the ROM. The code read out of RAM (`ramdump.py`,
capstone) with the samples per instruction: the hot spots are the instruction after every `link.w`
(the `movem.l`/`move.l` push through the fresh a7: `$393300A` 3.6 %, `$3932F8E` 1.8 %, `$3932F1E` 1.2 %,
`$393412A` 1.3 %), the pops and `unlk`/`rts` (`$3932F82`/`$3932FFC` 1.2 %), loop heads behind taken
branches (`$3932F48` 1.4 %, `$3932D58` 2.2 %), the `divu.l`s of the bit reader, the reload after a
read-modify-write (`$3933278` 1.4 %). A C++ decoder: a function call per bit (`$3933004`: link, two
pushes, the shift, two pops, unlk, rts), a virtual call per output byte through `movea.l (a7),a0 /
movea.l (a0),a1 / movea.l $c(a1),a1 / jsr (a1)`, a CRC call per byte, and `move.b d4,-(a7)` /
`move.w #$ffff,-(a7)` pushes that leave the callees on a 2-mod-4 stack. Speedometer says the same from
the other side: the call-heavy rows are BELOW a 33 MHz Quadra 800 at 42 MHz (Permute 1.11 vs 1.28,
Dhrystone 1.20 vs 1.45, Queens 1.26 vs 1.31) while the array loops are far above. The disk is not in
it (so the RAM-disk experiment can only confirm that).

**`move16_asm/pipe4.s`** = those sequences on the island bench (1024 turns, CPU clocks a turn; the
bench with RAS and BTB on = the board's 831 - `tb_move16.sv` had RAS(0) and no BTB and reported the
pre-round-2 clocks for pipe.s, so it now instantiates the island with `.RAS(1), .BTB(1)`; the other
island benches still run with RAS off): the six-register C call (push arg, bsr, link, movem.l 6 regs,
a load, movem.l pop, unlk, rts, addq) **50.1**; the one-bit reader call 35.1; the CRC call 94.0; the
`divu.l <mem>` loop 34.1 (the divide ~27, the 040's 38); the virtual call with a memory operand pushed
25.1; the RMW + reload 8.1; link/push/pop/unlk 12.7; two pushes + two pops 12.7; four back-to-back
pushes 19.0 (**3.8 a push**), four pops 13.1 (2.4 a pop); and on a 2-mod-4 stack: the C call **128.1**,
the bit reader 91.1, push/push/pop/pop 20.1, four pushes with one line crossing 23.8, **four pops with
one line crossing 37.1**. (A bench trap on the way: tb_move16 writes SRC/DST/N/PASSES into memory at
byte $800 at reset - a program's code must keep clear of $800-$80F; pipe4's first layout ran through
it, which made its window 12 run garbage and the 17-window version hang in the warm-up. And two vvp
side by side exceeded the 20-minute `timeout`, which kills vvp before it flushes its output: run them
alone or with a longer limit.)

TRACE=5 (the data side clock by clock) on the two tell-tale windows: **(1) stores drain one per four
clocks** - the posted-store FIFO (4 deep) fills on the first four pushes, then every store is request /
held / acknowledge / advance: the cache's hit takes two cycles request-to-ack and accepts nothing in
its ack clock (`!ack_r`), the bus unit raises the next request only after an idle clock (`idle =
!mem_req`), so the pipe runs at the drain rate on every push sequence - the eight pushes of a C prologue
= 32 clocks; a real 040 retires a store a clock. **(2) a pop at 2 mod 4 is refused by the fast data path**
("fast 0" on every one: `dfp_hit` wants the access inside one aligned longword), goes through the read
slot into the cache (C_LOOK, C_LOOK2) and comes back after six clocks, one at a time; the one that
crosses a 16-byte line is split into two word reads by the bus unit (`misal`, MISPLIT 1) and takes ten
(twelve more on its first miss). Four pops: 28 clocks instead of 9. The same pop aligned: the fast
path answers in two, pipelined.

**Round 4 therefore = the store throughput and the misaligned stack**, in that order: (a) a store every
two clocks and then every clock - the FIFO's next store issued in the ack clock, the cache accepting a
store in its ack clock (the tag compare of the next store overlapped with the data write of the last;
or the store hit decided in the fast path's copy of the tags, as the reads are); (b) in-line misaligned
reads answered by the fast data path from the line's two words (the cache's C_LOOK2 already has the
two-word extract), in-line misaligned stores through the update path's merge; (c) a line-crossing
longword as two back-to-back pieces that neither wait for the FIFO to drain nor go out as serialized
words. Open until the next unstuff on the board: how much of StuffIt's time runs on a 2-mod-4 stack
(the ring on the RAM filter during the run: the addresses under the hot PCs). The `wk` counter is
blind since walk-l2 (a walker miss is a fill).

### 2026-12-05 (afternoon): M8 round 4 - the store chain and the misaligned stack

Four changes to the island's data side, each measured on `move16_asm/pipe4.s` (CPU clocks a turn,
1024 turns; the columns are M8-r3b-R6, then each change on top of the one before):

| window | r3b | st-chain | + dfp-mis/cross | + mis-one |
|---|---|---|---|---|
| 1 the six-register C call | 50.1 | 43.1 | 43.1 | 43.1 |
| 2 the one-bit reader | 35.1 | 35.1 | 35.1 | 35.1 |
| 3 the CRC call (a byte push) | 94.0 | 90.0 | 58.4 | 53.3 |
| 4 `divu.l <mem>` (a 2-mod-4 operand) | 34.1 | 34.1 | 29.1 | 29.1 |
| 10 the C call on a 2-mod-4 stack | 128.1 | 122.1 | 64.2 | **53.2** |
| 11 the bit reader at 2 mod 4 | 91.1 | 86.1 | 57.1 | **51.1** |
| 13 push/push/pop/pop at 2 mod 4 | 20.1 | 19.1 | 19.1 | 17.1 |
| 14 four aligned pushes (misses) | 19.0 | 19.0 | 19.0 | 19.0 |
| 17 four pops at 2 mod 4, one line crossing | 37.1 | 37.1 | **13.1** | 13.1 |

(aligned: 9 = push/push/pop/pop 12.7, 15 = four pops 13.1; windows 5-9, 12, 15 unchanged throughout)

**st-chain** (`ap040_pipe_bcu.v`): the FIFO's next store goes out in the ACK clock of the one before
it (`sb_more`: the completing store is the FIFO's, not split, no fault, and the next entry is already
in the array - `sb_cnt >= 2`, so a store WB posts in that very clock waits a clock), the request stays
high with the new address. The MMU's free-running lookup pipe judges the new address in that clock
(`pass_hold` has let go with the ack; the same page is fresh at once, another page costs the pipe's
clock) and the data cache is back in C_IDLE with `ack_r` clear when the MMU hands it over, so a store
hit is two clocks instead of four. The pieces of a split transfer chain the same way (`sp_more`, the
next piece issued in the ack clock of the one before it). Reads and fetches still wait for the idle
clock: the header's contract ("a new request never starts in the ack clock") holds for everything but
these two chains. The warm C call (TRACE=5, with the cache's verdicts added to the trace line - the
first traced turn had cold lines and misled for an hour: every read missed and two stores drained):
nine stores at two clocks = 18 of the 43, then ten reads at two clocks = 20 (the two loads, six pops,
unlk, rts - the fast path answers in the clock after the request, EA-fetch issues the next in the
ack clock: two a read, where a 040 pops a register a clock), the rest the call itself. Window 14 did
not move because its pushes MISS (the loop never reads those lines back, a store miss allocates
nothing): every push drains to the island (`dr_active`), the next store waits in C_IDLE for the drain,
~4 clocks each - the drain, not the handshake, is that window's pace.

**dfp-mis / dfp-cross** (`ap040_cache.v` g_dfp, the compat's `dfp_ok_q`): the fast data path's copy
of each way is in two halves, the EVEN longwords of a line (0, 2) and the ODD ones (1, 3), both
indexed {set, word[1]} (the even half at {set, k[1] | k[0]}, the odd at {set, k[1]} for words k and
k + 1), so one clock reads the longword an access starts in and the next one, and `mis_extract` (the
two-word form C_LOOK2 used) gives the operand: a longword at 1/2/3 mod 4 and a word at 3 mod 4 are
answered in two clocks like an aligned read. A LINE CROSSING (word 3 + word 0 of the next line) is
served too: a second copy of the tags (`dtag2`) reads the next set in the same clock, the even half
reads that set's word 0, both lines must hit (in any ways; the next line's tag is the first's plus one
when the set wrapped - address bit 10 is in the tag), the masks and collision tests apply to the
second set as well; only a page crossing is refused (one translation). Window 17: 37.1 -> 13.1, the
aligned figure. `ram_style = "block"` on the halves (128 x 32 would be distributed RAM to Vivado).

**mis-one** (`ap040_cache.v`): the same halves for the MAIN arrays (`cdata*e/o`, {bank, set, word[1]}):
a lookup reads the pair (`cd_pair`; `data_q*` = the longword asked for, `data_h*` = the next one, by
the registered parity `rd_odd`), a misaligned hit answers in C_LOOK with `mis_extract`, a misaligned
store merges both longwords in its first C_PASS clock (`cd_we2`/`cd_wdat2`: a second write, into the
other half - the halves make the two writes a clock possible; the fast path's copy mirrors it); the
second-word states C_LOOK2 / C_MERGE2 and the second read (`mis_rd2`) are gone. Fills, pushes and
line reads address the halves by the beat's parity. Window 10: 64.2 -> 53.2.

What is left on a 2-mod-4 stack: the C call 53.2 against 43.1 aligned (window 13: 17.1 vs 12.7) - the
line-crossing STORES (two of the frame's nine longwords cross a line at 2 mod 4) still go out as two
word pieces through the bus unit's split, now chained; serving them whole in the cache would need two
rows' tags (`ctag_ram` port B is free) and two sets' dirty/valid bookkeeping, left for later. The
aligned C call's 43 are 18 stores + 20 reads + 5: the next step on the aligned side is a read a clock
(EA-fetch issuing the next read before the answer, two in flight) and a store a clock (the cache
accepting a store in the clock it merges the last - a bypass for two stores to one longword, as
StuffIt's byte and word pushes do - with the bus unit issuing FIFO stores without waiting for the
ack and rolling back on a missing one, and the MMU's `m_addr` from the fresh lookup instead of
`pass_hold`); and write-allocate on a copyback store miss (window 14's pushes: a line fill instead of
four drains, as the 040 does).

Regressions on the final RTL (chain + dfp-mis/cross + mis-one), all passing: the upstream suite
86/86, run.sh 16/16 (tb_dmacoh, tb_vinv, tb_l2 included), `misalign.s` and `misalign_nc.s` (every
size and offset of a line, caches on and off; run on every stage as it landed), tb_dmastress's six
cases (both stacks, DMA + interrupts), `run_stale.sh` p1-p5/p10/p11 + the race, `fwd.s`
(forwarding), pfstress's six cases, funimp_isl (eight cases) and rand_isl (four seeds agree).
The first build (17:39) died in the placer's DRC: **345k LUTs** against the part's 134k - mis-one's
second write (`cd_we2`, the misaligned store's other longword) was a second write STATEMENT on every
half array (each half gets at most one write a clock, but the synthesizer cannot see that), two write
ports plus the read make three, and Vivado built all sixteen halves and the fast path's eight out of
LUTs. Rule: a block RAM array gets exactly ONE write statement; where two sources can write it, mux
address, data and enable first (`cd_wee/cd_weo/cd_wie/cd_wio/cd_wde/cd_wdo`). The second build
(M8-r4-R6, from M8-r3b-R6) follows with that; the halves double the array COUNT, not the bits.
**M8-r4-R6 built 18:19: WNS +0.038** (thin: the route's intermediate summaries swung between -0.87
and +0.37), 95.3k LUTs (r3b 95.0k), 177.5 block RAM tiles (154 RAMB36 + 47 RAMB18). Saved under
`~/megamac-builds/M8-r4-R6` with its `fw/`. **On the board 18:50 (Steve's go): boots to the Finder**
(HDMI capture at 18:52, the restored windows and the RAM Disk in place) = the REF.

**The stack-alignment question is answered (18:59, two ring samples during the unstuff on r4, the
`m` filter = RAM writes):** the ring holds each longword write as two 16-bit cycles (trace-pair), so
single entries say nothing; grouped into address runs, a run of exactly two cycles is one longword
write and a run four bytes below the one before is a push. Sample a: 444 single longword writes,
ALL at 2 mod 4, 211 push sequences, all at 2 mod 4; sample b: 462 / 242, the same. The data confirm
the phase: the pairs carry return addresses into the app's code ($01F6xxxx this run - StuffIt
Expander relaunched, another heap address; $0393xxxx this morning) and frame pointers, e.g.
`01F46C6A 01F6 / 01F46C6C 5ADC` = the return address $01F65ADC pushed at $01F46C6A. The system's
stack ($01FF4xxx, under ROM PCs) is at 2 mod 4 as well, and so are the block writes (runs of 4-6
cycles). So every push, pop, call and return of the unstuff - and of Mac OS - is a misaligned
access, exactly what dfp-mis / mis-one serve now (`scratchpad/ringruns.py` did the grouping; worth a
home in `CORE/tools` if used again). **The unstuff on M8-r4-R6: 6:10** (r3b 8:06, r2 8:20; every run from the hard disk - the RAM Disk
on the desktop was never used for it, Steve 2026-12-06) - 24 % off, the first
round of M8 that moved it by more than a few percent, and the measure of how much of Mac OS runs
on that misaligned stack.

**Speedometer 4.02 on M8-r4-R6 (Steve's run, against r3b this morning / the Quadra 800 record):**
integer average **1.92 -> 2.35** (the Quadra 800 record 1.88: now 25 % above it, and above it in
every row) - Dhrystone 1.20 -> 1.61 (Q800 1.45), Permute 1.11 -> 1.62 (1.28), Towers 1.83 (1.35),
Quicksort 1.97 (1.32), Bubble Sort 1.73 (1.33), Queens 1.50 (1.31), Puzzle 1.89 (1.35), Int. Matrix
2.50 (1.34), Sieve 2.23 (1.37), KWhet 6.58 (6.74); the call-heavy rows that were below the Quadra
this morning (Dhrystone, Permute) gained most, as the 2-mod-4 frames predicted. FPU average 0.96 ->
1.07 (Q800 0.98; FFT 0.93, KWhet 1.20, Matrix 1.09). Colour: B&W 0.59 -> 0.61, 2 bit 0.55, 4 bit
0.72 -> 0.79, 8 bit 1.27 -> 1.33, 16 bit 1.45 -> 1.49, average 0.95. Graf 0.55, Disk 3.01, Math
24.60, PR 1.15. One oddity: the headline CPU figure reads 1.57 against 1.73 on r3b while every
integer row rose. **A second run reproduced every figure to the hundredth (CPU 1.56, integer 2.35,
FPU 1.07, 8 bit 1.34, 16 bit 1.50)**, so that composite really lost 10 % on r4 - something in its
instruction mix got slower with the chain, the fast path's misaligned reads or the one-clock merge,
and pipe4.s has no window that moved the wrong way. Open: profile the CPU test alone with
`pcprof.py` (Steve starts just that test), read its hot routine out of RAM, and put its sequence
into pipe4.s against r3b's RTL (git `2a51ad9` for the island files) before anything else is built
on r4.

**Found and fixed the same evening (dfp-col).** The CPU figure is one routine, `CPUTest` at
$01F281D2 (its MacsBug name in front of it; read out of RAM with `ramdump.py`, 93 % of the
test's samples in a single-iteration profile): a bubble sort of 2048 words at -$5a66(a5) -
`cmpm.w (a1)+,(a2)+` / `bls` / a three-move swap / `dbra`, half the samples on the `dbra`. (A 50 s
profile of a 20-iteration Performance Test caught the Disk and Graphics parts instead: the trap
dispatcher, the Memory Manager's handle checks and `cpusha #3` through jCacheFlush at $40885030 -
Mac OS flushes both caches in the Memory Manager on the 040; not the CPU test's business.) pipe4.s
windows 18/19 (one pass over 64 words a turn, refilled first, alternating pairs so every second
compare swaps, at 0 and 2 mod 4), 20 (with a CPUSHA BC a turn) and 21 (the test's real size, 2048
words, 16 turns) reproduce it: r3b 359,866 / 359,505 / 519,344 / 1,179,066 clocks, r4 428,971 /
427,325 / 584,847 / 1,314,029 - **+19 % on the loop, +11 % at the real size, the board's 10 %**.
The bisect by file: r3b + the bus unit's chain alone = 428,571 (the loss), r3b + the cache and
compat changes = 359,483 (none). TRACE=5 of the swap, both islands side by side (`TRACE_FROM`/
`TRACE_LEN` are new bench parameters - the loop sits behind a 260-clock refill): the read after the
swap is forwarded from the FIFO on both; the read after that, of the next word in the SAME line,
hits the fast path on r3b (two clocks) but on r4 the chained second store's merge lands in that
read's answer clock, the fast path's set-wide collision rule (`d_busy_now`'s data term) refuses it,
and the read goes through the slot and the FSM: six clocks, four more a swap. r3b's idle clock
between the two stores happened to keep the merge out of the read's answer clock. The rule was
conservative: a data write in the ANSWER clock is a store that was still in the FIFO when the
lookup was launched, so the bus unit's overlap test has already judged it (no overlap: the
captured data stands; overlap: the read was never fast), and a write to another longword of the
set in the LAUNCH edge cannot touch the captured data either. Now (`ap040_cache.v` g_dfp) a data
write refuses a lookup only when it writes the very index the lookup reads (either half, `cd_wie
== l_ie` / `cd_wio == l_io`), in the launch edge - the copy's read-during-write of one address,
whose store has just left the FIFO; tag writes, invalidates and the VRAM sweep stay set-wide. The
bubble windows: 359,449 / 359,470, r3b's figure and a hair better; the whole 21-window table on
the final RTL keeps every round-4 gain (windows 1-17 unchanged to the clock) and puts 18-21 at
359,849 / 359,481 / 515,730 / 1,170,906, 0 to 0.7 % under r3b. **Build M8-r4b-R6 from M8-r4-R6
(23:50): WNS +0.374** (r4 +0.038 - the incremental run re-placed the fast path's changed logic
into a better spot), 95.4k LUTs, 177.5 BRAM tiles; built next to a MegaPPC build in a second
container, which costs nothing but a few minutes (the VM has 16 CPUs and 31 GB; a build takes two
cores and 4-5 GB). Saved under `~/megamac-builds/M8-r4b-R6`. **On the board 2026-12-06 00:00
(Steve's go): boots to the Finder (HDMI capture 00:02) = the REF. Speedometer on it (00:10): CPU
1.73** - back exactly to r3b's figure - **and the integer rows above r4's: average 2.35 -> 2.41**
(Permute 1.62 -> 1.77, Towers 1.83 -> 1.91, KWhet 6.57 -> 6.89, Dhrystone 1.61 -> 1.65; the
exact rule frees reads behind stores to the same line everywhere, not only in the sort), FPU 1.07,
colour 0.61 / 0.55 / 0.79 / 1.34 / 1.50 (average 0.95), Graf 0.56, Disk 3.00, Math 25.54, PR 1.19
- all unchanged. **The unstuff on r4b: 5:53** (r4 6:10, r3b 8:06; the same archive from the hard
disk, Expander at its default partition - dfp-col's 4.6 %, the same order as its integer rows).
Round 4 on the board, final: the unstuff 8:06 -> 5:53, integer 1.92 -> 2.41 (the Quadra 800
record 1.88), FPU 0.96 -> 1.07, nothing lost. Expander's Preferred Size at 4096 KB: 5:51 - two
seconds, noise; the decoder is CPU-bound, as the profile said, and the partition stays at its
default. Lesson for the next chain: a
faster drain moves merges into clocks the fast path was never asked about; the refusal rules want
re-reading whenever the store pace changes.

### 2026-12-06: M8 round 5 - a store a clock (st-acc)

The design, written before the code. Today a store hit costs two clocks because the bus unit
issues the FIFO's next store on the ACK, and the ack comes a clock after the accept. One a clock
needs the bus unit to know about the accept in the accept clock: **`c_acc`**, a new combinational
output of the data cache ("the store on the port is taken"), threaded through the compat and the
core to the bus unit as `mem_acc`, where it ends in registers only (the issue pointer and the
`mem_*` registers) - never at the core's exception mux, the path that made `c_ack` registered.
On `mem_acc` the bus unit presents the next FIFO entry at once (the issue pointer `sb_ip`
advances; the pop, `sb_rp` and `sb_vld`, stays on the ack, so the forwarding lookup and the
overlap test keep a store until the cache has merged it - a pop at the accept would open a
one-clock window in which a read of the same longword saw neither the FIFO entry nor the merged
copy). The cache accepts a store in the PASS clock of the store before it when that one MERGES
into a copyback line (`pa_ok`: st_merge, r_cb, not a line store, no snooped window, the new
store on the update path, nothing pending) - the FSM stays in C_PASS with the new store's
latches; a store that misses hands itself to the drain and the next one waits in C_IDLE as
before; write-through and non-posted stores keep the old pace (and the pass uses the LATCHED
request, `st_lat`, since the bus unit moves on). The next store's data read at the accept edge
and the current store's merge write at the same edge can meet on one longword: the merge's
data is kept for a clock (`mw_*`) and bypassed into the next merge. The snoop window flag is per
store (set at the new store's accept, the current store's PASS-clock snoop is judged live). The
MMU keys `pass_hold` to the logical request (`pass_la`): a new address gets its fresh lookup
instead of the previous request's held translation. Split transfers keep the ack-driven pieces,
with the request dropped for a clock after an accept so the cache cannot take a piece twice. The
whole thing sits behind a cache parameter `ST_ACC` (MegaMac 1; a requester that holds a store
level-wise until the ack must not see the PASS-accept).

**Built and measured (01:40).** `ap040_cache.v` (c_acc, pa_rd/pa_ok, st_lat, the mw_* bypass,
parameter ST_ACC), `ap040_mmu.v` (pass_la), `ap040_pipe_tg68k_compat.v` / `ap040_island.v` /
`ap040_pipe_core.v` (the wire and the switch, the island's default 1), `ap040_pipe_bcu.v` (ACC:
sb_ip, st_out, spw_ack, go_acc; and nx_wb - WB posts a store a clock and the stream issues one a
clock one step behind, so the entry wanted at an accept is the one being written in that very
clock: it is presented straight from WB's hand-over). `move16_asm/pipe4c.s` = the store-heavy
windows (1, 2, 8, 9, 14, 15, 1 and 9 at 2 mod 4). TRACE=5 of the C call: the nine stores of the
call (the argument push, bsr, link, six movem registers) are accepted and acknowledged in ten
consecutive clocks, `dc 1/1 c6` every clock - a store a clock, as designed. The windows: four
aligned pushes 19.0 -> 12.7 (the misses still drain, but the next store no longer waits for the
idle clock), the C call 43.1 -> 41.1 only, the bit reader 35.1 unchanged, link/push/pop/unlk and
push/push/pop/pop 12.7 unchanged, the C call at 2 mod 4 53.2 -> 48.1, push/push/pop/pop at 2 mod
4 17.1 -> 16.1. The call gains little because WB hands the stores over one a clock anyway (nine
clocks for nine stores either way) and the old drain overlapped with that; what the stream saved
is the tail. **The call's 41 clocks are now 20 clocks of reads at two each** (the two loads, six
pops, unlk, rts) **and 10 of stores** - item B is the whole remaining prize on the aligned side.

**Item B, the read a clock, sized:** `ap040_ea_fetch.v` keeps ONE read outstanding (`rd_pend`;
a new request only with `!rd_pend || rd_ack`), the fast path answers in the clock after the
request and the bus unit registers `rd_ack`, so EA-fetch sees the answer two clocks after the
request and issues the next one in that clock: two a read, pipelined by nothing. One a clock needs
either a combinational fast answer (the copy's RAM output through the extract mux into the core's
operand path in one clock - the kind of path that made c_ack registered) or two reads in flight
with tags through EA-fetch's step function, the movem sequencer, the bus unit's slot and the
forwarding tests (a second read issued before the first is known to hit, replayed on a miss).
The second is the right one and a design item of its own, not tonight's.

The first `misalign.s` run on the stream hung (33 minutes without a verdict): a taken store's ack
arrives a clock after its accept, by which time the port is down (no next store) or shows a later
one, and the bus unit's `done` wanted `mem_req` - the last store of every burst was never seen as
done, `st_out` never returned to 0, and the next read waited for ever (the C-call window had not
shown it because its reads came behind a burst whose last ack landed while the port still showed
a store). `done` now also takes an ack while a taken store is outstanding (`st_pend`).

**Then the real lesson (02:30).** The interrupt stress still failed - the exception frame's words
lost - and the trace of the bus unit around the first interrupt showed why: the compat never sets
the core's `STORE_POST`, so the island's bus unit runs in the MIX mode (posted stores through
`sp_v`, synchronous ones held on `st_v`), where my ACC switch was OFF (`ACC = STORE_POST ? ST_ACC
: 0`). The bus unit still ran round 4's chain and held every store on the port through its PASS
clock - and the cache, with ST_ACC on, took the SAME store a second time in that clock (the
"nine stores in ten clocks" trace was that double acceptance), and the second acknowledge popped
the NEXT store unaccepted. Hence a lost word, and the "measurement" was an artifact. Fixed
structurally: the bus unit tells the cache which requests are the stream's (`mem_stream` ->
`c_stream`: a FIFO store presented by the ACC issue, never a level-held synchronous store, a
split piece or another requester) and the PASS-accept needs it; the stream is enabled for the
MIX mode (`ACC` from STORE_BUF too, `nx_wb` from `sp_v`). TRACE=5 of the C call on the real stream:
the nine stores accepted and acknowledged one a clock, clocks 61-69, the FIFO never above three.
pipe4c: the C call 43.1 -> 41.1, the bit reader 35.1, link/push/pop/unlk 12.7, push/push/pop/pop
12.7 (two stores never form a stream), four aligned pushes 19.0 (misses drain), four pops 13.1,
the C call at 2 mod 4 53.2 -> 54.1 (its two line-crossing stores now wait for the stream to be
acknowledged before their pieces go, item C), push/push/pop/pop at 2 mod 4 17.1 -> 15.1. The
stream pays in bursts longer than the FIFO; the call's clocks are its reads. misalign, the
interrupt stress and the full stress pass on it; the whole battery passed (misalign_nc, fwd,
dmastress 6/6, stale p1-p5 + race, upstream 86/86, run.sh 16/16, pfstress 6/6, funimp_isl
16/16, rand_isl), commit 809d247.

**Build M8-r5a-R6** from M8-r4b-R6 (NO_REF_SYNTH): met timing at +0.020 (r4b +0.374; the
physopt log's last paths are the bus unit's `st_out`/`sp_s`/`mem_req` and the cache's `c_acc`,
so the accept chain is on the critical path), 95.2k LUTs, 177.5 BRAM tiles. **Boots on the board
(2026-12-06 09:45, HDMI capture: the Finder with the restored windows, the QDAccel INIT in
place) = the REF.** **Speedometer 4.02 on it (Steve's run, 09:50, against r4b):** CPU 1.73 (=),
integer average **2.41 -> 2.44** - KWhet 6.89 -> 7.12, Dhrystone 1.65 -> 1.68, Towers 1.91 ->
1.95, Puzzle 1.89 -> 1.91, Queens 1.50 -> 1.51, Int. Matrix 2.50 -> 2.51; Quicksort 1.97, Bubble
Sort 1.73, Sieve 2.23 flat, Permute 1.77 -> 1.76 - the call-heavy rows gained 1-3 %, the rest
nothing, as pipe4c predicted (the stream pays only in bursts longer than the FIFO). FPU average
1.07 -> 1.10 (FFT 0.94, KWhet 1.20 -> 1.26, Matrix 1.10), Math 25.54 -> 26.59. Colour 0.61 / 0.55
/ 0.79 / 1.36 / 1.51 (average 0.96; r4b 1.34 / 1.50), Graf 0.55, Disk 3.03, PR 1.18. Nothing lost.
**The unstuff on M8-r5a-R6: about 5:50** (r4b 5:53, r4 6:10, r3b 8:06; the hard disk, Expander at
4096 KB) - one percent, inside the run-to-run noise: StuffIt's decoder streams few stores in a row,
its clocks are the reads of the call frames (item B) and the line-crossing stores (item C).

### 2026-12-06: M8 round 5, item B - two reads in flight (rdq2) and LDX on

**The read path before.** Every operand read cost two clocks at best: EA-fetch issues it (`rd_req`),
the data read path answers the clock after (`dfp_hit`), the bus unit registers the acknowledge the
clock after that, and only in that ack clock may the next read go - a MOVEM pops a register every two
clocks, a run of loads goes one per two clocks, CMPM's second load went out one clock after the
first's ack (stepf's `!rd_pend`), three clocks behind the first. The cache's hit is deliberately kept
off EA-fetch's stall chain (the LDX design note: "the cache's hit/miss is NOT on this stage's stall
chain", timing), so a combinational acknowledge was out.

**rdq2: TWO reads in flight, answered in order.** EA-fetch keeps a second entry (`rq1_*`: the younger
read; `rd_pend`/`rd_tag`/`rd_a_q` stay the older, q0): a read may issue while one is outstanding when
its address does not depend on it - the next instruction's early read in the clock this one
dispatches through LDX, a MOVEM's next register (`mm_step` pend = "no room"), the second load of a
two-load instruction (CMPM, CHK2; not a bitfield, a locked RMW, MOVES or a two-micro-op instruction:
`rq_two_ok`). `next_rd` skips the reads already issued (`iss_smi/dmi/sld/dld`, set with the request,
cleared at the capture) and returns nothing while a memory-indirect pointer read is in flight (the
loads behind it take their address from its answer); stepf's `!rd_pend` became `iblk` (no room, or a
second own read not allowed), `rd_pend && !rd_ack` became `rwait` (own reads still to come after this
clock), the `!cap` guards fell (the issued flags make the next read right in the capture clock). The
instruction's OWN read is q1 while q0 belongs to a departed load (`ldx_pend`), else q0 (`own_v`,
`i_rd` for the interrupt boundary). The LDX candidate is the youngest own read: q1 when q0 answers
this clock (the departed load's end, or the capture of this instruction's first read - CMPM's SLD
captured and its DLD dispatched late in ONE clock: `dn_sld/dn_dld`, `s_val_c/d_val_c` take the capture
under q0's tag and the LDX under the candidate's), else q0 as before; the new LDX dispatch is written
before the old one's end in the register block (a late answer holds EX, so they never collide, a
simulation check says so). A flush, store fault, this stage's redirect or a read error drops every
read still in flight after that clock and the one issued in it (`rq_dropall`, last in the block). MOVEM
keeps the register of each in-flight read (`mm_rreg1`) and a TWO-deep answer buffer (two answers can
land in consecutive stalled clocks; `mm_step` buffers a second answer behind a buffered one).

The bus unit's slot has two entries (`dq2_*`), the head goes on the port, the younger moves up at the
head's answer or port issue; never a slot answer while a port read is in progress (`rd_busy`). The data
read path's verdict is taken only for the entry it was looked up for (`flk`, the lookup was launched
last clock for it) and only while it is the head; a younger entry's verdict is dropped and the entry
marked `nlk` - **re-lookup**: when such an entry is the head with the port quiet, the bus unit asks the
core to look it up again (`relk`, in place of a new request's lookup, which then gets its own
re-lookup later; the core's `lkm_*` mux feeds the fast path, the FIFO compare and the issue-clock store
checks). Without it window 7 (the C call at 2 mod 4) went 54 -> 69 clocks: after one pop was refused
(its lookup overlapped the pushes still in the FIFO) every pop behind it, issued blind, lost its
verdict and went out on the port as a split misaligned read, six to eight clocks each. The RAM verdict
is kept per entry too (`lk_ram`/`head_ram`, the core's `d_rd_fwd2` takes the head's), so WB's store may
answer the head (fwd2) while a younger read sits behind it - the core's one held verdict (`slot_ram`) is
the last lookup's, the younger's then; without this LDX on lost 3.4 clocks on the push/push/pop/pop
windows (the first pop's fast answer refused for the push still in WB, and WB's own answer then
blocked by the younger).

**LDX was off on the board** (CPU040_OPTS 831, bit 7 clear since Megamiga 0.6.0's 311 "store-path
speed-ups + copyback"; the TC64 set had it on). Without it a load's successor can issue its early read
only in the load's capture clock, so the queue alone helped MOVEM and the two-load instructions, not a
run of loads. With LDX the load dispatches in the clock after its issue with the answer the path gives
(or EX waits for the late one), and the next instruction's early read goes out in that clock - one load
a clock. Every island bench now instantiates the island with LDX on (`tb_move16.sv` TB_LDX 1, tb_dmastress,
tb_stale, tb_funimp_isl/isl2, tb_dmacoh, tb_vinv); the board's word is **959** (`main.vhd`).

**Numbers (tb_move16 pipe4c, CPU clocks a turn; r5a = item A on the board):**

| window | r5a | rdq2, LDX off | rdq2 + LDX on |
|---|---|---|---|
| 1 the six-register C call | 41.1 | 36.1 | **34.1** |
| 2 the one-bit reader | 35.1 | 35.1 | **28.1** |
| 3 link / push / pop / unlk | 12.7 | 12.7 | 12.7 |
| 4 push / push / pop / pop | 12.7 | 12.7 | 12.7 |
| 5 four aligned pushes | 19.0 | 19.0 | 19.0 |
| 6 four pops | 13.1 | 13.1 | **9.1** |
| 7 the C call at 2 mod 4 | 54.1 | 54.1 (69.1 before the re-lookup) | 54.1 |
| 8 push/push/pop/pop at 2 mod 4 | 15.1 | 15.1 | 15.1 |
| pipe4b: the bubble pass (clocks) | 359447 | 347686 | **287523** |

The bubble pass (Speedometer's CPU figure) is 20 % shorter: CMPM's two loads go out in consecutive
clocks and the second is dispatched late in the first's capture clock. Window 7's pops still go on the
port: a head refused for a FIFO overlap waits for the port as before (a re-lookup on `sb_ovl` instead
is the next candidate there; the pushes themselves are item C's line-crossing stores).

**Proof.** The whole battery on rdq2 with LDX off (misalign, misalign_nc, fwd, dmastress 6/6, stale
p1-p5 + race, upstream 86/86, run.sh 16/16, pfstress 6/6, funimp_isl 16/16, rand_isl), misalign, both
stress sets and the upstream suite again after the per-entry RAM verdict; the battery with LDX on runs.
The EA-fetch has three simulation checks (a read issued without room, an answer with nothing
outstanding, a late LDX answer meeting a new dispatch), the bus unit one (a third request with the slot
full). Traps met: two benches compiled at once through `hoist_iverilog13.py` on the same `work/rtl`
copy insert the same hoisted declaration twice (compile sequentially, or from a private copy under
`work/rtl/<name>/`); the TRACE=5 printer has two new lines (`rq:` the queue, `rq2:` the instruction and
its next read).
 The build was incremental in Vivado's high-reuse mode (93 % of the cells, 82 %
of the nets on r4b's placement; the new accept chain fitted into what was left, hence +0.020): the
next island build starts from r4b or a re-rolled r5a with margin, not from this checkpoint.

### 2026-12-06 (afternoon): item B's first build, and the VRAM fast path's 14,000 LUTs

**The incremental build did not close.** M8-r5b-R6 from the M8-r4b-R6 reference (NO_REF_SYNTH, high-reuse
mode: 87 % of the cells and 75 % of the nets kept) placed at WNS -5.5 ns and the router reported
"congestion is preventing the router from routing all nets", -3.7 ns in its fourth global iteration
after two hours; killed. The placed checkpoint (kept in `~/megamac-builds/M8-r5b-incr-killed/`, with
`cong.tcl` = `report_design_analysis -congestion`, `report_utilization -hierarchical` and the worst
paths, run as `BUILD_CMD='vivado -mode batch -source /builds/.../cong.tcl' CORE/docker-build.sh` beside
a running build) says what it was: the worst cpu_clk paths (EX's `sr_v` into EA-fetch's `eaf_o.c` and
into the bus unit's `fw_data`, the ATC block RAM into `mem_addr` - item B's lookup mux, `lkm_*`) carry
28.5 ns of which **22 ns is routing** and 5-8 ns logic, and neither placement has a congestion window
above level 5. So the incremental flow had scattered item B's 13 % new cells into the gaps of r4b's
fixed placement; not a logic depth, not a design congestion. A fresh placement was started instead
(Steve: "try a fresh one"), and the per-module comparison of the two placements turned up the real fat:

**`mac_vramfp` grew by 1,775 LUTs although item B never touched it** (12,070 -> 13,845; the island
SHRANK by 218), and `vramfp_hist.tcl` (the LUTs of the module by the net they drive, both checkpoints)
showed why it could: the four byte arrays of the read cache, `ce_lo/ce_hi/co_lo/co_hi`, are 3,300-3,600
LUTs EACH - 14,600 of the module's LUTs, 10 % of the FPGA - and the swing (co_hi +567, ce_hi +390,
ce_lo -271) is synthesis mapping the same mux trees differently. Synthesis says so since 2026-10-27:
`Synth 8-4767 Trying to implement RAM 'ce_lo_reg' in registers ... RAM has multiple writes via different
ports in same process` - the arrays carry `ram_style distributed` but were written from two places (the
queued write's cache update and the fill word), so Vivado dissolved them into 4,096 flip-flops with
128:1 byte read muxes and 128-way write decodes. **vramfp-lutram:** the process computes one write port
(`v_cwe/v_cwa/v_cwd`: the queued write's lanes, or the fill word's two lanes; an assertion that both
never come in one clock - the island issues nothing while a read is open and the CPU's port waits) and
each array has ONE write statement. Expected: ~100 LUT RAMs in place of ~14,600 LUTs and 4,096 flops, the
biggest single relief the island's placement can get. `tb_vramfp` and run.sh (16/16) are the proof, and an
out-of-context synthesis of the module (`~/megamac-builds/ooc/vramfp_ooc.tcl`, 2022.2) the measure: **410
LUTs (170 of them distributed RAM: each array `RAM64M x 6`) and 289 flip-flops** in place of 13,845 LUTs
and 4,451 flip-flops - the module is 3 % of its former self. The build figures follow. (Also seen in the log: QNICE's `bus_uart` ring buffer dissolves the same way - small,
the framework's, left alone.)

**Build M8-r5b-R6, fresh (2026-12-06 16:14):** met timing at **+0.154 ns** (WHS +0.036), 96,143 LUTs
(r4b 95,427: item B is +700 LUTs net, with the vramfp swing inside), 177.5 BRAM tiles, in 40 minutes
without a re-roll - the fresh placement was the cure; the incremental high-reuse flow is the wrong tool
for a change of 13 % new cells in the island's band (a rule: incremental for small island changes and
firmware-free re-rolls, fresh when the island grows a structure). Saved with `fw/`; not loaded yet.
M8-r5c-R6 (item B + vramfp-lutram, the second checkout `~/megamac-wt2`) builds in parallel.

**Build M8-r5c-R6, fresh, item B + vramfp-lutram (2026-12-06 16:25):** met timing at **+0.348 ns** (WHS
+0.033; cpu_clk +0.367, the hr_rwds output is the WNS), **82,847 LUTs** (r5b 96,143: -13,296; LUT RAM
2,220) and 53,406 flip-flops (-4,200), 177.5 BRAM tiles, 50 minutes in the second checkout
`~/megamac-wt2` beside r5b. The read cache's arrays are in the distributed RAM table of the synthesis log,
the write queue `q_mem` still dissolves ("invalid write to RAM": the 56-bit concatenation written under
`v_push`; ~900 flops, the next small diet) and the framework's uart ring buffer as always. Saved with
`fw/`; not loaded yet. The design is at 62 % of the LUTs for the first time since M6.

**On the board (2026-12-06 16:34, Steve's go): M8-r5c-R6 boots to the Finder** (HDMI capture at 16:36:
the desktop with its windows, Speedometer 4.02 opening) = the REF for firmware patches and for small
incremental builds; an island structure gets a fresh placement. Item B (two reads in flight, LDX on) and
vramfp-lutram are on the board together; Speedometer and the unstuff follow.

**Speedometer on M8-r5c-R6 (2026-12-06, ~16:45; Quadra 800 record in brackets):** **CPU 1.73 -> 2.44**
(1.31), Graf 0.57 (1.22), Disk 3.10 (1.90), Math 26.59 -> 29.29 (19.78), PR 1.18 -> 1.32 (1.51). Integer:
KWhet 7.12 -> 7.69, Dhrystone 1.68 -> 1.92, Towers 1.95 -> 2.18, Quicksort 1.97 -> 2.10, Bubble Sort
1.73 -> 1.87, Queens 1.51 -> 1.68, Puzzle 1.91 -> 2.41, Permute 1.76 -> 1.88, Int. Matrix 2.51 -> 3.06,
Sieve 2.23 -> 2.25, **average 2.44 -> 2.70** (1.88). FPU: FFT 0.94 -> 0.96, KWhet 1.26 -> 1.31, Matrix 1.10
-> 1.14, average 1.10 -> 1.14 (0.98). Colour: B&W 0.61 -> 0.63, 2 bit 0.55 -> 0.56, 4 bit 0.79 -> 0.81,
8 bit 1.36 -> 1.39, 16 bit 1.51 -> 1.54, average 0.96 -> 0.99. The CPU figure (the 2048-word bubble sort)
is the bench's prediction come true: a read a clock through EA-fetch's queue with LDX dispatching the
compare early (pipe4b -20 %, the board +41 %: the bench's RAM answers in fewer clocks than the board's
SDRAM path, so a read removed from the critical chain is worth more on the board). Every integer row is
above the Quadra 800 now, Int. Matrix 2.3x; Steve: "ooohhh". The 1/2/4-bit and Graf rows are the ROM's
drawing against the VRAM and stay at half - the next target after item C is there, not in the island.

**The unstuff on M8-r5c-R6: 5:09** (r5a ~5:50, r4b 5:53, r3b 8:06, r2 8:20): -12 % - the decoder's time
was its reads (a call per bit, a virtual call per byte, the pops behind every return), as the r5a
measurement said. Round 5 so far: item A one percent, item B twelve. Item C (the line-crossing store
whole) and the re-lookup on `sb_ovl` are next for the island; the drawing rows for the Mac.

**Marathon on M8-r5c-R6 (Steve, 2026-12-06 evening): 100 % screen, high detail, 10-16 fps** (2026-11-16:
~12 fps full screen, a frame ~85 ms of which ~40 the game's own copy loop into the VRAM). The island's
rounds move it little: the frame copy is its own loop against the VRAM port, not CopyBits.

### 2026-12-06 (evening): M8 round 5, item C - the line-crossing store in the stream (xst)

**What it cost.** A longword store that crosses a 16-byte line (every fourth push on a 2-mod-4 stack:
two of the C frame's nine) was a SPLIT entry to the bus unit: under st-acc it waited until nothing was
outstanding (`nx_split && (st_out != 0 || acc_st)`), then ran its two word pieces level-held through
`sp_on` with the request dropped for a clock after each accept, and only then did the stream restart.
The TRACE=5 run of window 7 (the C call at 2 mod 4; `TRACE_PASS` counts from 0, so pass 6 - the first
run at 7 traced window 8 for ten minutes) shows the nine stores take 14 clocks against the aligned nine,
but the stall spreads: the stream behind the split entry stands, the pops behind the stores wait, and
the turn is 54.1 clocks against the aligned call's 34.1.

**xst** (`ap040_pipe_bcu.v`, parameter `XST` = 1, effective with ACC): a FIFO entry's piece count is
recorded at its push (`sb_np`: 0 whole, 1 two words for a longword at 2 mod 4, 1 two bytes for an odd
word crossing a line, 3 four bytes for a page crossing - the old `crosses`/`misal`/`wsplit` rules, in
`npm1`). The stream presents a split entry's pieces back to back as ordinary stream stores (`nx_h` the
piece, `mem_h`/`mem_hl` the piece on the port and whether it is the entry's last, `sb_ih` the next piece
while the port is down): piece k of a two-word split is the word at a + 2k with the matching half of
the data, of a byte split the byte at a + k - aligned, so the data cache takes each like any store, one a
clock. `st_out` counts PIECES (the acks), the new `st_pres` counts entries presented whole (`st_unis`
uses it), the entry pops on its last piece's ack (`sb_ah`, `last_ack`), `sb_cnt` and `st_pres` move
then; a store WB hands over straight from its port (`nx_wb`) is never a split one (its pieces take
clocks; it waits for the array). A posted store's fault was fatal before (`st_err`) and is fatal now, so
no exception-frame work; WB's level-held stores and the reads keep the old `sp_on` split. Two simulation
checks (a split store from WB's port; non-consecutive pieces).

| window (pipe4c, clocks a turn) | r5c | xst |
|---|---|---|
| 1 the six-register C call | 34.1 | 34.1 |
| 2 the one-bit reader | 28.1 | 28.1 |
| 3 / 4 link-push-pop-unlk, push-push-pop-pop | 12.7 | 12.7 |
| 5 four aligned pushes (misses) | 19.0 | 19.0 |
| 6 four pops | 9.1 | 9.1 |
| **7 the C call at 2 mod 4** | **54.1** | **35.1** |
| 8 push/push/pop/pop at 2 mod 4 | 15.1 | 15.1 |

The C call on the Mac's stack (every stack is at 2 mod 4 during the unstuff) now costs one clock more
than the aligned one. pipe4's 21 windows, r5c -> xst: 3 the CRC call with a byte push 49.7 -> 43.7,
10 the C call at 2 mod 4 54.2 -> 35.2, 11 the bit reader at 2 mod 4 45.1 -> 40.1, every other window
identical (16, four pushes at 2 mod 4, stays 23.8: those pushes miss and drain, the crossing is not
their pace); pipe4b's bubble pass 280.8 both (no crossing in it).

**Proof.** misalign, misalign_nc, fwd, dmastress 6/6 (both stacks, DMA + interrupts), upstream 86/86
(the programs with LDX on), run.sh 16/16, pfstress 6/6, funimp_isl 16/16, rand_isl (four seeds, three
interrupt settings, no mismatch), stale p1-p5 + the race. Build M8-r5d-R6, fresh, from these sources.

**Build M8-r5d-R6, fresh, item C on r5c's sources (2026-12-06 19:11):** met timing at **+0.182 ns** (WHS
+0.036; cpu_clk +0.269), **82,662 LUTs** (r5c 82,847: xst is -185 - the old split's wait logic was the
bigger half) and 53,446 flip-flops, 50 minutes, no re-roll. Saved with `fw/`; not loaded yet.

**On the board (2026-12-06 19:13, Steve's go): M8-r5d-R6 boots to the Finder** (HDMI capture at 19:14,
the desktop with its windows) = the REF. Item C is on the board; the unstuff and Speedometer follow.

**Speedometer on M8-r5d-R6 (2026-12-06 ~19:20; r5c in brackets):** CPU 2.45 (2.44), Graf 0.58, Disk 3.11,
Math 30.35 (29.29), PR 1.34 (1.32). Integer: KWhet 7.94 (7.69), Dhrystone 2.01 (1.92), Towers 2.22
(2.18), Quicksort 2.11 (2.10), Bubble Sort 1.86 (1.87), Queens 1.71 (1.68), Puzzle 2.43 (2.41), **Permute
2.00 (1.88)**, Int. Matrix 3.06 (3.06), Sieve 2.25 (2.25), **average 2.76 (2.70)**; Quadra 800 1.88. FPU
average 1.13 (1.14), colour average 1.00 (0.99). The gains sit where the C calls are (Permute +6 %,
Dhrystone +5 %, KWhet +3 %); the loops without a frame are flat, as pipe4 said.

**The unstuff on M8-r5d-R6: 5:02** (r5c 5:09, r5a 5:50, r4b 5:53, r3b 8:06, r2 8:20) - two percent for item
C, against the bench's 35 % on the bare C call at 2 mod 4. The decoder's calls are cheap already; what
remains of its 5 minutes is spread over the reads (the pops at 2 mod 4 still take the port when a FIFO
overlap refuses the fast answer - the re-lookup on `sb_ovl`), the misses of the table-driven code and
the plain instruction count. Round 5 on the board: A one percent, B twelve, C two; 5:53 -> 5:02 in all
(-14 %), Speedometer integer 2.41 -> 2.76. **Round 5 is complete; M8-r5d-R6 = the REF.**

### 2026-12-06 (night): the pops - fwd-byte and write-allocate (walloc)

**Why a pop at 2 mod 4 went to the port.** The TRACE=5 run of pipe4c window 8 (push/push/pop/pop at 2 mod
4: pushes at eff6 and eff2, pops of the same) on r5d: the first pop is forwarded from WB's store (2
clocks), the second is refused with `hit 1 ovl 1 fw_ok 0` - the FIFO holds its push (sb_ovl, byte-exact),
but the forwarding search found the YOUNGER push at eff2 first: `f_ovl` compared LONGWORD INDICES (a1[11:2]
against the other's first and last index), and a longword at eff2 (bytes f2-f5) and one at eff6 (f6-f9)
both touch longword eff4 without a byte in common. The search stops at the first overlapping store
(`fw_done`), it did not cover, no forward; the pop waited for the FIFO to drain and went to the port: 6
clocks instead of 2. **fwd-byte** (`ap040_pipe_bcu.v`): `b_ovl` = the byte intervals of the page offset
meet (the FIFO's `sb_lo/sb_hi` and the lookup's `lk_lo/lk_hi`, which `lk_hit` had already), for the FIFO,
WB's and EX's store; exact in a page, conservative across pages like the index test. pipe4 on r5d + fwd-byte:
window 3 (the CRC call with a byte push) 43.7 -> 31.7, window 13 (push/push/pop/pop at 2 mod 4) 15.1 ->
**17.8** - worse, and the trace said why: with both pops forwarded nothing ever READ the stack line, the
line was never filled, and every push MISSED and drained to the island (`look_hit 0 dr_active 1`, ~6
clocks a store, the FIFO full at 4). The store path had no write-allocate: window 14's four aligned
pushes (19.0 clocks, "the drain, not the handshake, is that window's pace") were the same thing.

**walloc** (`ap040_cache.v`, parameter `WALLOC`; compat `AP040_WALLOC`, island `WALLOC` = 1): a posted
store that misses a line of a copyback page (`wal_start`: the first C_PASS clock, `st_chk && st_posted &&
r_cb && !r_line && !st_merge && !st_snooped && fill_ok && !dr_active`) fetches the line over the fill
channel as a read miss does (`fill_req`, C_FILLC), merges its bytes into the arriving line (`wal_merge` on
`fill_data`, big-endian lanes, a store never crosses its line since xst), writes it into the victim way
(C_FILLW) and validates it DIRTY (C_TAGW: `db[row][way] <= r_wal && validated`) - the 68040's copyback
rule. A dirty victim is pushed first (C_PUSH with `P_WAL`, back through the one-clock C_WALGO, 4'd12,
to the fill). The store was acknowledged at its acceptance (posted) and gets no second answer. The
drain stays the fallback: write-through pages, line stores, a snooped window, a dirty victim while a
table walk owns the master, a fill the snoop spoiled (C_TAGW does not validate: the store's bytes are
nowhere else, so it drains then), a fill error, a push error. Next stores wait in the stream while the
fill runs (~29 CPU clocks from the bench's RAM; the decoupled drain let the FSM go free at once).

**Two things it broke, one mine.** (1) Every tb_move16 program copies its code to $9D00 with stores and
jumps there: those stores used to miss and drain, now they allocate and the code sits dirty in the data
cache while the instruction fetch reads RAM - the program ran stale memory. A 68040 program flushes
after writing code (the Mac ROM's FlushCodeCache is a CPUSHA; move16.s and gen_stale.py did it), so
the eight pipe*.s programs got `cpusha bc` after their copy loop. (2) misalign.s then FAILED with
corrupted data: during the allocated store's fill the cache's tag port A still read `a_row` = the row
of the NEXT store on the slave port (the stream had moved on), so C_TAGW's row merge (`tags_next`,
`val_next`, `rq + 1`) was computed from a foreign row and written into the allocating store's row -
the read path never had this because a read is level-held until its answer. `tag_ridx` follows `r_row`
through C_WALGO/C_FILLC/C_FILLW/C_TAGW while `r_wal`; `r_bank` is cleared at `wal_start` too.

| pipe4c window (clocks a turn) | r5d | fwd-byte | fwd-byte + walloc |
|---|---|---|---|
| 1 the six-register C call | 34.1 | 34.1 | 34.1 |
| 2 the one-bit reader | 28.1 | 28.1 | 28.1 |
| 3 link / push / pop / unlk | 12.7 | 12.7 | **8.1** |
| 4 push / push / pop / pop | 12.7 | 12.7 | **8.1** |
| 5 four aligned pushes (misses) | 19.0 | 19.0 | **7.1** |
| 6 four pops | 9.1 | 9.1 | 9.1 |
| 7 the C call at 2 mod 4 | 35.1 | 35.1 | 35.1 |
| 8 push/push/pop/pop at 2 mod 4 | 15.1 | 17.8 | **8.1** |

misalign passes on the fixed pair. pipe4's 21 windows, r5c -> the pair: 3 the CRC call 49.7 -> 31.6, 8/9
link-push-pop-unlk and push/push/pop/pop 12.7 -> 8.1, 10 the C call at 2 mod 4 54.2 -> 35.1 (xst), 11 the
bit reader at 2 mod 4 45.1 -> 40.1, 13 push/push/pop/pop at 2 mod 4 15.1 -> 8.1, **14 four aligned pushes
19.0 -> 7.1, 16 four pushes at 2 mod 4 23.7 -> 7.1** (the lines stay now), 20 the bubble pass with a CPUSHA a
turn 449.6 -> 406.4, **21 Speedometer's real-size CPU test 1003.7 -> 1115.5 (+11 %)**: its turn refills 2048
words with a `move.w (a0)+,(a1)+` loop - eight word stores a line that no read follows for a while - and a
streaming store now pays the line fill (~29 CPU clocks from the bench's RAM, a dirty victim's push on
top) where the drain took ~5 clocks a store and let the FSM go. The 68040 pays the same (copyback
allocates on a write miss; a sequence that writes whole lines is what MOVE16 and the push buffer are
for). The board decides whether the CPU figure (2.45) keeps it; a fill-less allocation for a line that
gets written whole is the mitigation if not. pipe4b 280.8 both.

**Build M8-r5e-R6, fresh, fwd-byte + walloc on r5d's sources (2026-12-07 00:55):** met timing at **+0.182 ns**
(WHS +0.040; cpu_clk **+0.461**, the best cpu_clk slack of the M8 builds - the WNS is an inter-clock
path as in r5d), **83,428 LUTs** (r5d 82,662: walloc's merge, the one-write-port muxes and the fill-state
additions are +766) and 53,423 flip-flops, 50 minutes, no re-roll. The first attempt died in synthesis on
`wal_merge`'s loop-variable part-selects (Synth 8-524; iverilog takes them) - rewritten with constant
selects, `elab_check.tcl` first from now on. Saved with `fw/`; not loaded yet.

**On the board (2026-12-07, Steve loaded M8-r5e-R6 himself - the session's JTAG call was held by the
auto-mode check): boots; Speedometer (r5d in brackets): CPU 2.45 (2.45), KWhet 8.09 (7.94), Dhrystone
2.13 (2.01), Towers 2.27 (2.22), Quicksort 2.12 (2.11), Bubble 1.87, Queens 1.71, Puzzle 2.43, Permute
2.06 (2.00), Int. Matrix 3.07, **Sieve 1.45 (2.25)**, average 2.72 (2.76); FPU 1.14, colour 0.99.** The
stack-heavy rows gain 2-6 %, the CPU figure holds (the refill's fills cost what the pass's hits save),
and the Sieve loses a third: its marking loop stores one byte per line at large strides over an 8 KB
array that does not fit the 4 KB cache - every such store now fetches the line (~29 clocks) and evicts a
dirty one (a push) where the drain took ~5. Write-allocate on the FIRST touch is wrong for sparse
strided stores; the fix is **second-touch allocation**: a drained store miss records its line in a small
buffer of recent store-miss lines, and only a store that misses a line in that buffer allocates - the
second push into a frame line allocates (the frame lines stay, as before), a stride that touches a line
once drains as it always did.

**The unstuff on M8-r5e-R6: 4:59** (r5d 5:02, r5c 5:09, r4b 5:53, r3b 8:06) - one percent for fwd-byte +
first-touch walloc together: the decoder's frames were cached already, and whatever its table writes lost
to the fills, its pops gained back. Second-touch allocation (next) keeps the frames and gives the
strided stores their drain back.

### 2026-12-07: second-touch write-allocate (walloc 2) and the sieve window

`ap040_cache.v` WALLOC = 2 (the island's default now; tb_move16 `TB_WALLOC`): a drained copyback store
miss records its line in `wm_a[0:3]` (a four-entry round robin), and `wal_start` needs `wm_hit` - only a
store missing a line that a drained store missed recently allocates. pipe4c got window 9, the Byte sieve
(8191 flags at $30000 set sequentially, then every prime's multiples cleared at its stride, one pass -
ten ran past the bench's wall), the pattern that cost Speedometer's Sieve row a third on r5e:

| pipe4c window (CPU clocks, the sieve raw) | drain (r5d) | first touch (r5e) | second touch |
|---|---|---|---|
| 3 link / push / pop / unlk | 12,986 | 8,272 | 8,267 |
| 4 push / push / pop / pop | 12,995 | 8,275 | 8,271 |
| 5 four aligned pushes | 19,466 | 7,253 | 7,253 |
| 8 push/push/pop/pop at 2 mod 4 | 18,254 | 8,266 | 8,266 |
| **9 the sieve, one pass** | **269,168** | **377,476 (+40 %)** | **272,255 (+1 %)** |
| 1, 2, 6, 7 (the C calls, the pops) | | unchanged | unchanged |

The bench reproduces the board (Sieve 2.25 -> 1.45 is -36 %), and the second touch keeps every stack
gain with the sieve at one percent of the drain. pipe4's 21 windows: every first-touch gain kept (3 the CRC
call 31.7, 8/9/13 8.1, 14/16 7.1, 20 404.7) and **window 21, Speedometer's real-size CPU test, 1115.5 ->
1000.4** (r5c 1003.7: its streaming refill drains again, its pass keeps what the frames gained). misalign
and a DMA stress case pass; the battery runs.

**Build M8-r5f-R6, fresh, second-touch walloc on r5e's sources (2026-12-07 ~02:50):** met timing at
**+0.057 ns** (cpu_clk +0.057 - the placement lottery: the same island logic placed at +0.461 in r5e; WHS
+0.036), **83,226 LUTs** (r5e 83,428: the recent-miss buffer costs nothing, the gate removed a little),
53,526 flip-flops, 50 minutes, no re-roll. Saved with `fw/`; not loaded; the battery runs.

**pfstress `nopush +dma+irq` FAILED on second touch - and the hole is older (lrd-dirty, 2026-12-07).** The
battery on WALLOC = 2 passed everything but that case (check 2, the BlockMove copy's checksum); first
touch and the drain pass it, DMA alone and interrupts alone pass it. The report (`fail5` names the first
differing longword: marker = turn << 10 | index) pointed at line $14A70 of buffer B, copied from $10A70
of A, both in cache row 39, and a row-39 probe of the whole failing turn (the bench's probe block with
the row and the window changed, `work/tb_dmastress_p39b.sv`) showed it: A's line was merged dirty in way
2 at 32.217 ms; the MOVE16 source read of it at 33.696 ms took 12 clocks instead of a hit's 6 and
returned 486E5680, not 71863FAB, and 4 clocks into that read a DMA write to ANOTHER line of row 39 had
snooped the row. move16line's C_LRD rule: "a snoop hit the row meanwhile: the line as read may predate
it - take it from memory instead (no allocation)" - right for a clean line in a write-through world,
wrong for a DIRTY one under copyback: its copy is the newest there is (a DMA write to the line itself
pushes and invalidates it through the coherency handshake before it lands; the snoop was to a
neighbour), and memory's copy is older. The normal read path already knew (`look_take` takes a snooped
hit when the way is dirty, `st_merge` keeps merging); the line read did not. Fix: C_LRD re-fetches only a
clean line. Not walloc's bug - it has been on the board since move16line (2026-10-30), a BlockMove of
freshly written data during SONIC or SCSI DMA could copy a stale line; second-touch allocation shifted
the timing into the one-clock window (the age-gated experiment passed by shifting it out again).

**Build M8-r5g-R6, fresh, second-touch walloc + lrd-dirty (2026-12-07 ~15:30):** met timing at **+0.165 ns**
(cpu_clk +0.165, WHS +0.036), **83,315 LUTs**, 53,527 flip-flops, 50 minutes, no re-roll; `elab_check`
first. Saved with `fw/`; not loaded (the battery on these sources runs). M8-r5f-R6 (second touch without
lrd-dirty) stays unloaded.

**Battery on second touch + lrd-dirty, all clean:** misalign, misalign_nc, fwd, dmastress 6/6, pfstress 6/6
(the failing case passes; seeds 1 and 2 passed even without the fix - the one-clock window), stale
p1-p5 + race, run.sh 16/16, funimp 16/16, rand, upstream 86/86. Watch item: pfstress's worst DMA
coherency wait is 1,384-1,545 bus clocks (~55 us) in the CPUSHA variants (r5d: 79-214) - the handshake
is served from C_IDLE only, and a CPUSHA sweep now pushes every store-allocated line before it gets
there (r5d's drains left those lines clean). The SONIC model buffers eight frames, the board's flood
test is the check; serving the handshake between the sweep's rows is the fix if it bites.

### 2026-12-07 (afternoon): fwd-mask - the forwarding search without arithmetic on the lookup side

r5f's worst path, 23.4 of the 23.8 ns, 32 logic levels, 73 % routing: decode's register number ->
EA-fetch's address -> the bus unit's lookup -> the forwarding search -> `fw_data`. Seven of its levels
were CARRY4 chains: fwd-byte's two 12-bit interval compares per entry (`b_ovl`) and the interval adder
(`lw_last`) on the lookup address, and the core's `lwol` (EX's and WB's store against the lookup,
`ex_st_iss`/`wb_st_iss`) had the same. **fwd-mask** (`ap040_pipe_bcu.v`, `ap040_pipe_core.v`): an access is
its longword index in the page (addr[11:2]), the index after and before it, and its BYTES in its first
longword and in the next as 4-bit masks (`bm0`/`bm1`; a line is four indices, its line number =
index[9:2]). Two accesses meet (`ovl_m`) when an index pair is equal and the masks there share a bit;
one covers the other (`cov_m`) when its masks contain the other's at the matching indices, with the page
compared by equality. The FIFO keeps index, index+1, index-1 and the two masks per entry (registered at
the push: `sb_i0/sb_i1/sb_im/sb_m0/sb_m1` replace `sb_lo/sb_hi`); WB's and EX's stores compute theirs from
their registers (their increments start at the clock edge); the lookup side has equalities and mask ANDs
only. Exactness and the page-wrap conservatism are those of fwd-byte (a wrapped index pair aliases
across pages as the intervals did); a line read forwards nothing and a line store forwards nothing, as
before. `lwol` takes the same functions (the store is side 1 with the increments).

Bench: misalign, misalign_nc and fwd pass; pipe4c and pipe4 are clock-identical to second touch in every
window (the search answers exactly as before). The battery and a build (M8-r5h-R6) follow: the gain is
the critical path, measured there.

**Build M8-r5h-R6, fresh, fwd-mask on r5g's sources (2026-12-07 ~17:40):** met timing at **+0.161 ns** (cpu_clk
+0.171, WHS +0.032), 83,423 LUTs (+108: the per-entry index registers), 53,681 flip-flops, no re-roll.
The forwarding path is OFF the list: r5h's ten worst cpu_clk paths all start at the data ATC's block RAM
(`g_dfp.datc_reg_0`, the fast path's translation) and end at the instruction fetch's address enable
(`f_fa_reg` CE) and the bus unit's `mem_addr` - the lookup's verdict reaching the pipe's stall and issue
(36 levels, 8 of them CARRY4). The slack moved only +0.006 against r5g because that path is as long as the
old one was; it is the next candidate (the verdict's gating of IF could take a registered copy). Saved
with `fw/`; not loaded.

**Speedometer on the second-touch build (2026-12-07 evening, on M8-r5h-R6 - Steve loaded it himself and confirmed; r5e in
brackets, the Quadra 840AV record on the right of his screen):** CPU 2.45 (2.45; 840AV 1.58), Graf 0.57
(0.81), Disk 3.13 (1.69), Math 30.36 (24.03), PR 1.33 (1.34). Integer: KWhet 8.09 (8.10), Dhrystone 2.13
(1.76), Towers 2.27 (1.63), Quicksort 2.11 (1.60), Bubble 1.86 (1.62), Queens 1.71 (1.58), Puzzle 2.43
(1.64), Permute 2.06 (1.55), Int. Matrix 3.06 (1.61), **Sieve 2.09 (r5e 1.45, r5d 2.25; 840AV 1.47)**,
**average 2.78 (r5e 2.72; 840AV 2.26)**. FPU 0.98 / 1.31 / 1.14, average 1.14 (840AV 1.18); colour 0.63 /
0.56 / 0.82 / 1.40 / 1.57, average 1.00 (840AV 1.47). Second touch gave the Sieve its drain back within
7 % (the bench said 1 %: the board's fills cost more than the bench's RAM) and kept every other row.
Against the 40 MHz Quadra 840AV the integer rows are 23 % ahead, the FPU 3 % behind, the drawing rows
(the ROM into the VRAM) at two thirds.

**The band (2026-12-07 evening, for the 45 MHz question):** `report_timing -slack_lesser_than 1.6` on
r5h's routed checkpoint (`~/megamac-builds/M8-r5h-R6/tim/band.tcl`, the clustering in the session
log): 329 cpu_clk paths within 1.6 ns of the 23.79 ns period, and **290 of them start at ONE register, the
data ATC's block RAM of the fast path (`mmu/g_dfp.datc_reg_0`)**: its read-out in the answer clock feeds
the translation and cache verdict, the verdict the pipe's stall chain, and the chain reaches - at 33-44
levels, 22-23 ns - the bus unit's issue (`mem_addr` 64 paths, +0.227; `mem_fc/size/kind/req/line`), the
instruction fetch's registers (`f_fa` 32 paths +0.171, `fpc` +0.435, `m_end/m_tg/m_f` +0.925, `infl*`,
`q`, `qm`, `qerr`), the IFP's address and the instruction ATC's port. The remaining 33 paths are
`exe_o -> fw_data` (+0.517, 30 levels): fwd2's cover and extraction from WB's store in the answer clock,
still `f_cov`'s 12-bit compares (fwd-mask changed the lookup-clock search only). Histogram (0.2 ns
bins from 0): 6, 20, 40, 60, 41, 92, 33, 37. So 45 MHz (22.2 ns, -1.6 ns) is not a constraint and not
one path but one MECHANISM with two sinks: (a) the verdict's reach into the instruction fetch - IF could
take the stall of the previous clock (it runs ahead through its queue; a registered stall costs a clock
only when the queue is empty), which retires ~200 of the paths; (b) the verdict's issue of the next
request in the same clock (the read-a-clock chain, 44 levels) - a speculative issue with a cancel, or
the verdict a clock earlier; plus (c) fwd2 on masks. A round of its own ("M8 round 6: the clock"),
with the island benches as the proof, after the functional rounds.

**The unstuff on M8-r5h-R6: 4:58** (r5e 4:59, r5d 5:02, r4b 5:53, r3b 8:06) - second touch and lrd-dirty
change nothing there (its frames allocate on the second push as on the first, its tables are read
back), fwd-mask is clock-identical by design. Round 5's board line: 5:53 -> 4:58, -16 %.

### 2026-12-07 (evening): the keys by their labels (mac_keyboard.vhd)

Steve, on r5h: ":" types ";", "@" is wrong, "and so on - it's not mapped to the MEGA keyboard; I thought
we changed that forever ago". We had - in MegaPPC (`megappc_keys.vhd`, 2026-12-06, from z486's
`pc_keyboard.vhd`), never here: MegaMac's table mapped the MEGA65 keys by their POSITION on a US
keyboard (the key marked ":" to the Mac's ";" $29, "@" to "[" $21, "*" to "]", ";" to "'"). Now by their
labels, with the Mac's Shift synthesised: each key has an entry for the shift keys up and one for
them held (`C_MAP`, `shifted()`): the Apple code and what the Mac's Shift must be while the key is
down (as the shift keys are / pressed / released). ":" = Shift+";", Shift+":" = "[", ";" = ";", Shift+";"
= "]", "@" = Shift+2, Shift+"@" = "{", "*" = Shift+8, Shift+"*" = "}", "+" = Shift+"=", Shift+2 = the
double quote, Shift+6 "&", Shift+7 "'", Shift+8 "(", Shift+9 ")", GBP "\\" and "|", arrow up "^" and
"~", arrow left "`" and "~", Shift+INST/DEL = Help, Shift+CLR/HOME = End; "-"/"_", "="/"+", ","/"<",
"."/">", "/"/"?" and the digits with the Mac's own shifted symbols stay as the Mac has them. When a key
needs the Mac's Shift the other way than the shift keys are, the Mac sees Shift change before the key's
press and back after its release (`sh_sent` = the Shift the Mac has, `sh_key` = the key holding it;
the shift keys' own changes wait while a key holds it, and the key's release restores whatever they
are then); the code a key went down with is kept (`kcode`) so its release matches whatever the shift
keys did meanwhile; the modifier register's Shift bit is the Shift the Mac has been told. Two entries
can enter the FIFO in one clock. Bench `tb_keyboard.vhd` (in run.sh): 20 cases - letters, ":", ";", "@",
Shift+":" with the shift key released or pressed while the key is down, the register. Needs a core
build (a VHDL change): goes into the next one with if-room.

**The SONIC under walloc (2026-12-07 evening, M8-r5h-R6): a 110 MB FTP get with Fetch 4.0.3 at ~360 KB/s,
no error** - nine minutes of received frames, their DMA and the coherency handshakes, Fetch's disk
writes alongside, through the CPUSHA sweeps that now push every store-allocated line: the model's
eight-frame ring absorbs the 55 us waits. The watch item of the walloc battery is closed on the board.

### 2026-12-07 (night): if-room and fwd2 on masks - the first two steps toward the clock

Steve: "we could try these two". **if-room** (`ap040_inst_fetch.v` `IF_ROOMQ`): the fetch request judged
the queue's room with the words ID takes THIS clock (`after_c = qcnt - consume_nf`; `consume` is ID's
and comes through its stall from the data cache's verdict of the clock) - r5h's worst paths ended in
`f_fa`, `fpc`, `m_*` through it. Now the request uses the registered count alone (`room_c`): the words
being taken count as still there, so a fetch waits a clock when the queue is within two words of full;
the queue runs six words ahead, and pipe.s, pipe4 and pipe4c are clock-identical in every window
(pipe.s 7.8 / 8.1 / 21.1 / 13.1 / 2.5 / 10.1 / 2.6 / 6.1 / 10.1 / 10.1 / 161.0 / 133.4). The pop and the
append keep this clock's consume. **fwd2 on masks** (`ap040_pipe_bcu.v`): `fw2_ok`'s cover of the slot's
read by WB's store through `cov_m` (r5h's second path group, `exe_o -> fw_data`). **IF_SOON** (core,
compat, island): the fetch request's other data-side input is EA-fetch's `eaf_redir_soon` (an RTS's
popped return address decides `rts_ok`, which decides the redirect); the knob to drop it from
`fetch_hold` is there, OFF: with it the DMA + interrupt stress hung at $BA1C with an interrupt pending,
and pipe.s gained nothing. A false alarm on the way: the bare `dmastress.hex` run by hand "hangs the
same way" on every build - the script runs `dmastress2.hex`/`dmastress4.hex`; the stress is run through
`run_dmastress.sh` only.

**Quake on M8-r5h-R6 (Steve, 2026-12-07 evening): 3.9 fps**, and "it does not always take every keypress":
at 256 ms a frame a tap shorter than a frame is pressed and released between two of the game's GetKeys
polls, which is where Mac games read their keys - not the keyboard path (the matrix sweep is 1.1 ms,
the FIFO 64 transitions, the ADB side two transitions per ~22 ms with the mouse moving). The frame
rate is the data point: MacQuake is C with floating point per vertex and a software rasteriser into
an offscreen buffer copied to the screen; a Quadra 840AV does ~6-8 fps at 320x200. Our FPU average
is 1.14 of a Quadra 605 (the 840AV 1.18), the integer side 2.76, so the copy to the VRAM and the
rasteriser's memory pattern (strided byte stores: the walloc second touch drains them) are where the
frames are. A future measurement: the PC profile (pcprof.py) over a Quake minute.

**Build M8-r5i-R6, fresh, if-room + fwd2 on masks + the keyboard by labels (2026-12-07 night):** met timing
at **+0.265 ns** (cpu_clk **+0.335**, WHS +0.036), 84,726 LUTs (+1,300: the keyboard's second table and
its 80 kept codes, the FIFO's two-entry push), 54,113 flip-flops, no re-roll. **The fetch paths are gone
from the ten worst:** nine of the ten run from the data ATC's RAM to the bus unit's `mem_addr` (the
issue, sink b of the band), the tenth is the forwarding search again at its new length. The band's
sink (a) is retired as the analysis said; what is left for 45 MHz is the issue path, the hard one.
Saved with `fw/`; not loaded; the battery runs.

**On the board (2026-12-07 night, Steve loaded M8-r5i-R6): boots, "keys are fine"** - the labels type what
they say, the synthesised Shift included. M8-r5i-R6 = the REF (if-room, fwd2 on masks, the keyboard by
labels on top of r5h); Speedometer and the unstuff expected to match r5h.

**Speedometer on M8-r5i-R6 (2026-12-07 23:37; r5h in brackets): CPU 2.41 (2.45), Graf 0.58, Disk 3.20, Math
30.25, PR 1.34; KWhet 8.26 (8.09), Dhrystone 2.12 (2.13), Towers 2.23 (2.27), Quicksort 2.12, Bubble 1.86,
Queens 1.71, Puzzle 2.42, Permute 2.03 (2.06), Int. Matrix 3.06, Sieve 2.09, average 2.79 (2.78); FPU
1.13; colour 0.62 / 0.56 / 0.83 / 1.43 / 1.63 (16 bit 1.57), average 1.01.** r5h within noise, as the
clock-identical benches said. **Steve: the drawing round first, the clock after.**

### 2026-12-07 (late night): the drawing round opens - Quake's profile on M8-r5i-R6

`runprobe.sh` over two 25 s rounds of the timedemo (Steve at the board; `~/megamac-builds/prof/quake-r5i`):
**fp 1.26-1.36 M fast-port transactions/s, fi 270-290 k line fills/s, wr 0.97-1.1 M SDRAM writes/s, l2
570-630 k hits/s, vw 550-840 k VRAM writes/s, vr 28-42 k VRAM reads/s; the PCs 95 % in RAM (the game) and
FLAT: the top 16-byte bucket 1.9-3.7 %, nothing above 4 %.** Read out of RAM and disassembled:
- the hottest game loop ($02A534E8, 5 %): `move.b (a1),(a3); addq.l #2,a3; move.b (a1)+,-1(a3); cmp.l
  a1,d2; bne` - the 320-wide frame DOUBLED horizontally into the 640-wide screen, a byte store a pixel
  twice, then `_BlockMove` of the doubled row to the next screen row (line doubling). 640 x 400 byte
  stores + 128 KB of BlockMove a frame into the VRAM = the vw counts; at ~3 CPU clocks a VRAM byte store
  that is ~1 M clocks a frame, a tenth of the 256 ms.
- the next ($02A08C20, 2-3 %): a span table writer (`swap/ext/or/move.l (a0)+`, two words an iteration
  into RAM), FPU registers restored at its end - the renderer's setup.
- $9B724 (2-4 %, the system heap): a two-instruction wait loop (below).
So Quake is the renderer's CPU work spread over hundreds of routines, memory-bound (290 k fills/s at
~30 clocks = a fifth of the CPU waiting on lines; 1 M SDRAM writes/s), with the screen path a tenth.
The island's rounds move it; a VRAM path that takes byte stores at a clock would buy a tenth; the frame
rate itself is the renderer. For the drawing round proper the ROM's QuickDraw is the subject:
Speedometer's Graphics and 1-bit tests next.
The $9B724 "wait loop" is the System's BlockMove patch in RAM: `move16 (a0)+,(a1)+; sub.l d2,d0; move16
(a0)+,(a1)+; bge` - Quake's line-doubling copy of each 640-byte row into the VRAM, 2-4 % of the samples.
So the screen update is two loops: byte stores doubled (5 %) and MOVE16 rows (2-4 %), both bounded by
the VRAM port: 16 bits wide, a word every two bus clocks (~14 MB/s), 256 KB a frame = ~18 ms. At 3.9 fps
that is 7 %; at the 10 fps a faster renderer would allow it would be 18 %. The VRAM write bandwidth is
the structural item of the drawing round - for QuickDraw as much as for the games.

### 2026-12-08: the drawing round's second profile - Speedometer's 1-bit test on M8-r5i-R6

`runprobe.sh` over one 15 s round of Speedometer's 1-bit graphics test (10 loops; 17,664 samples;
`~/megamac-builds/prof/spd1bit-r5i`): **ROM 67.5 % / RAM 32.5 %; vw 463 k VRAM writes/s, vr 223 k VRAM
reads/s (the counter deltas of the round), fp 645 k, fi 287 k, wr 358 k, l2 322 k.** The ROM side is
read from the ROM image (capstone, M68K_040):
- `$40829FC0` / `$40829FD2` (12.0 %): `or.l d2,(a4); adda.w d7,a4; dbra` and `and.l d2,(a4); adda.w
  d7,a4; dbra` - QuickDraw's VERTICAL fills at 1 bit: one longword read-modify-write per ROW, the row
  stride in d7 (the 2-register loop at `$40829F9C` is the masked variant). Every iteration reads a
  longword that no earlier iteration touched.
- `$4082FFC0..E8` (6.1 %): the 1-bit row fill subroutine (`move.l d4,(a1)+` across the row, a masked
  RMW at each edge, `rts`) - horizontal, called per row.
- `$4082CF96` (1.4 %) and `$4082CE12` (1.4 %, a `bfextu (a4){6:32}` shifted copy): more per-row RMW
  loops with a stride (`adda.w a3,a5` / `adda.w a0,a5`); `$4082CC32` (1.1 %) the dispatcher that jumps
  into them per row.
- `$4082A130` (3.8 %): `move.b -(a2),-(a4); adda.l a3,a4; add.w d7,d5; subx.l d0,d4; dbra` - a
  byte-wise diagonal copy (the Bresenham-shaped loop with `bfins` variants around it).
- `$40885030` (2.0 %): `nop; cpusha #3; rts` behind `jsr ([$6f4])` - jCacheFlush, called by whoever
  asks for a cache flush (BlockMove with a code flag, the extension's `_FlushCodeCache` after an
  install only); 2 % of the test in CPUSHA BC sweeps.
The RAM side (not yet read: the Mac rebooted before the dump, and the quota ran out) is 20 % in
`$90D80..$90E10` (9.1 + 6.9 + 2.9 + 0.8 %) and 4.8 % at `$A890E` - System 7.5's own QuickDraw patches
in the system heap, most likely the 1-bit `StdLine`/`StdRect` path; `ramdump.py 0x90D60 -n 2` and
`0xA88E0` when the Finder is up (same addresses after a boot, the heap is laid out deterministically).

**Reading:** at 1 bit the extension helps nothing (its depth gate), and the ROM draws with longword
RMW loops whose reads are VRAM READS: 223 k a second against 463 k writes - a read per two writes. Each
read of a vertical loop misses `mac_vramfp`'s 16-line read cache (the line = 32 bytes of ONE row, the
next iteration is in the next row), and a miss waits for the write queue to drain (the previous
iteration's RMW write, ~2 bus clocks), then for the 32-byte block fetch through the adapter's line port
(the tb_move16 model: LF_LAT 24 + 16 word beats ~40 bus clocks) - about 1.4 us at 28.375 MHz. 3.34 M
reads x ~1.4 us = ~4.7 s of the 15 = ~31 % of the test waiting for VRAM blocks, which is where the RMW
loops' samples land (the ROM's ~24 % plus the RAM routines' ~25 %, if those are the same kind). The
horizontal fills are the better case (a block serves eight longwords), still a miss per 32 bytes. The
writes themselves drain at two bus clocks a queue entry whatever its size: a longword 57 MB/s, a
MOVE16 20 MB/s (the island's four stores), a BYTE 14 MB/s - the figure Quake's horizontal doubling
loop and the Quake port's blitter doubling run into.

**The drawing round's items, from the two profiles:**
1. **A VRAM read prefetcher in `mac_vramfp`** (the structural item for QuickDraw, all depths): on a
   miss, fetch the next block the pattern predicts - sequential (the block after, for the horizontal
   loops and copies) or STRIDED (the delta of the last two misses: the vertical loops, where the
   stride is the row's bytes), into the cache a line ahead; the fetch overlaps the loop's own work and
   the RMW write. A vertical iteration drops from ~45 bus clocks to its own ~6; the horizontal ones
   lose their miss per block. Bench: tb_vramfp with the ROM's loop shapes.
2. **Write merging in the queue:** consecutive byte and word writes to the same longword merge into
   one entry (Quake's doubling loop, byte-wise text and lines at 1 bit): bytes from 14 to ~57 MB/s.
3. **The doubled scan-out register** (the Quake side's item 3): a 320x200 (or 320x240) framebuffer shown
   doubled by ascal - the scaler already shows an exact half size doubled (the native table's half
   entries); a bit in the DAFB's control slice that halves the framebuffer size/stride handed to ascal
   does it; the Quake port stops doubling with the blitter (7 ms a frame).
4. The read miss itself: a 16-byte fetch (8 beats) instead of 32 where only one longword is wanted,
   and a miss need not wait for queued writes to OTHER blocks (the cache is updated at the push, the
   adapter's FIFO keeps the order) - after 1 shows what is left.
Not in this round (the Quake side's items 1 and 2, measured in Verilator on r5i's RTL: 8 + 8 KB L1
-8..9 % on Quake's frames, 16 + 16 KB -12 %, a dirty-victim buffer up to 5 %): both are island rounds.
The bigger L1 means `vb`/`db`/`rrb` out of flops into RAM rows (the atc-rows rule: no flop arrays
indexed by the set) and a longer blit sweep (3 -> 6 us) and CPUSHA; the victim buffer is a cache state
machine change. They go after the drawing round with the clock round.

### 2026-12-08: the doubled scan-out - DAFB register $400 SCAN (the drawing round's first item built)

The Quake side's ask (and every game that renders 320x200 or 320x240): the picture doubled by the
VIDEO side instead of the CPU or the blitter. The framework already does the doubling - `digital_
pipeline.vhd` shows a framebuffer that is exactly half the HDMI mode 2:1 (M2M exception 19's half
sizes; `p_rtgv` in mega65.vhd maps 320x240 -> C_RTGV_640, 400x300 -> 800, 512x384 -> 1024, and the
mode code does not change, so the HDMI link never re-syncs), so the core's part is one register in
`mac_dafb.vhd`: **$400 SCAN** (the DAFB's $300..$7FF were ignored; the blitter sits at $800) - bit 0
doubled: `hsize_o`/`vsize_o` = half of `m_w`/`m_h`; bit 1 packed: `stride_o` halved too (a contiguous
320-byte-row frame at 8 bit); the base is the mode's (VADDR), the depth the Mac's (8/16/32 bit only -
below 8 the shadow screen's size is the expander's business, the bit is ignored there); a reset clears
it. The register reads back `$4D` in the high byte, so a program tells the core from a real DAFB or
QEMU (both read 0 there) with one word read. A game writes 1 (or 3), renders into the top-left
quarter (or the packed rows), and writes 0 when it leaves (restoring the screen's contents itself: the
Mac's own picture is the full frame, nothing in the core saves it). 832x624 and 1152x870 halves are
not in the framework's half table and get scaled to the mode (soft, but doubled in size); the 640x480
VGA monitor is the one the games want. `tb_dafb`: 7 new cases (the signature, 320x240 with the mode's
stride and base, the packed stride, ignored at 1 bit and back at 8, off again, cleared by a reset) -
PASS, with a bench fix (the LUT read-back test left the RAMDAC index at 1, so a depth write went to
command byte 1). What it saves Quake: the blitter doubling of 7 ms a frame (the frame's 64 KB
written once instead of 256 KB through the VRAM port). Not built yet: the drawing round's build
carries it with the prefetcher.

### 2026-12-08: tb_vchain - the whole VRAM chain under the drawing loops, the baseline

Before the prefetcher, the real cost of a VRAM read: `CORE/sim/mac/tb_vchain.vhd` runs mac_vramfp ->
mac_vexp -> rtg_vram -> avm_fifo (28.375 -> 100 MHz; `axi_fifo_sim.vhd` stands in for the XPM FIFO, two
register stages a crossing) -> rtg_wcomb -> avm_arbit (the blitter's side idle) -> a HyperRAM model with
hyperram_ctrl's timing (a read: ~14 clocks to the first word, a word a clock, 2 of recovery; a write
burst: 10 before the second word, then a word a clock; one transaction at a time) under the island's own
handshakes (a line read = the toggle on fp_line, a write = a strobe under fpv_wfull). Bus clocks
(28.375 MHz), the island's ~9-clock CDC round trip and the core's work NOT included; G_BODY 3 clocks
between the answer and the RMW write and after it:
- a cold line read 36 clocks request to ack, a hit 7; of the 36, SIXTEEN are the avm_fifo draining the
  16-word block one word a bus clock (the HyperRAM side is done with the block in ~30 of its clocks =
  8.5 bus clocks). The fetch is drain-bound, not HyperRAM-bound.
- vertical RMW (a line read + a longword write a row, strides 104/640/1024): 42 clocks a row (+ ~15 of
  the island and the core = ~2.0 us, 2x the 1.4 I guessed from LF_LAT); vertical reads 38.
- horizontal RMW: 10.6 a longword (a line read per four, the block serving two lines); sequential line
  reads 24 a line; sequential longword stores 1.95 a store, BYTE stores 1.0 a store - the VRAM side takes
  a byte strobe a clock (28 MB/s), so Quake's "14 MB/s" doubling loop is the CORE's pace (3.1 clocks a
  doubled pixel, its own table), not the port's: write merging in the queue (item 2) buys nothing and is
  dropped.
The bench is in run.sh (tb_vchain) and checks the data of every shape. The prefetcher's targets from
these numbers: an 8-word fetch where one line is wanted (-8 drain clocks), the fetch overlapped with
the loop (a vertical row from 42 to the fetch engine's ~22), 16-word fetches with the next block
prefetched for sequential reads (24 -> ~15 a line). The model's HyperRAM side is a model: its first
confirmation is `tb_vramfp`'s unchanged results and the board's QDBench.

### 2026-12-08: the VRAM read prefetcher, round 1 (bench-confirmed, not yet built)

`mac_vramfp.vhd`'s read side rebuilt on tb_vchain's numbers: **the cache is 32 lines of 16 bytes** (the
island's line; the same four 128-byte LUT RAMs, index = line x 4 + the longword), **a fill fetches 8
words** through `rtg_vram`'s new half fetch (`lf_half_i`/`lf_a4_i`: an 8-word burst at a 16-byte
address; its read-ahead line stays invalid) unless the pattern is sequential, and **a stride detector
prefetches**: the clock after a demand read is taken, its LONGWORD address is compared with the last
read's (a 1-bit row of 104 bytes is six and a half lines, so a line-address delta alternates - the
first version used lines and missed exactly the 832-wide 1-bit screen); when the delta repeats, the
line at the next delta is fetched ahead of the read that will want it. A delta inside a line is a
sequential walk and targets the next line; a sequential target that is cached or in the fill running
now is one line too near, so the prediction goes one further (that is what makes the fetches back to
back: 19.8 -> 15 clocks a line); a sequential fetch takes the whole 32-byte block when its target is
the line the walk enters it by. **One fill at a time** (states F_IDLE/F_WAIT/F_FILL/F_DONE; the
demand read's miss first, a prefetch when the engine is idle; F_DONE is the clock the validation
settles before the next decision - without it a demand miss re-fetched the line the fill had just
validated). **Coherence rules:** a fill starts only with the write queue drained and the port idle (as
the demand fill always did; the write stream keeps running while a demand miss WAITS for the drain -
the first version held it and deadlocked tb_vramfp's read-behind-strobes case); a write pushed into
the line being fetched spoils the fill (`v_spoil`, the START clock included: a write pushed as the
fetch starts would land behind the fetch's read); a write pushed into another cached line in the clock
a fill word takes the cache's one write port drops that line instead of updating it (the horizontal
RMW loop does this on most writes while the next line fills: harmless, the island's L1 holds the
line); the blitter's inval_i and the CPU's 16-bit port drop every line and spoil, as before. A demand
read whose line is being prefetched waits for that fill and hits; one whose line is not waits for the
engine and fetches. **tb_vchain, bus clocks: a cold line read 36 -> 28; vertical RMW 42 -> 25 a row at
every stride (104, 640, 1024); vertical reads 38 -> 21; horizontal RMW 10.6 -> 6.8 a longword; sequential
line reads 24 -> 15; stores unchanged.** The engine's cycle is the bound now: lf_req -> the adapter's
read 1 -> the FIFO's far side 2 -> the HyperRAM 2.5 -> its first word 7 -> the first lf_valid 12 (the
return crossing) -> lf_done 19 for 8 words, + the start and F_DONE = ~22-25 a fetch, of which the drain
is 8: **round 2 = two fetches in flight** (rtg_vram issuing the next lf read while the previous one's
words arrive, a two-deep fill descriptor queue in vramfp; the write combiner serialises reads, so the
arbiter and the HyperRAM see one at a time anyway), for ~12 a vertical row and ~9 a sequential line.
Three new tb_vchain cases exercise the spoil (a write into the line being prefetched, read back), the
drop (a write into a cached line during a fill), and the block fetches' data. run.sh: 18/18. Expected
on the board: Speedometer's 1-bit test (the ROM's per-row loops) and the 8-bit ROM paths the extension
refuses; the counters `vr` (reads taken) will not change, the time per read will.

### 2026-12-08: the prefetcher, round 2 - two fetches in flight (bench-confirmed, not yet built)

Round 1's bound was the fill engine's cycle (~22-25 bus clocks a fetch, 8 of them the FIFO's drain).
Now `rtg_vram.vhd` runs the line fetches in a state of their own (`S_LF`): a presented fetch's read is
issued when fewer than two are outstanding (`lf_take_o` pulses at the issue; a two-entry queue of
word counts, `lf_n`/`lf_len0`/`lf_len1`), the words come back in order and are counted to the head
(`lf_done_o` at its last), a streamed write may pass between two fetches' reads (`strm_wr` allowed in
S_LF while no read is being issued: it lands behind them in the FIFO, in order), and the read-ahead
lines are no longer touched by a line fetch. `mac_vramfp.vhd` keeps the presented fetch (`pres`,
`lf_req` until taken) and a two-deep queue of fetches in flight (`d0`/`d1`, records of tag, two,
lines, spoil, demand-or-prefetch); the words go to d0; a fetch is presented when the queue has
drained and the stream is idle, as before (what was queued before it is in front of its read) - the
demand read's miss first, unless a fetch of its line is already in flight or presented, else a
prefetch whose line is neither cached nor in flight; the write stream RUNS while fetches are in
flight (round 1 held it: with two in flight the second could never start while the first blocked the
drain), and a write pushed into the line of any fetch - head, next or presented - spoils that one
(the presented one too: its read may still be issued after the write streams, or before, no way to
tell cheaply). `settle` is the clock after a pop (valid settles before the next demand decision).
**tb_vchain: a vertical RMW row 25 -> 18.2 (42 before the round), vertical reads 21 -> 16.2,
sequential line reads 15 -> 13, horizontal RMW 6.8; the cold read 28 and the stores unchanged.** The
row is now the island's own pace plus the drain: the RMW loop's read, body, write, body (~9 of the
bench's clocks) and the 8-word drain. tb_vramfp's HyperRAM model had to learn what the real FIFO
does - queue a read command issued while a burst is still delivered (it dropped it, and the first
round-2 run "lost" every second fetch there). Benches: tb_vramfp, tb_vchain (the coherence cases
included), run.sh.

**Build M9-pf-R6 (2026-12-08 10:30-10:50, incremental from M8-r5i-R6 = the REF; the SCAN register +
the prefetcher rounds 1 and 2): met timing at +0.229 ns (WHS +0.036, the HyperRAM read-capture hold
0.252), 86,935 LUTs (r5i 84,726: +2.2k, most of it `tags_reg` - the 32 x 18-bit tag array is read at
too many sites for a LUT RAM and Vivado dissolved it into flops with muxes, Synth 8-4767; harmless at
28 MHz, but a tag RAM with one read port per site would be the diet), 177.5 BRAM tiles, 20 minutes.**
The q_mem write queue has been dissolved into registers since vramfp exists (r5i's log has the same
warning: 16 x 56 flops - one for a later diet). Saved with fw/ (`patch_firmware.sh save`). Board next:
Speedometer 1-bit (the ROM's per-row loops), QDBench and PatCheck at 8 bit, the Quake port with SCAN.

### 2026-12-08 (midday): the 1-bit profile's RAM side read - CopyBits' MOVE16 copy and the fill's edges

The two system-heap routines of the Speedometer 1-bit profile, dumped from the running Mac (the Finder
up since the night's restart):
- **$90D84..$90DA8 (16 % of the test: 90D96 + 90DA6 + 90D80 + 90D9A + 90E0A):** System 7.5's same-depth
  CopyBits fast path - a row is three jump-table entries: the masked left longword (`move.l (a4)+,d0;
  move.l (a5),d2; eor/and/eor; move.l d0,(a5)+`), then **eight MOVE16s an iteration** (or sixteen
  `move.l (a4)+,(a5)+` for the unaligned case), then the masked right longword, `adda.w d6,a4; adda.w
  d7,a5`, the next row. So the test's biggest single item is a line copy: source line reads (RAM or
  VRAM) and line stores into the VRAM, plus two RMW reads a row at the edges.
- **$A88C0..$A8924 (4.8 %: A890E + A88DC):** the solid fill - a row = the masked left longword (`and.l
  (a5),d1; or.l d1,d0; move.l d0,(a5)+`: an RMW read), sixteen `move.l d6,(a5)+` an iteration, the
  masked right longword (`and.l (a5),d0`: a second RMW read), `adda.w a3,a5`; and behind it ($A8994..)
  the pattern fill, the pattern expanded into a stack buffer and MOVE16'd into the rows, the same two
  edge reads a row.
**What the prefetcher does with them:** the copy's source lines are a sequential walk (block fetches
one line ahead, 24 -> 13 a line when the source is the VRAM; a RAM source is the island's L2's); the
edge reads are a PERIOD-2 pattern - left edge, right edge, next row's left: the deltas alternate between
(right - left) and (stride - that), so the round-1/2 detector (one repeated delta) never fires on them,
and every fill and copy pays two cold VRAM reads a row (~28 clocks each). Hence **round 3: a period-2
detector** - the delta two reads back is kept too, a delta equal to it predicts the next read at the
delta in between (`d = last_d2 -> T = cur + last_d`), one register and one comparator more. The ROM's
own row fill ($4082FFC0: the masked edge at each row's start and end) has the same shape.

### 2026-12-08 (afternoon): the prefetcher, round 3 - merge instead of spoil, the period-2 detector

The RAM-side reading (above) gave the fills' and copies' shape, and a new tb_vchain case for it (`edge_fill`:
a row = an RMW read at the left edge, w stores, an RMW read at the right edge, the stride on) cost **67 bus
clocks a row at 8 longwords wide on round 2** where the stores and hits account for ~40. The period-2
detector alone (`last_d2`; a delta equal to the one two reads back predicts the read one period on - the
same edge in the next row, so a whole row of stores lies between a read and its prediction) brought 67 ->
67: the trace showed why - **the row's stores land in the right edge's line while that line's prefetch is in
flight, the spoil rule left it invalid, and every row's right-edge read missed** (~28 clocks). Round 2's
"a fetch is presented when the queue has drained" was not the brake (an exact per-line check against the
queued and streaming writes, `v_qdem`/`v_qpf` over the 16 entries and the stream register, changed nothing
but stays: it is the right rule), nor the adapter's write-before-fetch priority (`lf_issue` now goes first;
stays too).
**The merge:** a fetch's words go into a 32-byte LINE BUFFER (`b0`/`b1`, one per fetch in flight, a `buf`
bit in the descriptor - the first version left the buffer behind when d1 became d0 and copied the wrong
block, caught by the data check of the sequential case), a write pushed into a line being fetched goes into
the cache arrays at once and sets its bytes in the fetch's 32-bit WRITTEN MASK (the presented fetch's too:
whether its read goes out before or after the write streams, the written bytes are the newer ones either
way), and the copy from the buffer into the arrays runs a longword a clock TRAILING the words (a longword
once both its words are in, so the fetch's end leaves one longword to copy), skipping the written bytes; a
pushed write always has the one write port, the copy waits that clock; the lines are valid at the copy's
end. Fill words never touch the arrays' port any more, so a write into another cached line is no longer
dropped. `spoil` is left to inval_i and the CPU's port (and a short fill). **tb_vchain: edge fill 8 wide
67 -> 39.5 a row; 32 wide 90.5 -> 90.7 (store-bound: 30 stores at 2 clocks are 60 of it); the cold read 28
-> 29, vertical RMW 18.2 -> 18.7, sequential line reads 13.0 -> 13.2 (the copy's last longword); the rest
unchanged.** tb_vramfp unchanged. Cost: 2 x 256 flops of buffers, 3 x 32 of masks, the queue-line
comparators (16 x 18 bits x 2).

**Build M9-pf2-R6 (2026-12-08 afternoon, round 3; incremental IMPLEMENTATION from M9-pf-R6 with a FULL
synthesis): met timing at +0.125 ns (WHS +0.029), 87,978 LUTs (pf 86,935: +1.0k for the buffers, masks and
queue comparators), 0 timing loops.** The first attempt reused M9-pf-R6's synthesis checkpoint (REF= gives
incremental synthesis when Vivado accepts the change) and FAILED synthesis with "100 timing loops"
(Synth 8-295) - all of them in `mac_asc.vhd`'s DSP multiplier, which nobody touched and which no earlier
build complained about: an artefact of the incremental synthesis flow, gone with `NO_REF_SYNTH=1` on the
same sources. Rule: a Synth 8-295 in an untouched module after an incremental synthesis = rerun with
`NO_REF_SYNTH=1` before looking for a loop. Saved with fw/. This is the build to load: it supersedes
M9-pf-R6 (never loaded).

**M9-pf2-R6 on the board (2026-12-08 evening, Steve's go, JTAG at 19:20, the Finder at 19:22 with the
desktop restored): Speedometer runs through** - the drawing rows against M8-r5i-R6 (the QDAccel extension
on in both runs): B&W ~0.5 -> 0.77, 2 Bit ~0.5 -> 0.68, 4 Bit 0.72 -> 0.98, 8 Bit 1.33 -> 1.56, 16 Bit
1.50 -> 1.77, Color Ave. 0.99 -> 1.15, Graf ~0.5 -> 0.74 (the Quadra 840AV record: 1.60 / 1.55 / 1.48 /
1.42 / 1.32 / 1.47 / 0.81). The CPU side is flat: CPU 2.41 (2.45), integer average 2.79 (2.78; KWhet 8.24,
Dhry 2.12, Towers 2.22, Quicksort 2.12, Bubble 1.86, Queens 1.71, Puzzle 2.42, Permute 2.03, Int. Matrix
3.07, Sieve 2.09), FPU 1.13, Disk 3.21, Math 30.28, PR 1.57; headline average 1.152. So the prefetcher's
three rounds are board-confirmed with no regression, and the ROM's own drawing against the VRAM - the
per-row RMW loops the 1-bit profile named - gained a third to a half at every depth. The 1-bit row is at
half of the 840AV's now (a third before): the rest of that row is the CPU's part of the ROM loops and the
RAM-side CopyBits (the midday entry), not the VRAM. M9-pf2-R6 = the REF. The SCAN register is in the build
but untested until the Quake port writes it. Not yet run on it: QDBench/PatCheck at 8 bit (the extension's
own paths; its 8-bit fill bug is still to be shown again).

### 2026-12-08 (evening): PatCheck halts M9-pf2-R6; the stress bench finds the index collision

**PatCheck froze the Mac** ("we just started", Steve) a few minutes after the Speedometer run.
The facts from the halted machine (the HDMI capture, the ring, RAM dumps - the Mac is halted, so
reads are safe): the trace's status says **h=01 = the island's double-fault halt**, the ring, the
fill counter and the VRAM counters stand still, the last retired PC is **$A88E0** = `or.l d1,d0`
in the System's RAM fill routine (the one the 1-bit profile named: `and.l (a5),d1` at $A88DE reads
the VRAM longword, `move.l d0,(a5)+` at $A88E2 writes it back), the cursor is gone (a shielded
blit), the screen shows PatCheck's dither cases half drawn. **`be=0000`**: the trace's counter of
the bus bridge's 2^24-clock watchdog errors (`berr_i` = mac_bus's `berr`, the only bus error the
island can get) is zero, so NO 16-bit-bus access timed out - a hung VRAM access would have shown
there (a berr on a posted store is `st_fatal` = the halt). The island halts without a bus error on
`wf_dbl` (a store's MMU fault while stacking a frame or during exception processing), `aerr_dbl`
(a read's fault during exception processing) or an odd handler address for vector 2/3. The last
SDRAM address `at=03AF547C` looks like the second longword of an exception frame at SP $3AF5480;
the RAM there reads all zeros for 2 KB - but the stack lives in copyback lines, so a RAM dump says
nothing about it. The ring (I/O slice + low-memory writes, 1024 entries = ms 66..75): the VBL's
six low-memory writes a frame, VIA reads, and every 2-3 ms a routine restoring vectors 0..3 to
$40810000 / $00028016 / $00028018 (a stub table of `bsr.b $27FC4` at $28016.. = a handler in the
system heap; PCs $1FD9A = inside the QDAccel hook's entry, $249458, ROM $40809BC6, $38F8AD2 - the
trace's PC lags, so the writer is the routine those PCs sit in) - the same values each time, so not
the cause but worth knowing. Nothing in the ring is abnormal; the halt follows ms 75's VBL.

Three theories were tested on the way. (1) The invalidate: `inval_i` is the blitter's busy LEVEL,
and both VRAM benches tie it to zero - but rtg_vram's lf path ignores it and vramfp's spoiled demand
fetch still answers from the copy; no hang. (2) The 16-bit port: the island sends what the fast
port refuses (`e_fit`: a misaligned longword, a word at 3 mod 4 - PatCheck's odd alignments) over
mac_bus to vramfp's `c_` port, which vramfp serves only while `fast` = 0; a prefetch presented in
the clock a slow access starts raises `fast` mid-access, the expander's pass-through drops its
select and the access's ready is lost. Real (tb_vstress counts ~600 such windows in 20,000
iterations) but it SELF-HEALS: when the fetch ends and `fast` drops, the select returns, rtg_vram
redoes the access (a second identical write or read) and the ready gets through. tb_vchain's new
case (d) and tb_vstress show no hang. (3) The halt itself: with `be=0` it is not a hung access at
all; the stack frame's store faulted or a fault came during exception processing - the island (the
M8 rounds: dfp-mis, mis-one, xst and walloc all touch misaligned and write-allocating stores, and
PatCheck has not run on any M8 build; its last board run was 2026-11-16) is as much a suspect as
the drawing round. **Next on the board: PatCheck on M8-r5i-R6** (the previous REF) decides which
half; on pf2 again with the include filter `fF9000000FFE00000` (the VRAM window: the ring then
holds the 16-bit-bus VRAM cycles = the misaligned stores, with PCs and the ms byte) the last
entries say what the fill was doing.

**The stress bench found a real bug.** `CORE/sim/mac/tb_vstress.vhd` = tb_vchain's instances
under a random mix of what the island issues (fire-and-forget writes of every size, line and
longword reads, short stride loops for the detector, the 16-bit port's word accesses issued only
while no fast read is outstanding - the island's rule), the blitter's busy level in random bursts,
the expander at a 1-bit screen (G_DEPTH), a word model kept at issue time (the chain must keep
program order), a timeout on every access. Two seeds x 20,000 iterations: NO hang, but **wrong read
data in clusters** - a line read answered with another line's bytes, or zeros - which no directed
bench had produced. The cause: **two fetches in flight could share a line INDEX** (32 lines, index
= address bits 8..4 xor 13..9): a younger fetch (a demand, or a prefetch) re-tagged the index an
older fetch still held; the older fetch's pop then validated the index while the tag was the
younger's and the arrays held the older bytes (a read hit on them), and the older copy also undid
the written bytes the younger fetch's mask protected. Fixed in `mac_vramfp.vhd`: `idx_used` - a
fetch is presented only while no fetch in flight or presented holds either of its line indexes
(the demand waits for the prefetch's pop, a few clocks). Both seeds clean, tb_vramfp and tb_vchain
unchanged to the clock (18.8 / 13.2 / 39.5). run.sh runs tb_vstress with 4,000 iterations in both
configurations. Rule: after any change to mac_vramfp or rtg_vram, run tb_vstress with a few seeds
(`-gG_SEED=n -gG_DEPTH=01|00`, 20,000 iterations ~2 min each). Whether this bug can halt the Mac
is doubtful (wrong pixels, not pointers), but it disqualifies pf2 for daily use on its own: build
**M9-pf3-R6** = pf2 + the fix, incremental.

**The bisect (2026-12-08, 21:00-21:45):** PatCheck will not run without the INIT ("no QDAccel
extension", it quits), but QDBench does: on pf2 with Shift held at boot **QDBench halted the Mac
too**, at the "CopyBits srcOr 300x200" row - the ring's last retired PC $4082CE4E = `adda.w a0,a5`
right after `or.l d0,(a5)` in the ROM's srcOr loop (`bfextu (a4){6:32},d0` = the misaligned source
read, `or.l d0,(a5)` = the VRAM longword's read-modify-write), h=01, be=0 again. So the extension
is cleared: two halts, both in a CPU read-modify-write loop on the VRAM. **On M8-r5i-R6 (Shift,
QDBench) it runs through; on M9-pf3-R6 (pf2 + the index fix, Shift, QDBench) it runs through.** So
the index collision WAS the halt, by a path not yet understood (a wrong read's bytes are pixels;
the suspect is the second R_HIT entry of a demand descriptor whose read was answered by a hit
already: it answers the NEXT pending read at once from whatever its line holds, and rewrites
`fpv_rdata_o`/`fpv_rline_o` while the island may still be latching the previous answer across the
clock domains - a torn line fill). The ROM's own drawing on pf2/pf3 without the blitter at 8 bit:
EraseRect 400x300 1269 us (5747 in November), CopyBits 300x200 1215 (10345), InvertRect 400x300
3086, DrawText 43 chars 94 - the island rounds and the prefetcher together made the ROM's drawing
4-8x faster than the November ROM figures the blitter was measured against. Also: the firmware
takes one serial character a main-loop pass and dropped the digits of a filter command sent back
to back (the ring then held an arbitrary selection); `tracedump.py -c` paces them (0.35 s each).
The INIT's mouse-button escape did not take on pf2 (the icon showed) - Button() at INIT time; open.

**M9-pf3-R6 with the INIT on (2026-12-08, 22:00) = the REF.** PatCheck at 8 bit, extension version 10:
every line ok, everything on the blitter (gray/ltGray/dkGray/red/RGB 82 fills each, diagonal/cross
82 copies, the old-port and ROP cases, GWorld copy 15/15). QDBench at 8 bit, ROM / blitter / gain:
EraseRect 400x300 1257 / 633 / 1.9x, PaintRect 1245 / 636, FillRect gray 1153 / 1117 / 1.0x, dkGray
1156 / 1118, EraseRect 60x16 307 / 117 / 2.6x, ScrollRect by 1 3597 / 2415 / 1.4x, by 16 3846 / 2375,
CopyBits 300x200 1225 / 444 / 2.7x, DrawText 1 char 70 / 43 / 1.6x, 5 chars 69 / 52, 10 chars 67 / 62
/ 1.0x, 43 chars 90 / 135 / 0.6x, Geneva 9 43 chars 92 / 135 / 0.6x, LineTo 100 / 100, old-port
EraseRect 1222 / 641, 60x16 268 / 125, old-port CopyBits 1267 / 473 / 2.6x, InvertRect 400x300 3115 /
1028 / 3.0x, 60x16 411 / 93 / 4.4x, PaintRect patXor gray 3125 / 1479 / 2.1x, CopyBits srcOr 2754 /
742 / 3.7x, GWorld copy 2283 / 1960 / 1.1x. Against the November ROM column (EraseRect 5747, CopyBits
10345, FillRect gray 6944, DrawText 43 chars 1988) the ROM's own drawing is 4-20x faster on this core
(the M8 island rounds + the prefetcher: the ROM's per-row VRAM reads were the cost), so the blitter's
remaining value is the solid fills, copies, inverts and ROP copies (1.9-4.4x); the dithers are at
parity (the ROM's 8-row RMW loops now prefetched, the blitter's eight strided fills ~1.1 ms either
way) and text LOSES beyond ~10 characters: the glyph-cache blit ~3 us a glyph against the ROM's ~2.
Next for the extension (no core build): a text length cap at 8 bit (break-even ~10-15 characters),
re-measure the 4-bit rows (nibble text was 1.6x in November against a ROM that is now much faster),
and re-measure Speedometer's colour rows on pf3 (pf2: 8 bit 1.56, 16 bit 1.77).
Speedometer on pf3 (21:46, the INIT on): B&W 0.77, 2 Bit 0.68, 4 Bit 0.98, 8 Bit 1.57, 16 Bit 1.78,
Color Ave. 1.16, Graf 0.73, CPU 2.41, integer average 2.79, FPU 1.13, headline 1.158 - pf2's run to
the hundredth: the index fix costs nothing.

**Extension version 11 (2026-12-08, 22:30, board-confirmed on pf3):** `textMax` = the longest string
the glyph cache takes, 12 at install (0 = no cap), the monitor's `[` `]`; QDBench's blitter column
and TextCheck lift it for their runs. QDBench at 8 bit, version 11: 1 char 78 / 43 (1.8x), 5 chars
78 / 52, 10 chars 76 / 63 (1.2x), 43 chars 98 / 138 (0.7x, the lifted cap - the Finder's long
strings now take the ROM), fills/copies/inverts as before; the dithers at 0.9x (FillRect gray 1322 /
1356: the eight strided fills slightly behind the ROM now - no switch yet). The two late runs were
~13 % slower across BOTH columns than the 22:00 one (EraseRect 1428 vs 1257, LineTo 153 vs 100): a
background load, the mounted tools CD suspected, not the extension. Open from Steve: a drawing
glitch WITH the INIT at 16 and 256 colours (fine without it) - not yet described; next session.

### 2026-12-08 (late night): the Finder's marquee leftovers - blit-drain

Steve's glitch, finally with a picture: after dragging a selection rectangle in a Finder window
at 16 or 256 colours, short pieces of the one-pixel frame stay behind (vertical and horizontal
fragments scattered over the drag's path); without the INIT the window is clean. The marquee is a
gray-pattern XOR frame drawn once to show and once more to erase, so a leftover is an edge whose
two XORs did not cancel. **PatCheck's new marquee cases** (single frames at 15 alignments against
the ROM, a drag of 400 frames, 400 draw-erase pairs) all pass on pf3 with version 11: 120 XOR
fills on the blitter for 15 frames (every edge), the area as it was - the fills are right, the
glitch is a race. The Finder differs in one thing: the cursor sits on the marquee's moving corner,
and the extension shields it around every blit, so the ROM restores the 16x16 under the cursor
with CPU writes (64 longwords at 8 bit) right before the blitter's XOR reads those bytes.

**The core's start wait was a heuristic.** `rtg_blitter` E_QUIET waits for `h_quiet_i` high for
16 HyperRAM clocks = `hr_wcomb_idle and not (fifo output write or read)` - the FIFO's OUTPUT side
and the combiner. Its header assumed "the CPU's start write is issued after its last board write
was accepted by the FIFO", true on the Amiga (synchronous VRAM writes through rtg_vram) and false
since vramff (2026-10-28): the island's VRAM writes are fire-and-forget into mac_vramfp's 16-deep
queue, the stream, the expander (a packed-screen write becomes 2-4 shadow words at 1/2/4 bit) and
rtg_vram, none of which the condition saw. A 64-longword restore drains in microseconds; the
engine started after 160 ns of combiner idleness - any bubble (the read path interleaving, the
FIFO's crossing) let it go, the XOR read the cursor's image, the restore landed over the XORed
byte, the erase XORed once more: a leftover. 4 and 8 bit, as Steve saw (1 bit refuses everything).

**blit-drain:** `mac_vramfp` `wr_idle_o` (the queue empty and the stream idle), `mac_vexp` `idle_o`
(S_PASS), `rtg_vram` `wr_idle_o` (no write presented or pending); `mega65.vhd` registers their AND
on the core clock (`main_vram_wr_idle`), two ASYNC_REG flops into the HyperRAM clock
(`hr_core_idle_s`, CORE.xdc max_delay 10 ns), and `hr_vram_quiet` takes it. The flag's drop
reaches the HyperRAM clock before the start toggle would (one core clock + two flops against two
core clocks + two flops), and the blitter's 16-clock window covers the FIFO's own crossing.
`tb_vstress` wires the three idles, rebuilds the quiet condition with its 16-clock counter and,
after a quarter of its writes, waits for the flag's drop and the window and then checks the
HyperRAM holds the word: **G_DRAIN=false (the old condition) fails at iteration 31 ("quiet but the
write at 228 has not landed"), G_DRAIN=true passes 6,000 iterations.** PatCheck's case (d) mimics
the cursor (a 16x16 "cursor" and then its background written by the CPU under the corner, the
frame at once) for the board. Build M9-pf4-R6 = pf3 + blit-drain, incremental.
**On the board (23:00, pf3, version 11):** PatCheck's marquee cases (d) (a cursor-sized CPU write
under the corner before each frame) and (e) (the cursor shown and the frames' corner under the real
mouse, so ShieldCursor's restore happens inside the hook) BOTH pass - "the area is as it was". A
restore streams through the FIFO without a gap; the old quiet window fails only when the write
flow has a bubble with data still upstream, which tb_vstress makes with reads interleaved into the
writes and a Finder drag makes with the moving cursor (the VBL cursor task's saves and draws at
interrupt time between frames) - nothing an application can stage. So the proof is pf4 with a real
drag at 256 colours; if pieces remain there, instrument the extension's blit log at a leftover.

**pf4 on the board (23:04-23:30): the drain is in (the timing report has main_vram_wr_idle_reg ->
hr_core_idle_m_reg) and the leftovers REMAIN, at 16 colours too; smaller this time (dots, short
bars). And a second symptom: in the Control Panels submenu an item whose text the ROM drew with the
CPU ("QuickTime Settings", 19 characters, over textMax 12) hilites to a SOLID BLACK BAR without the
text, an item from the glyph cache ("Sound") hilites right, and with the monitor's switch off the
long item hilites right too: CPU-written text, then an invert on the blitter = the text is not what
the XOR reads. Not the island's store forwarding (fw2_ok has no non-cacheable exclusion - a latent
bug: a forwarded BLT_CMD read after a COPY (code 2, bit 0 clear) would return "not busy"; fills (1)
and templates (3) read busy): the invert is a fill. PatCheck cases (f) tiny inverts, (g) the marquee
as a region difference, (h) ROM text then a blitter invert (the menu sequence verbatim) are on the
23:13 ISO; the integration bench of the chain with the blitter and the arbiter is the next tool if
(h) passes.

**REPRODUCED (23:30, pf4):** PatCheck's "marquee as a region difference" leaves a piece at step 64 -
in the free-running phase (the first 40 steps match the ROM piece by piece), 150,110 = the area, the
position cut off by the window (printed on its own line from the 23:35 ISO on). The controls: the
same 300 steps with every invert refused to the ROM = clean; the same with ONE CPU read of the area
between steps = clean too. The tiny inverts (75, through PatchRect), ROM text then a blitter invert
(40, the menu sequence) and every cursor case are clean. So the corruption needs the blitter's
pieces (75-160 one-pixel runs a step, each its own XOR fill command) to follow each other with
nothing but the hook's register writes between them - no CPU writes (the drain was never the
answer) and no CPU reads (a read between steps is enough to prevent it: a demand fetch through
rtg_vram's lf path, the FIFO, the combiner and the arbiter, and a line in the L1 that the next
sweep drops). Read and ruled out tonight: the engine reads its destination block fresh for every
chunk (E_WR_CHUNK -> E_DRD_REQ), the byte enables cover only the written lanes, the two arbiters are
combinational, the framework hands the core port straight to hyperram.vhd, whose errata module only
pads single-word writes, and hyperram_ctrl is one transaction at a time. `CORE/tools/marquee_replay.py`
replays the case's LCG and lists the steps whose pieces touched a pixel. Next: the integration bench
(tb_vchain's chain + rtg_blitter + avm_arbit + the HyperRAM model + the quiet/hold logic) replaying
steps 40-64's pieces as hook commands, with and without a CPU read between steps; and on the board,
the Finder with hwRop 0 (the control's prediction: clean).
**The leftover's position (23:40): bg-local +49,66 = window (199,176), got $00 (white), expected $FF
(the ltGray background's black pixel).** marquee_replay.py: in the free-running phase the pixel is
XORed by loop 40 (the first free step: the piece x 199..254 y 176 - a 56-pixel run whose FIRST byte is
the pixel, at the odd address 199 = lane 1 of the first word; the piece before it in that step is the
one-pixel run at (197,176), the one before that the 59-pixel top edge on row 175), by loop 63 (the
piece x 198..199 y 176 = exactly one word, both lanes) and by the compare's erase of the frame
(199,167,262,195) whose left edge runs through it. Three XORs expected, two happened. Candidates for
tomorrow, in order: (1) an integration bench (the chain + rtg_blitter + avm_arbit + the HyperRAM model
+ the quiet/hold logic) replaying loops 40-63's pieces as the hook issues them - the first byte of an
odd-start run right after a one-pixel run in the same 32-byte block, and the one-word piece; (2) the
island side: the blit-sweep's refusal window (`vinv_req && !vinv_done` in rd/wr_accept) against the
st-acc store stream - a register store of the next command taken in the clock the sweep starts could
be lost (M8 round 5's "took a level-held store twice" family); tb_vinv predates st-acc; and
main.vhd p_sweep's hold against m_ack: a clock in which the CMD register reads not busy before the
hold rises lets BltWait out early; (3) on the board, the control variant reading a byte FAR from the
area between steps (does any read help, or a line of the area in the L1?).

### 2026-12-09 (after midnight): the region inverts never enter the extension

`tb_vblit.vhd` (the chain + rtg_blitter + avm_arbit + the HyperRAM model + the quiet condition and the
sweep hold, a hook model writing the registers as BltFillM does) replays loops 40-63 and the erase
(1,500 XOR fills) and PASSES at three paces - and then PatCheck's counted run said why it cannot
reproduce: **InvertRgn enters neither hook - 0 _BitBlt calls, 0 XOR fills, 0 refusals - the pieces
are the ROM's own CPU read-modify-write** (StdRgn's region blitter does not go through the $AB00
trap or StdRect). So the bench replayed an actor the board never used, and the three earlier
controls ("hwRop 0 / a read between steps / compared after each step: as it was") PROVED NOTHING:
they restarted the LCG at 777 while the main run continues its sequence - another sequence, maybe
benign. Fixed: the controls replay the main run's sequence (its seed saved and printed: 10657 when
case (e) ran), a fifth control with the extension's switch off, and `RunRegionNoExt` runs the same
300 steps from the same seed WITHOUT the INIT (PatCheck now runs that case when there is no
extension). ISO 00:09. The two runs that decide: normal (the main line and five controls, same
sequence) and Shift-booted (the no-extension line). If the leftover is there without the INIT, it
is the island's CPU read-modify-write of the VRAM (the L1 / vramfp read path: a stale read written
back) and the extension was never involved; if it is clean without the INIT but there with the
switch off, it is the extension's presence (its hooks' entry code on every StdRect call, the
pstack switch) - the Finder's drag goes through StdRect's frame verb, the region case does not.
**00:30, the controls on the SAME sequence (seed 10657):** the main run LEFTOVER at step 64 (+49,66,
$00 for $FF, deterministic); hwRop 0 / a far-away read between steps / compared after each of the
first 48 / the extension's switch off: all "as it was"; the counted run's verdict ran off the edge
(split onto its own line, ISO 00:31). With 0 hook calls the switch cannot matter, so what separates
the failing main run from the clean controls is its HISTORY: forty steps in which the ROM inverted
each piece set three times with a 75 KB read of the area after each (phase 1), then the free phase -
the controls start cold. That reads like the island's VRAM write-through: a line of the area sits
in the L1 (and the vramfp cache) from the last read, a store misses the copy (or a stale copy is
re-read) and a later read-modify-write writes the stale byte back; a read of the area refreshes the
copy. Next: the Shift-booted run (the no-INIT line; if it fails, the extension is out for good), then
the same PatCheck on the saved builds backwards (M8-r5c, r4b, r3b, M6-dst2 = before the M8 store
rounds: st-acc, xst, fwd-byte/mask, walloc, dfp-col, mis-one) to find the round that brought it.


### 2026-12-09 (morning): the extension is cleared - the leftover is the core's

On M9-pf4-R6 with the 00:33 ISO (1e0f005), both decisive lines fail at the same byte: "the main
run's history, the switch off: LEFTOVER at step 64 at +49,66" (the extension loaded, `enabled` 0,
every hook call jumps to the ROM) and, Shift-booted with PatCheck copied to the hard disk (a Shift
boot has no CD-ROM driver), "the main run's history, NO extension: LEFTOVER". So the pieces are a
CORE bug in the CPU's path to the VRAM, reached by a sequence of pure CPU reads and read-modify-
writes (0 hook calls, no blitter command) after a history of 75 KB area reads. The same run also
showed a NEW, one-off failure in a case that had passed 82/82 on every run: "gray, red: FAIL rect
22,120 at +92,10 got $23 ROM $00" - the expansion ($23002300 / 00230023) says that byte (even row,
even column) is $23, so the blitter's fill was right and the ROM's own CPU fill or its read-back
produced the wrong byte. Same class: the CPU's view of the VRAM stale, intermittently.

What the chain benches (tb_vstress, tb_vchain, tb_vblit) cannot see: the island's L1 holds VRAM
lines write-through, and a store reaches the VRAM by one of two paths - the fast port `fpv` for
accesses that fit (bytes, words not at 3 mod 4, aligned longwords) and the 16-bit Macintosh bus
through mac_bus into vramfp's `c_` port for the rest. A fill of an L1 line (the fast port) can
overtake an older store to that line on the slow path, so the line comes in with pre-store data
and every later read-modify-write of it writes the stale byte back; whether the line is resident
depends on the history. A hypothesis, not a finding: the ladder first (pf3 = no drain, same
prefetcher; M8-r5i = no prefetcher), then a bench of the island with a VRAM model on BOTH ports.

### 2026-12-09 (evening): the "leftover" was PatCheck's own baseline - the core is cleared, the Finder's pieces are open again

M5-sonic10-R6 (7 November: before the M8 rounds, the prefetcher, the ROPs) showed the same
LEFTOVER at step 64, +49,66 - and so did QEMU's Quadra 800 (`~/megamac-builds/quake-test`, the
29 October disk clone without the INIT, PatCheck copied in with `hcopy -m`, driven over QMP):
"the main run's history, NO extension: LEFT...". A real QuickDraw with no MegaMac hardware under
it fails the same byte at the same step, so the sequence itself was wrong. It was: the history
phase's `InvertRgn(rd); Keep(&bg); InvertRgn(rd); InvertRgn(rd); Same` keeps the area WITH the
step's frame in it (the per-step comparison of the blitter's pieces against the ROM's needs that),
and the last of those Keeps, at step 39, became the baseline of the free phase - whose first
compare at step 63 (said as 64 by the loop's increment) erases the current frame and compares a
bare background against a baseline holding frame 39. The "leftover" was frame 39's pixel in the
baseline: deterministic, the same byte on every core, passed by every control without an in-loop
Keep, and reproduced in QEMU. Fix (patcheck.c, all three runs): after step 39 the baseline is
kept again with the frame inverted away; QEMU says "as it was" with it.

So: every conclusion of the 2026-12-08 (late night), the 2026-12-09 (after midnight) and the
2026-12-09 (morning) entries that rests on the region case is withdrawn - no history-dependent
VRAM staleness has been shown, the island's two write paths are not a suspect on this evidence,
and the bisect ladder is moot. blit-drain (pf4) stays as a correct tightening of the blitter's
start condition, but it was never the Finder's bug. What stands: Steve sees the Finder's marquee
pieces WITH the INIT and not without (his observation, now unchallenged), PatCheck's marquee
cases (a)..(h) all pass on the blitter, so the Finder's drag does something none of them models.
And one real oddity from the 20:xx pf4 run: "gray, red: FAIL rect 22,120 at +92,10 got $23 ROM
$00" once, in a case that passed 82/82 before and after - the expansion says $23, so the ROM's
fill or its read-back had a wrong byte; unexplained, to be watched (a repeat would be the first
genuine CPU-side VRAM mismatch).

Next for the Finder's pieces: the extension's own evidence - the blit log (`log[16][4]`), the
refusal ring (`bbRing`) and the counters right after a drag that left pieces (QDAccel the monitor,
photographed), to see what the Finder's marquee really calls (StdRect frame verb? a region?
which modes, which sizes) before another model is built. QEMU driving notes: QMP relative mouse
moves are taken as drags if sent right after a button event; the Finder's double-click needs a
gap between the clicks; `meta_l+o` opens the selection; typing a name on the desktop launches
whatever the typeahead lands on.

### 2026-12-09 (night) / 2026-12-10: the Finder's marquee pieces - isolated to the hook's pattern fills, reproduced in PatCheck

The evening's question - pieces of the selection frame left after a drag at 8 bit, only with the
QDAccel INIT, both directions, "random" - was run down with a long ring in the extension and a
switch per operation class. The hypotheses tried, each with its board result:

- **The ring (extension version 12, `xlogN/xlog[1024][4]`, `CORE/tools/ctxdump.py`):** every blit
  the extension does, with the raster op; the decoder diffs two readings and sums the XOR fills'
  coverage. A drag's pattern XOR fills (the gray pattern in notPatXor, PATROW 0, 16 rows) left
  477 of 722 pixels XORed an ODD number of times, in strips exactly where the pieces were: the
  hook paints them once, nothing it sees erases them. The marquee's long edges never reach the hook
  (the system's region painter draws those itself); the hook gets the corner remainders (1x1, 2x1,
  1x4, 2x4) and, in a vertical drag, whole bottom-edge strips.
- **PatCheck cases (all PASS with the extension):** gray notPatXor on an L-shaped region; the 300-step
  marquee as a gray notPatXor region difference, 40 steps compared piece by piece; the same with the
  cursor shown on the frame's corner. (The old region case used InvertRgn, which never enters either
  hook - "0 calls" - so it had modelled nothing.)
- **Version 13/14 `syncEnd`** (the monitor's `w`: 0 no wait, 1 every blit helper waits for its
  command to end, 2 a call handed to the ROM waits for the blitter first): pieces in all three
  states. The ROM-vs-blitter race is not it; 2 stays the default (cheap, correct by construction).
- **Version 15 `bbShield`** (the _BitBlt hook shields the cursor over its rect, `s`): no change.
- **The cores:** pieces on M9-pf3, M9-pf4 (blit-drain), M8-r5i (no VRAM prefetcher): neither
  the prefetcher nor the drain; older than both.
- **Version 16 `opMask`** (keys 1..6: the hook's solid fills, its pattern fills, its screen copies,
  its RAM copies, PatchRect, PatchBits; a class off is refused to the ROM, text has `textOn`): **key 2
  alone - the hook's pattern fills - makes the pieces, and the menus' black hilite bars with them**
  (Steve: with 2 off the menus are fine too). Everything else on, clean.
- **Version 17:** a pattern fill's ring entry carries MINRECT.top/left and the PixMap bounds. The
  ROM's BitBlt takes the pattern row from MINRECT.top & 15 (ROM $2A8A0 / $2C8CC `and.w (a3),d7`) and the
  byte phase from the device x; the hook from the device row - equal when the frame's bounds are 0,
  which they are for the marquee (the Window Manager port), but NOT for a window with a shifted origin
  (entry 2052: a scrolled icon window, bounds (54,-55): ROM 3 vs hook 10). A real discrepancy, to be
  fixed (use MINRECT.top & 15 as the ROM does), not the pieces.
- **Version 18:** the _BitBlt wrapper keeps A0 (it jumped to the ROM through A0: the ROM's routine got
  the wrapper's jump address in A0; `_BitBlt` is an internal routine with a register interface) - the
  target now goes through the stack. Correct by construction; did not change the pieces.
- **Version 19 `bbRet`:** the callers of the hook's pattern fills: all $00020474 - System 7.5's
  QuickDraw painter in the system heap (`jsr ([$1a00])`, the trap slot). Its frame holds the three
  regions as arguments ($12 rgnA, $e rgnB, $a rgnC) and intersects their boxes into MINRECT; the
  ROM's BitBlt applies their RUNS through its mask machinery (SEEKMASK, the STATE records at -108..-37,
  RECTFLAG at -2 - which is garbage in these frames). The hook had filled MINRECT whole.
- **Version 20:** the hook refuses a call whose rgnA/B/C is not a rectangle (`bbRgn`, key 7, on):
  598 refusals in one short Finder session - a correctness fix (and the 2026-11-09 "menu hilites to a
  black bar" may be this), and worth doing properly later (the extension walking the runs, a fill per
  run; a hardware left/right clip per scanline after that). **Not the pieces:** the drag's three taken
  fills (2x4, 1x1, 1x4, all regions rectangles) stayed odd, 13 pixels = the pieces.
- **PatCheck "gray notPatXor tiny rects (1x1 .. 3x5) through PaintRect": FAIL at rect 1** - the
  Finder's exact call (StdRect -> PatchRect refuses W_MODE untouched -> the system's painter ->
  _BitBlt -> the hook's PatFill) reproduced in the test on the first rect, where the same fill
  through the region painter passes. The next PatCheck (00:23 ISO) prints the failing rect's bytes
  (blitter and ROM) and the frame words (LOCMODE, PATHPOS, PATROW, PATHMASK, PATVMASK, DSTSHIFT, the
  expansion) of the failing call and of the L region's last call: the difference between the two
  frames is the bug. Steve stopped for the night before that run.

Also found: the PatCheck one-off ("gray, red: FAIL ... got $23 ROM $00" on pf4, 2026-12-09) is a
FIXED pixel, local (114,130)..(116,132), on pf3 and pf4, several runs tonight, in the dither cases'
first rects: a read-back or write-landing fault at one VRAM byte, separate from the pieces, open.
And an idle bomb (Finder, error 10 = F-line) on pf3 with version 11 while nothing but the menu
bar's clock (a 60x15 copy from RAM every second) ran; the trace watch cannot catch it (the freeze is
a firmware poll, milliseconds late), its stack frame was lost to the restart.

Tools of the evening: `ctxdump.py ADDR [-o this.bin] [-c previous.bin] [-f saved.bin]` (the block's
address from the monitor's "block at $" line since the 22:32 ISO); the monitor shows the version,
the wait and shield states and the classes; `scanheap.py` (scratch) found the block by its magic in
~5 minutes when the monitor was older. Lessons: a PatCheck "ROM" reference goes through the patched
traps too (a wrapper fault is invisible to it); PatCheck's keys and switches do nothing on an older
INIT than the monitor (check the version line first); the Finder's windows have shifted origins and
non-rectangular regions, which no PatCheck window had.

**2026-12-10 (evening): the tiny-rect FAIL was the test's, again.** The 00:23 PatCheck on pf4 with
version 20 printed `gray notPatXor tiny rects (1x1 .. 3x5) through PaintRect: FAIL at rect 1` WITHOUT the
byte dump before it - so the rect itself matched the ROM and the compare that failed was the AREA after
the erase. That compare went against `saved`, which the loop's `Keep(&r)` had just overwritten with the
rect's bytes: the same slip as the region case's (12-09, the in-loop Keeps). PatCheck has a second keep
buffer now (`basel`, `KeepBase`/`SameBase`), the tiny-rect case keeps its baseline there, the byte dump,
the frame and the area message are on their own lines (the window is 600x590 with 44 report lines; the
460-wide window clipped every long line, the L's frame line included). So the reproduction is gone:
the Finder's tiny gray notPatXor rects through PaintRect match the ROM pixel for pixel, inside and
around, on the blitter - what the Finder does differently remains (its windows' shifted origins, the
row phase rule, the regions the hook refuses since v20), the next run is the fixed PatCheck and then a
drag with the ring (`ctxdump.py`) against the leftover pieces' positions.

**2026-12-10 (18:26): THE MARQUEE PIECES - the hook inverted a not- mode's pattern a second time.**
The fixed PatCheck (18:17 ISO, pf4, version 20) printed the tiny rect's bytes: `rect 496,175 1x3
blitter: 00 FF 00  ROM: FF 00 FF`, every byte the complement, with the failing call's frame `LOCMODE
14 PATHPOS 14 PATROW 0 PATHMASK 4 PATVMASK 63 DSTSHIFT 3`, expansion `$00FF00FF FF00FF00 00FF00FF
FF00FF00` - and the L region's last call (which matched) `LOCMODE 10 ...`, expansion `$FF00FF00
00FF00FF ...`. Gray's row 0 is $FF00FF00 at 8 bit (bit 1 = the foreground, black = $FF), so the
expansion of the notPatXor call is the INVERTED pattern: the ROM's expander folds the "not" of
notPatCopy..notPatBic into EXPAT. The ROM's BitBlt (capstone over `quadra800.rom`): $2A86A reads
INVERTFLAG (-$1C8) into d7 and branches on mode bit 3; the PATTERN path at $2A89E overwrites d7 with
`MINRECT.top & 15` and takes `EXPAT[d7]` unchanged, line after line (`addq #1,d7; andi #$f,d7` at
$2AB7E) - INVERTFLAG serves the SOURCE path only. The hook (since hwRop, 2026-11-14: "a notPat* mode
inverts the pattern first") XORed the expansion with $FF again, so every not- pattern fill it took was
the pattern's complement. Why that looked right for a month: a notPatXor marquee drawn AND erased by
the hook cancels either way; the pieces appeared exactly where one of the two calls went to the ROM
(a region call since v20, the cursor's shield, a refusal) and the other to the hook - gray XOR ~gray =
every pixel set, a solid or dotted piece of the frame. The menus' black bars were the same double
inversion on a not- fill. The L region matched because its calls arrived as patXor (LOCMODE 10, the
plain expansion): the region painter normalises the mode, the rect painter does not.
Fix = version 21: the expansion is taken as it is (`PatFill(..., 0)`, the solid pixel too), `inv` stays
a logged attribute; PatCheck's PaintRect cases cover the four not- modes with the cross pattern (one
report line). Lesson: a mode's "not" is not the hook's to apply - the frame holds what the ROM draws
with; and a test that only pairs the hook with itself (draw + erase) proves nothing about the phase.
Open from the same screen: the fixed-pixel one-off at local (114,130) (`gray: FAIL rect 26,120 at
+89,7 got $FF ROM $00`, `gray, red ... +92,4 got $23`), the region calls (v20 refuses them, the
Finder's marquee as a region difference goes to the ROM; v21 could take them again now that the
hook's fills are right - the pieces were never the regions' doing), the row phase for shifted origins
(MINRECT.top & 15 against the device row: equal when bounds.top is a multiple of 16, which a window's
never is - an open question for period-16 patterns, not for gray's period 2 where parity suffices...
bounds.top odd flips it: a window at an odd y draws gray dithers through the hook one row off).

**2026-12-10 (18:35): the menus' black bars - the hook's copies ignored the port's colours (version 22).**
Version 21 on the board: the Finder's drags are clean (Steve: "drags seem fine"), the menus still go
black. The blit ring (`ctxdump.py 256EC8`) shows a menu item's hilite as three blits: a black fill of
the item (`rect copy (455,160) 162x16 FF000000`), the item's text as a RAM-source copy in srcOr from
the System's menu cache (`ram or (469,192) 114x15`), and the white fill that unhilites it. The text
is white on a real Mac because CopyBits COLOURISES its source when the port's foreground is not
black or its background not white (the MDEF sets white on black for the hilited item: the cached
black-on-white image becomes white on black, then ORed onto the bar). The hook's RAM copy ORed the raw
bytes: $FF text onto the $FF bar = black. PatchBits had the rule for old ports only (`W_NOTCOLOR`, the
classic colour values). Version 22: `PortPlain()` (the current port's rgbFgColor black and rgbBkColor
white, or an old port's blackColor/whiteColor) gates every copy the hook takes (screen and RAM
sources, `bbColor` counts the refusals) and PatchBits' colour ports too; pattern fills need no gate
(the ROM's expansion carries the colours). PatCheck "menu hilite (a GWorld copy in srcOr, white on
black)". To be board-confirmed. Why it was never seen before 2026-12-09: the RAM-source copies
arrived with version 9 (2026-11-16) and the menu cache's srcOr copies were refused by... nothing -
the srcOr ROP came with M6.5 (2026-11-14) and the RAM source after it, so the menus have been black
since version 9 whenever the hook took the copy; they looked fine at times because the copy was
refused for other reasons (a ctSeed mismatch after a depth change, the 4-bit screen).

**Board-confirmed 2026-12-10 evening (version 22 on pf4):** Finder drags and menus clean (Steve: "drags an menus look fine now"). The marquee pieces and the black menu bars are closed.

**2026-12-10 (18:46): the pattern rows aligned to the local origin (version 23).** The last known way the
pieces could still appear: the ROM takes a pattern's row from `MINRECT.top & 15` - MINRECT in the
destination PixMap's coordinates, i.e. the port's LOCAL row - while the hook's `PatFill`/`PatFillNib`
took the DEVICE row (`top = mr->top - bounds.top`). Equal while bounds.top is a multiple of 16, which
PatCheck's window at y 24 (bounds.top -24, even: parity suffices for gray) hid and most windows are not:
a window at an odd y got every hook dither one row off the ROM's, so a hook fill next to a ROM fill
had a seam and the marquee (the hook's rect calls against the ROM's region calls since v20) could
leave pieces again there. Version 23: `y = top + ((i - mr->top) & (rows - 1))` in both fills; the
horizontal phase was already the device byte, as the ROM's (`PATHPOS` from MINRECT.left - bounds.left
at $2A96E). PatCheck runs gray and diagonal (period 8, the scratch rows) again with the window moved
to y 25 ("window at an odd y, ..."). To be board-confirmed (ISO 18:46).
**Board-confirmed 2026-12-10 18:55 (version 23 on pf4):** PatCheck all ok, "window at an odd y, gray/diagonal" 82
rects each on the blitter. Two things in that run: the "CopyBits srcOr/srcXor/srcBic" cases say "0 on the
blitter" where version 21 had 16 - v22's colour gate refuses PatCheck's screen copies although its port is black
on white (PatCheck 18:58 prints the gate's count on those lines: to be run); and the GWorld lines fell off the
44-line report (48 lines at 11 px now). Also: the keyboard (`mac_keyboard.vhd`, the labels with the synthesised
Shift) is 1,798 LUTs / 642 FFs in pf4 (`~/megamac-builds/M9-pf4-R6/hier_utilization.rpt`, a hierarchical
report run on the routed checkpoint in the container: `BUILD_CMD='vivado -mode batch -source
/builds/hier_util.tcl'`), the DAFB 1,260, the ESP 1,077, the SCSI 3,185, the SONIC 2,525, vramfp 3,374,
the whole main 59,296 - worth a look when LUTs get tight.

**2026-12-10 (19:06): two instruments, version 24.** PatCheck 18:58 on v23: (1) the colour gate refused EVERY
copy from PatCheck's own colour port (16 of 16 on each CopyBits ROP line, the 15 GWorld copies), while the
old-port copies pass and the menu hilite is correctly left to the ROM - `PortPlain()`'s colour-port branch says
"not plain" for a black-on-white CGrafPort; v24 records the port it judged (`plainSmp`: the port, portVersion:
fgColor, rgbFgColor, rgbBkColor), PatCheck prints it under the CopyBits lines. (2) The one-off pixel sits at
the same WINDOW-relative place in every run (local ~(114,130): "dkGray ... at +92,10", "window at an odd y,
gray ... at +92,8" with the window one pixel lower) - not a VRAM byte; the hypothesis is a stale line in the
VRAM read prefetcher's cache (`mac_vramfp`, 32 lines; the CPU read it during the ROM pass, the blitter
overwrote it, and the blit-sweep drops only the island's L1 - a whole stale line shows as ONE reported byte
because Same stops at the first). PatCheck's compare now re-reads a mismatching byte after reading 64 lines
far away and says "STALE READ" when it then matches. If so, the fix is in the core: the sweep (or any blitter
write) must drop vramfp's lines too.

**2026-12-10 (21:05): PatCheck's three deaths were its own line buffer.** PatCheck 19:20 (INIT v25), 20:30
(v25 on the recopied image) and 20:58 (v26) all ended in "the application unknown has unexpectedly quit"
(type 2, then type 1 twice), which looked like a launch crash in the hook's new frame snapshot (version 25:
128 longs below the BitBlt frame pointer for the colourising diff). Two wrong builds followed - the snapshot
shrunk to the frame (v25, 19:23), then the frame pointer recorded before the read and the read gated to the
RAM (v26). The block read over serial (`ramdump.py` of $240000.. for the magic, `ctxdump.py $257088`) tells
the truth: the xlog ring runs through EVERY test - the marquee section, the GWorld's three offscreen fills
(refused dst), the 15 GWorld copies and the menu-hilite copy (all refused src = the colour gate) - and then
the Finder's redraw of the windows PatCheck's window had covered: PatCheck died right AFTER the hilite copy,
in its own frame-diff code: the 75-character header line plus eight 24-character entries overran `line[250]`
on the stack. The entries go on their own lines now, seven each. Two misreadings on the way: (1) ctxdump
prints TWO rings, `log:` (the 16-entry ring of DONE blits, dst as a byte offset) and `xlog:` (1024 entries,
refusals included); the v25 analysis took the `log:` section's alert fills for the xlog's tail and concluded
"nothing after the marquee". (2) The `ref off` entries are the REGION gate (v20: `bbRgn++; why = B_OFF`)
under the Finder's non-rectangular visRgns, not a switched-off extension. A crash dialog's "unknown" names
the process, not the moment. The v26 INIT stays (cpySmp, the RAM gate: harmless, 16 bytes). The colourising
question is still open: the frame-diff lines from the next run.

**2026-12-10 (21:16): the ROM's colourising flag, version 27.** PatCheck 21:10 on v26 ran through (the
frame-diff lines fell off the 48-line cap), so the hilite copy's frame was read from the block over
serial and diffed against two icon copies' frames (the 20:58 and 21:00 dumps). The ROM's colour setup
(Quadra ROM $2EC96, reached from StdBits before BitBlt) writes two bytes into the frame: -$103 = "the
foreground is not black" (`sne` on rgbFgColor's three words ORed; old ports: fgColor != blackColor) and
-$104 = "the background is not white" (the three words ANDed, high byte + 1; old ports: bkColor !=
whiteColor), after clearing the word; the pixel values go to -$A0 (foreground, replicated to a long) and
-$A4 (background). BitBlt's dispatch ($2A84E) tests the WORD at -$104 for the source modes and takes
the table entry +$28 - the colourising copy - when it is nonzero. The hilite copy's frame: -$104 word
$0001, -$A0 0, -$A4 $FFFFFFFF (white on black at 8 bit); the icon copies: $0000, $FFFFFFFF, 0. Version
27: the hook's copies are refused when `FR_W(fp, -260) != 0`, PortPlain stays for PatchBits (StdBits
runs under the application's port). PatCheck prints the word for the hilite and the plain copy. Expected
on the board: the CopyBits ROP lines back to 16 on the blitter, the GWorld copies on the blitter, the
menu hilite still left to the ROM with its word $0001. The odd-y gray pixel: "+92,9 got $00 ROM $FF"
with NO "STALE READ" - the screen byte really is $00 after the blitter's pass; open.
**Board-confirmed 21:20 (PatCheck on v27):** CopyBits srcOr/srcXor/srcBic 16 of 16 on the blitter, 0 refused;
GWorld copy 15 on the blitter; the menu hilite ok, left to the ROM; "colourising word -$104: hilite $0001
plain $0000". The one open line: "window at an odd y, gray: FAIL rect 26,120 at +88,8 got $FF ROM $15" -
this time the ROM side holds the odd byte, $15, which is no gray value at all: the byte PatCheck KEPT
after the ROM's pass was not the ROM's fill (the stale-read check covers only the blitter pass's read).
The place is the same again, local (114,128). Next instrument: on a mismatch repeat the case and read the
kept byte's place twice after an eviction in BOTH passes.
**21:40, the second v27 run:** every line ok (the odd-y gray pixel did not show), but CopyBits 0 of 16 and the
GWorld copies 0 of 15 on the blitter with "0 refused for the colours" - the block (now at $256FE8): bbWhy
off 563 = bbRgn 563, the REGION gate. The only change was PatCheck's window, 770 wide to the screen's
right edge and 614 tall on a 600-line screen: the desktop's GrayRgn has rounded corners, a window over a
corner carries the cut-out in its visRgn, and the ROM hands CopyBits that region unchanged (rgnSize > 10)
while the rect fills get rect sections of it. The window is (16,24)-(784,600) now, and the copy lines name
the hook's refusal reasons from the bbWhy deltas. Real-world note: every copy in a window touching a
screen corner goes to the ROM - the regions (v20's refusal) are worth taking back into the hook for the
rect-clipped common case.
**21:50, the pixel is a READ artefact on the ROM-pass side.** PatCheck (the 21:25 build with the flushed
re-reads) on v27: "dkGray: FAIL rect 28,126 at +96,4 got $00 ROM $FF evicted $00 flushed $00 repeat: ROM
$00 blitter $00" - the byte PatCheck KEPT right after the ROM's pass was $FF, every read after it (after a
64-line eviction, after CPUSHA BC, after the ROM's pass drawn again, after the blitter's) is $00. So the
first read of the ROM's result returned a value the VRAM never held at that time; the blitter is cleared.
The place is fixed on the SCREEN, not in the window: x 140..146, y 148..160 in every occurrence since
2026-12-10 (windows at x 30 and 16, y 24 and 25), VRAM offsets 0x1EF8C..0x21692 with the 832-byte rows -
the 10 KB around 128 KB. One run in ~4 shows it, always a gray-family dither at even or odd y. Suspects
(all core side): the VRAM read prefetcher serving a line fetched before the ROM's writes landed (its
coherence watches the island's write stream - do BOTH write paths, the fast port and the 16-bit bus
cycles, reach it?), or a read issued while the scaler's burst holds the HyperRAM (tb_vchain models the
chain without the scaler's bursts). Next: a CPU-only VRAM read-back stress at that offset range on the
board (BlitTest), then tb_vchain with a scaler-like burst client.
**22:05, the 21:34 PatCheck (the window inside the screen):** CopyBits srcOr/srcXor/srcBic 16 of 16 on the
blitter, GWorld 15 of 15, the hilite left to the ROM - the corner finding confirmed. The pixel three
times in one run, and now its value tells where it comes from: "gray, red: FAIL rect 24,120 at +99,5 got
$23 ROM $FF evicted $23 flushed $23 repeat: ROM $23 blitter $23" - $FF is the black of the gray tests
before, i.e. the content the place held BEFORE the ROM's red fill; "PaintRect patOr: ... got $FF ROM $DC"
- $DC is no result of a cross ORed over gray, it is the red-on-blue inverts' leftover from the test
before; "patBic: ... got $00 ROM $FF" the row below it. So the FIRST read after the ROM's CPU fill returns
the pre-fill content of that place, i.e. the CPU's read passes its own earlier write (or is served from a
copy fetched before the write landed), while the next read, microseconds later, is right. Screen places
this run: (139,149), (256,170), (256,171) = VRAM offsets 0x1E4CB, 0x22980, 0x22CC0 (+0xE00) - so NOT
one address range after all (the 128 KB idea of 21:50 falls), but always in the first rows of a rect the
ROM has just filled top to bottom with ~1500 longwords. Candidates in mac_vramfp: a fetch presented while a
write to its line is beyond the queue's and the stream's visibility (in the expander or the adapter), the
line-buffer merge (round 3), or the stride detector's prefetch (a line fetched BEFORE its write was
issued and kept: the detector runs ahead of the CPU's reads by a line - is a prefetched line dropped when
the CPU then writes it? the ROM's fill writes rows top-down, Keep reads them top-down: no). Next: tb_vchain
with the ROM's fill shape (a 97x61 rect at 832 stride, longwords, then the row-by-row read-back starting
at once) and the data check - and on the board a CPU-only version of the sequence in BlitTest to see
whether the blitter must be involved at all.

**2026-12-10 (23:30): pf-coh - the one-off pixel found in the VRAM read prefetcher.** The 21:57 PatCheck
settled the geometry: the read-back stress with a FIXED rect (1200 iterations, with and without the blitter,
with a pause) never fails, the moving rects fail six times a run, and every stale byte is the first byte
of the 16-byte line that holds the rect's right-edge longword together with the row's last full longword
(rect 36..132: +92 = line 128..143; the ROP rects 180..260: +76 = line 256..271). My stress rect had its
edge longword starting a new line. The sequence is the ROM's row end: the store of the last full longword,
then the RMW read of the edge longword in the SAME line - the island's bus unit lets the read pass the
posted store (the bytes do not overlap), so the port sees the read's line fill request a clock or two
BEFORE the store's strobe. tb_vchain (f) reproduces it: a write pushed 0..2 clocks behind a line read of its
line was missing from the answer AND from the cached line (the index's previous occupant's bytes - the
$15/$DC/$23 garbage of the board). Two holes in mac_vramfp: (1) a write pushed in the clock the fetch is
presented is in no queue entry yet, so `v_qdem` did not hold the fetch, and the mask/array paths test
`lf_req`/`dn` of the clock before: the fetch read the VRAM ahead of the write and validated the line without
its bytes; (2) a write into a PRESENTED fetch's line (lf_req up, dn 0) set its bytes in the written mask
but the array write was gated on `dn > 0`: the copy-in then skipped bytes that held the previous occupant.
Fixed: the push of this clock counts as queued for the presentation; the arrays are written for the
presented line too; and a write into the line whose hit answer is being assembled (four clocks) starts the
answer over (`v_rehit`) - the island never produces that order (its bus side pops nothing while a read is
out, the 16-bit port waits for the read), kept for robustness. A fourth change was tried and dropped: a
fetch of the last streamed write's line waiting for the expander's and the adapter's idle (the downstream
race is covered by the stream's handshake) - it moved a fetch presentation into the 16-bit port's
lost-ready window and tb_vstress seed 1 lost a write ("quiet but the write at 316 has not landed"); the
bisect over the three sub-changes named it. Benches: tb_vchain (e) the ROM's fill then the read-back at
every gap, (f) the pushed write behind the read (k 0..7, `early` when the read was a hit before the push);
tb_vrace.sv + move16_asm/vrace.s = the row end on the island with tb_vinv's VRAM model (64 variants,
green before and after: the island itself is coherent, the model had no prefetcher); tb_vramfp, tb_vstress
seeds 1 (depth 01) and 2 (depth 00) green, elab_check OK. Build: M9-pfcoh-R6 from M9-pf4-R6.
**Build M9-pfcoh-R6 (23:00, incremental from M9-pf4-R6, 85.6 % of the nets reused): +0.242 ns, 88.1k LUTs, 177.5 BRAM
tiles (pf4: +0.125, 88.0k). On the board 23:12: boots to the "not shut down properly" dialog of the JTAG reload.**
The check: PatCheck (the 21:57 build) several runs - the odd-y gray, dkGray and the ROP lines must stay clean, the
read-back lines at 0. The saved build = `~/megamac-builds/M9-pfcoh-R6` (no `fw/` patch dir yet).
**PatCheck on M9-pfcoh-R6, first run (23:20): every line ok** - the odd-y gray, dkGray, InvertRect and the ROP
lines that failed one run in three on pf4 (six bytes in the 21:50 run) are clean, the read-backs 0, the
copies and the GWorld on the blitter. **Runs 2, 3 and 4 (23:25) clean too: pf-coh board-confirmed, M9-pfcoh-R6 = the REF.**

### 2026-12-11: regions - the walker's count, then the spans (QDAccel 28 and 29)

Since version 20 the `_BitBlt` hook refused every call whose rgnA/rgnB/rgnC was not a plain rectangle
(the ROM walks the regions' runs through its mask machinery), and PatchRect/PatchBits/PatchText refused
a port whose clipRgn or visRgn was not one: every overlapped window, every window over a desktop corner
(the GrayRgn's rounded corner in its visRgn) drew with the ROM. Version 28 (63be84f, 2026-12-10 night)
added the region walker and only COUNTED: `RgnRects` reads a region's scanline entries (a y and its x
inversion points, each list ended by $7FFF; an entry's points toggle the runs in force until the next
entry), clipped to a rect; `RgnSpans` intersects the three regions' lists and MINRECT (at most 64 rects,
RG_MAXX 32 points a row). The block's `rgnHist` binned every refused call.

**The measurement (M9-pfcoh-R6, a Finder session with overlapping windows, drags, menus, a window in a
corner; the block read over serial, 14:40):** 1064 `_BitBlt` calls, 407 refused for a region; of those
361 are ONE rectangle, 44 two to four, 2 five to sixteen, none more, none with two or more non-rect
regions, and NONE disjoint (the walker's coordinates are the frame's - the one assumption that could not
be checked from the ROM). PatchRect: 536 calls, 149 refused for a region (W_REGION), 210 for the verb;
PatchBits 57 calls (36 W_NOTSCREEN); text 2951 calls, 2763 to offscreen ports, 96 T_REGION.

**Version 29:** the spans are drawn. The hook takes `RgnSpans(.., RG_SPANS = 16)` for a non-rect call
and draws each span as it drew MINRECT (pattern fills through `PatFill` per span, the WIDEST span first
so PatFill's room/width refusal comes before anything is drawn and its scratch rows serve the narrower
spans; solid fills and copies per span, the source offset from the span). Refused as before (bbRgn,
B_OFF): more than 16 spans or an unreadable/oversized region (`rgnHist[5]`), the class off (opMask bit
6 now means "spans on"; off = the old refusal, the monitor's key 7 "regions"), nothing left, and a screen
copy of several spans whose source overlaps MINRECT (`rgnHist[7]`: the spans' order would matter).
PatchRect and PatchBits take a readable non-rect clipRgn/visRgn the same way (hs = clip, vis; the copy
with an overlapping source refused), counted in the new `rgnSpans[4]` (hook calls drawn as several spans
and their spans; patch calls drawn as spans; patch refusals). PatchText keeps T_REGION. PatCheck
"regions, ..." lines: a frame clip (4 spans), a rounded-rect clip (one span in the straight part, the
corner's ~30 spans to the ROM), an L (3 spans), a 20-bar comb (40 points a row: the ROM), each with
gray/dkGray/cross fills, PaintRect, EraseRect, InvertRect; copies on the old port under a two-rects clip
(1 span), an L (3 spans) and an overlapping copy under the L (the ROM); each line says how many calls
were drawn as spans and how many went to the ROM. ISO 14:55 (INIT 29 + PatCheck); unverified on the board.

**On the board (2026-12-11, 14:58..15:45, M9-pfcoh-R6, INIT 29): board-confirmed.** Five PatCheck runs, every
line ok each time; the region lines in their final form: frame / round / L / comb clips and a window in front
of the area, each with gray, dkGray, cross, PaintRect, EraseRect, InvertRect under the region and the region
itself through FillRgn gray/cross and PaintRgn, plus three clipped copies (the overlapping one to the ROM). The
block after the first run: no hook refusal since boot, 34 `_BitBlt` calls drawn as several spans (81 spans), 74
StdRect/StdBits calls drawn as spans, 4 refused as designed (the comb's three solid fills, the overlapping copy).
What the per-group counters taught (15:09..15:40): the ROM's StdRect, FillRgn and PaintRgn hand the hook PLAIN
RECTANGLES for these shapes, band by band or run by run, even with a window in front (hook 0/0/0 everywhere, the
solids drawn as spans by PatchRect/PatchBits: patch 3/0, 6/0, 1/0); only the round clip's corner gave the hook
three one-span region calls. So the hook's region calls of the Finder session (407, 361 one span) come from
other painters - CopyBits through mask regions (icon drags), the Window Manager's painting behind windows - and
PatCheck's marquee region drags exercise the several-span path (the 34 calls of the first block). Two test
faults on the way: CheckRgn compared the region's holes against the previous group's bytes (15:23, FAIL in every
hole; erased before both passes now), and the 52-line report cap had dropped the GWorld line (58 lines at 9 px).

### 2026-12-11 (afternoon): the ROM by hardware, and the machine driven from outside

**The ROM loader (after MegaPPC's `megappc_romload.sv`):** a cold start spent ~11 s in the firmware's
byte-wise `f32_fread` stream of the 1 MB ROM into mac_sdram's ROM port (decided 2026-12-10: "we might
just port the loader fix"). Now `CORE/vhdl/mac_romload.vhd` is a second ATA host on the IDE board's
core-side bus (mac_scsi's place; mega65.vhd switches the bus over while the loader is busy and masks
the board's reset, which follows the Macintosh's, since the Mac is held in reset for the load): READ
SECTORS of up to 256 sectors from LBA 0 on, every data word straight into a new word port of
mac_sdram's maintenance writer (`ld_*`, taken when the FIFO path has nothing), 2048 sectors for the
megabyte. The firmware side (`B3_ROM_LOAD`, bank 3): the ROM file mounted as engine unit 1 by
`DISK_PREP` (its extent map and size, the handle at its end so the Shell streams nothing), the sector
count written to the ROM device's new window 0xFFFD (word 0: a write starts; read = busy/ok/failed,
word 1 = sectors done), ok/failed polled, `DISK_EJECT` frees unit 1 for the CD. `B3_PREP_START`
(PREP_START's body, moved into bank 3: the fixed ROM was at 32737/32768) holds the Mac, loads the
ROM, mounts the images, releases; the framework's auto-load entry is gone (`C_CRTROMS_AUTO_NUM` 0),
the "ROM:" line's manual load holds, loads and releases the same way (a mounted CD is gone after it:
the load borrows unit 1). Bench `CORE/sim/mac/tb_romload.vhd` (the loader against tb_scsi's ATA
model and a model of the writer's pace): 1 MB in 8,388,845 clocks = 16 a word = the writer's pace
= 0.30 s at 28.375 MHz; a 3-sector load; 0 sectors fails. Open: the writer's C_HOLD (8) is the
pace now - the SD read itself would take ~0.1 s.

**The remote control (after MegaPPC's / z486's, Steve: "so you can use the machine"):** the serial
monitor's new commands `k hhhh` (a key event: bits 6..0 the MEGA65 key number as the matrix scan
numbers it, bit 8 down), `c hhhh` (mouse motion dx/dy, up +), `b hhhh` (the button), `K hhhh` (the
help menu's keys, KEYB_NEWKEYS), `N uuuu path<CR>` (mount unit 0/1/2 at a path from the card's root,
as the start-up mounts: DISK_AUTO + DISK_AUTO_NAME, "MOUNT OK/ERR"), `n uuuu` (eject the CD or the
floppy, the line back to <Load>) - all in bank 3 (`B3_RC_CMD`, `SER_CHAR`/`SER_HEX4`), with the 'h'
PC sampler moved there too (`B3_PCPROF`) to make room. The core: QNICE device `C_DEV_MAC_RC` 0x010F
(window 0: words 0/1/2 written, 0/1 read = the FIFO levels), two 16-deep xpm FIFOs into main_clk;
the key events set/clear bits of an 80-bit register of keys held from outside, OR-ed over the
MEGA65 keyboard's matrix scan into main (`main_kb_pressed_n_m`), so mac_keyboard.vhd sees them as
pressed with its own label table and Shift synthesis; the mouse entries go into mac_mouse.vhd's new
`ext_*` port (MegaPPC's: a store that runs into dx/dy a count a clock within the report's 63; bench
`tb_mouse_ext.vhd`, MegaPPC's, green). The client `CORE/tools/macmon.py`: `type TEXT` ({RETURN},
{CMD+Q}, {HELP} = the menu key...), `key`, `mouse DX DY | to X Y | click|double|down|up`, `mount UNIT
PATH`, `eject UNIT`, `keys` (the menu's), `hdmi FILE.png` (hdmigrab's capture, squeezed to 4:3),
`raw`. A key is held ~100 ms (the matrix is scanned at 1 kHz over 80 keys), so typing runs at ~5
characters a second. Not ported: MegaPPC's `menu` text readout (no device-dump command here; the
HDMI capture shows the menu) and its SD controller's `sd-stop-after-block` fix (MegaMac's sdhost is
the older Megamiga one, 305 lines apart from MegaPPC's z486-hardened one: a separate port, noted).
Firmware: the fixed ROM 32750/32768 after the moves, HEAP_SIZE -192 (the remote mounts' names).
**Build M9-romrc-R6 (16:53, incremental from M9-pfcoh-R6): +0.265 ns, 89.1k LUTs (pfcoh 88.1k), 177.5 BRAM
tiles, the Shell ROM 32751/32768 words, the three expected Synth 8-4767 hits only; saved with a `fw/` patch
set (`patch_firmware.sh save`: firmware-only changes to the remote control need no synthesis). Not on the
board yet.**
**On the board (17:00): M9-romrc-R6 does NOT boot.** The SDRAM's ROM area read over serial ('R' at
FFF00000 + the offset, the Mac dead): nothing of the ROM beyond old content; the trace shows the CPU writing
garbage addresses. The firmware-only diagnostic `L hhhh` (patched.bit: the loader by hand with the Mac held,
its state and count, the engine's taken/forwarded/failed counters at the IDE device's words $31..$33)
showed every run failing after 6.3 s with ZERO sectors and the engine never taking a command. The cause:
main.vhd folds the hold into the CPU's reset (`mac_rst <= ... or rom_hold_i`), the IDE board follows the
CPU's reset, so the board comes out of reset the moment the loader starts - and the RIPPLE board's FIRST
write after a reset only maps its registers in and is dropped (`ide_board.vhd` "the first write maps the
IDE in"). That first write was the loader's device register: it stayed at the reset value (unit 0, not
present), every status read answered all ones, the poll timed out. mac_scsi never met it because the Mac's
first command after a reset is for unit 0 anyway. Fix: the loader writes the device register twice and
reads it back (a mismatch fails at once); tb_scsi's ATA model got the enabling write (`G_RIPPLE_ENABLE`,
on in tb_romload, off in tb_scsi) and answers the device register - the bench now fails the old loader
and passes the new one. The earlier partial content (the ROM's first 128 KB with sector 0 shifted by
three words) came from an older run and stays unexplained until the fixed build runs.

**Build M9-romrc2-R6 (19:15): +0.263 ns, 89.1k LUTs, 177.5 BRAM tiles, Shell ROM 32759/32768** - incremental
from M9-pfcoh-R6 (romrc's own reference), built in the spare worktree `~/megamac-wt2`. The incremental build
from M9-romrc-R6 (99.4 % of the cells reused, +0.324 placed, +0.265 at the router's iteration 0) did NOT
close: every rip-up iteration got worse (-0.12, -0.32, -0.34, -0.33, -0.78 at iteration 6) around a handful of
node overlaps that never cleared - the reused routes of romrc conflicting with the loader's new cells; stopped
after 1 h 40. Lesson for the REF chain: when a build's router ends at iteration 0 and the incremental child
starts ripping up, take the parent's reference instead of the parent. Saved with a `fw/` patch set. Not on the
board yet.

**M9-romrc2-R6 on the board (19:45) = the REF: the ROM by hardware boots, the remote control drives the
machine.** The first run after the load stayed black with "Config file not found" and "PRAM: no file" on the
serial log: no card in the MEGA65 held /megamac (the tray had the system card, the back slot the games card -
the cards had been swapped for another core), which the remote control itself showed - the help menu opened
by `macmon.py keys HELP`, the ROM: line's browser walked to the card list and into both roots, every step on
an HDMI capture. With the MegaMac card back: the Finder in under a minute from the card swap. Then on the
running Mac: `mouse 300 250` moved the pointer (about 0.55 pixels a count at 640x480), `type QDBench`
selected the icon in the front Finder window, `mouse click` deselected it, `mount cd
/megamac/megamac-tools.iso` put the tools CD on the desktop (MOUNT OK), `eject cd` answered EJECT ERR while
the Mac held the disc (PREVENT MEDIUM REMOVAL, as the menu's `<No disk>`), `key CMD+Y` (Put Away) took it
off the desktop and the eject then passed. macmon's answer reader stopped at the mark before the line's end
("EJECT O"): it waits for the line now. Still to measure: the cold start's time (a reset with the serial
log timestamped).
**The cold start timed (19:50, the reset button; the serial log stamped from its first byte, an HDMI
capture every ~5 s):** the settings file, the splash, the ROM load, the PRAM and the three mounts are all
done within 5 s of the firmware's first byte (the splash is on the screen at the 5-s capture), the Mac's
grey screen with the menu bar at ~16 s, the Finder at ~33 s - the ROM's 11 s of byte streaming are gone
from every start. Steve: "yeah sure is faster I can tell without timer".

### 2026-12-11 (night): the first-level caches to 16 KB a side (l1-size)

**Why:** the Quake replay of 2026-12-08 (CORE/quake/README.md "What the core could do") measured the
renderer's pixel loops waiting ~9 of every 15 clocks for texel lines through the 4 KB L1 data cache,
and an L1 of 16 KB at 12 % of the frame (8 KB 8..9 %). The 68040's caches are virtually indexed and
physically tagged: a 4-way cache of 16 KB keeps its index inside the 4 KB page offset (4 KB a way, 256
sets of 16-byte lines, address bits 11..4), so nothing aliases. Block RAM had room (177.5 of 365 tiles).

**What stood in the way:** the per-row state of `ap040_cache.v` - the valid bits and the round-robin
pointer (`vb`/`rrb`, 128 rows x 6 bits) and the dirty bits (`db`, 64 x 4) - were FLOP ARRAYS indexed
by the row, with a read mux at every site that needs them (the lookup, the fast paths, the snoop's
read-modify-write, `need_push` on the request's set and the next, the walker's `wk_push`, the sweeps,
the push, `look_dirty`, ...). At 256 sets that is ~4,000 flops behind 512:1 muxes next to the hot
lookups: exactly what broke M8-r3's timing by 5.8 ns (atc-64, 2026-12-05) and gave the atc-rows rule.
`l1big.py` (the replay's widening, simulation only) said as much.

**The design (one implementation for every size, `L1_KB` = 4 / 8 / 16; SB = 6 / 7 / 8 set bits):**
- The tags stay address bits [31:10] whatever the index width (a 16 KB cache carries bits 11:10 in the
  index AND the tag), so the compat's `ptag` ports, the fast paths' compare width, the VRAM window test
  in `vs_match` and the line-crossing `ptag2` rule (`g_set[5:0] == 63`: the carry into bit 10) are
  unchanged; the push address takes `p_set[5:0]`. Every other site keyed on the index follows SB: the
  data arrays ({bank, set, word[1]}), the tag RAM (`ap040_dpram #(RB, ROWW)`), the fast paths' tag
  and data copies (`itag`/`idat*`, `dtag`/`dtag2`/`ddat*`), the snoop compares, the line-crossing
  second set, the sweeps' counts, the st-acc merge bypass (`mw_a`, `st_lo/hi`).
- **The state in block RAM.** `vst_ram` {rr, valid} a row: port A reads with the tag row (`ta_addr`)
  and writes with the tag write (C_TAGW, the CINV sweep's clear) and the VRAM sweep's clear; port B is
  the row clear (the snoop, a store's invalidate). Both ports writing one row in one edge is undefined
  on silicon, so the clear wins as before: port A writes the zero row and port B is held off
  (`vst_coll`). `dst_ram` {dirty} a data set: port A reads along with the tag row (`dq_raw`), port B
  takes the FSM's ONE dirty write a clock (a merge, a push's clear, C_TAGW's validation, the sweep's
  zero) as a whole row computed from the row read. The RAM shows a write a clock after its edge, so
  `dq_eff` bypasses the write of the edge before when it was to the row read - the push's clear in the
  clock C_LOOK re-judges the victim (an infinite push loop without it), the merge of the store before
  in the st-acc chain.
- **The dirty summary `dsum`: ONE flop a set** ("the set has a dirty way"), for the sites that need
  the dirty bits in the request's own clock - `need_push` on the request's set and the next (the
  cache sees the MMU's request in the clock the bus unit issues it: no early address exists), the
  walker's `wk_push`/`wk_wait`, `sweep_push`. It is the one flop array indexed by the set, a bit wide
  where the old `db` read four bits, so the mux on the accept path is as deep as before (a 1-bit 256:1
  against a 4-bit 64:1 + OR). The push loads its mask from the row instead (`p_mload`: the row was
  read in the clock before - C_IDLE's request row, the sweep's row - so no clock is lost; a crossing
  store's second set waits one clock for its read).
- **A row clear no longer spares the dirty ways** (`vb_keep` is gone): it clears the raw valid bits,
  and the lookup takes valid | dirty (`vq_eff`) - a dirty way stays effectively valid until it is
  pushed, the next tag write of its row raises its raw bit again (`val_next`). The one behavioural
  difference: a dirty neighbour in a snooped row is dropped at its push instead of staying valid and
  clean (a DMA snoop clears a whole row; the DMA's own line was pushed by the coherency handshake and
  is clean). It also closes a latent case: a validation (C_TAGW) and a row clear in one edge left an
  invalid DIRTY way whose bytes were nowhere else; now the dirty bit keeps it.
- **The fast paths read copies of the raw valid bits** (`ivc` for the instruction rows, `dvc1`/`dvc2`
  for the data rows at the set and the next: one write port, one read port each - a dpram has two
  ports and the main RAM's two writers take both). The copies take the main RAM's writes in order
  through one stream (`cw_*`): a row clear at once (coherence), a port-A write at once when no clear
  lands in the same clock, else from a two-entry hold in the clock(s) after - a held fill validation
  is a safe miss meanwhile, a clear zeroes a held write of its row (it wins in the main RAM too), the
  CINV sweep stalls while a write is held (`cw_stall`; the core holds the CINV until `cinv_done`, so
  a copy's zero a clock late is seen by nobody), the VRAM sweep's writes pause behind a clear by
  themselves. A third write meeting two held ones is dropped with a simulation message - only a fill's
  validation can get there (a slow-path hit until the row is written again). The instruction path got
  the data path's collision rule (`icol`: the copy's row written in the launch edge), and both paths
  answer nothing during the reset sweep (`sweep_all`: a warm reset leaves old rows until it has passed).
- **The VRAM sweep (blit-sweep) runs one row a clock**, pipelined: the tag and dirty RAMs read row
  `vs_next` on port A, the valid RAM reads it on port B (a clear taking the port makes the sweep read
  the row again, `vs_rdy`), and the row at the outputs is written with its VRAM ways cleared;
  2^SB + 1 clocks: 65 at 4 KB (129 before), 257 at 16 KB (513 with the two-clock sweep: 12 us held on
  the blitter's busy bit after every command, against 3 us today - the README's cost note).
- The parameter chain: `ap040_cache.v L1_KB` <- `ap040_pipe_tg68k_compat.v AP040_L1_KB` <-
  `ap040_island.v L1_KB` <- `mac_bus.v L1_KB` <- `main.vhd` generic `L1_KB => 16`. The benches have
  `P_L1_KB` (tb_move16 too) and the scripts an `L1KB=16` hook (`run_dmastress.sh`, `run_pfstress.sh`,
  `run_funimp_isl.sh`, `run_move16.sh`, `run.sh`; `run_stale.sh` configurations `l1k16`/`l1k8`). The
  benches' probes into `vb`/`db` read simulation-only shadows.

**The battery (4 KB = the lifted configuration, 16 KB = the board's):** tb_move16 RAM-RAM at both sizes
clock-identical to the pre-change RTL (43.9 / 25.3 CPU clocks a MOVE16 cold / warm); `pipe4c.s` windows 1-8
identical to the old RTL at 4 KB (orig vs new, every window), at 16 KB the same within 2 clocks a window and
window 9 (the bubble sort of 2048 words, its 4 KB working set beside the code) 132.9 -> 117.6 CPU clocks a
turn; `run_dmastress.sh` 6/6 at 4 KB and 6/6 at 16 KB (both stacks, DMA + interrupts); `run_stale.sh` 8/8 on `board14` and 8/8 on `l1k16` (the race program and p1..p5/p10/p11, every program against the byte model); `misalign.s` and `misalign_nc.s` at both sizes (caches on and off); `run.sh` whole at 4 KB (every core bench, tb_dmacoh/tb_vinv/tb_vrace included) and tb_dmacoh/tb_vinv/tb_vrace at 16 KB; `run_pfstress.sh` all six cases (alt/nopush/push, each +nodma +noirq and with DMA + interrupts) at 4 KB AND at 16 KB, no FAIL, no dropped copy write - the 16 KB runs' worst DMA coherency wait 4,392 bus clocks against 1,346 at 4 KB (a CPUSHA sweep of four times the lines; the walloc note of 2026-12-07 predicted the growth); `run_upstream.sh` 86/86; `run_funimp_isl.sh` 16/16 at 4 KB and 16/16 at 16 KB (66 F-line pulses, none lost, every configuration); `run_rand_isl.sh` seeds 1-4 x three interrupt modes at both sizes, no MISMATCH (the 16 KB run used the 16 KB `isl_head.vvp` the funimp script had just built - the rand script has no `L1KB` hook of its own, it runs whatever `run_funimp_isl.sh` built last). Eleven hours of simulation on the Mac in two lanes (the hoist compiles and one vvp in lane A, the stale programs in lane B).

**Build M9-l1k16-R6 (21:14, FRESH placement, `NO_REF_SYNTH=1`, no re-roll, 33 minutes): WNS +0.230 ns
(cpu_clk +0.230, hr_clk +0.702, hdmi_clk +1.634; WHS +0.036), 85,938 LUTs (M9-romrc2-R6 89.1k: the flop
arrays and their 128:1 muxes are gone), 55,910 flip-flops, 186 block RAM tiles (177.5 before: the data
arrays and the fast paths' copies at four times the depth, the tag copies in block RAM, the state RAMs),
166 RAMB36 + 40 RAMB18; the four expected Synth 8-4767 hits only (q_mem_reg, fifo_reg x2, tags_reg).**
Saved under `~/megamac-builds/M9-l1k16-R6` (the .bit, the runs, `fw/` by `patch_firmware.sh save`).
**On the board (22:02, Steve's OK, loaded by the parent session): boots to the Finder in two minutes; Quake
demo1 timedemo 139.42 -> 122.94 ms a frame, 7.2 -> 8.1 fps (-11.8 %; the replay predicted -12 %), stock
settings, the same ISO and card.** **Speedometer 4.02 (22:18; r5h/pf2's 4 KB figures in brackets):
integer average 3.05 (2.78) - KWhet 10.27 (7.12), Int. Matrix 3.17, Sieve 2.43 (2.09), Puzzle 2.45,
Towers 2.23 (1.95), Quicksort 2.20, Dhrystone 2.13 (2.01), Permute 2.04 (2.00), Bubble 1.86, Queens 1.71;
CPU 2.46 (2.45, flat); FPU average 1.17 (1.14: FFT 1.02, KWhet 1.31, Matrix 1.19); colour 8 bit 1.67 (1.56),
16 bit 2.00 (1.77), B&W 0.80 (0.77), 2 bit 0.71 (0.68), 4 bit 1.02 (0.98), Color Ave. 1.24 (1.15); Disk
3.06, Math 30.38, PR 1.66. Every integer row is above the Quadra 840AV's record (2.26) now; only FPU FFT
(1.21) and the 1/2/4-bit drawing rows stay below it. The drawing rows gained, so the VRAM sweep's 6 us a
blit (257 clocks against 129 before) costs less than the larger cache gives.** **The unstuff (22:30): 4:54
against 4:58 on r5h/r5i - one percent, as expected: the 2026-12-05 midday profile had it 98 % in the call
frames of StuffIt's C++ decoder, whose working set already sat in the 4 KB cache.** The three board
measurements are in: Quake -11.8 %, Speedometer's integer average 2.78 -> 3.05, the unstuff flat.
A scare on the board (22:45): after starting A-10 Attack the Finder could no longer open the Marathon
folder or the mounted CD, the Mac otherwise alive - the MEGA65's SHIFT LOCK key was engaged (electrically
the left Shift on the matrix: the Mac saw Shift held, and a shift-double-click toggles the selection
instead of opening). Not the core. **M9-l1k16-R6 is board-confirmed = the REF: boots, Quake 122.9 ms a
frame, Speedometer's integer average 3.05, the unstuff 4:54, the Finder and the games fine.** What grows
at 16 KB and is worth remembering: the CPUSHA sweep (512 rows, up to four times the dirty lines pushed)
and with it the SONIC's coherency wait under receive traffic. A bench scare on the way: run_pfstress.sh regenerates its program's .hex on
every call, and a second lane reading the file while the first rewrote it ran a half-written program
(PC off in the void, "timeout, marker 0") - the case passes from the stable file. Rule: pfstress cases
one lane at a time, or copy the .hex first. Fallback: `main.vhd` `L1_KB => 4` (the lifted size, bit-identical in the
benches' windows) or 8 (128 sets) - a one-generic change, a fresh build.

### 2026-12-11 (late night): L2 and SDRAM latency, round 1 - every clock of a miss accounted for

**Why:** Steve's order for the next core rounds (2026-12-11 night): the L2/SDRAM latency first, then a
branch direction predictor, then the FPU. The Quake replay had the renderer's pixel loop waiting ~14
clocks for a line from the L2 and 35 to more than 63 for one from the SDRAM; with the 16 KB L1 (l1-size)
the misses are fewer, each one as long as before. Before changing anything, this round measures where
the clocks go, on the island bench, with the RTL of the M9-l1k16-R6 build (16 KB L1, L2 256 KB).

**The bench.** `CORE/sim/mac/move16_asm/lat.s` runs nine windows of 2048 turns each on `tb_move16.sv`
(`run_lat.sh`; the PERF line's "a MOVE16" is a turn), one L1 miss a turn: 0 the loop with a load that
hits the L1 (the baseline), 1 a load missing the L1 and hitting the L2 (64 KB at stride 32: the L1's 4
ways cycle 16 lines through each set they use, every load misses), 2 a load from the SDRAM at stride
512 over 1 MB (each L2 index holds one of four lines: every load misses it; no prefetch at that stride),
3 sequential loads from the SDRAM (the next-line prefetch runs), 4 the code stream from the SDRAM (32 KB
of NOPs, 8 a line, its lines displaced from the L2 first - write-allocate had fetched them when the
program wrote the block, which cost a first run), 5 the same code from the L2, 6 MOVE16 with a strided
SDRAM source, 7 with the L2's lines (a quarter hit the L1: a line read allocates nothing, so the warm-up's
tail stays), 8 the sequential cold copy (= tb_move16's RAM-RAM pass). RAM mapped to 2 MB (page tables
at $1F0000), 8 KB pages, copyback; the loops run from RAM at $9D00. `tb_lat_trace.sv` is a second
top-level module beside tb_move16 (hierarchical references, nothing in tb_move16.sv changes) printing
the whole chain on all THREE clocks - the pipe's read port, the bus unit, the data cache's state and fill
channel, the island's L2 lookup, queue push, busy flag and answer synchroniser, the bus side's pointer
stages, pop and fast-port toggles, the SDRAM model's slot states - each line with its time, so the clocks
interleave (`run_lat.sh PASS FROM LEN`; `lat_events.py` condenses a trace to the clocks in which something
changed, in CPU clocks from the first line). The bench's SDRAM model has sdram_ctrl.v's timing: a 16-state
slot aligned to the 7 MHz grid, a line = two slots acknowledged at the second's state 15, a write one slot.

**The windows (16 KB L1, CPU clocks at 42.04 MHz; a bus clock = 1.48, a 113.5 MHz clock = 0.37):**

| window | a turn | the miss itself (read request -> answer) |
|---|---|---|
| 0 the loop, the load hits the L1 | 4.05 | 2 (the fast data path) |
| 1 a load, L1 miss, L2 hit | 19.4 | **15** |
| 2 a load from the SDRAM, strided | 41.1 | **39** (36..42 with the slot phase) |
| 3 a load from the SDRAM, sequential, the prefetch running | 29.7 | 26 (the prefetched line arrives 13 clocks before the answer) |
| 4 the code stream from the SDRAM, sequential | 29.7 a line | 18 from the fetch unit's slow request to its answer, + 7 for the 8 NOPs, + 2 at the front |
| 5 the same code from the L2 | 20.1 a line | 13 + 7 |
| 6 MOVE16, strided SDRAM source, 4 destination writes | 49.8 | |
| 7 MOVE16, L2 source | 25.3 | the four writes' slots (23.6) are the floor |
| 8 MOVE16 sequential, cold | 43.9 | the SDRAM is busy 35.4 of the 43.9 (4 write slots + 2 read slots) |

**(b) A longword load from the SDRAM, 39 clocks, stage by stage** (window 2's second miss; "A" is the
edge at which EA-fetch raises the read; the kinds: H = a handshake or synchroniser, R = a RAM read cycle,
Q = a queue or arbitration wait, S = the SDRAM's own, F = the L1's fill):

| # | from A | stage | clocks | kind |
|---|---|---|---|---|
| 1 | 0 | the fast data path looks the L1 up (its tag/data copies and the ATC copy, one edge) and refuses in the next clock | 2 | R |
| 2 | 2 | the bus unit's `mem_req` -> the MMU's lookup pipe (the ATC row) | 1 | R |
| 3 | 3 | the cache accepts in C_IDLE (the tag row read launched) | 1 | R |
| 4 | 4 | C_LOOK: the four ways judged, a miss, `fill_req` raised | 1 | R |
| 5 | 5 | the L2 lookup: `l2_go` (the island sees f_req), the RAM read (`l_p1`), `l_done`/`l_hit` registered | 3 | R (1) + 2 registers |
| 6 | 8 | `l2_miss` registered, `n_go`, the entry written and `c_wpg` advanced | 1 | Q |
| 7 | 9 | the write pointer crosses: two bus-clock stages (the first edge 0..1.5 away, then one bus clock) | 2.2..3.7 (2.8) | H |
| 8 | 11.8 | the pop: the entry registered, `fp_req` toggled | 1.5 | H |
| 9 | 13.3 | the controller's front end register (`p_req`, one 113 MHz clock) | 0.1..0.4 | H |
| 10 | 13.4 | the wait for `sdram_state` 0 - the 7 MHz slot grid (0..15 clocks of 113 MHz) | 0..5.9 (3.8; ~3 on average) | Q |
| 11 | 16.7 | two 16-state slots: RAS, CAS at state 2 (CL 2, burst 4), the words at 8/10/12/14, twice; `fpAck` at the second's state 15 | 11.8 | S |
| 12 | 28.5 | the bus side samples `fp_ack` (0..1.5) and registers the line + the answer toggle in that edge | 0.9 | H |
| 13 | 29.1 | the toggle's two CPU-clock stages (`c_ack_s`) | 2 | H |
| 14 | 31 | the island's `f_ack`/`f_data` register (and the L2 allocation, in parallel) | 1 | H |
| 15 | 32 | C_FILLC takes the line (`fill_line`) | 1 | F |
| 16 | 33 | C_FILLW: four beats into the way | 4 | F |
| 17 | 37 | C_TAGW: the tag written, `rdata_r` + `ack_r` | 1 | F |
| 18 | 38 | `mem_ack` -> the bus unit's `rd_ack` to EA-fetch | 1 | core |
| | **39** | | | |

By kind: handshakes and synchronisers 8.3 (stages 7, 8, 9, 12, 13, 14); RAM read cycles 8 (1-5); queue and
arbitration 4.8 (6, 10; ~4 on average); the SDRAM's slots 11.8, of which the chip itself needs about 8 at
its 56.75 MHz clock (RAS to CAS 1, CL 2, 8 words = 11 SDRAM clocks of 2 x 8.8 ns; sdram_ctrl.v runs the
SDRAM at HALF the 113.5 MHz, `sd_clk <= sdram_state[0]`, so a 16-state slot is 8 SDRAM clocks and a line's
8 words alone fill one slot's data time); the L1's fill and tag write 6 (15-17), the core 1 (18). A load
whose line needs the fill has its data on the CPU side at A+32 and in its register at A+39: seven clocks go
into writing the way and the tag BEFORE the load is answered.

**(a) A load that hits the L2, 15 clocks:** stages 1-4 (5 clocks), the L2 lookup 3 (`l_req` in the go
clock, the RAM read, the compare registered: `f_ack` at A+8), C_FILLC takes the line 1, C_FILLW 4,
C_TAGW 1, `rd_ack` 1. The data stands at the L2's RAM output at A+7 and reaches the register at A+15: the
lookup's registering and the fill's seven clocks are 8 of the 15.

**The sequential miss with the prefetch (window 3, 26):** the prefetched line arrives on the CPU side
(`pf_alloc`) at A+13, then: the lookup in flight for the SAME line runs out (2), the allocation (1), a
fresh lookup that now hits (3), `f_ack` (1), C_FILLC/FILLW/TAGW (6), `rd_ack` (1) = 13 clocks between the
line's arrival and the answer. The prefetch of line N+1 is pushed when line N's fill hits the L2 (the
stream rule) and takes 21 clocks push-to-arrival (pop 3, slot wait, two slots 11.8, the bus side, the
toggle's stages); the consumer asks for it 12 clocks after the push, so it waits 8 for the data and 13
for the handling. The code stream (window 4) is the same picture: the prefetch arrives before the fetch
unit's slow request even reaches the island (the 8 NOPs take 7 clocks), and the handling still costs 13
(the allocation's wait for the running lookup, the allocation, a lookup, f_ack, the fill, the acks): 30
a line = 7 + 23.

**A MOVE16 line (window 8, 43.9):** the source line read goes as the load does but is answered in
C_FILLC at once (`r_noalloc`: no beats, no tag write - a line read saves the fill's 6 clocks already).
The destination line store (the update path, acknowledged at once) is unrolled into FOUR queue entries,
and they go in one every FOUR clocks: `n_go` waits for `l2_srdy && !l2_swe` and the L2's store machine
takes two clocks a store (the tag read, the lane write) plus the hand-over clock (l2-store-pace) - 16
clocks of pushing a line. On the SDRAM side each longword write is ONE slot (16 clocks of 113 MHz = 5.9
CPU clocks; the two 16-bit halves as two CAS into the open row), so a line costs four slots = 23.6 CPU
clocks, and the next line's read waits behind them in the queue: the SDRAM is busy 35.4 of the 43.9
clocks, 24 of them writing. The same four slots are paid by every dirty line the data cache pushes
(copyback, walloc: 5..6 % of a Quake frame per the replay), and a load miss behind a push waits for them.

**Where the clocks can go - the proposal, with an estimate each (CPU clocks per event):**

1. **Critical word first in the L1 (`ap040_cache.v`): -5 on every data and instruction miss.** C_FILLC
   has the whole line in the clock `fill_ack` arrives; answer the request from `fill_data` there (`rdata_r`
   through the same `lw_extract`/`mis_extract`, `ack_r`) and run C_FILLW/C_TAGW afterwards as today - the
   next request waits for C_IDLE as before, the fast paths see the line only after C_TAGW as before, a
   snooped fill is not validated as before (the old path answered from `fill_hold` in C_TAGW whether
   snooped or not, so the data is the same). The L2 hit 15 -> 10, the SDRAM miss 39 -> 34, the code line
   from the L2 13 -> 8. Walloc's fills (`r_wal`) answer nothing and are unchanged. Small, contained.
2. **The L2 lookup three clocks shorter (`ap040_l2.v`, `ap040_island.v`): -3 on an L2 hit, -2 on a miss.**
   (a) judge `l_hit` in the RAM's output clock (`l_done` = `l_p1`, the compare on `ta_q` against the held
   tag); (b) the island hands the hit over combinationally (`fill_ack` = look && done && hit, `fill_data` =
   `l_data`) instead of through the `f_ack` register - the cache samples it in C_FILLC anyway; (c) a miss
   pushes in the `l_done` clock (`n_fill` from the combinational verdict, not from the `l2_miss` register);
   (d) later, launch the lookup when the cache ACCEPTS a cacheable read (its physical address is on the
   compat's port one clock before `fill_req`) - speculative on the L1 hit, harmless (port A is free then).
   With 1: an L2 hit at 7 clocks (the 68040's own L1 hit is 2). The compare moves into the RAM output's
   clock: watch the band (the L2's tag RAM is in the island's clock, 23.79 ns, a 14-bit compare and a
   mux after a block RAM read should fit; measure in the build).
3. **The prefetch hands over directly (`ap040_island.v`): -7 on a sequential miss (-12 with 1).** When the
   prefetch's answer arrives for the line a fill is waiting on (`pf_paddr == f_addr` and the lookup
   repeating), give it to the fill at once (`f_data <= b_pfdata_w`, `f_ack`) and allocate it in parallel,
   instead of allocate -> lookup -> hit: window 3's 26 -> 19 (-> 14 with 1), the code line 30 -> 23 (-> 18).
   Then two lines ahead (a second prefetch entry, `pf0`/`pf1` with their poisons): the data is there before
   the request and the stream becomes SDRAM-rate bound - a line every 11.8 + the slot wait, so ~14..16 a
   turn/line against 29.7 today; the floor itself moves only with 5.
4. **The L2's store pace (`ap040_l2.v`): a store a clock.** A two-stage pipeline (the tag read of store
   n+1 in the lane-write clock of store n; the island's `l2_swe`/`l2_srdy` rule becomes "one store a clock")
   and a line store as ONE update (16 lanes, one tag read): a MOVE16 line or a push goes into the queue in
   4 clocks instead of 16, every write-through store 3 clocks sooner at the queue. Needed for 5a to show.
5. **The SDRAM controller (`sdram_ctrl.v`, `mac_sdram.vhd`) - the floor:**
   (a) **a line write in two slots**: a burst of four words per slot into the open row, as the line read
   does, instead of four single-longword slots: 64 -> 32 clocks of 113 MHz = **-11.8 per MOVE16 destination
   line and per dirty push** (MOVE16 warm 25 -> ~14, cold 44 -> ~32; a load miss behind a push -12). The
   port grows a line flag for writes (`fpLine` with `fpWE`, 128 bits of data: the island's four entries
   coalesced on the bus side, or a line entry with the 96 extra bits as the prefetch flag was added).
   (b) **free-running slots**: a fast-port access starts at the next RAS opportunity instead of the 7 MHz
   grid's state 0 - the alignment (`c_7m` re-sync) is Amiga chipset legacy that nothing in MegaMac needs
   (the chipset port serves only the maintenance writer/reader): **-3 on average, -5.9 worst**, per access.
   (c) **open-row policy**: today every access ends with auto precharge (`sd_addr[10]` at CAS); keeping the
   row open per bank and precharging only on a row change (and before a refresh) makes the next line of the
   same 2 KB row a CAS-only access: 8 SDRAM clocks = 16 of 113 MHz = **5.9 CPU clocks a line in a sequential
   stream** (half of today's two slots), random lines ~26 of 113 MHz with the second CAS at edge 5 and the
   precharge overlapped. (b) and (c) are a rewrite of the slot machine around the same IOB timing (the
   `sd_clk` cadence, the sampling one period after launch, stay) - medium risk, the ghdl SDRAM model of the
   Megamiga history (tRCD/tRP/tRAS/tRC checks) is the proof.
   (d) **critical longword first at the port**: fetch the half holding the requested longword first
   (`fp_blk` from `p_addr[3]` for a line too) and toggle an early answer after the first slot: **-5.9 for the
   load** (the line completes 16 clocks of 113 MHz later for the L1/L2). Needs an early toggle through the bus
   side, the island (a second answer toggle, as the prefetch has) and the cache (an answer before the fill):
   four modules, the most complex item; with 1 it makes a strided SDRAM load ~26.
   (e) **the SDRAM clock itself**: the chip (IS42S16320F-7) is rated 143 MHz at CL 3 and runs at 56.75 MHz
   CL 2 here; at 113.5 MHz CL 3 every slot's data time halves (**-5.9 per line read, -5.9 per two writes**).
   The MiSTer half-rate scheme (command one period before the SDRAM edge, data sampled one period after)
   is what makes the current IOB timing robust without input/output delay constraints; a full-rate scheme
   needs a DQ capture design of its own (the MEGA65 project's own controller runs the chip at 162 MHz with
   a calibrated capture). A project of its own, after (a)-(c).
6. **The crossings (8.3 of the 39):** the bus clock and the 113.5 MHz clock share an MMCM, so the fast
   port's `fp_req`/`fp_ack` are already synchronous paths (one register, the ack used live: 1 clock); the
   CPU clock (42.04 MHz) is another MMCM, so the Gray pointer and the answer toggle need their two stages
   each. (a) **the pop in the pointer's second stage**: `fp_req` toggled from the entry the first stage
   already points at (the entry is written before the pointer moves): **-1.5**; (b) `f_ack` combinational
   (item 2b): **-1**; (c) **the island's bus side on the 113.5 MHz clock** for the fast port: the pointer's
   two stages and the pop in three clocks of 113 MHz (1.1) instead of 4.3, the ack sampled in 0.1 instead
   of 0.9: **-4 per SDRAM access**; the 16-bit adapter keeps its 28 MHz cycles behind a synchronous
   hand-over (the two clocks share the MMCM). Medium-high: the bus side is one always block today.
   (d) **a CPU clock from the SDRAM's MMCM** (e.g. 113.5 x 3/8 = 42.56 MHz) makes every crossing a timed
   path with no synchroniser at all: **-5 per SDRAM miss, -1 per L2 hit** - the item for round 6 ("the
   clock"), not this one.

**The order for round 2, by value for the effort:** 1 (every miss -5, one file), 2a-c (-3/-2, two files),
3 (the sequential miss -7, the island), then 4 + 5a together (the line write: -12 per pushed/copied line,
the queue pace), then 5b (-3 average), 6a (-1.5); 5c, 5d, 6c, 5e, 6d are the next rounds' candidates.
After 1 + 2 + 3 + 4 + 5a + 5b the budget reads: L2 hit 15 -> 7, a strided SDRAM load 39 -> 29, a
sequential stream (loads or code) ~30 -> ~16 a line (SDRAM-rate bound), MOVE16 warm 25 -> ~14 and cold
44 -> ~28, a load miss behind a dirty push ~63 -> ~40. Each item is proven on `run_lat.sh` (the nine
windows before and after, a trace of the changed chain), the pipe windows (`pipe4c.s`) and the battery
(`run.sh`, `run_dmastress.sh`, `run_stale.sh`, `run_pfstress.sh`, misalign, upstream, `run_rand_isl.sh`).
Rule from this round: a bench with a trace on three clocks prints each line with its time - the per-clock
counters of one domain (tb_move16's `c_cpu`) race with the printing block and mislabel the clocks.

### 2026-12-12: L2 and SDRAM latency, round 2 - items 1 to 3 (cwf, l2now, pfhand)

The first three items of the round-1 proposal, prototyped on a private copy of the sources while the
l1-size commit was pending, then on the real files; `run_lat.sh`'s nine windows before -> after (CPU
clocks a turn; the miss chain, read request to answer, in brackets):

| window | before | 1 + 2 | 1 + 2 + 3 |
|---|---|---|---|
| 0 the loop, an L1 hit | 4.05 | 4.07 | 4.07 |
| 1 a load, L2 hit | 19.4 (15) | 12.5 (8) | 12.5 |
| 2 a load from the SDRAM, strided | 41.1 (39) | 37.6 (32) | 37.6 |
| 3 sequential loads, the prefetch running | 29.7 (26) | 28.75 | **24.9** (20) |
| 4 the code stream from the SDRAM | 29.7 a line | 28.7 | **25.0** |
| 5 the same code from the L2 | 20.1 | 18.1 | 18.1 |
| 6 / 7 / 8 MOVE16 strided / L2 / sequential | 49.8 / 25.3 / 43.9 | unchanged | unchanged (the destination's four write slots) |

pipe4c's windows (hits only) are clock-identical.

1. **cwf** (`ap040_cache.v`): C_FILLC answers the request from the channel's payload in the clock the
   line arrives (`rdata_r` through `lw_extract`/`mis_extract` on the line's longword(s), `ack_r`,
   `r_cwf`); C_FILLW and C_TAGW run as before and C_TAGW no longer acks (`r_cwf`). Walloc fills (`r_wal`)
   answer nothing, as before. -5 on every data and instruction miss that goes through the channel.
   **The bug of the first version** (`run_stale.sh` p1 at 16 KB: an illegal instruction at $503AC4 right
   after an interrupt's RTE, three other programs with STALE/WRONG DATA, pipe4c hung; bisected to the
   cache file alone, then traced clock by clock with a `$display` on the cache's ports in the bench
   copy): the tag row read index `tag_ridx` is the live request's row (`a_row`) by default, and C_TAGW's
   row merge (`tags_next`, `val_next`, `rq`) takes the row at the RAM output - before cwf the core held
   its request until the ack, so that row was always the fill's own; with the early ack the core had
   moved on to its next access (a data load, in the trace) and the fill's tag was merged into THAT row's
   tags and valid bits and written at `r_row`: three foreign tags validated in the code line's set, one
   of them hit a later fetch. Walloc had met the same thing (its slave port shows the next store) and
   read `r_row` in the fill states for `r_wal` only; now every fill does
   (`(cst == C_FILLC || C_FILLW || C_TAGW || C_WALGO) ? r_row : a_row`). Rule: an FSM that answers
   before it is done must not read anything through the slave port's address afterwards.
2. **l2now** (`ap040_l2.v`, `ap040_island.v`): the L2's verdict stands in the clock the RAM answers
   (`l_done` = `l_p1`, `l_hit`/`l_data` combinational on the RAM outputs); the island hands a hit over in
   that clock (`l2_hitnow` -> the compat's `fill_ack`/`fill_data`, the `f_ack` register no longer used
   for it) and pushes a miss in that clock (`l2_missnow` in `n_fill` and `n_go`; `l2_miss` is set only
   when the push could not go). -3 on an L2 hit, -2 on a miss.
3. **pfhand** (`ap040_island.v`): a prefetch's line arriving while a fill waits on it (`pf_hitnow`:
   the arrival toggle, `f_addr == pf_paddr`, not poisoned, not blocked) is that fill's answer in the
   arrival clock; a lookup of it in flight is abandoned (`l2_look` cleared - its verdict is ignored),
   the allocation runs as before, and the stream's next prefetch is armed at that allocation (`pf_cont`:
   the L2 hit that used to arm it no longer happens). The 13 clocks between the line's arrival and the
   answer (the running lookup, the allocation, a fresh lookup, f_ack, the fill) are 1 + the fill.
   The sequential stream is now bound by the prefetch's round trip: armed at the allocation, pushed,
   popped ~4.6 later, two slots + the grid wait, the toggle: ~21 clocks a line, of which the consumer
   waits ~13. Two lines ahead would leave the SDRAM's own pace (two slots + a missed slot start = 48
   clocks of 113 MHz = 17.7 a line back to back); the floor moves with the controller (items 5a-c).

Battery at 16 KB (`L1KB=16`): run.sh (every bench, tb_dmacoh/tb_vinv/tb_vrace), run_dmastress.sh 6/6, misalign.s + misalign_nc.s,
run_pfstress.sh 6/6 (the worst coherency wait 4391 bus clocks on alt/push +dma+irq - the same on HEAD, 4388/4392: the CPUSHA
sweep's wait known since walloc, not this round's), run_stale.sh p1..p5 on l1k16 AND board14 + race, upstream 86/86,
run_funimp_isl.sh 16/16, run_rand_isl.sh 4 seeds x 3 (no mismatch), fwd.s (+tmo=4000). elab_check.tcl R6 OK.

Build: **M9-lat2-R6**, `NO_REF_SYNTH=1 REF=M9-l1k16-R6` (incremental implementation from the 16 KB REF's routed
checkpoint, a fresh synthesis), 28 minutes, WNS +0.312 (REF +0.230), 86.4k LUTs (REF 85.9k), 186 BRAM tiles, the Synth 8-4767
set identical to the REF's; saved under `~/megamac-builds/M9-lat2-R6` (`patch_firmware.sh save`).

**On the board 2026-12-12 (JTAG-loaded 03:40 with Steve's go) = the REF.** Boots to the Finder. Speedometer against the
l1k16 record (the saved "Macintosh 1211" column): CPU 2.45 (2.46), Graf 0.81 (0.81), Disk 3.25 (3.06), KWhet 10.30 (10.27),
Dhry 2.13, Towers 2.24, Quicksort 2.20, Bubble 1.87, Queens 1.71, Puzzle 2.46, Permute 2.04, Int. Matrix 3.18, Sieve 2.41 -
integer average 3.05 = 3.05; FPU FFT 1.02, KWhet 1.31, Matrix 1.19, average 1.18 (1.17); B&W 0.83 (0.80), 2 bit 0.72 (0.71),
4 bit 1.05 (1.02), 8 bit 1.74 (1.67), 16 bit 2.03 (2.00), Color Ave. 1.27 (1.24). Quake demo1 8.1 -> 8.4 fps (122.9 -> ~119 ms
a frame, -3 %). Steve: "minimal". The reading: Speedometer's loops and data fit the 16 KB caches since l1-size, so the miss
path is hardly exercised there; the rows that stream (the colour drawing through the VRAM, the disk copy) and Quake's
sequential walks show the round. The unstuff 4:54 -> ~4:49 (-2 %; its time is the C++ decoder's call frames, which hit the 16 KB caches). The lat windows promised 13-35 % per MISS; Quake's
frame is the renderer's arithmetic with ~1 miss per 10-20 instructions, so 3 % of the frame is consistent with that.

### 2026-12-12 (evening): the branch DIRECTION predictor (bp) - round 2 of the remaining island rounds

Steve's order after lat2: the direction predictor, then the FPU latencies, then 45 MHz. **What was there:** every
conditional Bcc was guessed TAKEN by ID at emit (the static BTFN heuristic exists as parameter `BTFN`, off since
Megamiga and guarded `BTB == 0`); the 16-entry BTB (flops, direct-mapped on fa[4:1], ONE prediction outstanding)
makes a taken guess cost ~1 clock, ID's redirect at emit ~2 without it; a Bcc is RESOLVED IN EA-FETCH (`redir_now`,
REDIR_REG: the redirect a clock later), not in EX, so a not-taken Bcc guessed taken costs EA-fetch's correction to
next_pc. Measured on the new window program `move16_asm/bp.s` (`CORE/sim/mac/run_bp.sh`: fifteen 1024-turn loops, the
backward bne at the end in the BTB, the conditional branch INSIDE the body is what differs; clocks a turn, warm,
L1KB=16): a fall-through costs ~4 clocks (window 2 vs 3), the TRACE=4 view: beq consumed -> ID's redirect to the
target (or the BTB's path) -> EA-fetch's correction two clocks later -> the fall-through words a clock after ->
consumed the clock after that. Quake's ~67k fall-throughs a frame x ~4 = ~268k clocks = 6.4 ms of 119.4 (5.3 % at
100 % accuracy, 4-5 % realistic).

**Design.** A table of 2-bit counters in BLOCK RAM (`ap040_inst_fetch.v` parameter `BP`, `BP_AW` 13 = 8K longword
entries x two word slots = two `ap040_dpram` 8K x 2 arrays, one write statement each, ~1 BRAM tile; `BP_GH` 8 bits of
global history XORed into the index = gshare) that says for every conditional Bcc whether it AGREES with the static
guess (backward taken, forward not: 0/1) or goes against it (2/3) - an "agree" predictor: a fresh table (all 0) IS the
static guess, so cold loops are predicted taken and cold skips not taken, and two branches aliasing on one entry
rarely fight. The timing constraint decided the read: `redirect_pc -> f_addr -> mem_addr` is one of the ten worst paths
of M9-lat2-R6 (data ATC -> rdz_pc -> eac_redir_v -> consume -> id_redirect_pc -> IF), so NO RAM address may hang on
`fa`; the table is read every clock with the fetch PC REGISTER `fpc` (flops XOR flops into the RAM address), so in the
clock after a sequential issue the ports carry the in-flight fetch's counters - the clock its words can arrive (the
IFP answers in one) - held in `pdh*` while an answer takes longer; attached to the words at the append (slot f_fa[1]
for the first word, slot 1 for the second) and riding in the queue with them as the BTB's marks do (`qc/qv/qh`:
counter, looked-up, history). A redirect's fetch (fa = redirect_pc, which never reaches the table) carries no lookup
and its words get the static guess. ID (`ap040_decode.v`) takes the LAST word's fields in the emit clock (q[1] when the
instruction completes with two words this clock, else q[0] - from the length `need`, not from `consume_nf`, which is
late), computes `bp_tk = !bfw ^ (lv && lc[1])` (`bfw` = the displacement's sign from the opcode/extension word, no
comparator), and a guess of NOT taken is the existing BTFN plumbing `bnt`: no redirect, no BTB learn; EA-fetch
corrects to the target when it is taken (`redir_now`), a BTB-marked word guessed not taken redirects to next_pc and
loses its entry (the `fix` path, `btb_val` 0). The counter, the lookup flag, the history and the direction travel in
`id_t` (`bfw/bpv/bpc/bph`, 12 bits) to EA-fetch, which reports every conditional Bcc's resolution (`bp_res_v/taken`
in the dispatch clock, with `br_cc`); the core hands IF the update with the fields from `eac_o.i`; IF registers it
twice (stage 1 the inputs and `npc - 2`, stage 2 the write at `(npc-2)[14:2] ^ history`, slot `(npc-2)[1]`), and the
history shifts on every resolution. **The bug on the way:** the counter a branch carries is the table's value at its
FETCH, and in a short loop the previous turn resolves AFTER this turn's fetch - the write was lost and the counter
stepped twice on one outcome: the alternating window oscillated 01 <-> 10, wrong EVERY time (9.08 against the
baseline's 7.59; the `BPUPD` print showed `old 01 new 10` right after a write of 00). Fix: the last four writes are
kept (`rw_*`, index + slot + value) and the newest matching one replaces the carried value at the update. Switch:
`CPU040_OPTS` bit 10 (1024) -> `main.vhd` 1983; island parameter `BP` default 1 (every island bench has it on),
`BP_GH` 8; `BP=0` is clock-identical to the old RTL in every window (checked: bp.s, pipe.s, pipe4c).

**Numbers** (`run_bp.sh`, CPU clocks a turn; off = BP 0 = the old RTL; GH 0 = bimodal, GH 8 = the chosen default):

| window | off | GH 0 | GH 8 |
|---|---|---|---|
| 1 the bare subq/bne loop | 3.07 | 3.07 | 3.07 |
| 2 a forward beq NEVER taken | 9.07 | 5.58 | 5.58 |
| 3 the same beq ALWAYS taken | 5.07 | 5.06 | 5.10 |
| 4 alternating (bchg / beq) | 7.59 | 7.08 | **5.60** |
| 5 a period-32 pattern (rol / bcs, 15 of 32 taken) | 6.57 | 7.01 | **5.60** |
| 6 taken 1 of 8 | 10.58 | 7.45 | 7.45 |
| 7 taken 7 of 8 | 7.57 | 7.58 | 7.60 |
| 8 bsr/rts with a never-taken beq inside | 18.08 | 11.08 | 11.08 |
| 9 a span body: two never-taken skips around ALU work | 18.08 | 10.09 | 10.10 |
| 10 dbra | 2.08 | 2.07 | 2.07 |
| 11 a never-taken beq.W | 9.07 | 5.07 | 5.08 |
| 12 jsr (a1)/rts with a never-taken beq inside | 19.09 | 12.08 | 12.09 |
| 13 a never-taken beq as the body's first instruction | 8.07 | 4.57 | 4.57 |
| 14 if / else-if chain (beq never, bne always) | 11.08 | 7.08 | 7.08 |
| 15 phases: 64 turns taken, 64 not (every transition) | 9.08 | - | 7.15 |

4 and 6 history bits were tried too: 4 bits made window 14 worse (9.08: the two branches of the body alias through
the low index bits), 6 left window 5 at 6.03; 8 takes both patterns. pipe.s is clock-identical in all twelve windows
(7.78 / 8.07 / 21.08 / 13.07 / 2.58 / 10.08 / 2.58 / 6.09 / 10.07 / 10.07 / 149.7 / 131.0), pipe4c windows 1-8 too,
and **pipe4c window 9, the Byte sieve (Speedometer's Sieve row), 235.2 -> 193.6 (-18 %)** - its data-dependent inner
branch. Seen on the way and left for a BTB round: a loop whose fetch runs a whole turn ahead of ID (the body fits the
six-word queue) gets its backward bne predicted only every other turn - the BTB keeps ONE prediction outstanding
(`m_v`) and the next turn's fetch of the bne issues before ID has taken this turn's marked word - so the short windows
alternate 5 and 6 clocks (the .57/.58 fractions); a second outstanding prediction would take ~0.5 a turn off every
tight loop. The old guess hid it: the beq's redirect emptied the queue every turn.

**Battery at 16 KB (`L1KB=16`):** run.sh (mac_rammap, ap040_l2, tb_dmacoh, tb_vinv, tb_vrace), run_dmastress.sh 6/6 (both
stacks, +nodma / +noirq / DMA + interrupts), misalign.s and misalign_nc.s, run_pfstress.sh 6/6 (the worst coherency
wait 4406 bus clocks on alt +dma+irq - lat2's 4391, the CPUSHA sweep known since walloc), run_stale.sh p1..p5 on l1k16
AND board14 + the race on both, upstream 86/86 (the core with BP 0), run_funimp_isl.sh 16/16 (66 F-line pulses each,
none lost), run_rand_isl.sh seeds 1-4 x three interrupt modes (no mismatch), fwd.s (+tmo=4000). elab_check.tcl R6 OK (the one new warning, `can_issue` used before
its declaration, moved the block below it).

**Build M9-bp-R6** (`NO_REF_SYNTH=1 REF=M9-lat2-R6 VIVADO_VER=2022.2`: a fresh synthesis, the implementation from
lat2's routed checkpoint - `~/megamac-builds/M9-lat2-R6` got the `CORE/CORE-R6.runs/impl_1/mega65_r6_routed.dcp` layout
`build_all.sh` expects, its routed.dcp had been saved flat): 59 minutes next to the battery, **WNS +0.111** (cpu_clk; REF +0.312), WHS +0.036,
86,641 LUTs (REF 86.4k: +0.2k), 56.0k flip-flops, **187 BRAM tiles** (REF 186: the table's two RAMB18), the Synth 8-4767
set the REF's four (q_mem_reg, fifo_reg x 2, tags_reg). The worst cpu_clk path moved: it still starts at the data
ATC's fast-path RAM and runs through rdz_pc / eac_redir_v / consume / id_redirect_pc into IF, but ends at `fpc_reg`
now (0.111) ahead of the bus unit's `mem_addr` (0.132): no logic was added on fpc's D, its Q fans out to the two
tables' 26 address pins through the history XOR, and the incremental placement pulled it. Paths 9 and 10 (0.29) end at
the queue's new `qh`/`qc` flops' enables (the same consume chain as q[]). If a later build fails there: a second copy
of fpc for the tables' address (32 flops) splits the fan-out. Saved under `~/megamac-builds/M9-bp-R6`
with the `fw/` set.

**On the board (2026-12-12 evening, Steve's loads): M9-bp-R6 does NOT boot the disk.** The ROM runs (the RAM test, the grey
screen with the pointer for ~60 s instead of seconds, then the flashing "?"), deterministic over cold and warm resets; the same
card boots on M9-lat2-R6. The hunt, with the parent session on the board (serial trace rings, the firmware's single-shot watch,
RAM dumps, the PC profiler) and this session on the benches:

- Physical or logic? **M9-bpF-R6** (the same sources, a FRESH placement, +0.194, 86.2k LUTs) fails identically -> the sources.
  The timing summaries of lat2 and bp agree table for table; no XDC exception covers the island's inside; the SD host's pads
  are IOB flops with a calibrated sample point.
- What fails: the ROM's own SCSI dialogue runs - the scan 6..0, INQUIRY, READ CAPACITY, the READ(6)s of block 0 and the
  partition map, the 19-block blind read of the Apple_Driver43 driver into a `_NewPtr` block (a RAM dump of bpF has it at
  $C4C0, byte-identical to the image, its checksum accepted: the ROM's `$40807444` loop over pmBootSize bytes against
  pmBootCksum, $F624), the driver is CALLED and its init runs (its seven `$12345678` vectors patched with ROM addresses,
  low memory $770/$748 set to a BlockMove'd glue copy at $9450 - the firmware's watch caught those writes with the driver's
  PCs in THIS boot, so not a stale copy), `_DrvrInstall` (unit 32, refnum -33, dOpened) - and then the driver's OPEN fails
  without adding a drive (DrvQHdr empty) and WITHOUT any SCSI command of its own reaching mac_scsi's decoder (no READ(10)
  record in 75 s); the ROM re-scans the removable IDs and shows the "?". The driver's executor ($DEFA) retries SCSIGet
  forever (the profiler saw 0 % in the driver), so its open failed at `_SCSISelect`/`_SCSICmd` - chip dialogues through
  the ROM's SCSI Manager ($408D1xxx) via the A-line dispatcher ($408099B0; SCSI Manager 4.3's $A089 is unimplemented in
  this ROM, the driver takes its old-manager branch $D014). TimeDBRA/TimeSCSIDB equal on lat2 and bpF.
- Bisection on the board: **M9-bpA-R6** (fresh, +0.316, 86.3k LUTs, 186 BRAM: decode's `bnt` forced 0 - the table, the queue
  fields and the update in, no not-taken guess; Vivado trims the unused tables) **BOOTS**. So the agent is the not-taken
  GUESS path (no ID redirect; EA-fetch's correction of a taken one; a BTB-marked word guessed not taken -> ID redirects to
  next_pc and invalidates the entry). **M9-bpB-R6** (fresh, +0.222, predictor off) closed as the confirmatory build.
- Every bench passes WITH the guess: the 16 KB battery; the upstream suite with the predictor on (`UPBP=1`, 86/86); the
  differential random programs (the same island RTL on vs off, 8 seeds x 3 interrupt modes, identical checksums); `bpio.s`
  with tb_move16's read-sensitive register (no load behind an unresolved branch is issued, red mutant proven), the ROM's
  data-in shape, the real driver's 19-block load + checksum from a byte stream, the ROM's wait loop against a flipping
  status, all under I/O wait states (`+iowait`); `bptrap.s` with the ROM's A-line dispatcher shapes (Toolbox: the frame
  rewritten, RTS; OS: `jsr ([$400,d2.w*4])`, `addq.w #4,a7; rts`), selector-on-stack calls, `jsr ([$1dc,a4])` + dbne
  polls, the driver's glue, rtd, jump tables, both stack alignments. Not understood yet.
- **2026-12-13: the board default is SAFE = A's state.** `CPU040_OPTS` bit 11 (`BP_NT`, island/compat/core/decode) is the
  guess itself; `main.vhd` stays at 1983 (bit 10 = the table on, bit 11 off) - the control flow of lat2 (bp.s/pipe
  windows at the baseline clocks), the predictor's code in place; 3007 = the full predictor. The island's default
  `BP_NT = 1` keeps the benches hunting. Next split on the board: **M9-bpC-R6** (wt2: no guess for a BTB-marked word) and
  **M9-bpD-R6** (wt4: the guess for forward branches only), both building fresh; then a ROM-level reproduction (the ROM
  image in the bench's first MB, bpF's low memory as RAM, a SystemVerilog port of mac_esp with a disk model, the
  driver's SCSIDispatch sequence: `esp_model.sv`, `bpscsi.s`, tb_move16 `+esp` - in progress).


## 2026-12-15: the firmware's single-shot watch counts and qualifies (`y`, `z`), and the predictor's board failure is seen in the ring

The hunt for the branch predictor's boot failure (M9-bp-R6/M9-bpF-R6: the ROM's scan drops the disk) needed
the trace ring frozen at a moment that a serial-timed arming could not hit: the ROM's warm-reset scan starts at
~+2.3 s, and the disk's whole dialogue, the driver load and the give-up fit in ~100 ms. The firmware's `g`
watch (the exact address+data single-shot) got two companions in `m2m-rom.asm`:

- **`y` + 1 hex digit** = the number of matches the next `g` skips before it freezes. A match counts once:
  `WATCH_LASTWP` remembers the write pointer of the last counted match and the next passes look only at the
  entries written since (so the newest-256 scan neither double-counts an entry it saw before nor misses one),
  and every new match of a pass counts (the ROM's two CD selections, 0.3 ms apart, land in one pass).
- **`z` + 4 hex digits** = the PC low word a match must carry (`WATCH_PC`, 0 = any), read from the PC ring
  (window 2, word 2n+1). `z19A4` + `g 50F10050 2020` = "nobody answered" as seen by the ROM's selection wait
  routine at $408D19A4 only - not the identical INTSTAT read at a command's end by $40899750.
- Two traps met: the firmware's `r` re-runs the auto-mounts, so the floppy image comes back and its virtual
  block 0 is served by the firmware's ATA server at every "?" poll (~1 ms inside the watch's spin loop, whose
  256-entry window then misses entries): send `n0002` (eject the floppy) right after `r`. And the watch's
  temporaries must leave R1 alone (the window register's address): the first version clobbered it and the
  freeze went to the wrong window for three rounds.
- The ROM's pseudo-DMA DATA port is **$50F50100** (`move.l (a1),(a2)+` reads by $408D1FB4..1FBA, two ring
  entries each, upper then lower half); the ESP page filter `f50F10000FFFFE000` does not include it,
  `f50F10000FFFBE000` does. The round: `e`, `y4`, `z19A4`, the VIA page as the filter across `r` (a flood that
  pushes stale matches out), `n0002`, `f50F10000FFFBE000`, `g50F100502020` - the ring freezes at the re-scan's
  first selection, with the disk's dialogue right before it.

What the ring showed on M9-bpF-R6 (`~/megamac-builds/bp-boot/end_k7.txt`, `end_k8.txt`, `k8_block0.bin`):
the ROM selects ID 0, reads block 0 (the DDM) - 32 chunks of 16 bytes, each four 32-bit reads of
$50F50100 - and gives up at once: the bytes received are `4552 0200 0000 1000 0001 0001 ...` against the
image's `4552 0200 007D 0000 0001 0001 ...`, and the driver descriptor (ddBlock $40, ddSize $13, ddType 1 at
+16..+27) reads as ZEROS. Whole 16-bit halves are lost. Another bpF boot (Saturday's unfiltered ring,
`end_bpF_770b.txt`) read the partition map correctly through the same port, loaded and started the driver,
and failed in the driver's own read instead: the corruption is intermittent. The bisection builds say the
same: A (the guess off) boots, C (the guess except BTB-marked words) and D (forward branches only) fail like
bp. So the agent is the forward not-taken guess at a poll loop's exit, with four back-to-back 32-bit I/O reads
of the same FIFO port right behind it (two 16-bit sub-cycles each, wait states), where the old core's
mispredict-and-correct used to flush the pipeline first. The island bench for exactly that shape is the next
step of the predictor session; the predictor stays off on the board (main.vhd 1983) meanwhile. Build A =
`~/megamac-builds/M9-bpA-R6` (+0.316) is on the board.

## 2026-12-15: the SD host - sd-stop-after-block (M2M exception 29), found while hunting the predictor's boot failure

The branch direction predictor's builds (M9-bp/bpF/C/D-R6, the not-taken guess on) drop the disk at the ROM's
scan while M9-bpA-R6 (the guess off) boots; every island bench, the ROM-level island bench (the real Quadra ROM's
SCSI Manager against a 53C96 model) and the bridge-level VHDL bench (mac_io + mac_esp + mac_scsi driven as the
adapter drives them, the gap after the FIFO-flags read swept) pass with the guess on. The ring of a failing boot
(end_k8) shows block 0 arriving with wrong words through the pseudo-DMA port while the chip's FIFO pointer stays
right. Steve pointed at z486's SD commits (c7a4791, from MegaPPC 17ba34b): a card in SPI mode answers the read after
a CMD12 sent straight behind CMD18 - an engine run parked for lack of ring room and preempted by a QNICE access,
before the card's first data token - with 512 zeros and a valid CRC. MegaMac's `sdhost.vhd` had exactly that path
(`P_RD_TOKEN`: parked + preempt -> `P_RD_END` -> CMD12, no block taken). MegaPPC's bench fits our entity unchanged
(it already has clk2x_i): `tb_sdhost_qmix` against our file = all 18 SPI cases FAIL (a QNICE read of the next block
gets 512 zeros, CSR ok, error 0), all 18 native pass; with the targeted fix (p_drop: the parked run takes the one
block the card has ready and drops it, not stored, not counted, then CMD12; cleared in P_RD_END and at the
controller's reset) 36/36. The tray card runs in SPI mode after a JTAG load unless re-inserted (the MEGA65's own
boot read it in SPI; a card leaves SPI only when it loses power), so the SPI path is the one under the board tests,
and the firmware's PRAM_SAVE and settings-file accesses fall within seconds of the ROM's scan - the predictor's faster
core moves the scan against them. Build M9-bpS-R6 = main's head + this fix + the full predictor (3007), fresh; if it
boots, the predictor was never the bug. Also brought over: z486's `tb_sdhost.vhd` + `run_sdhost.sh` (card
behaviours): on our file 2 of 8 pass (native, spi); the 6 failing cases (late busies, a stuck read at init, a late
SPI data response, a WRITE run preempted: "CS high in the middle of a write, no stop token") are the hardening of
z486's 1cc7764 that our file does not have yet - a full port of z486's sdhost.vhd (384 diff lines, the same entity)
is the follow-up. Benches: `CORE/sim/run_sdhost_qmix.sh`, `CORE/sim/run_sdhost.sh` (output in CORE/sim/build/).

## 2026-12-16: the predictor cleared - the board failure was the SD host's preempted run, exposed by the predictor's timing

The bisection on the board, all fresh placements, the not-taken guess ON unless said otherwise: **A** (the guess off) boots;
**B** (no table) built; **C** (no guess for a BTB-marked word) fails; **D** (forward branches only) fails; **E** (RDQ 0: one
read in flight, the full predictor) boots 2/2; **F2** (LDX off) fails; **bpS** (main 8422c03 + the SD host fix 8d99f95 + the
full predictor 3007, RDQ 1) BOOTS 2/2. E's pass was a timing shift, not a fix: the ROM writes the PRAM at a fixed point
of the boot, the firmware's PRAM_SAVE writes the card a fixed delay later, and whether that QNICE access lands inside the
engine's parked run for the ROM's block-0 read depends on the CPU's speed over that stretch - the same for every boot of
one build, different between builds, which is why bp/bpF/C/D/F2 failed and A/E passed on every boot. With the SD host
no longer handing the ROM a zero block after a preempted run, the collision is harmless and bpS boots. The ring's data
(end_k8: block 0 with wrong words and the FIFO pointer intact) was the card's answer after CMD12-behind-CMD18, through
the chip, not the island.

What the hunt proved on the way, now part of the tree: the island under the guess passes the 16 KB battery, the upstream
suite, the differential random run, random direction guesses (bench switch), `bpio.s`/`bptrap.s`/`bpbus.s` (the poll's
exit straight into four longword reads of a FIFO port on the 16-bit bus, one or two I/O pages, MMU on and off, I/O
waits to 40), and the ROM-level bench (`tb_move16 +esp`: the real Quadra 800 ROM's SCSI Manager and its blind-read loop
against `esp_model.sv`, eight READ(10)s verified, with interrupts, the MMU off); the bridge (`tb_bridge.vhd`: mac_io +
mac_esp + mac_scsi driven as mac_bus.v + the bus16 adapter drive them) delivers every pseudo-DMA word right for every
gap after the FIFO-flags read; the forwarding paths are gated by the RAM verdict, the island queues nothing while a
read's answer is outstanding, the adapter runs one access at a time with one idle clock between sub-cycles, and mac_io
needs the select low for one edge. Rules learned: a bench that drives a slice must change its lines ON the clock edge
(the ESP decodes its address in the strobe clock - a quarter-clock-early change popped the FIFO); the ROM selects with
$C1 and no IDENTIFY (this core asserts ATN only for $42/$43); the ROM's pseudo-DMA port is the $50F5 mirror (bit 18);
and when every RTL bench passes while builds fail deterministically, look below the chip (the SD engine) before the
CPU. `main.vhd` 3007 since this entry; M9-bpS-R6 = the board build (a re-roll is advisable before the next island change).
Next: the full port of z486's sdhost hardening (the six `run_sdhost.sh` cases our file fails, among them a preempted
WRITE run - a candidate for the HD image corruption seen twice).

## 2026-12-16: the SD host hardening - z486's sdhost.vhd ported whole

With the predictor cleared (above), the follow-up named in the sd-stop-after-block entry: z486's `M2M/vhdl/QNICE/sdhost.vhd`
replaces ours as it is (the same entity, the same `sdslots.vhd` instantiation, no sub-entities; 228 lines in, 78 out). It
brings 1cc7764's "what SD cards do on hardware" (MEGA65's mega65-core branch 890-sdcard-native): a card left in a
multi-block read by a reset or by configuring the FPGA sends blocks and takes no CMD0, so the native init starts with
CMD12; a failed native init is tried once more before SPI (a card leaves SPI mode only when it loses power) and a failed
SPI init once more before giving up; a busy may start late (an R1b's up to 31 SD clocks: native waits C_BUSY_START; SPI
ends a busy only after four FF bytes in a row and waits for four FF bytes before every command but CMD0 and CMD12) and
last longer than 750 ms (C_TMO_BUSY 1.5 s; native reads and writes start once DAT0 has been high for 8 clocks); some
cards send the SPI data response a few bits late (searched bit by bit); a native data block starts on all four lines
low (DAT0 alone low is a busy). On our old file `run_sdhost.sh` passed 2 of 8 (native, spi); the ported file passes 8/8
(native_r1b_late, native_busy_long, stuck_read, spi_busy_late, spi_dresp_late, and spi_preempt = a WRITE run preempted
by a QNICE access, "CS high in the middle of a write, no stop token" - a candidate for the HD image corruption Steve saw
twice) and `run_sdhost_qmix.sh` 36/36. Needs a core build; the next board build carries it with the predictor.

## 2026-12-16 (evening): erratum - 3007 never had the predictor on

The identical slack, cell counts and bitstream bodies of M9-sdh-R6, M9-bpB0-R6 and M9-bpN-R6 (five header bytes apart)
led to the synthesis logs: every build since 51cf02d that was called "the full predictor" bound `BP` to 0 and `BP_NT` to
1. 3007 = 959 + 2048: adding 1024 to 1983 (959 + BP) carried into bit 11 and cleared bit 10. So M9-bpS-R6, M9-sdh-R6,
M9-bpB0-R6 and M9-bpN-R6 have NO predictor (the tables trimmed, 186 BRAM; the 0f3b222-era builds bp/bpF/C/D/E/F2 at
1983/1855 have BP = 1, 187 BRAM) - they are lat2's CPU with the SD host fix (and the hardening). Consequences: bpS's boot
proves nothing about the predictor (the predictor + the SD fix has not been on the board yet); its Speedometer and Quake
figures were taken on a CPU identical to lat2's, so the "-16 % Permute / -8 % Quake" against lat2's record is a
baseline or run-condition difference, not the predictor; the C/D/F2 failures against E's pass are open again between the
SD-host timing and a two-reads-in-flight (RDQ) bug. The benches are unaffected (they set the island's parameters
directly). The full predictor is 4031; `main.vhd` carries it since this entry, and M9-bpT-R6 (main + 4031 + the SD fix
+ the hardening, fresh) is the decisive build: boots = the SD story holds; fails like C/D/F2 = a predictor + RDQ bug, and
E's RDQ 0 is the lead. Rule: check the synthesis log's "Parameter ... bound to" lines for a CPU040_OPTS change, and read
the BRAM count (186 = no table).

## 2026-12-16 (night): the bisection table by the synthesis logs - the guess has never met the SD fix

The parent re-read every saved build's "Parameter ... bound to" lines and two more of my readings fell: `main.vhd`
carries CPU040_OPTS twice (the entity's generic default at line 236 and the instance's value at line 418, which is the
one the island gets), and the bisection edits of bpS, E and F2 changed only the default. By the logs: bp, bpF, C, D, F2 =
1983 with the pre-BP_NT RTL (BP 1, the guess ON, RDQ 1, 187 BRAM) - all FAILED; A = 1983 with `bnt` forced 0 - BOOTS;
B = 959; E = 959 with RDQ 0 (NO predictor) - BOOTS, so E says nothing about the predictor or RDQ; F2 = 1983 (the guess
on; my "LDX off" never reached the instance) - FAILED, as bp; bpS = 1983 with BP_NT 0 (the table in, the guess OFF = A's
configuration) + the SD fix - BOOTS; sdh, B0, N = 3007 (BP 0: no predictor) + the fixes. So: every build with the
not-taken guess on failed (5/5), every build without it booted (3/3), and the SD host fix has never been on the board
with the guess - the 2026-12-16 entry's "the predictor cleared, E's pass a timing shift" is WITHDRAWN until M9-bpT-R6
(main 0c70aa0 at 4031: the guess on + the SD fix + the hardening, fresh, synth log checked for BP 1 / BP_NT 1 / BP_GH 8
and 187 BRAM) is on the board: boots = the SD-timing story; fails = a guess-path bug, and the benches of 2026-12-13..15
(all passing with the guess on) have not found it. bpS's Speedometer/Quake figures (the table in, the guess off) against
lat2's record are being re-measured against sdh (BP 0) with one method. Rule: a CPU040_OPTS change edits BOTH sites, and
the synth log's bindings are read before a build is named.

## 2026-12-16 (night): bpT fails - the not-taken guess is the bug, 6 of 6; the board default is back at 1983

M9-bpT-R6 (0c70aa0, 4031 at both sites: the guess on + the SD host fix + the hardening, 187 BRAM, +0.207) drops the disk
at the ROM's scan from the first capture on, the same pixel signature as bp/bpF/C/D/F2. So the SD-timing story is dead:
with the not-taken guess every build fails (6 of 6), without it every build boots (A, bpS = 1983 + BP_NT 0, E = 959;
sdh = 3007), and bpS against sdh on one method shows the guess-off table costs nothing (CPU 2.314 vs 2.405, integer
2.995 vs 3.009, Quake 129.5 vs 129.9 ms - the 8-16 % "loss" against lat2's record was the remote-control method, ~9 %
below Steve's own runs). `main.vhd` is 1983 again (the table in, the guess off). What the failure looks like, from end_k8:
the ROM's four `move.l (a1),(a2)+` of $50F50100 get wrong 16-bit words out of mac_io with the chip's FIFO pointer intact
and no extra bus cycle in the chunk - the wrong bytes were already in the ESP FIFO. Every bench that fed the chip from an
instant ATA model passes (the ROM-level island bench, tb_bridge at every gap), so the lead is the data path INTO the chip
under real timing, never modelled: sdhost's engine port -> ide_engine's 8-sector ring in the QNICE clock -> the rdy
toggle -> ide_board's DRQ in the core clock -> mac_scsi's ATA word reads -> the FIFO; the CPU's speed sets when the ROM's
$90 arrives against the engine's fill, deterministically per build. Next: a VHDL bench of that whole chain
(sd_card_model -> sdhost -> ide_engine -> ide_board -> mac_scsi -> mac_esp -> mac_io) under the ROM's chunk sequence with
the engine-start-to-$90 time swept, every pseudo-DMA word checked.

## 2026-12-16 (late night): FOUND - the disk dropped at the scan is the sector engine's forward to the firmware while the card re-initialises (eng-wait); the predictor is cleared for good

The end_bpTd2 ring (M9-bpTd-R6, the pdma-fifo trace, the ring confined to the ESP page) read entry by entry: the ROM's READ(6)
of block 0 of the FLOPPY target (ms AF) ends in the STATUS phase at once - status byte 02 CHECK CONDITION, message 00, no
data phase: the floppy target has no medium (no floppy.img on the card), and no ATA command went to the board. A
millisecond later the READ(6) of block 0 of the DISK (ms B0): selection, ~700 status polls of $12 while the target fetches
the block, then the data phase in 32 chunks of 16 bytes (an ESP $90 per chunk, four `move.l $50F50100` each), and the first
chunk's words are `4552 0200 0000 1000 0001 0001 0000 0000`, the rest zeros. That is `_AS_RDSEC` of the firmware's ATA server
word for word ("ER", sbBlkSize 512, sbBlkCount 4096, sbDevType 1, sbDevId 1, sbDrvrCount 0 = no driver) - the sector the
firmware answers for an ATA LBA 0 it is asked to serve, meant for an imageless target. The real disk's block 0 has the
image's block count and a driver. So the ROM's read of the DISK's block 0 was served by the FIRMWARE, not by the sector
engine, and a DDM without a driver is a disk the ROM leaves alone: "unreadable", no error anywhere, the Mac boots on without
it (the "flashing ?"). Yesterday's reading of the same data as "zeroed 16-bit halves of the real block 0" was wrong: the
real block 0 starts with the same four bytes.

Why the firmware: `ide_engine.vhd`'s E_DECIDE takes a READ/WRITE SECTORS only when `elig` holds, and `elig` had
`sd_ready_i = '1'` in it - the SD host's "card initialised" flag; everything else (LBA mode, the unit's engine mode, skip,
the range) was in order for LBA 0 of the mounted disk. With the flag low the command was FORWARDED to the firmware, whose
ATA server knows no image and answers zeros (+ the DDM at LBA 0). The flag is low while the controller runs an init: after
its reset (sdslots: QNICE reset or a card absent for 65535 clocks), on a QNICE reset command (SD$RESET - only from
FAT32$MOUNT, which SDC$MOUNT runs once per card generation, i.e. after a debounced card-detect change; the shared folder's
first step a second after the release asks for the home card's mount but gets the kept result), or on the host's own retry
after a failed transfer (S_FAIL: hs off, native off, slow - each a new S_INIT with `ready <= '0'`). Which of these ran at
the ROM's scan is still open; the systematic QNICE access at that time is PRAM_SAVE (a FAT32 write of pram.bin a second
after the ROM's PRAM write, which is also what 2026-12-15's "landed inside the block-0 read" saw), and a retry re-init after
a failed write is the candidate - the sdhost's register 6 (slow/retries) would tell, it is not readable from the Mac side.
Why the predictor: the window is milliseconds; the ROM's scan reaches the disk's block 0 at a time set by the CPU's speed
over the boot, the firmware's timer runs from the release - every build with the not-taken guess landed inside, every build
without it outside, each on every boot. Nothing about the predictor's correctness, the SD host's data path, the engine's
ring or the ESP FIFO; the benches of 2026-12-13..16 could not see it because none had the firmware's ATA server and a
ready flag that moves.

**eng-wait** (`CORE/vhdl/ide_engine.vhd`): the card's readiness is no longer part of the eligibility. An in-range
READ/WRITE SECTORS (or MULTIPLE, or a convertible CHS address) of a configured unit WAITS in E_DECIDE / E_CHS3 while
`sd_ready_i` is low - up to 2^26 clocks (1.3 s at 50 MHz; an init takes milliseconds; `wt`), then the command goes to the
firmware as before (a card that is gone for good; the firmware clears the unit's mode when the card leaves); a reset event
while waiting drops the command (E_IDLE). An out-of-range or foreign command is forwarded at once, as before. The Mac side
sees a slower block, never a wrong one; mac_scsi's own bound is 2.4 s. `tb_ideng.vhd` (run_frag.sh) has the cases: three
in-range commands with the card not ready for 400/300/1000 clocks (neither accepted nor forwarded meanwhile, then served
with the right data), an out-of-range command forwarded at once with the card not ready, a reset while waiting, the bound
(forwarded after 2^26 clocks, then the engine serves the next command) - red on the old engine (every dip "forwarded 1"),
green on the new one; tb_fragdisk (the whole disk path, ide_board + engine) and tb_sonicflood pass. Considered and
dropped: a hold of a task-file/command write while the board is BSY in `ide_board.vhd` - mac_scsi polls !BSY after every
command, nothing writes while BSY, and the floppy's READ(6) never reached the board.

Build M9-bpH-R6 = main (74d5c75) + eng-wait + 4031 at both sites of main.vhd (the full predictor), fresh, NO_REF_SYNTH; on
the board: boots 3 of 3 = the predictor goes back on in main.vhd (bit 11), and the 2026-12-16 "bpT fails" entry's "the
not-taken guess is the bug" is withdrawn by this one. Follow-ups: (1) the firmware's ATA server could refuse an in-range
sector of a configured unit (it has the unit's count) instead of serving zeros - a second guard, firmware only; (2) read
the sdhost's register 6 after a boot to see whether the card re-initialised, and if so why a transfer fails on the tray
card at the ROM's scan.

**Addendum, the same night (the parent session's board work with firmware-only logging patches on bpTd and sdh):** the
no-floppy firmware (no unit 2 at all) and the no-PRAM_SAVE and no-share firmwares all fail the boot on bpTd the same way, so
none of those is the trigger. A 1 Hz log of the board's statistics (0x8130..0x8133) and the sdhost's register 6: on the
failing boot "forwarded" steps 0 -> 1 in the second of the scan with taken +8 (four iterations of the CD's two reads, nothing
for the disk) - the disk's block-0 read IS the forward - and register 6 stays 0x0035 (native, hs, ready, retries 0); a
~23,000 Hz sampler of register 6's ready bit counts NO not-ready sample in that second, so the SD host's `ready` never
dropped: sd_ready_i was NOT the failing term, and eng-wait (which changes only that term) is not expected to make bpH boot.
THE CONTROL on sdh (the good build, same sampler): forwarded also steps once per boot (1 -> 2 -> 3 over three 'r' boots),
while the disk's block-0 read is TAKEN there (end_sdh_scan3: one read, the real DDM 4552 007D.. with a driver, then the
partition map) - so a forward per boot is the norm (some other READ/WRITE, probably after the scan), and the failing
boot's difference is WHICH command was forwarded: its block-0 read. By the RTL every term of `ok` is true for the task
file mac_scsi writes (devh "111"&unit, LBA 0, count 1, 0x20; unit 0's mode set since DISK_AUTO, skip 0, in range), so the
engine decided on something else - a task-file snapshot that differs from what mac_scsi wrote (ide_board drops LBA/count
writes while BSY and applies devh always), or a ready/gnt the QNICE sampler cannot see at that clock. **fwd-last**
(`ide_engine.vhd` `fwd_last_o`, `ide_board.vhd` 0x135/0x136/0x137/0x13A/0x13B): the engine records its last forward -
the verdict bits (sd_ready_i, sd_gnt_i, LBA mode, an engine command, mode set, in range, behind the skip, CHS, the
eng-wait bound, from E_CHS3, the forward count's low nibble), the task file as it saw it and the forward count - for the
firmware's logger; tb_ideng checks the record on both of its forwards. Build M9-fwd-R6 = main + eng-wait + fwd-last +
4031; one failed boot with the five words in the log names the term and the task file. eng-wait stays (a correct rule
on its own: a configured unit's in-range sector must never be served by the zero server), its board effect is open.

## 2026-12-16 (night, the disk dropped at the scan FOUND): RIPPLE's dropped first write after a reset ate mac_scsi's device/head write - ripple-map + drive-rst

The fwd-last record of a failed boot on M9-fwd-R6 (the parent session's logging firmware, JTAG boot and an 'r' boot alike):
`007B 0020 0001 0000 00A0` - the engine decided the disk's READ SECTORS (0x20, LBA 0, count 1, unit 0) with ready, gnt,
engine-command, mode, range and skip all true and the LBA-MODE bit (tf 54) CLEAR, device/head = 0xA0 = the ATA signature
value `device_reset` leaves (mac_scsi writes "111" & unit & lba27..24 = 0xE0 for the disk). So the device/head write did
not reach the task file while the five writes behind it did. ide_board.vhd keeps RIPPLE's rule for lide.device: after a
reset the FIRST write to the board only maps the IDE registers in and is dropped (`ide_enabled`, cleared by rst_i, set
by any upper-byte write; mac_romload's header documents it and writes the device register twice for that reason). mac_scsi
writes device/head once, first - so whenever the board was reset between two of the ROM's commands, the next command ran
with 0xA0: no LBA bit, no CHS geometry -> forwarded to the firmware's ATA server -> zeros, and for LBA 0 the driverless DDM
-> the ROM dropped the disk, no error anywhere. The board's reset is `ide_rst_o = not (cpu_reset_n and cpu_reset_out_n)`:
the Mac's reset OR the 68040's RESET instruction (which also resets mac_io - harmless while no SCSI transaction runs).
The reset toggle in the board's events word (0x8100 bit 2) did not change across the scan second in the parent's log, on
a JTAG boot and across an 'r' boot that holds the Mac in reset - an EVEN count both times, which one agent explains: a
RESET per SCSI selection timeout (the ROM's `reset` at $408B9C1C inside its table-driven hardware-init interpreter,
$408B99E2): the JTAG scan times out on IDs 6, 5, 4 and 2 (4 resets, even; the 'r' boot adds MAC_HOLD's and the ROM's
start-up RESET at $4080009C = 6, even), and the write that eats the 4th reset's drop is the floppy's device/head when
its READ(6) is served (sdh: that command forwarded = the harmless every-boot forward, the disk's read whole) or the
DISK's when the floppy answered CHECK CONDITION (bpTd2) or has no target (noflop: 5 resets, the last right before ID 0).
Whether the floppy's READ(6) is served or refused at that moment is the only thing the CPU's speed moved: that is the
whole of the predictor's part. An edge counter of bit 2 per second (expected 4 on a JTAG boot) is the confirmation still
to come from the board. Before the floppy line (2026-11-07) the CD at ID 3 took the drop (its first read answered with
the DDM, re-read later) - the hole was there since the SCSI disk exists, hidden by whichever target came first.

**ripple-map** (`ide_board.vhd`): generic `G_RIPPLE_MAP` (default true = Megamiga's board unchanged); mega65.vhd sets it
false: the task file is mapped in from the start and after every reset, no write is eaten. **drive-rst** (`main.vhd`
`mac_rst_o`, mega65.vhd `main_ideb_rst`): the IDE board - the drive behind mac_scsi - follows the machine's reset alone,
not the RESET instruction (a real SCSI disk keeps its task file when the CPU resets its I/O chips; a reset landing inside
mac_scsi's six writes would otherwise still wipe it); ide_rst_o keeps resetting mac_io and the RTG as before. tb_fragdisk
runs MegaMac's board (G_RIPPLE_MAP false) and its old "warm-up" - the first command after reset going to the firmware
"as on the board" - is gone from the bench, because that was this bug in miniature; the suite is green (tb_ideng,
tb_sonicflood, tb_fragdisk), the Vivado elaboration clean. eng-wait and fwd-last stay (the record is the instrument that
found this). Build M9-rst-R6 = main + ripple-map + drive-rst + eng-wait + fwd-last + 4031 (the full predictor), fresh: on
the board the record must stay 0000 on the disk's read and the boot go through with the guess on; then main.vhd takes
4031 and the 2026-12-16 "bpT fails" and "eng-wait" entries' open questions close. Rule: a host that is not lide.device must
not drive a board that eats its first write; and "the first command after reset goes to the firmware" was in tb_fragdisk
as a known fact for a month - a bench that encodes an oddity "as on the board" should have been a bug report.

**Correction, minutes later (the parent session's per-slice edge counter of the reset toggle):** ZERO reset episodes in the
scan second (two in an 'r' boot's own second: MAC_HOLD's and the ROM's start-up RESET at $4080009C - so the RESET
instruction does reset the board, once, at the ROM's start), so "a RESET per selection timeout" is withdrawn. The drop is
armed ONCE, by the start-up reset, and eats the FIRST task-file write of the whole boot. The rings show which command that
is: the CD's READ(6)s at the scan all end in CHECK CONDITION (status 02, no data phase - end_noflop2: 23 ring entries a
command), the floppy's too when its medium-changed attention is still pending, so with the floppy absent (noflop) or
refused (bpTd2) the disk's READ(6) is the boot's first ATA command, its device/head write is the one eaten, 0xA0 stays,
the engine forwards, the firmware's DDM comes back, and the ROM's eight partition-map reads behind it ("taken" +8) find no
driver. On the good boots the floppy's READ(6) is served first (its attention cleared by the ROM's TUR + REQUEST SENSE
pair before it): ITS device/head is eaten, that command is forwarded anyway (the one forward per good boot), and the disk's
read is whole. Whether the floppy's medium-changed attention (FLOP_PREP's 0 -> n step, raised from the firmware's main loop
after the release) is already cleared when the ROM's READ(6) arrives is the only thing the CPU's speed moves - that is the
predictor's whole part, and a noflop firmware must fail on sdh as well. ripple-map removes the dropped write for good;
drive-rst stays as the insurance it is. The start-up reset = the ROM's RESET instruction ($4080009C) after the release.

## 2026-12-16 (late night): the second fault is in the driver's code - the island bench of the real boot sequence, and a frame-read bug found on the way

M9-rst-R6 on the board: the eaten first write is gone (no forward at all, the disk's block 0, the map and the driver read by
the engine, the fwd-last record 0000 through the boot) and the boot STILL fails after the ROM's eight reads: the driver
installed (unit 32 -> DCE $E980, dRAMBased, dOpened, refnum -33, dCtlStorage allocated - identical to a good boot's) but
queued no drive (DrvQHdr $308 empty) and left dNeedTime set, with no SCSI command of its own on the bus - 51cf02d's first
observation, isolated: the ROM's scan code runs under the guess, the driver's install/open does not. The ROM's checksum
of the driver ($40807444, the loop before the install) is right on the island with the guess on (bpcksum.s). M9-fwd1983-R6
(sdh's configuration + the record) BOOTS with the identical record `007B 0020 0001 0000 00A0` as its one forward: the
eaten write hits the boot's first ATA command on EVERY boot; which command that is (the floppy's served read on good boots,
the disk's on bad ones) is the floppy's unit-attention timing against the ROM's scan, which the CPU's speed moves.

**The island bench of the real sequence** (`tb_move16 +esp +image=move16_asm/disk_lo.hex +low=move16_asm/rst_low.hex
+hex=move16_asm/bpdrvm.hex`): the 53C96 model serves disk.img's blocks 0..127 (`+image`, esp_model.sv), the RAM is the
stuck rst Mac's first MB (`+low`: the ROM-time heap, unit table, trap table, the installed driver at $C4C0; 1 MB from
~/megamac-builds/bp-boot/rst_low.bin, the parent's ramdump), `+tmo=<ps>` ends a hung run with a flush. `bpdrv.s` zeroes
unit 32, calls the ROM's loader $40807224 (D5 = 0, D3 = $00010000 as its caller $408071F0 passes them: block 0, the map,
the 19-block read, the checksum, _NewPtr,SYS, `jsr (a3)` = the driver's install), then _Open ".ASYC00" (the DRVR header
at +$1E) through the Device Manager = the driver's open; DrvQHdr.qHead decides ($600D / $BAD3). Assembled with
`-DMMUOFF=1` (bpdrvm) = the ROM's boot state, because:

**A bench gap, not an island bug (found and closed the same night):** the first driver runs never reached a SCSI
command, the ROM's trap dispatcher jumped to OS trap 0, an RTE came back at address 0, a "frame PC" read $4080 2326 -
and a five-instruction reproducer (`bpraw.s`: a 2-mod-4 longword store to a line NOT in the cache, two loads, the load
back) returned the line's old memory, guess on and off, MMU on and off. It was the BENCH: a misaligned store that
misses the data cache drains as one misaligned access, the island's SDRAM port takes aligned longs and lines only
(`e_fit`), so it goes the Macintosh-bus way - mac_bus.v's 16-bit RAM port, two sub-cycles into mac_sdram's CPU port -
and tb_move16 had no model of that port: the writes vanished. The same program on tb_dmastress, which models that RAM,
passes every case (`bprawd.s`). tb_move16 now serves RAM and ROM on the 16-bit bus from its memory array like
tb_dmastress does; bpraw, the frame micro-test (`bptrap2.s`, guess on and off) and bpscsi pass on it. The "$4080 2326"
was the ROM's error path re-entering the handler at $40802326 after the RTE to 0; "bpscsi MMUOFF parks at $A0010"
(2026-12-13) was the same gap. Lesson: a bench that reports a stale read must first be asked where a store it dropped
would have gone.

## 2026-12-17: the second fault - the driver's init anatomy, and the bench passes every board ingredient it can model

**Where the hunt stands.** M9-rst-R6 (ripple-map + drive-rst, 12da9c3, the guess on) is board-confirmed for the FIRST
fault: the engine's forward is gone (fwd-last record 0000) and the loader reads the disk's block 0, the map and the
19 driver blocks itself - and the disk is still dropped. M9-fwd1983-R6 boots with the identical record. The board's
state (the parent's reads of the stuck rst Mac, against sdh at the Finder): unit 32 holds a DCE installed AND opened,
dCtlFlags $6F24 (sdh: $4F24), DrvQHdr empty, VCBQHdr untouched, no SCSI command of the driver's own after the install.

**Apple_Driver43 7.3.5 read (`driver43.bin` = disk.img blocks 64..82, capstone; the DRVR header is at +$1E, found by
its name ".ASYC00", flags $6F00, open/prime/ctl/status/close stubs at $A0..$E8 calling into the C code).** The entry at
0 (`bra.w $3D4`) is the INSTALL, called by the ROM's loader as `jsr (a3)` with a0 = the HFS partition-map entry and d5
= the SCSI ID: (1) the twin check - every unit-table entry's dCtlDriver is tested for the signature $41BD30B0 at
header+$1A and `cmp.l -4(a2),d3`; a twin takes over (`jmp $5A(a2)` with a0 = the new copy); (2) the system heap is grown
(`_SetApplBase` SysZone.bkLim+$3000); (3) `_DrvrInstall` at unit 32+ID (or a unit `$4C2` picks under d5 bit 29); (4) the
DCE is filled BY THE DRIVER: dCtlDriver = the header, dCtlFlags = the header's $6F00 (dNeedLock, dNeedTime, the four
enables), dCtlDelay/EMask/Menu, `bset #5` = dOpened set by hand, `bclr #6` dRAMBased - there is NO `_Open`; (5) the init
`$944` with (DCE, d5 bit 30, d5); a nonzero result makes the install return openErr ($E9) with the DCE left in place.
So the bench's explicit `_Open` was always a no-op (dOpened set -> the Device Manager returns the refnum), and
dCtlFlags $6F24 right after the open is NORMAL: dNeedTime comes from the header, a good boot clears it later (accRun).

The init `$944`: dCtlStorage (`_NewPtr` in SysZone; NULL -> returns -1 with the flags still $6F20), the ROM version
byte (ROMBase+8), then `ori.w #4,dCtlFlags` -> $6F24 (so the board's init ran at least to $A06), the API choice -
`GetTrapAddress(A089 _SCSIAtomic)` against `(A89F _Unimplemented)`: EQUAL on this ROM (rst's trap table: both ->
$40809AE6; the Quadra 800 ROM has no SCSI Manager 4.3), so the OLD polled API (`_SCSIDispatch` A815 -> $40807460,
the selector table at SCSIGlobals $C0C -> $7550) - the same SCSI Manager the ROM's loader uses. Then the partition-map
walk ($D5E): block d6 = 1..pmMapBlkCnt via `$1244` (READ(10), one block, into a frame buffer at -$200(a6)); a READ ERROR
SKIPS THE BLOCK SILENTLY (`bne $D5A`; only -4 is tolerated as data); 'PM' checked; the entry type through `$85A` and a
four-way table: the Apple_Driver43 entry records its version (+$88 = $10600 or $10500) in the flag -$2DD(a6), an HFS
entry gets a drive number (8 up, the queue walked from $30A) and is queued at once by `_AddDrive` (`jsr $21FA` at
$D3E), a disk-inserted event posted when arg 2 says so. After the loop ($D66..): NO driver entry seen -> d4 = -2 and
the init walks the drive queue and DEQUEUES every drive of its own refnum (`_Dequeue` A96E, a1 = $308) before
returning -2. That is the board's picture exactly: installed, "opened", no drive. So on the board the init's map reads
either failed (the SCSI Manager returned an error before or at the chip) or returned blocks without 'PM' / without the
driver entry's version - and the loader's reads through the same polled path a moment earlier were right (the ROM's
checksum over the 19 driver blocks matched, or the install would not have run).

**The bench, every ingredient tried, guess on (tb_drv_1.vvp) and off (tb_drv_0.vvp), MMU off = the ROM's boot state,
`rst_low.hex` = the stuck Mac's first MB as RAM, `disk_lo.hex` = the disk's blocks 0..127:** (a) plain: PASS, 12 SCSI
commands; (b) MMU on: PASS; (c) acknowledged level-1 interrupts every 3000 / 20000 bus clocks (`+irq`): PASS;
(d) every READ answered 30000 bus clocks (~1.2 ms, the engine's card read) after its CDB, the host polling meanwhile
(`esp_model.sv +cdelay=`): PASS; (e) three passes in a row (`bpdrv3.s`), the predictor's table warm from pass 2 with
the driver's own branches: PASS, 36 commands, a drive queued each pass - the first version FAILED its pass 2 on BOTH
sides because pass 1's drive sat in the queue and the driver finds its own refnum there and adds none; the program
restores DrvQHdr ($308..$311) between passes now; (f) the chip's interrupt at level 2 as VIA2 delivers it
(`tb_move16 +scsiirq`): the first runs STORMED in the ROM's level-2 handler ($40809BE4 dispatches on VIA2's IFR AND
IER; the bench had the IFR, not the IER - an IER of 0 sent every SCSI interrupt to the "none" vector while the chip's
line stayed up) - the IER ($50F03C00, bit 3 under +scsiirq) is modelled now, both registers decoded on their $200
window as the ROM reads them (`$1A03(a1)`, `$1C13(a1)`); the rerun with late reads and timer interrupts ran past the wall clock (3400 s) without reaching its
+tmo and so without a verdict (vvp's output dies with it: give such a run a shorter +tmo and +prog); a run with progress
lines is pending. (g) The I/O trace of the init's first READ(10) (`+iotrace=6000 +iofrom=8 +ioclk`, guess on vs off):
the ROM's blind loop per 16-byte chunk - `$90`, 13 status polls until $11, the IFR longword ($81 = DRQ), the flags
($10), four `move.l $50F50100` (two sub-cycles 2 clocks apart, 17-24 clocks between longwords: the 2-mod-4 stack takes
two pieces a store), polls until $91, INTSTAT - 160 chunks, 1280 words, the data right; the ONLY difference the guess
makes on the bus is the gap from the flags read to the first pDMA sub-cycle: 12 clocks with the guess on (152 of 160
chunks), 14/15 with it off - the gap `tb_bridge.vhd` sweeps 1..24 against the real mac_io + mac_esp + mac_scsi with 0
bad longwords (rerun with nvc, `work/bridge`). The island's ordering is clean too: a port read waits for the store FIFO
to be empty and no older store in EX/WB (`go_rd` in ap040_pipe_bcu.v), so a pDMA read never passes the `$90` write.
`+esptrace` lists the good sequence's commands: the loader's seven READ(6)s - block 0, blocks 64..82 (the driver, one
command), the map blocks 1,2 then 1,2,3 - then the init's five READ(10)s of blocks 1..5, one each = 12 engine reads
of the disk (a good boot's `taken` = 12 + the floppy's served read; rst's 8 = the loader's 7 + ONE, so the init issued
at most its first map read on the board).

**The speculative-read theory (a load on the guessed-not-taken path popping the FIFO) is excluded on this build:**
EA-fetch's `redir_cls` (ap040_ea_fetch.v ~2543) holds the next instruction's early read - the only read that can leave
before an older instruction finishes, the RDQ second read included - while any conditional Bcc (bnt or not), a DBcc,
RTS/RTD/RTR or a memory-indirect JMP/JSR finishes, and in the redirect's gap clock; the guess changes only the fetch
unit's path. `bpio.s`'s ten windows against the read-sensitive counter register (2026-12-12), rerun on tb_drv_1.vvp:
"SPECREAD: every check passed, the read-sensitive counter reads 12800" = the architectural count, guess on and off.
esp_model pops its FIFO on reads of the FIFO register and the pDMA port and clears its interrupt register on read.

**The board, same night (the parent, Steve's slot):** the records-only ring of a failing rst boot shows the whole scan -
CD READ(6) x2, floppy READ(6) x2, the disk's block 0, the driver (n=19 at 64), the map 1,2 and 1,2,3 - then the init's
READ(10) n=1 lba 1 at ms C5 and NOTHING for 13 s; the earlier dserr ring's tail is 1010 reads of $50F14804 = 0000 at PC
$408BD3B8. That address is NOT SCSI: slice $14000 = the ASC (mac_io.vhd `sel_asc`), +$804 = FIFOIRQ, and the loop is the
ROM's STACKLESS sound player (`move.b $804(a6),d0; btst d3,d0; beq`, returns through `movea.l d5,a6; jmp (a6)`) - the
start-up chime, reached only from the ROM's start ($4080008C: sr $2700, RESET at $4080009C, the early init, ASC MODE=1
at $40845CA2, the player). The reset-edge counter saw NO reset edge in that second (the 'r' boot's own MAC_RESET + the
ROM's RESET give 2), so the Mac JUMPED into the ROM's start-up past the RESET instruction ~80 ms after the init's
READ(10) - a smashed return address, not an exception (SysError's $C30 save area is zero in both dumps, DSErrCode -1).
Three rst boots in a row behaved differently after the install: boot 1 the chime hang, boot 2 and 3 the Start Manager's
normal no-startup-disk loop (the mask loop $408071F0 re-run without pause; the disk's bit in $B2E = $81 makes the loader
skip ID 0, the CD's and the floppy's READ(6)s refused for ever) - a per-boot lottery where the smash lands. The init's
READ(10) reads its block into a 512-byte buffer at -$200(a6) of a `link #$FD12` frame on the 2-mod-4 stack: the buffer
ENDS at the saved a6, two extra longwords reach the return address. The capture that decides: the ESP-page ring with the
pDMA port and its fifo byte (`f50F10000FFFBE000`) frozen by the single-shot watch on the 12th READ(6) CDB write
(`g50F100200808`, y=B: the next scan round's first command right after the init's READ(10)), on sdh and on rst.

**What the bench cannot see, for the board (Steve's slot):** the island's state after a second of ROM boot, the real
bus timing, the other targets' refusals and selection timeouts before the disk's loader (the mask loop $408071F0 runs
the IDs 7 down to 0 - the disk LAST - under the retry loop $408874A2, every 15 ticks until the PRAM's wait time), the
VIA/ADB/SONIC interrupts, and tick-based timeouts (the old API's SCSIComplete polls Ticks; the bench's Ticks never
advance). The instrument: the ring of mac_scsi's command records across the scan second on M9-rst-R6 - whether the
init's READ(10) of block 1 goes out, and with which status; then the SCSI Manager's result in the init's frame.
`main.vhd` stays 1983. The hand-over note (bp-handover.md) carries the same status.

## 2026-12-17 (night): FOUND - the ROM's TC-then-INT poll against a chip that set both in one clock (esp-tcint)

**The board (the parent's rings, Steve's slot):** the ESP-page ring with the pDMA port, frozen by the single-shot watch on
the 12th READ(6) CDB write (the re-scan's first command right after the driver's init), on sdh (guess off, boots) and on
rst (guess on, fails): the init's READ(10) of block 1 has 32 `$90` chunks on both; 31 are identical (4 pDMA longwords
each, fifo bytes 80/64/48/2C, flags $10); the 32ND differs: sdh polled the status 01 x6 then 93 and took the pDMA path
(the four longword reads, then $93/INTSTAT $10, ICCS, status GOOD, MSGACC, then the init's NEXT read, block 2); rst
polled 01 x7 then 93 and read the FIFO REGISTER sixteen times ($50F10020), then INTSTAT, a flush, ICCS... and the next
command was the Start Manager's re-scan: the init had returned. Every register value the ROM read was identical.

**The ROM** (`$408D1F66..$408D205A`, the blind-read chunk loop): after the `$90` the poll turn is THREE separate status
reads - `btst #4,$40(a3); bne pdma` (TC zero -> `$408D1FA2`: the IFR's DRQ, the flags' bit 4, four `move.l (a1),(a2)+`,
wait INT, INTSTAT, bit 5 = disconnected), `btst #7,$40(a3); bne $408D200C` (INT without TC = the transfer ended EARLY:
d0 = flags & $1F, that many `move.b $20(a3),(a2)+`, the pDMA port drained while DRQ, `bsr $40899704`, then `$408D2032`:
the count bookkeeping, d0 = 5 (the phase not data-in) or 2, `jsr $408D1DB0`, a FIFO flush, rts), then the phase / TC-low
test to keep polling. sdh's turn 3 saw $93 at its TC read; rst's turn 3 saw $01 at its TC read and $93 one read later at
its INT read -> the early-end path with its error result. The guess changes the turn's length by a clock or two
(the island's I/O trace: the gap from the flags read to the first pDMA read 12 against 14/15 clocks), so where the flip
lands is deterministic per build - every build with the guess on lost, every one without won.

**The chip** (`mac_esp.vhd`): TC counts the bytes INTO the FIFO, so TC zero sets in the clock the 16th byte of the last
chunk arrives - and in that same clock mac_scsi, out of data, changes the phase to STATUS, and the `phase_i /= phase_q`
branch raised the interrupt at once: $01 -> $93 in ONE clock with 16 bytes still in the FIFO. Every other chunk's
interrupt waits for the FIFO to drain ("the counter is spent and the FIFO drained", a 63-clock grace), so TC is visible
for the whole drain before INT ($11 ... $91) and the ROM's order holds; only a transfer's LAST chunk got INT with TC. A
real 53C96 shows TC zero before the target's phase-change interrupt (the target's own status-phase latency).

**Why the init then stopped:** the blind read returned the error; the driver's `$1244` result is nonzero and not -4 ->
`bne $D5A`: block 1 skipped; pmMapBlkCnt (-$2DA(a6)) is taken from block 1's entry only when block 1 parses, so it stays
at its initial 1 -> the walk ends -> no Apple_Driver43 entry -> the init returns -2 after dequeuing its drives -> the
install returns openErr with the DCE in place: one READ(10), no drive, the flashing '?'. Boot 1's jump into the ROM's
start-up (the chime hang) was a landing of that error path.

**Fix esp-tcint** (`mac_esp.vhd`, `pc_pend`): a phase change during a DMA transfer in with the counter spent and bytes
still in the FIFO does NOT raise the interrupt; it is held and raised (bus service, with the new phase in the status)
when the host has drained the FIFO - $01 -> $11 -> the pDMA reads -> $93, the same order as every other chunk; a short
transfer (TC not zero) still interrupts at once, as the ROM's early-end path expects; the hold is cleared by the reset
and by the target dropping the bus. **Bench `tb_bridge2.vhd`** (nvc, the real mac_io + mac_esp + mac_scsi as tb_bridge
drives them): the ROM's three-read turn with the island's gaps against a block read's 32 chunks, the delay between the
last chunk's `$90` and the first poll read swept 0..47 clocks: on the old mac_esp offset 20 reproduces the board ("INT
seen before TC (status $93) - the ROM takes the early-end path"), on the fixed one 48/48 offsets pass with every word
right; tb_esp, tb_scsi pass; tb_bridge (every gap after the flags read) tested the last chunk for the exact statuses $11 before
and $91 after the reads - with the fix the target's phase change precedes the interrupt ($11 -> $13 -> the drain -> $93),
so it now tests what the ROM tests, TC zero (bit 4) before and INT (bit 7) + INTSTAT $10 after: PASS at every gap. Also tonight: tb_move16's VIA2 IER is the
register the ROM writes (set/clear by bit 7), and the SCSI interrupt variant of the driver sequence passes with it
(the forced enable had the ROM's level-2 handler steal the chip's interrupt status - the polled Manager spun).
esp_model.sv never showed $93 with bytes in the FIFO (its interrupt waits for the drain), which is why every island bench
passed: the predictor was never the fault. Build M9-esp-R6 = main + esp-tcint + 4031 (the guess ON) from M9-rst-R6.

## 2026-12-18: M9-esp-R6 on the board - the driver boots the disk, the hold deadlocks later (esp-tcint2)

**The board (the parent):** with M9-esp-R6 (esp-tcint, the guess ON) the records ring shows the loader's 7 reads, the
init's FIVE READ(10)s of blocks 1..5, then the boot's reads (the HFS boot blocks at 96, the MDB, the catalog, the
System...) - 24 commands - and the HAPPY MAC on the screen: the driver queues its drive and the ROM boots from it; the
predictor's not-taken guess is in the clear for good. Then a hang: after the last READ(10) the ROM's wait-for-INT routine
($40899704) polls the status for ever at $13 = TC zero, phase STATUS, NO INT - esp-tcint's hold waited for a drain the
host did not do in that transfer (SCSIComplete's own wait, a last chunk the host does not read first - whichever it was,
a host that waits for INT before reading cannot be made to drain). **esp-tcint2** (`pc_seen`, `pc_tmo`): the held
interrupt is released by the drain OR the clock after a status-register read that RETURNED with TC set (the ROM needs one
TC-visible read before INT and no more: that read itself cannot be the turn's INT read) OR a bound of 1024 clocks.
tb_bridge2 got the no-drain shape (the host polls TC and waits for INT with the 16 bytes still in the FIFO, then drains):
the interrupt comes with the first wait read, the race sweep stays 48/48, tb_bridge/tb_esp/tb_scsi pass. Build
M9-esp2-R6 = main + esp-tcint2 + 4031, incremental from M9-esp-R6. The parent's ring of the hang (end_esp_hang3,
frozen at the first $13 read): the transfer was the ROM's STREAMED blind read - one DMA command for the block, 33
unrolled `move.l $50F50100,(a2)+` at $408D22FC..233C looping, no polls between the longwords, the FIFO refilled under the
host (fifo bytes 8F 73 77 8B ...), the last read with 4 bytes present -> the FIFO empty -> the status read $13 -> the polls.
**The mechanism (the parent's count from that ring): 254 pDMA sub-cycles = 127 longwords = 508 bytes before the first
status read - the ROM's streamed path pops 127 longwords, WAITS FOR THE END-OF-TRANSFER INTERRUPT with the last longword
still in the FIFO, then takes it (the 53C96 pseudo-DMA idiom; the last two fifo bytes 2B/1D = 4 then 2 bytes present
before their pops, the stream running nearly empty under the wait states).** A real chip interrupts with those 4 bytes in
the FIFO; esp-tcint's drain-only hold forbade exactly that and deadlocked by design. tb_bridge2's streamed case is that
idiom now (127 longwords, the status polled for INT, the last longword, a flush, ICCS): RED on esp-tcint - "no interrupt
with the last longword in the FIFO (status $13)", the board's value - and GREEN on esp-tcint2 (the interrupt after 4
polls, the first TC-visible read releasing it; the last longword right). A first version that popped all 512 before the
status read passed on both chips - a bench of a hang must do what the host did, not what the host could have done. Bench rule learned again: an access with gap 0 behind another
is not seen by mac_io (the select must be low for one edge) - "no acknowledge" with $DEAD data is the bench, not the
chip.

## 2026-12-18 (01:40 UTC): M9-esp2-R6 boots to the Finder with the not-taken guess ON - the predictor hunt is closed on the board

The parent's JTAG boot of M9-esp2-R6 (CPU040_OPTS 4031, synth log BP 1 / BP_NT 1): the shutdown-warning dialog, the
desktop (esp2_boot.png) - the first build with the predictor's not-taken guess on that reaches the Finder, five days
after M9-bp-R6 first dropped the disk at the ROM's scan. What the hunt found, none of it the predictor: the sector
engine's forward to the firmware while the card re-initialises (eng-wait), RIPPLE's dropped first write eating
mac_scsi's device/head write (ripple-map + drive-rst), and the 53C96 model raising TC zero and the phase-change
interrupt in one clock at a transfer's last chunk against a ROM that tests them with two reads (esp-tcint), whose first
fix held the interrupt until a drain the ROM's streamed read never does before the interrupt (esp-tcint2). The guess
only moved the ROM's I/O reads by a clock or two, deterministic per build - which is why the board table read "every
guess-on build fails, every other boots" and why every island bench passed. `main.vhd` takes 4031 at both sites with
this entry; the "bit-11 rule" is gone. **Quake timedemo demo1 with the guess on (the parent's run, the same remote
method): 968 frames, 124.19 ms a frame, 8.1 fps - against sdh's 129.87 ms / 7.7 fps (the same CPU with the table in and
the guess off) -4.4 % a frame, bp.s's promise of 4-5 % to the decimal.** **Speedometer with the guess on, sdh (the guess off) in brackets:
CPU 2.510 (2.405) = +4.4 %, Graphics 0.852 (0.818), PR 1.725 (1.672); KWhet 10.446 (10.282), Dhrystone 2.219 (2.130),
Towers 2.098 (2.181), Quick Sort 2.252 (2.166), Bubble 1.849 (1.850), Queens 2.015 (1.713), Puzzle 2.451 (2.382),
Permutations 1.976 (1.833), Int Matrix 3.201 (3.157), Sieve 2.458 (2.401), integer average 3.096 (3.009) = +2.9 %;
colour 0.876/0.745/1.074/1.811/2.067, average 1.315 (1.254) = +5 % (the ROM's drawing loops); FPU KWhet 1.349 (1.314),
Matrix 1.208 (1.194), FFT 1.012 (1.016), average 1.190 (1.175).** The rows: Queens +18 % (the backtracking search's
forward branches, rarely taken), Permutations +8 %, Dhrystone and Quick Sort +4 %, Puzzle +3 %, Sieve +2.4 % (bp.s's
promise for that row); the one loss Towers -4 % (recursion whose branches the always-taken guess got right), Bubble flat.
With Quake's -4.4 % a frame the predictor earns its keep everywhere but Towers. Lessons of the five days, for the next hunt: a deterministic per-build failure under a
CPU-timing change is an I/O-side race until proven otherwise; the board's ring with the right filter and the single-shot
watch beat every bench variant; a bench of a hang must do what the host did; and a side session that reads RTL and
builds while the parent drives the board, with the hand-over note between them, is the division that worked.
### 2026-12-12 (evening): fp-post - the FMOVE OUT exception is post-instruction, format $3 (Infini-D's type 1)

**Why.** Infini-D 3.5 died with "unknown has unexpectedly quit, type 1" on M9-lat2-R6, extensions on and
off (`~/megamac-builds/infinid/`: README.txt, the frozen trace ring, the stack dump). The stack held two
frames: the island's at $039D9BCE - SR 2004, PC 03930BAE, format/vector $00D0 = FORMAT $0, vector 52
OPERR - and above it an access-error frame at $039D9AC2 for a byte write to $40060000 from PC $4088D24C,
which is the ROM's FP support package copying a default result to the EA it had read from the frame below
at +8: on a FORMAT $3 frame that word is the destination's effective address, on the format $0 frame the
island had pushed it was stack garbage. The Quadra 800 ROM installs the FPSP's handlers ($4088D200:
$2C -> $4088D9FE, $C0 BSUN $4088D252, $CC UNFL $4088D856, $D0 OPERR $4088D28C, $D4 OVFL $4088D544,
$D8 SNAN $4088D68E, $DC $4088DAB0; readable with capstone at file offset = address - $40800000), and
`fp_st`'s own comment in `ap040_ea_fetch.v` recorded the gap since M10.3: "A STORE with an enabled
exception is the reference's other three arms -- format $3, the operand's EA, and the destination written
first or not depending on the class -- and is NOT built here".

**What the 68040 does (M68040UM 9.7, the FPSP's x_operr/x_snan/x_ovfl/x_unfl - NetBSD's
`sys/arch/m68k/fpsp/*.sa` are the Motorola sources - and the ROM's handler, disassembled).** An FMOVE
FPn,<ea> (opclass 011) whose conversion raises an exception that FPCR enables is reported AFTER the
instruction: the format $3 frame = SR, the NEXT instruction's PC, $3xxx, the destination's effective
address (0 for a Dn destination: x_snan's move_out tests "<ea> is 0 -> destination is a data register",
and then writes the saved register instead), FPIAR = the FMOVE itself (the FPSP reads the opcode word there
to tell a Dn destination: `movea.l FPIAR,a0; move.w (a0),d0; bftst d0{26:3}`), and the FPU's state frame
is the $4130 E1 frame with the T bit set (opclass 011; x_operr's first test is `btst #TFLAG,T_BYTE(a6)`),
CMDREG1B = the store's command word (its destination format in bits 12:10, which the FPSP extracts with
`bfextu CMDREG1B{3:3}`: 0 long, 4 word, 6 byte), the register stored in ETEMP and FPTEMP with its tag.
Whether the destination holds anything when the handler runs depends on the class:

| exception | destination | written by the hardware before the trap? | the FPSP then |
|---|---|---|---|
| OPERR (integer overflow, a NaN or infinity to b/w/l) | b/w/l | **no** | stores the default to the EA: $7FFFFFFF for a positive source, $80000000 negative, the top bytes for .W/.B (`store_max`); the exact value for the "-2^n signalled by mistake" cases; a Dn through `reg_dest`; then the user's handler |
| SNAN | b/w/l | **no** | stores ETEMP_HI with bit 30 set (`sto_long`), the top bytes for .W/.B; then the user's handler |
| SNAN | s/d/x | yes, the quieted NaN | leaves it (`move_out`: "not byte, word or long: rts") |
| OVFL | s/d | yes (RN: infinity; RZ: the largest magnitude; RM/RP by the sign) | `ovf_adj` re-stores the 68881-compatible value, then the user's handler |
| UNFL | s/d | yes (the denormal or zero) | `unf_res` denormalizes and re-stores, then the user's handler |
| INEX2 | b/w/l/s/d | yes, the rounded result | (no FPSP handler: INEX goes straight to the user's vector) |

In every class the (An)+ / -(An) update stands: the instruction completed, only the data write was
suppressed (the FPSP's x_operr/x_snan do no address-register update; x_store's `inc_areg`/`dec_areg`
belong to the UNIMPLEMENTED-instruction emulation, where the hardware did nothing). With the exception
DISABLED the 68040 traps to the FPSP anyway for the integer OPERR/SNAN and the s/d OVFL/UNFL cases (the
"nonmaskable" set: the FPSP checks the enable bit and, finding it clear, just fixes the destination and
RTEs); the island's unit stores those same defaults itself and reports nothing (`ap040_fpu.v` F_STDONE,
unchanged: `fpout_isl.s` case 15 checks $7FFFFFFF/$80/$7F800000/$60000000/2 with FPCR 0). lib/AP68040's
`ap040_core.v` S_FPU_GO/S_FPU_WR have the same three arms (the integer SNAN/OPERR set suppressed, EA 0 for
Dn, written-then-trap for the rest).

**What the island did.** A store waits for the unit's `done` (`fp_need_res`); the unit raised `done` and
`exc_req` in the same clock (F_STDONE), EA-fetch latched `fp_ae` and `fp_st`'s only arithmetic arm was
`live && aexc && !mem_dst && !st_dst`, so a memory destination's store completed with the default and the
trap was DROPPED - and a Dn destination's store dispatched in the `done` clock itself, where the "exception
in the very clock of the release" term of the pend site (`fp_exc_req && st.disp && st.fin`) caught it: a
format $0 frame in front of the NEXT FP instruction (a pre-instruction exception, that instruction's PC),
with the unit's pend frame (E1 only, no T, a stale shadow). Neither is what Infini-D's frame showed: a
format $0 OPERR whose state frame the ROM took as a byte FMOVE OUT's (T set, CMDREG1B byte) - that
combination comes from no pend-arm frame (E1 only); the T bit is on an unsupported-datatype capture
(an FMOVE OUT of a denormalized/unnormalized register, vector 55) and on any FRESTOREd frame, so a second
path may exist: the ROM's unsupported-datatype emulation of such a store, its FRESTORE of a frame with E1
and T set re-arming the exception here (`fp_rarm`) as a format $0 frame at the next FP instruction.
Open until Infini-D runs on the new build; if it still dies, the code at $03930BAE (ramdump) decides.

**The fix (fp-post).** `ap040_fpu.v`: the store's accept (opclass 011, `fst <= F_SRC`, `r_op <= 7F`)
captures the shadow (`sh_cmd` = the command word, `sh_src` = the register stored, `sh_stag`); F_STDONE,
finding an enabled exception, prepares the state frame from it in the same clock as `exc_req`: cmd1/cmd3,
stag = dtag = the tag, flags `{E1,E3,T}` = 101, ETEMP = FPTEMP = the source, grs 7/1 and wbte15 for SNAN as
the pend frame has them, busy 0 (the 52-byte $4130 frame - the ROM's offsets `-$db(a6)` T_BYTE, `-$e4`
CMDREG1B, `-$e8` STAG, `-$d8/-$d4/-$d0` FPTEMP are that frame's), `fstate_e1`/`fstate_unimp` set so the
handler's FSAVE extracts it and a FRESTORE with E1 cleared re-arms nothing. `ap040_ea_fetch.v`: `fp_xnw`
= "the destination is NOT written" (opclass 011, an integer format in ext[12:10], the vector 52 or 54),
`fp_xea` = the destination's EA or 0 for Dn, both into `fp_st`, whose store arms now read: in FS_WR the
beats go out as ever and the trailing update micro-op carries `exc_go` with format $3 / the next PC / the
EA instead of `fin` (OVFL/UNFL/INEX/SNAN-to-real written first); with `fp_xnw` the P_FPU state machine never
enters FS_WR and `fp_st` dispatches the update micro-op alone (dsel 6, the unimp arm's) with the trap; a Dn
destination dispatches its register-write micro-op with the trap (written) or the update micro-op (not
written), EA 0. The pend site gets `!fp_need_res`: a store's exception is never a released one's. The
register-destination arithmetic arm (format $0 post-instruction, `!st_dst`) and the pend arm are
unchanged. No new state, no term in the dispatch chain's head (the arms sit where the store's dispatch was).

**The bench (red first).** `CORE/sim/mac/funimp_asm/fpout_isl.s` under tb_funimp_isl.sv's machine
(`run_fpout_isl.sh`; `L1KB=16`, `OLD=<commit>` for a before/after, stacks 2 and 4 mod 4, seeds + noirq):
20 cases - FMOVE.L/W/B of 2^40 and -2^40 with OPERR enabled to (a0), (a0)+, -(a1), 2(a1) at 2 mod 4 and
to D1 (byte and long); an SNaN to a longword and to a single; 2^200 to a single with OVFL, 2^-200 with UNFL,
1.5 to a longword and pi to a double with INEX2, INEX2 into D1; (An)+ with a written destination; every
class disabled; the store right behind a released FADD; two exception stores back to back; an eight-turn
loop under the interrupt storm (the interrupt handler FSAVE/FRESTOREs the exception frame mid-way:
`irq_unimp` ~60 of ~115); OPERR + INEX2 both enabled. The handler is the FPSP's shape (FSAVE, the format
word, the EA from the frame, T and E1 in the state frame, CMDREG1B{3:3}, FPTEMP's sign, ETEMP_HI, the
default into the EA or the saved D1, E1 cleared, FRESTORE, RTE) and the program checks the memory, D1,
An, the handler count, the vector/format word, the EA field, what the hardware left at the EA (the marker
= not written; the default = written first), the FPSR, and at the end that every frame had format 3, the
next PC, the FMOVE's FPIAR and T + E1. **Before (28e2937): case 0 fails at once - handler count 0, no
exception line, the store completed silently. After: PASS on all six configurations, 28 handler entries,
20 defaults written, 0 bad frames**, every EXC line `fmt=3` with the destination's EA (0 for D1).

**The battery at 16 KB:** all green - `run_fpout_isl.sh` 6/6 (stacks 2 and 4 mod 4, seeds 1 2, noirq), `run_funimp_isl.sh` 16/16, `run_rand_isl.sh` 4 seeds (the checksums agree across the interrupt seeds), `run_dmastress.sh` 6/6, misalign + misalign_nc, `run_pfstress.sh` 6/6 (max coherency wait 4391/4397 = lat2's 4388/4392), `run_fdiv_irq.sh` 3/3, the upstream suite 86/86, `run.sh` (every nvc and island bench), `run_stale.sh` p1..p5 x {l1k16, board14} + race, fwd.s. `elab_check.tcl` OK (a fresh worktree needs the firmware generated first - `cd m2m-rom && ./make_rom.sh` inside the container - and main's uncommitted CORE-R6.xpr, which carries mac_romload.vhd).

**Build M9-fpout-R6.** The first attempt (`NO_REF_SYNTH=1 REF=M9-lat2-R6`, an incremental implementation from lat2's routed checkpoint) stuck in the router the way romrc's first build did - the global iteration at 2 node overlaps for twenty rounds, a restart, stuck at 2 again, over two hours - and Steve had it killed; the second, a FRESH placement with no reference at all (`NO_REF_SYNTH=1 VIVADO_VER=2022.2 CORE/docker-build.sh R6`): closed in ~55 min at **WNS +0.026** (cpu_clk; WHS +0.050, the HyperRAM read-capture hold 0.248), **86,994 LUTs** (lat2 86,376: +618 for the frame preparation and the two arms), **186 BRAM tiles** (unchanged), the Synth 8-4767 set = lat2's four (fifo_reg x2, q_mem_reg, tags_reg). The margin is thin - a re-roll before the next island change, as fphand needed.
Saved in `~/megamac-builds/M9-fpout-R6` (CORE/ with routed.dcp, the .bit, the firmware images, fw/).
**NOT on the board.** For the board: Infini-D 3.5 (the type 1 at its float-to-byte conversion), then
Speedometer's FPU rows and the FPU Test app (`CORE/fputest`) as the regression.

### 2026-12-13: fp-post, round 2 - the arithmetic exception's state frame (Infini-D's type 1, found)

**Why.** M9-fpout-R6 boots and Infini-D 3.5 quits with the same type 1. Steve's second dump
(`~/megamac-builds/infinid/`: infinid_stk2.bin, code2.bin) has the instruction stream at $03930B98:
`fmove.l d7,fp0; fmove.s fp0,-$9c(a6); fmove.s -$9c(a6),fp0; fdiv.s -$6c(a6),fp0; fintrz fp0; fmove.l fp0,d7`.
The OPERR frame (format $0, PC $03930BAE = the fintrz, FPIAR $03930BA8 = the fdiv, FPCR $2000 = OPERR
enabled, FPSR $04132090) is the fdiv's 0/0 taken in front of the next FP instruction - correct so far. The
ROM's x_operr then does `link a6,#-$C0; fsave -(a7)` and the island's FSAVE returned **$41000000, the IDLE
frame** (4 bytes); a 68040 returns the E1 frame with CMDREG1B, ETEMP/FPTEMP and the tags. The FPSP reads
T_BYTE/CMDREG1B/ETEMP at the frame's offsets below a6, which over an IDLE frame are stack words: it took
the FMOVE-OUT branch, read the EA from the format $0 frame's +8 and wrote the default byte there. Round 1's
caveat (the pend arm's frame has no T bit, so the observed T came from somewhere else) was right: it came
from the stack.

**The cause.** `fp_st` has two arms for an arithmetic exception: a RELEASED operation's (`fp_bg`, the pend
site: `fp_pend` + `fp_pcap`, the unit prepares the frame from its shadow, the next FP instruction takes it
pre-instruction with its own PC) and a LIVE instruction's (`live && aexc && !mem_dst && !st_dst`: format $0
with the next PC, lib/AP68040's `fpu_exc_req && !fp_st` arm). A special-operand FDIV/FMUL/FADD (0/0,
inf/inf, an SNaN) answers in a few clocks, before the instruction is released, so it goes through the live
arm - which never pulsed `pend_capture`: no frame, FSAVE says IDLE. `fparith_isl.s` case 0 (Infini-D's
sequence with FABS for the FINTRZ, which a 68040 has no hardware for either - an F-line trap to the FPSP
after the OPERR) reproduced it: `EXC vec=52 fmt=0 ... st_unimp=0`, `FSAVE ... IDLE $4100`.

**Three fixes** (`ap040_ea_fetch.v`, `ap040_fpu.v`):
1. **The live arm's frame:** `fp_pcap` pulses for `fp_live && fp_exc_req && !fp_need_res` too (a store's
   exception has its own frame from F_STDONE, round 1). The unit's pcap prepares the $4130 E1 frame
   (OPERR/SNAN/DZ) or the $4160 BUSY frame (OVFL/UNFL/INEX, E3 set) from the shadow F_EXEC/F_BIN captured.
2. **The register source's tag:** `r_stag` was set only on the memory-source path (F_SRC's converters), so
   a register source's frame carried the PREVIOUS operand's tag - an SNaN source showed as ZERO (x_operr's
   `operr_nan` test would have gone wrong); the accept of an opclass 000 instruction now sets it from
   `frame_tag_x(fr_e[src_r], fr_m[src_r])`.
3. **A round-1 bug:** the `!fp_need_res` I had put on the whole pend site read the instruction IN EA-FETCH's
   store flag, which for a released op's exception is the NEXT instruction's: a released FDIV's INEX in
   front of an `fmove.l fp2,d1` was dropped, `fp_bg` never cleared and the FMOVE waited at P_START for ever
   (case 5 hung; the trace: bg=1 after the unit went idle). The guard now sits on the release-clock term
   only, where it belongs (a store is never released). M9-fpout-R6 carries that bug: any released arithmetic
   exception followed by an FMOVE OUT hangs there - another reason it must not stay the REF.

**Known divergence, left as is:** the live arm reports the exception with the NEXT instruction's PC at once;
a 68040 waits for the next FP instruction and stacks that one's PC (cases 1 and 8 have integer code between
the fdiv and the FMOVE: the frame's PC is the integer instruction). The frame, FPIAR and the FPSP's work are
the same; the bench accepts both PCs. Making the live arm pend instead (release + `fp_pend`) would be the
faithful form - a later round, with the funimp/rand benches as the net.

**The bench.** `funimp_asm/fparith_isl.s` (`PROG=fparith_isl run_fpout_isl.sh`), 10 cases: Infini-D's
sequence (fdiv.s <mem> 0/0, FABS, fmove.l FPn,Dn: fp0 stays 0.0 - an enabled exception writes no register -
so the FMOVE stores 0 without a trap), inf/inf in front of an `fmove.l fp1,d1` (which then takes the FMOVE
OUT's own format $3 OPERR: d1 = $7FFFFFFF by store_max), an SNaN source (SNAN) in front of an extended
store, OVFL/UNFL (BUSY frames) in front of a register move and a Dn store, INEX2 on a long FDIV in front of
an inexact `fmove.l fp2,d1` (both traps), DZ, a Dn source, ~200 integer instructions and the interrupt storm
between the fault and the next FP instruction, two faults in a row. The handler (the FPSP's shape plus the
user handler's duty) FSAVEs, logs, checks the format, the stacked PC, FPIAR, the state frame's kind (the
size byte; the FPSP's fields counted from the frame's END: flags -28, CMDREG1B -36, STAG -40, FPTEMP -24,
ETEMP_HI -8), E1 or E3 set and T clear (T set for the format $3 follow-ups), CMDREG1B = the faulting
instruction's command word (the unit writes opclass 010 for a register source too - the pend recipe's
convention), then clears E1/E3, FRESTOREs, RTEs; the program checks the destination registers afterwards
(unwritten), the follow-up stores, and that every frame passed. **Before (9677bd0): case 0 fails at once, the
IDLE frame. After: PASS, 14 handler entries, 0 bad frames, on all six configurations.** `fpout_isl.s`
(round 1) still 6/6.

**The battery at 16 KB:** all green - fparith 6/6 and fpout 6/6, funimp 16/16, rand 4 seeds, dmastress 6/6, misalign + misalign_nc, pfstress 6/6, fdiv_irq 3/3, run.sh, stale p1..p5 x {l1k16, board14} + race, fwd.s, elab_check OK; the upstream suite 86/86 AFTER re-pinning two of its programs: `fpureal_frames.s` (cases 35/36 - a DZ and an OPERR 'taken at once' - pinned the IDLE frame the handler's FSAVE used to get, now the E1 frame; cases 29/37/43 pinned the stale STAG) and `fpureal_frames2.s` (the FSADD's STAG pinned as the previous immediate's ZERO; the source is pi, a normal). Upstream's .exp files 'pin every longword as the unit produced them before', so the fork carries the corrected copies in `CORE/sim/mac/upstream_exp/` and `run_upstream.sh` prefers them (18 longwords re-pinned, every one of them one of these two changes; `#` comments).

**Build M9-fpout2-R6** (fresh placement, no reference: `NO_REF_SYNTH=1 VIVADO_VER=2022.2
CORE/docker-build.sh R6`): the first pass met setup (WNS +0.199) but not the HyperRAM read-capture hold gate (0.031 < 0.05), re-roll 1 (phys_opt AggressiveExplore) and 2 (ExtraPostPlacementOpt + route Explore) stayed there, re-roll 3 (place ExtraTimingOpt, route Explore) closed: **WNS +0.211, WHS +0.039, hr_rwds hold 0.237**; 86,267 LUTs after the first placement (fpout 86,994 - placement variance), 186 BRAM, the Synth 8-4767 set = lat2's four. The re-roll's checkpoint is the saved routed.dcp. Saved in `~/megamac-builds/M9-fpout2-R6` with its fw/ set.
**On the board 2026-12-15 (cold load 11:23, the Finder; through the remote control the sample scene "Ball and
Glass" opened in Infini-D 3.5, the camera view switched to Best, the render ran to completion at 11:31): NO type 1,
no dialog - the exact scene and quality that crashed on lat2 and on M9-fpout-R6. Round 2 is board-confirmed;
M9-fpout2-R6 at +0.211 = the candidate REF once the branch is merged (Steve's call).** Still to run there:
Speedometer's FPU rows and `CORE/fputest`.

### 2026-12-16 (morning): the FPU branch merged, M9-fpu-R6 board-confirmed

On Steve's word the FPU branch `claude/fp-post-64b309` (9677bd0, 11a3e7e, d9e7167: the FMOVE OUT post-instruction
frame and the arithmetic exception's busy frame, Infini-D 3.5's type 1) was merged into main as c3ce00f: the code
merged cleanly (`ap040_ea_fetch.v`, `ap040_fpu.v`, `run_upstream.sh`, `fparith_isl.s`), the two documentation conflicts
were both sides appending at the same place and keep both. Checks on the merged RTL before Vivado: `elab_check.tcl` 0
errors; `run_fpout_isl.sh` and `PROG=fparith_isl run_fpout_isl.sh` PASS in all four configurations (no bad frames);
`run_bp.sh` reproduces the predictor's window table (its end-of-run data FAIL on destination longword 1024 is bp.s's own
tail - the program stores its indirect-call target at $21000 inside the checked block - present on every tree).
Build M9-fpu-R6 = main c3ce00f at 4031, incremental from M9-esp2-R6 (NO_REF_SYNTH): WNS +0.111, WHS +0.015, 87,088
LUTs, 187 BRAM; saved with fw/ and the runs directory. **On the board (10:35-10:40, by remote control): boots to the
Finder with the predictor on; Infini-D's "Ball and Glass" (Sample Scenes) renders at Best in the Camera view with no
type 1.** The REF for the next build.

**The unstuff on 0.4-pre1 (Steve, 2026-12-16 evening): about 4:40**, against 4:49 on M9-lat2-R6 and 4:54 on l1k16 - the
predictor's not-taken guess on StuffIt's C++ decoder, ~3 %, in line with the Speedometer integer rows.
**Quake on 0.4-pre1 (Steve, the same evening): 8.7 fps with the desktop at 640x480** (~115 ms a frame; my remote runs
sat at 8.1 fps = 124 ms on esp2 with a larger desktop). The desktop size is the likely source of the ~9 % between
Steve's runs and the remote ones all week: a bigger desktop means more scaler reads from the HyperRAM, which Quake's
frame writes and the blitter share - measure at one desktop size from now on.
**Correction, same evening: 8.8 fps at an 800x600 desktop** - so the desktop size is NOT the difference (if anything the
larger desktop is a hair faster, noise). The ~9 % between Steve's runs and the remote ones stays open; what differs is the
load path (his .cor/flash and a power-on card in native mode vs a JTAG load with the tray card left in SPI mode, the
serial link open, MEGA65 Studio attached for captures) - to be measured one factor at a time when it matters.
**Speedometer on 0.4-pre1 (Steve, the same evening, against the Quadra 840AV record):** CPU 2.57 (840AV 1.58), Graf 0.86 (0.81),
Disk 3.33 (1.69), Math 30.41 (24.03), PR 1.76 (1.34); KWhet 10.43, Dhry 2.22, Towers 2.40, Quicksort 2.28, Bubble 1.97, Queens
2.00, Puzzle 2.47, Permute 2.09, Int Matrix 3.19, Sieve 2.48, integer average 3.15 (840AV 2.26 - every row above it); FPU FFT
1.03, KWhet 1.35, Matrix 1.20, average 1.19 (1.18); B&W 0.87, 2-bit 0.74, 4-bit 1.07, 8-bit 1.81, 16-bit 2.06, colour average
1.31 (1.47: the 840AV's 1/2-bit rows are the ROM's drawing against the VRAM, still the half). The remote run of the same core
(esp2) had CPU 2.51, integer 3.10, Towers 2.10, Bubble 1.85, Permute 1.98 - the stack rows read higher by hand, the rest within
2 %; Towers' "loss" to the guess was the remote run's, not the core's.

### 2026-12-16 (evening): the SD Card Tool gets a Cancel

Steve copied a 571 MB `.sit` with the SD Card Tool and could not stop it (the copy loop ran without the event
loop; Force Quit was the way out). `CORE/sdtool/sdtool.c`: `WriteFork` calls `CheckCancel` before every 4 KB chunk,
which drains the queued mouse-down, key and update events - the new `Cancel` button (shown in "Copy to Mac..."'s
place while a copy runs, `BeginCopy`/`EndCopy`), Esc or Cmd-period cancel, an update redraws the window, everything
else is dropped. A cancel returns `userCanceledErr`, `CopyToSpec` closes the firmware's file handle (`A_END`), deletes
the partial Mac file and says "Copy cancelled."; a multi-file copy reports how many files it got through. The status
line shows the KB done of the file's total (`CopyStatus`, `copyTotal` = data + resource fork). Built with Retro68, the
tools ISO rebuilt and copied into the 0.4-pre1 package. **Board-confirmed by Steve the same evening: "cancel in the new app
works".** The Read Me says that a copy goes
through the firmware 4 KB at a time and is slow (no speed was ever measured; the 571 MB copy ran for an hour).

**Duke Nukem 3D (Steve, 19:05):** runs and plays fluidly at 640x480, medium detail, shadows on, the game's own
"Switch Monitor to 640x480" switching the display mode (the DAFB mode change from an application, the Monitors path);
its fps counter shows nonsense (the counter, not the game - unexamined; Quake's timing through _Microseconds is right).
DoomLegacy earlier the same evening: error -192 at launch = a PowerPC-only build (a missing resource), not the core.
**Doom and Space Junkie (Steve, 19:20): both run fine.** MacIRC 68k connects as far as the IRC network's proxy scan (the
network's own check of the connecting client, not the core).

### 2026-12-16 (night): The 7th Guest's "disk error" = READ TOC format 2 (the raw TOC) - the CD driver sized its drive from our stack

Steve: the 7th Guest installer "A disk error has occurred and installation cannot continue", and the Finder's
copy of AT.GJD (45 MB, the first of the game's data files) "couldn't be read, because a disk error occurred".
The hunt, in order: (1) the firmware's masked single-shot watch on a REQUEST SENSE to the disk or the CD
(`GC0030000F8FF0000`: the SCSI-log record's address = $C + target + block-size shift, opcode $03; the floppy's
own sense every 229 ms masked out by bit 27) never fired through either failure: no SCSI command was refused.
(2) The image on the PC is sound (hfsutils reads every file; AT.GJD is ONE extent of 4412 allocation blocks of
10,240 bytes). (3) The SCSI log (`e` + the filter `fFE000000FF000000`, which keeps only the DMA-style records;
the ring then spans ~60 s of an idle Finder) at the Finder's failure: the Finder reads the file in 128-block
READ(10)s and writes 512-sector chunks to the disk, all fine, then a 17-block read at block 953 and NOTHING
after it - no retry, no sense, the floppy's poll 49 ms later. (4) `CORE/cdtest` (a Retro68 app, three rounds):
every raw READ(10) through the SCSI Manager is right, the 17-block one in every buffer alignment and TIB shape
included; the File Manager's first 1.5 MB request of AT.GJD succeeds, the second fails with -36 after exactly
35,328 bytes landed (512 from the driver's cached block + 17 blocks), and NOTHING at or beyond file offset
1,608,192 = volume block 970 (2048-byte) can be read, not one block; the drive queue says why: the CD driver
(Apple CD-ROM 5.1.7, drive 4, refnum -36) registered its drive with **dQDrvSz 3880** = 970 blocks of 2048 =
1,986,560 bytes, while READ CAPACITY answers 325,113 as the last LBA; the driver refuses anything beyond its
drive size. (5) The driver's code, read out of the running Mac (the unit table at $11C, unit 34 of that table
-> DCE $89D0 -> dCtlDriver $1A8026; the extension file on disk is packed, `uncompress_world`), disassembled
with capstone: the drive size comes from the TOC, not from READ CAPACITY (that path exists for drives without a
capability bit): READ TOC format 1 (the session info, 12 bytes: first/last session), then per session READ TOC
with MSF set, 48 bytes, cdb[9] = $80 = FORMAT 2 (the raw TOC: a 4-byte header + 11-byte descriptors session,
ADR/control, TNO, POINT, min, sec, frame, zero, PMIN, PSEC, PFRAME, for POINT A0 = the first track, A1 = the
last, A2 = the lead-out, then the tracks), and the lead-out MSF is read from bytes 34..36 of that answer and
converted from BCD (`$1A9CDC`: (M*60+S)*75+F, the track's start 00:02:00 = 150 subtracted, times 4 for
512-byte blocks). `mac_scsi.vhd` answered every non-session format with the 20-byte plain TOC, so bytes 20..47
of the driver's buffer stayed what its stack held - 970 by accident, the same on every boot.
**Fix:** READ TOC format 2 (cdb[2] low nibble 2, or cdb[9] bits 7:6 = 10) answers the 48-byte raw TOC - A0
(first track 1, disc type 0), A1 (last track 1), A2 (the lead-out), track 1 at 00:02:00 - with the MSF in BCD as
the Apple/Sony drives give it (the driver's converter is BCD; QEMU's `cdrom_read_toc_raw` gives binary, which
this driver would read as a smaller disc); the lead-out's M:S:F are computed by a small subtract-and-count
process whenever the CD's size changes (`p_leadout`, BCD counters, ~210 clocks at most, clamped at 99:59:74).
Bench: tb_scsi's two new READ TOC cases (format 1, format 2 with the lead-out 00:29:23 of its 4 MB disc).
Build M9-toc-R6 incremental from M9-pre1-R6 (+0.191, 87.4k LUTs). **Board-confirmed 22:30 = the REF:** CD Test 3's
drive 4 line reads 1,300,456 blocks (dQDrvSz 55272, dQDrvSz2 19), all 16 File Manager cases succeed, the whole
45 MB file reads in 12.2 s (3.7 MB/s through the File Manager, 256 KB requests). **The 7th Guest installs and
runs on M9-toc-R6 (Steve, 22:40: the Ouija-board "Choose a Game Option" screen, the game's movies playing from
the CD image).** The units: 3880 x 512 = 1,986,560 = 970 x 2048 (Steve caught the
15,520 of an earlier note - that was 3880 x 4, the wrong way round).

### 2026-12-17 (night): the floppy boots - A/UX's kernel runs and panics

**The bootable floppy target (firmware only, commits 10019dc + 7fc4ee9, patched into M9-toc-R6):** the floppy's 128
virtual blocks carry a synthetic driver descriptor, a three-entry partition map and the Disk: image's own
Apple_Driver43 (the 2026-11-07 code brought back from aac8054 into bank 3, for BOOTING; the driver looked up at the
first virtual block after a Disk: mount, FLP_DRVOK; a driverless disk leaves zeros). First board run: the "?" on
EVERY target - the ROM spinning on the 53C96's status register in the command phase, 82 ms timeouts: the far-call
stub sat inline in the ROM's `_AS_RDSEC`, and `FAR_CALL` returns by popping the stack, which for a stub reached by
a branch is `ATA_STEP`'s return - the sector server left without `ATA_COMMIT`, the board stayed busy, every SCSI
command after it stalled. As a stub subroutine (`AS_RDSEC_B3`) it works: **the ROM loaded the driver for ID 1 and
mounted the floppy at boot through it** ("Installation Boot Disk" on the 7.6.1 desktop, the Finder rebuilding its
desktop file: the ROM's driver, no extension). The ROM still booted the hard disk: the PRAM startup device comes
first, the scan order only after it fails. **Startup Disk set to the floppy + a restart booted the floppy's System
7.0.1 + Enabler 040, A/UX Startup launched ("Welcome to The Apple Workgroup Server 95 - Launching..."), the A/UX
3.0.1 kernel ran on the island and panicked:** `Kernel bus error vaddr = 0x22902F59 physaddr = 0xFFFFFFFF ireg = 0x0
fcode = 0x5 pc = 0x1001D36A sr = 0x2700 up->u_procp = 0x0 pid = 7012 exec = ''`, `panic: kernel memory management
error` - a supervisor data access at an odd address with no translation, in early kernel init (no process yet).
Next: the kernel from the CD's root slice, the code at 0x1001D36A (what it probes: RAM sizing by bus error, a TTR
I/O window, the page-table layout the ROM never uses). Lessons of the evening: the Finder's restart EJECTS an
extension-mounted floppy (the START STOP in the log), so "mount, then restart" never shows the ROM a floppy - a
ROM-mounted one survives; the firmware's `r` clears the ring and the `e` flag (re-arm after it); the start-up
mounts are FIXED names (/megamac/disk.img, cd.iso, floppy.img) - Steve: "it should not be fixed file names" =
remember the last mounts in the settings file (cfg-strings), with the boot order, for 0.5. The A/UX install CD
(`.toast`, an Apple_Driver + "A/UX CDInstall" with a System Folder) is ROM-bootable as is, untried.

### 2026-12-17 (02:00): the mounts are remembered

Steve: "it should not be fixed file names" - the start-up mounts were `/megamac/disk.img`, `cd.iso`, `floppy.img`
whatever had been chosen (the chosen image was gone after every power cycle or JTAG load). Now (commit 6a8e9d0,
firmware only): a mount from the menu or the remote control writes the image's path into the settings file's text
(M2M-UPSTREAM cfg-strings: `disk=/megamac/disk aux.img`, `cd=..`, `floppy=..`), an eject (<No disk>, 'n') writes `-`;
`B3_PREP_START` mounts what the keys say (`MNT_START`: a path, nothing for `-`, the fixed name without the key). The
path of a browsed file comes from its handle (`MNT_PATHOF` = Megamiga's `_PR_PATHOF` without the card prefix: the
file's entry in its directory, then upwards through `..`); `PREP_LOAD_IMAGE`'s body moved to bank 3 (`B3_PLI`, a
4-word stub in the ROM: 32668 words, 100 free). The text is written when the menu closes (ROSM_SAVE), so a mount
followed at once by a power cycle is not remembered. **Board-confirmed 02:00: the Disk: line comes back with
`disk aux.img` after a long press of the reset button (the core's firmware restart), which it never did before.**
Limits: start-up paths of at most 63 characters (SER_NAMES), the home card only.

### 2026-12-17 (02:30-04:00): the A/UX panic = a bit-field through a memory-indirect address hit the pointer

The kernel (`/unix` from the install CD's UFS root slice, read with a 60-line 4.3BSD UFS reader in Python; COFF
with 5856 symbols: pstart at 0x54000 physical, .text 0x10000000, .data 0x11000000, .bss 0x12000000) panicked in
`memreg_alloc+1A`: it walks the memory-region descriptor list from `pfdat_desc` (.data) and the first node was
0x22902F3C. The nodes are `on_board_desc` in .bss (4 x 38 bytes), linked by `memregadd`, called from pstart's
`vadrspace` once per RAM bank; right before each call vadrspace sets four flag bits of the node with
`bfins d0,([-8,a6],$1c){9:1}`, `{4:4}`, `{8:1}`, `{0:4}` - the node pointer kept in the frame at -8(a6), a
MEMORY-INDIRECT destination. On the island (`move16_asm/auxbf.s` on tb_dmastress, the misalign.s machine setup):
a bitfield through `([bd,An],od)` read and wrote the POINTER's bytes, not the node's - after the four inserts
-8(a6) read 0xF1C3A900 instead of 0x0003A900 and the node's field stayed 0; a plain `move.l` through the same
indirect <ea> was right, so was a bitfield on `$1c(a0)`. Cause: `ap040_ea_fetch.v`'s `bf_addr` was
`eac_i.dst_ea + off/8` = the address BEFORE the indirection; now `d_addr_now` (after the pointer read; the reads
keep their order, the pointer first) - the probes and the full test green, `t_bitfield_mmu` of the upstream
suite never had a memory-indirect field. In A/UX the corrupted pointer went into memregadd as the node, the
list head followed it into the void. (The exact 0x22902F3C is the chain of four iterations on an already bent
pointer; not reproduced bit for bit, not needed.) Lesson: Mac OS and the ROM never use memory-indirect
addressing with bit fields; a Unix kernel compiled by Apple's C compiler does. Build M9-bf-R6 incremental from
M9-toc-R6; the battery (upstream, misalign, dmastress, funimp, rand) running.

### 2026-12-22: A/UX 3.0.1 installs and boots on M9-bf-R6

M9-bf-R6 (the bit-field fix, incremental from M9-toc-R6 at +0.049, 87.4k LUTs; the battery green: upstream 86/86,
misalign, dmastress 6/6, funimp 6/6, rand 4 seeds) on the board: with `floppy=aux-boot.img` remembered the ROM
booted the Installation Boot Disk by itself, A/UX Installation asked for the CD (Steve mounted the .toast), Easy
Install: "Initializing file systems" = the kernel's own SCSI driver doing newfs on the disk image (read 16 sectors,
write 16, 4 ms apart, the LBA advancing at ~2 MB/s - the drive LED solid the whole time, which looked like a hang:
a blinker is on the list), then the copy from the CD, then **A/UX booted from the disk: `/etc/sysinitrc: system
initialization`, `A/UX 3.0.1`, `Today is: Tue Dec 22 13:55:00 PST 2026` (the RTC read right, the zone the default),
`Swap device = 0x1f01`, `/dev/dsk/c0d0s0: filesystem state OK`, the kernel autoconfig with `network board (id 59)
addr <9>` = the SONIC found by A/UX's probe, "The kernel has been automatically reconfigured ... must now be
rebooted"** (normal after an install). So the 68040 island, its MMU with A/UX's page tables, the 53C96 + the DMA
path and the VIA timers carry a Unix through install and first boot. Next: the reboot into the rebuilt kernel (the
floppy ejected in the menu first, else the ROM boots the installer again), the CommandShell, the SONIC under A/UX's
driver, the SCC console.
**14:10: after the reboot into the rebuilt kernel, A/UX's Finder is up** - "/" (the Unix root), MacPartition and the
CD on the desktop, in monochrome (A/UX's own video driver and Monitors panel decide the depth). A/UX 3.0.1 runs on
MegaMac. Next to try: the CommandShell, the Monitors panel (colour on the DAFB under A/UX's driver), the SONIC under
A/UX's driver (ifconfig/ping), the SCC console.
**15:30, CD ejects under A/UX (firmware 66bd438, board-confirmed):** A/UX's Finder never ejects the install CD
(two trash drags, not one SCSI command: it treats the CD as a fixed disk although the INQUIRY is type 5 with RMB -
its sd driver's vendor table, to read), so the help menu no longer refuses a locked disc (DISK_EJECT/DISK_PREP's
PREVENT MEDIUM REMOVAL check gone): <No disk> pulls the medium, A/UX's 203 ms poll sees NOT READY, the Finder then
offers "remove the disk from the desktop", and the next image mounts and appears. A/UX's fsck after an unclean stop
takes minutes: its reads come exactly 13 ms apart (8 KB each, 630 KB/s against Mac OS's 3.7 MB/s on the same disk) -
a per-command wait, the 53C96 interrupt under A/UX's driver the suspect (next round, with the boot order line, the LED
blinker and the Close Menu column).
**16:30: A/UX 3.1 (the AWS 95 Software Upgrade, an Apple Installer run inside A/UX) installed and rebooted:
`uname -a` = `A/UX localhost 3.1 SVR2 mc68040`; About This Macintosh under it: "Macintosh Quadra 800", built-in
memory 61,440K (the kernel sees the 60 MB), the Mac environment's partition 16,384K (A/UX Startup's preference).
The "zero K available" dialog of the afternoon was the Finder launching from a volume whose medium was already
gone - not memory.**
**17:00: Ethernet under A/UX 3.1.** The onboard interface is `ao0` (the kernel's `ao_*` driver; `ae0` is the NuBus
card). `ifconfig ao0 192.168.50.60 netmask 255.255.255.0` and the Mac pinged it: 4 of 4 answers, ~9 ms round trip, ARP
08:00:07:95:F0:89. The SONIC's status words under A/UX's driver: CR 0018 (RXEN), ISR 0, link 7 (100 full), the receive
counter moving with the LAN's broadcasts. So the chip, the DMA and the coherency handshake hold under a second driver.
`ping` is `/etc/ping` on A/UX; permanent setup = `/etc/HOSTNAME`, `/etc/NETADDRS` (`ao0 <addr> netmask <mask>`), `/etc/hosts`.

## 2026-12-22 (evening): A/UX idle hang - the island stops with a level-3 interrupt pending

**Symptom (twice, M9-bf-R6, A/UX 3.1 idle at the Finder, the Ethernet cable in, ~15 min each):** the mouse dies.
Read without touching the board (`tracedump.py`, `pcprof.py`, `ramdump.py`): the island's fill/write/fast-port
counters stop dead, mac_bus's 591 ms bus watchdog never fired (`be=0`), no halt (`h=0`), the SONIC shows PKTRX+RBE
pending (ISR 0420) and keeps DMAing the LAN's frames into RAM (so the dc_* coherency handshake still answers), and
every PC sample (5888 in 5 s) lies in one 48-byte window of the kernel. The ring, with the SONIC's DMA records off
(`E`) and the filter off, holds the last cycles: the `ao` driver's interrupt handler finishing a received packet
(descriptor writes, ISR read/write 0400, the RWP register write = the LAST bus cycle), a return to user mode
(PC 0005451C), a syscall into gdioctl. The hang window, dumped from the running 3.1 kernel (physical = virtual -
$10000000; `~/Desktop/megamac/aux-hang-2026-12-22/`): gdioctl's 'G'14 branch,
`andi.l #$fffffffd,([$30,a2])` / `move.w #$2000,sr` / moveq / `move.l d0,(sp)` / `jsr kmem_alloc` /
`move.l d0,$1c(a2)` / `move.l #$40244714,$18(a2)` / ... / `jsr queuecmd` / `move.w #$2200,sr`. So the mask is
lowered to 0 with the SONIC's level 3 pending, and nothing retires afterwards: no frame push, no vector fetch, no
fill - the pipe sits (or livelocks in cache) at an instruction boundary with the request pending. Not `STOP`: the
kernel has none. The A/UX kernel's UI_devices / the Mac environment's restart were a wrong reading from the 3.0.1
symbol file (the 3.1 kernel is laid out differently; the dump decides).

**Bench (tb_dmastress + move16_asm/irqlvl.s, new):** the benches had only ever raised LEVEL 2; `+ipl=N` picks the
level, `+ipl2=M` adds a second device (A/UX: SONIC 3, timer 6, VIA2 2) held until its own acknowledge, the program
reads both levels from the bench ($50F3DFEC) and installs a handler per level. Variants: the interrupt pending behind
mask 7 then `move.w #imm,sr` / `andi` / `move.w dn,sr` / `rte` / `eori` / lowered to 2 then 0 / the store first;
variant 8 = the kernel window as dumped (mask 2, two memory-indirect RMWs, the SR write, the stack store, the calls).
Every valid run PASSES: levels 2 and 3 alone, 3+6, 3+2, 2+6, with and without the DMA storm, 40 and 300 turns. Two
lessons cost hours: (1) zsh does not word-split an unquoted `$a` - every run launched with the plusargs in one
variable got ONE mangled argument (`+nodma`/`+ipl2` silently ignored, "marker 0" stalls from a stale/odd state) and
the early "FAIL: interrupt 1 not taken" and "timeout, marker 0" verdicts were all of that kind; a lone run with
explicit arguments passes every time, and the sim is deterministic (two identical runs diff clean). (2) the bench's
report register is $50F3DFF8..DFFB - an acknowledge at DFFA is a report. Also found: the island takes vasm's
`$60(d0.w)` = full-format EA with the base suppressed and a word displacement fine (sr1.s T=7); a start-up stall
blamed on it was the zsh case too. The dmastress programs run entirely in supervisor mode and never leave it: the
ring's user-mode excursion (RTE to user, trap back) is the one shape of the hang not yet in a bench.

**Next:** the next core build gets the island's SR (mask), EA-fetch's phase and the irq_pend/irq_hold/older_busy
terms into the trace's status words (`c_dbgs` has SR; the rest is a few bits through mac_bus), so the next hang says
whether the request is held at a boundary with `older_busy` stuck (a store that never drained) or the entry is
refused; and a bench with user mode + traps + the two devices. The CD question (A/UX never polls the CD target: the
Mac environment's `check_CD_ROM` runs every 2 s only for a SCSI id whose kernel type byte is 5 AND whose
`/dev/dsk/cNd0s31` exists and is owned by the Finder's user - `ls -l /dev/dsk/c1d0s31; id; mount` on the board)
waits for the board.

**irq-dbg (2026-12-22 night, for the next hang):** the access trace's status words 37 and 38 = the island's SR and
its interrupt-entry terms at the freeze, fetched with the PC through the trace's request/acknowledge handshake
(`mac_trace.vhd` sr_i/irq_i, 39 words): `ap040_ea_fetch.v dbg_irq` = {ph[3:0], irq_pend, irq_hold, irq_go,
older_busy, i_rd, eac_v_use, rst_pending, irq_req}, the core adds {eaf_valid, exe_valid, sb_busy, a level held
(irq_hold_lvl != 0)}; the compat carries them in debug_status's spare 16 bits [63:48], the island exports
`dbg_sr`/`dbg_irq`, mac_bus -> main (`dbg_cpu_sr_o/irq_o`) -> mega65 -> mac_trace. The `t` dump's third line ends
with ` sr=XXXX iq=XXXX`. A hang with iq showing ph=0, pend=1, hold=1, go=0 and older_busy=1 says a store never
drained (sb_busy) or an older instruction never retired (eaf/exe_valid); go=1 with no progress says the entry itself
is refused. Elaboration OK; tb_dmastress rebuilt with the ports passes; the firmware assembles at 32553 words.
**Build M9-irqdbg-R6 (2026-12-22 19:20): incremental from M9-bf-R6 (`NO_REF_SYNTH=1`), +0.018 after the post-route
phys_opt (the routed report before it says -0.101: read the physopted one), 87.6k LUTs, 187 BRAM, the four expected
Synth 8-4767 hits. Saved with its fw/ set in `~/megamac-builds/M9-irqdbg-R6`. Not yet on the board.**

### 2026-12-22 (night): the third hang, read with irq-dbg - the island cycles the window behind an uncommitted SR write

**M9-irqdbg-R6 on the board (22:08, Steve's go): boots to the Finder; A/UX up at 22:13; the `t` dump prints
`sr=`/`iq=` (the `iq` label lost its leading space: the firmware stepped the labels by 6 words and " sr=" is 5 -
fixed in the source, `_TRS3_L2` ADD 5, for the next firmware patch).** Polled every 5 min with the `t` dump (fill
counter + frames): alive at 22:21/27/32/37/42; **hung by 22:45** (Steve: "the mouse is stuck") - ~30 min idle with
the cable in, the two earlier hangs took ~15. Evidence in `~/Desktop/megamac/aux-hang-2026-12-22/hang3/`
(`stuck1.txt` = the whole dump, `samples.txt` = 30 pc/sr/iq samples + the 10 s profile, `ramdump_94CC00.txt`).

What the new words say, 30 samples over ten minutes (the counters fp/fi/wr/or/br/l2 and the ring's wp=00FF frozen
throughout, h=00, be=0):
- **The committed SR is $2200/$2209: supervisor, mask 2.** The island reports NO interrupt: irq_req, irq_pend,
  irq_hold and the held level are 0 in every sample. That is consistent, not a fault: **this A/UX 3.1 runs the
  CLASSIC interrupt levels** - `mac_io.vhd auxmode <= via1_pb_eff(6)` (VIA1 port B bit 6, as QEMU's q800 glue), and
  the ring's own ADB/RTC port-B writes carry bit 6 SET (DE/E6/F6) - so VIA1 (the VBL tick) is level 1 and the SONIC
  comes through VIA2's slot line at level 2, both BELOW a mask of 2. (The earlier entries' "level-3 SONIC pending"
  assumed A/UX mode.) Nothing is wrong with the request path; the kernel at spl2 simply sees nothing, and the ISR's
  0420 (PKTRX + RBE) waits behind the mask like the ticks.
- **The committed stream stopped at gdioctl's `move.w #$2000,sr` ($1005F364).** The ring's newest entry is the
  `andi.l #$fffffffd,([$30,a2])` RMW's write of the SONIC's RWP (C108 at $5000A062, recorded with pc 5F362; the
  live captures show the same one-entry footprint for that RMW, so it completed normally); the mask is still 2, so
  the SR write never retired; and the kernel's stack pushes ARE recorded as bus cycles (the ring holds `1005F23E`
  pushed by the jsr at 5F238, data and all), so the `move.l d0,(a7)` at 5F36A and the pushes at 5F384/5F386/5F388
  never committed either.
- **Yet EX is busy with the instructions BEHIND it, forever:** the sampled PC (`exe_o.pc` latched into WB whether
  the instruction is valid or not) cycles through 1005F372 (16 %), 5F376/7A/7C (10 %), 5F37E (25 %), 5F386 (20 %),
  5F390/92 (29 %) - the same distribution as the first hang's profile - with ph = P_START/P_OPS only (never P_EXC/
  P_RTE), older_busy 1 in most samples (eaf_valid/exe_valid/sb_busy toggling: stores enter and leave the FIFO),
  i_rd 1 in half, and the committed CCR flips N+C <-> 0 exactly when EX holds 5F37E. Those PCs lie past the jsr to
  kmem_alloc (5F36C) whose body never appears, and 5F37A/5F37C/5F390/5F392 are EXTENSION-WORD addresses. So the
  island is in a periodic hardware cycle with no memory access at all for ten minutes: the front end runs through
  5F372..5F394 again and again, nothing commits. The two earlier hangs looked identical (same profile; their "island
  stopped dead" was read without the SR/iq words).

**The bench shape (variant 9 of `irqlvl.s`, tb_dmastress with a 32-bit scratch REGISTER on the Macintosh bus at
$50F3DFE0 = the SONIC's RWP, read back as written):** the window at mask 2 with the devices BELOW it (`+ipl=2
+ipl2=1`), the pointer to the I/O register, `bset.b #3,([$30,a2],$3)`, `andi.l #$fffffffd,([$30,a2])`, the mask
to 0 (the pending devices come in right there), the call, the stores, the second call, `move.l $24(a2),-(sp)`, the
mask back to 2, `btst.b #6,([$30,a2])` (an I/O read through the pointer); variant 8 had the RMWs on cached RAM
and the device above the mask. `TURNS` selects the loop count (-DTURNS=300). Runs: 40 turns 2/1 + DMA, 300 turns
2/1 with and without DMA - results below.

**Results (23:30):** variant 9 PASSES - 40 turns 2/1 + DMA, 300 turns 2/1 with DMA (586 raised, 960 taken) and
without (574/938): the window's shape with the devices below the mask does not reproduce it. **The sampler on the
bench** (`+pchist` in tb_dmastress: dbg_pc sampled every 97 CPU clocks, the top word addresses at the end, built
as `work/tb_dmastress_pc.vvp`): 732 samples of variant 9, every one an INSTRUCTION START (the I/O stalls at $58A,
$594, $59E, $5DA, the masked delay loop, the handlers) - so the board's 5F37A/5F37C/5F390/5F392 are abnormal:
they are the next_pc of the two-extension-group instructions `move.l #$40244714,$18(a2)` (5F376: +4, +6 and the
right +8 = 5F37E) and `move.l $24(a2),-$c(a6)` (5F38E: +2, +4 and the right +6 = 5F394) computed with extension
words MISSING - EX holds instruction records whose PC is an extension word's. Nothing commits (the committed CCR
never shows the moveq's Z), so these records never retire; the front end restarts at 5F372 (the kmem_alloc return
address, the oldest PC in the set) over and over. The mechanism is in the front end / the queue / a redirect target,
not in the bus side (no memory access at all), and the shape bench cannot catch it without the real stream: the
kernel's code around the window (kmem_alloc at 1001B4A0, queuecmd at 1006009C, the level-2 handler at 1005E218..)
and the exact interrupt timing. **The kernel could not be dumped:** by 23:25 the HDMI showed the Amiga core (Steve
had switched the MEGA65 to his other core; the serial port streams that core's words), so the hung state is gone -
the `R` reads failed with "no answer" / a stale "mode" word for that reason, not a firmware fault. The A/UX 3.1
kernel (`/unix` on the installed disk image) is the next input for a replay bench.

**Next build's instrument:** a RETIRED-PC ring - `dbg_wb_valid` + `dbg_wb_pc` (both exported by the compat
already, the valid bit unconnected in the island) into mac_trace's PC ring (window 2, today the PC at each bus
entry's start), 1024 entries, with the SR; a `t`-style dump of it after a hang gives the committed stream's last
thousand instructions, which today's reading could only infer. Also: the SONIC's `rwp` is written by A/UX's 'G'
driver as a FLAG word (`bset.b #3`, `andi.l #~2`, `btst.b #6`, `clr.l` at 5F3AE on the word at $5000A060, which is
reg $18 = RWP in the model's map) - the RBE bit in the ISR (0420) is that corrupted pointer; what the driver thinks
lives at $5000A060 (a slot card's control word? the Quadra's SONIC has the RWP there) is open. Also: variant 9's
`move.w #$2200,sr` + the pointer target `$50F3DFE0` and tb_dmastress's scratch register stay in the tree for the
next shape.

### 2026-12-23: ret-ring - the retired-PC ring for the next hang

The third hang's reading could only INFER the committed stream (an uncommitted SR write, extension-word PCs in
EX); a ring of the last retired instructions would have shown it. **ret-ring:** `ap040_pipe_core.v` exports
`dbg_ret = ce && retire && exe_o.last` (the one advancing clock an instruction leaves EX; its PC is `exe_o.pc`
in that clock) -> the compat (`dbg_ret`/`dbg_ret_pc`, next to debug_status) -> `ap040_island.v` -> `mac_bus.v`
-> `main.vhd` (`dbg_cpu_ret_o`/`dbg_cpu_ret_pc_o`) -> `mega65.vhd` -> `mac_trace.vhd` `ret_i`/`ret_pc_i`.
In mac_trace a second ring in the CPU clock domain (`p_ret`, `i_retring`: 2048 x 32, block RAM, QNICE window
3, entry n at word 2n) takes an entry per pulse while `frozen` (synchronised into the CPU clock, `frz_s`) is
low; the write pointer at the freeze edge (`s_rwp`, static afterwards) is status word 39 (the vector is 40
words now). Firmware: `q` (bank 3 `B3_RETRING`) freezes the trace unless a watch already did (then it stays
frozen: `q` then `t` = both rings of one moment), prints "RET wwww" (the oldest entry), the 2048 PCs oldest
first, 8 a line, "END", and unfreezes if it froze. `CORE/tools/pcring.py [-n LAST] [-r] [-o raw]` fetches it
and prints the PCs newest last with runs compressed and the index back from the newest. Fixed ROM 32566/32768
words, bank 3 2273. ELAB R6 OK; tb_dmastress rebuilt with the new island ports (unconnected in the benches):
variant 9 and misalign pass. Build M9-pcring-R6 incremental from M9-irqdbg-R6 (NO_REF_SYNTH=1) started 23:35.
Reading a hang with it: `t` (the words), then `q` - with the `t` dump's `pc=` the last entries say whether the
committed stream really stopped at 5F364 and what redirected the front end into the window; on a watch freeze,
`q` first.
**Build M9-pcring-R6 (2026-12-22 23:57): incremental from M9-irqdbg-R6, 22 min, +0.104 (hold +0.015), 87.7k
LUTs, 189 BRAM (the ring's two tiles), the four expected Synth 8-4767 hits, fixed ROM 32566, bank 3 2273. Saved
with its fw/ set in `~/megamac-builds/M9-pcring-R6`. Not on the board (ask first). Next hang: `t`, then `q`
(`pcring.py -n 300`).**
**M9-pcring-R6 on the board (2026-12-23 00:02, Steve's go): boots, A/UX up, `t` prints `sr=2000 iq=` with the
label's space, `q` reads the ring on the live Mac (kernel and user PCs, the syscall boundaries; the first read showed
END sharing the last entries' line when the oldest index is not 8-aligned - pcring.py takes it, the firmware's
line break is in the source for the next patch) = the REF.** The idle wait from 00:05: alive at 00:10/15/21/31/42
(the mouse moves, Steve), but the SONIC's receive counter and DMA counter stood still from 00:10 on (eth=2EA6,
dmn=3523; CR 0018 = RXEN, lnk 0007): not one frame from the wire in 32 minutes, where the earlier hangs came
under a steady ~100-200 frames per five minutes - the cable or the switch port, to be checked; the hang needs the
receive traffic. The ring is static once the island stops retiring, so a hang found later (no reset!) is read with
`q` first, then `t`.

### 2026-12-23 (afternoon): Transmit 1.6 hangs after its registration dialog; a hardware freeze trigger for the trace

The wire was fine today: System 7 up on M9-pcring-R6 with frames arriving (last night's silence was the
switch port or cable). The plan was big FTP transfers, because another user had reported "crashes with
Transmit" - which turned out to be the APPLICATION Transmit 1.6 (Panic), not the send direction. Steve typed
Transmit's serial number, it thanked him, and the Mac stood still before any transfer.

**Reading (no reset):** `q` = 2048 retired PCs, all of them a ten-instruction loop at 036F1318..1332; `t`
alive (sr=2008, interrupts taken: pcprof shows the ROM's VBL handlers at 0.9 %, the SONIC's receive count
moving), the bus ring = four reads a turn: a longword at FF408100 (two halves, FFFF), a byte at FFFFFFFF, a
word at FF408108, the PC column at 1332/1322. The code (ramdump at 036F1300, MacsBug names behind the RTS) is
PowerPlant's `LMenuBar::FetchMenu(short)`: `link a6,#-4; movea.l 8(a6),a0; movea.l 4(a0),a1; bra .test;
.loop: move.l (a1),-4(a6); movea.l -4(a6),a1; .test: move.l a1,d0; beq .out; move.w 8(a1),d0; move.w 12(a6),d1;
ext.l; ext.l; cmp.l d1,d0; bne .loop` - a walk of the menu list for an ID. The byte read at FFFFFFFF is the
loop's own `-4(a6)` slot, so a6 = 3: the function runs on a garbage frame with the STACK POINTER at the bottom of
memory. Low memory: longwords 0 and 4 = 40810000 (pushed ROM-range values), vectors 2.. intact (000366C6 = the
System's bus error handler, 40802704 the ROM's) - the SP was not walked down through the table, it was SET
near 0 in one step (an UNLK through a corrupted a6, or a bad RTD). The next pointer read from FF408100 (an
unmapped address; mac_bus answers FFFF) does not change RAM 0..2 (40 81 00), i.e. the island drops a
line-crossing store across FFFFFFFF -> 0 while the read of it works - an address-wrap curiosity, not the cause.
Transmit's strings around the hang: "Thank you for purchasing Transmit!" / "Your web browser could not be
found" - after the thanks it tries to open the browser (Internet Config), then the menu update dies. The
registration was saved before the hang (no dialog after a reload): to reproduce, trash "Transmit Preferences".

**ramdump.py fix:** the 1 MB dump of Transmit's partition (03680000, four minutes at 4 KB/s) came back with
65504 lines = 4094 blocks: two replies were short/lost and the tool labelled every later byte by its own
counter, 0x200 off, unmarked (`FetchMenu`'s name at 036F113B in the dump against 036F133A on the Mac). Now a
reply must carry 128 words, a short or missing one is retried four times, and a block that never answers
stops the dump with its address. The saved dump (`~/Desktop/megamac/ftp-2026-12-23/`) keeps its holes.

**frz-trig** (`mac_trace.vhd`, firmware `H`): the firmware's watches ('g'/'G'/'w') scan the ring from QNICE
and freeze up to a millisecond after the match - this loop fills the 2048-entry retired-PC ring in under a
millisecond (four fast bus cycles a turn), so a software watch would have shown the loop again. Now the trace
has a THIRD filter pair, the freeze trigger (status words 20..23 write: value hi, mask hi, value lo, mask lo;
192-bit filter vector through the same cdc): the first bus cycle with (address and mask) = (value and mask)
sets `frz_hw` in that clock; `frozen = frozen_sw or frz_hw` stops the bus ring, the PC ring and the
retired-PC ring together, with the matching cycle as the newest entry (it is still recorded: frozen is 0 in
its clock). A write of 0 to word 7 (the firmware's unfreeze) toggles `unfrz_t_q`, synchronised into the core
clock, and clears `frz_hw` (so does the core reset); status word 5 bit 4 = the trigger fired (`fl=0014` in
the `t` dump). Firmware: `H` + 16 hex digits (`_HX_NR`, TRF_WRITE with words 20..; mask 0 = off), a copy in
`FILT_TRG` that `TRF_RESTORE` re-applies after a Mac reset like the two filters; `_TR_FREEZE` reads status
word 5 bit 2 first (`TR_WASFRZ`) and `_TR_UNFREEZE` leaves a ring frozen that was frozen already - a `t` after
a trigger hit would otherwise unfreeze, re-arm the trigger and the loop would re-fire it before `q`. ROM
32613/32768 words. For Transmit: `H FE000000 FE000000` (nothing legitimate lives above FE000000: the ROM is at
40800000, the VRAM at F9000000) before the serial is entered; on the hang `q` = the 2048 instructions INTO
the garbage frame. ELAB R6 OK (17:38); build M9-frztrig-R6 incremental from M9-pcring-R6 started 17:39.

Meanwhile the FTP test ran: Transmit's data connection failed in both modes until macOS let Retro FTP
Server's data ports through (the control connection was fine; "Could not establish data connection"); then
a 502 MB ISO get at ~520 KB/s (ETA 16 min), the DMA counters saturated at FFFF, sampled every three minutes.
**Build M9-frztrig-R6 (18:03): incremental from M9-pcring-R6, 24 min next to another container's xsim run,
+0.104 (hold +0.015), 87.8k LUTs, 189 BRAM, the four expected Synth 8-4767, fixed ROM 32614 (bank 3 unchanged;
the firmware's crlf before `q`'s END is in it too). Saved with fw/ in `~/megamac-builds/M9-frztrig-R6`; not on
the board (ask first). The FTP test on M9-pcring-R6 meanwhile: the 502 MB ISO get at ~520 KB/s and the put at
~800 KB/s, 25 minutes under 11 samples (17:40-18:09): never a freeze, no bus error, the frame counters wrapping
in both directions, the CPU in the System's code and the ROM's driver - the SONIC path is clean for a transfer
of either direction under MacTCP on System 7. What the other user ran (System, stack, direction, what the
crash looked like, whether he had just registered) is asked.**
**M9-frztrig-R6 on the board (18:33, Steve's go) = the REF:** boots; `H` taken; the fire test on the VIA1 page
(`H50F00000FFFFE000`, the VBL handler reads it every frame) froze within the second: `fl=0014`, the newest bus
entry the VIA read at 50F00000 from 408B2D80, `q` of the same moment ends at 408B2D7E (the instruction that
issued it), the re-arm (`HFE000000FE000000`) unfroze it and the ring runs again (`fl=0004`). The SONIC as a
target was moot: AppleTalk idle, not one SONIC access in the ring's three seconds. **The Transmit hang did not
come back:** with the preferences trashed Transmit asked only about its mailing list (the registration lives
elsewhere, in the application most likely), "Enter Serial Number" from its menu accepted the serial twice without
a hang - once with the Ethernet driver closed (this boot opened it only on MacTCP's first use; the hanging boot
had EtherTalk open from the start), once with a connection to the server open. So the first run had something
these did not: the first-launch flow, or whatever ran after the thanks (the browser attempt). The trigger stays
armed on FE000000..FFFFFFFF as a free trap while Steve uses the board: a garbage frame like the first freezes
the rings by itself, and `q` then `t` read it (no reset before that).

### 2026-12-23 (evening): the exchange volume - decided

Steve wants the card's folder in the Finder without PC Exchange (System 7.5's reads FAT12/16 only; the card is
FAT32). Decided: `/megamac/exchange` as a synthetic HFS volume on a fourth SCSI target, mounted by the ROM's own
Apple HD driver like the floppy line, READ-ONLY first, write-back later. Design: the firmware builds the volume's
metadata at mount (MDB, bitmap, an empty extents tree, a catalog tree with a record per file and one level of
folders, sorted the HFS way), the file data is MAPPED - each file's blocks are its FAT32 extents through the
engine's extent maps, as disk images are - type/creator from the extension, a remount (medium changed, as the
floppy's swap) picks up changes on the card. Steps: a Python reference builder (`CORE/tools/hfsgen.py`) validated
against an independent HFS reader, then the QNICE bank producing byte-identical metadata, then the core's fourth
target + engine unit.
**The reference builder works on the real ROM (19:15):** `CORE/tools/hfsgen.py` (a folder -> the volume: MDB,
bitmap, an empty extents tree, the catalog tree built bottom-up from the sorted leaf records with 512-byte
nodes, one contiguous run of allocation blocks per file, type/creator by extension, the volume software-locked;
`-m` writes the block map the firmware will need, `--sectors` pads with free blocks) validated three ways: hfsutils
lists and copies every file byte-identical (a 401-file folder with awkward names = a three-level catalog of 122
nodes, every file found by name through the tree, so the order table - the Linux hfs driver's `caseorder` - is
right); `CORE/tools/hfswrap.py` wraps the volume into a SCSI disk image with the floppy line's synthetic map and
the System disk's own Apple_Driver43 (the layout of B3_FLOP_VBLOCK), and QEMU's Quadra 800 mounts it at SCSI
ID 1: "MegaMac Exchange" on the desktop, the Finder window with the lock, four items, the icons by type.
Two lessons on the way: (1) the ROM's File Manager finds a catalog record at 1 + keyLength, so the pad byte
that keeps the record on an even boundary COUNTS in the key length (key lengths are always odd); hfsutils
tolerates an uncounted pad, the Mac says "This disk is unreadable" - found by comparing against a volume
hfsutils formatted and filled itself; (2) a bare HFS volume on a CD is refused by this System (the
hfsutils-made reference too), and QEMU's q800 has no floppy interface, so the SCSI disk with the borrowed
driver is the test path - which is the MegaMac target's own layout anyway. Next: the QNICE bank that
produces the same metadata (compare byte for byte with hfsgen's `--meta-only` output for the same folder),
then the fourth target. Test material: `~/megamac-builds/quake-test/exch-disk.img`, screenshots exch4..7.
**The firmware builder (20:45): `CORE/m2m-rom/exchange.asm` + `exchange_vars.asm`, byte-identical to hfsgen.**
The module (for a code bank; EXC_MAX entries x 24 words in RAM) walks the folder with FAT32$DIR_LIST in two
passes (the root: files and folders, then each folder's files through its cluster; "." and ".." skipped),
makes one entry per catalog record (the root's record and thread, a record + thread per folder, one per file;
names packed two bytes a word, ':' -> '-', non-ASCII -> '_'; FAT dates to Mac seconds; type/creator by a packed
extension table), maps every file's extents behind the engine map through a scratch file handle (FILE_MAP needs
only the device, the size and the start cluster), sorts an index array by insertion with the HFS order table,
lays the catalog out (the leaf packing, index levels of 11, nodes, blocks = ceil(nodes / spc), the bitmap, the
volume's sectors) and serves any metadata sector on demand (`EXC_SECTOR`: MDB, bitmap, the extents header, a
catalog node computed from the sorted walk - leaf ranges, index records with the first key below -, the
alternate MDB). One allocation block = one FAT32 cluster, so the engine map is the files' extents one after
the other and a file's first block is the running cluster count. **Bench `CORE/sim/exchange/run.sh`**: the
QNICE emulator with a mtools-made card image (gen.py; the folders' FAT times stamped by hand, mtools cannot)
against hfsgen's volume of the same folder (`--alblk`, `--now`): PASS at 512-byte, 4 KB and 32 KB clusters
and with 40 extra files (a three-level catalog, 15 leaves). Found on the way, all by the diff: QNICE's
`CMP a, b` sets N from b - a (ten comparisons were backwards), the two byte-packers had their halves
swapped, `_EXC_PNAMEN` clobbered the leaf writer's R4/R5, the multiply's high word landed on the parked year
(31 days short), the alternate MDB sat on the high-word path only. Not yet in the firmware: the bank, the
mount flow (a menu line, the fourth engine unit's map/skip/sects, the partition-map blocks as the floppy's),
the ATA server's hand-off to EXC_SECTOR, and the core's fourth SCSI target.

### 2026-12-23 (evening): the exchange volume wired in - the core's fourth target and the firmware's bank 5

**Core (mac_scsi.vhd, mac_io.vhd, main.vhd, mega65.vhd):** a fourth target, `G_ID_EXC` = SCSI ID 4, the floppy's
scheme generalised: it lives in UNIT 0's address space with a VARIABLE number of virtual blocks in front
(`u3_vcount_i`: 128 of partition map + the HFS metadata, served by the firmware's ATA server as "beyond the
engine's count") and the files behind (`u3_ibase_i`, the engine's map); always write-protected, removable
(RMB); per-target arrays grew to four. The SCSI device's words $12..$19 (mega65.vhd `p_scsi_cfg`, 316-bit
vector): flags, sectors lo/hi, vbase lo/hi, vcount, ibase lo/hi, readable back. ELAB R6 OK. Unit 0's LBA space
is now [disk][floppy][the exchange's files' clusters][2 tail sectors = the HFS alternate MDB][EXC_VCOUNT virtual
blocks][the floppy's 128 virtual blocks]: the engine's count ends after the files, EXC_VBASE = count + 2,
FLP_VBASE moves behind the exchange's virtual blocks (the SCSI U2 word rewritten) whenever the exchange mounts.
**Firmware:** bank 5 `BANK_EXCH` = `exchange.asm` + `B5_EXC_MOUNT` (the target off and the previous extents off
the map - EXC_MAPN0 - when a remount; the home card's `/megamac/exchange` by FAT32$CD, EXC_BUILD straight into
unit 0's map window behind the disk's and the floppy's extents, the card's directory back to "/", then ibase =
EXC_BASECL << shift, the engine's count, vbase, vcount = 128 + alblst + (1 + catblks) x spc, the SCSI words
with the sectors first and the flags last; the volume's date is a constant, 2026-01-01: the firmware has no
clock) and `B5_EXC_RDSEC` (EXC_SECTOR into the IDE buffer). `B3_AS_RDSEC` recognises the exchange's ranges
before the floppy's: the two tail sectors (vsects - 2 + n) and the virtual blocks (0..127 the partition map
through `B3_FLOP_VBLOCK`, whose sizes come through the pointer `VB_SECTS` now - FLP_SECTS or EXC_VSECTS; 128.. the
metadata) and leaves AS_EXC + AS_EXCBLK for the fixed ROM's `_AS_RDSEC`, which FAR_CALLs bank 5 (bank code
cannot call another bank). The mount runs at the end of the start-up mounts (B3_PREP_START, the Mac still held),
after FLOP_PREP, FLOP_EJECT and DISK_PREP (the first two rewrite unit 0's map: they clear EXC_ON first, the
remount drops the medium and brings it back so the Mac re-reads the volume). EXC_MAX 200 entries (16 folders)
in RAM: HEAP_SIZE 18336 -> 12704, HEAP 0xC2E1, 335 words to the stack. Fixed ROM 32658/32768, bank 5 to 0x9D58.
A trap on the way: the container's assembler ABORTS (SIGABRT, "asm exit 255", nothing else) on a source line
beyond ~200 characters, and the native one silently stops its listing there - my 235-character HEAP_SIZE
comment; keep lines under 180. Build M9-exch-R6 incremental from M9-frztrig-R6 started 21:12.
**Build M9-exch-R6 (21:28): incremental from M9-frztrig-R6, 27 min, +0.104 (hold +0.015), 88.0k LUTs, 189 BRAM,
the four expected Synth 8-4767, fixed ROM 32658. Saved with fw/; the two fixes made after the build started (the
card's directory back to "/" after the walk, the exchange flags cleared at start-up) patched in as fw/patched.bit.
Not on the board (ask first).**
**On the board (2026-12-23 21:42 - 2026-12-24 00:05, eight firmware patches on M9-exch-R6): "MegaMac Exchange" on the
desktop with the folder's files - the volume mounts.** Three faults, each read off the board: (1) the IDE board's
map window is WRITE-ONLY for QNICE (header: "window 1 W:") - the mount read the disk map's count as 0, remembered
it and truncated the disk's map on the next mount (the Mac at the "?" icon); the firmware's own `d` dump never
read that window either. Now DISK_PREP and FLOP_PREP keep `MAP0_N` (unit 0's extents) and `MAP0_END` (the end
of its clusters in sectors) when they write the map, the mount hands the builder the count (`EXC_MAPN`) and takes
the files' base from MAP0_END, and the builder writes the map's count word from its variable without reading.
(2) The target was two sectors shorter than its partition map (the alternate MDB's tail sectors). (3) After both,
"This disk is unreadable, Macintosh 4.1 MB": the ROM read the map (blocks 1, 3), the MDB (130) four times and gave
up, never touching the catalog (the SCSI log, ring confined with `f FFFFFFF0 FFFFFFFF` + `e`, dumped 14 s after
a reset - after the boot nothing asks ID 4 again, the floppy line's old lesson). QEMU rejected hfsgen's own
volume with 16 KB allocation blocks too: an HFS B-tree header must count EVERY node of the tree FILE
(bthNNodes = the file's length / 512, bthFree = the unused ones), not the used nodes - right by accident
with 512-byte blocks, where the file is exactly the used nodes. hfsgen and the firmware fixed; the board's
own served sectors (the new `X` command: a volume sector as hex) then mounted in QEMU - but not on the board,
until `X` was made to deliver through the real path: the IDE board's SECTOR BUFFER is write-only too, and the
byte writer ORs bytes into words (a read-modify-write) - every word lost its first byte, the Mac saw zeros. Now
EXC_SECTOR builds into `EXC_SECBUF` (RAM, 256 words) and B5_EXC_RDSEC copies whole words into the IDE buffer.
Rule: nothing QNICE writes into the IDE device's windows can be read back; build in RAM, copy with MOVEs. The
debugging aids stay for now: the `EX` report at every mount (the disk's extents, the count before, the result,
files, MAP0_END lo, the count after, spc, total, alblst, catblks, nn, vsects) and `X` + 8 hex digits. Fixed ROM
32723/32768 (45 words left), HEAP 0xC3E2 (334 words to the stack). Firmware-only from here: fw/patched8.bit.
**00:12: copying the files off the volume works and is fast (Steve) - the files' path through the engine's map
is right too. M9-exch-R6 + fw/patched8.bit = the REF. Next: the eject question (the Finder's Put Away on a locked
removable; a Finder eject is not seen by the firmware), write-back, a menu line, the debugging aids out of the ROM.**

### 2026-12-24 (00:15): the Exchange menu line and the state bits of all four targets

Steve's choice over an eject-driven remount: a menu toggle. config.vhd item 5 " Exchange" (`OPTM_G_EXCH` 12,
single-select, on by default; OPTM_SIZE 35, OPTM_DY 15, every later C_MENU_* index +1, `C_MENU_EXCHANGE` 5; the
menu's structure hash changes, so the settings file resets once and the remembered mounts have to be chosen
again). Firmware: `OSM_SEL_POST` on the toggle reads the state (`B5_EXC_ENABLED`: M2M$CFM_DATA bank 0 bit
MAC_OSM_EXCHANGE - the register reads back, qnice.vhd) and mounts (EXC_MOUNT) or takes the target away
(`B5_EXC_UNMOUNT`: flags 0, sectors 0; the files' extents stay in the map); every mount checks the setting
after its "off" steps, so the start-up honours it and a floppy remount keeps it off. Off then on = the refresh
after the folder changed. MENU_HEAP_SIZE 768 -> 800 (demand 770), HEAP_SIZE 12448 -> 12416 (HEAP 0xC3E2, 334
words to the stack); fixed ROM 32748/32768 - 20 words left, the `X` command and the `EX` report are the next
to go. Core: mac_scsi's `state_o` 12 bits - 5..0 as before, 7..6 ejected(3..2), 9..8 medium(3..2), 11..10
locked(3..2) (the floppy's and the exchange's), through mac_io/main/mega65 (cdc 12) into the SCSI device's
word 6 - the help menu can now see a Finder eject of the floppy or the exchange (not used by the firmware yet).
ELAB R6 OK; build M9-exchmenu-R6 incremental from M9-exch-R6 started 00:20.
**Build M9-exchmenu-R6 (00:50): incremental from M9-exch-R6, 30 min, +0.012 (hold +0.015) - the thinnest margin in a
while (a re-roll if the next one slips), 88.0k LUTs, 189 BRAM, the four expected Synth 8-4767, fixed ROM 32749.
Saved with fw/. Not on the board (ask first); the first boot resets the settings file (the menu grew).**
**On the board (01:01, fw/patched.bit):** the start-up honours the setting and the volume is there; the toggle itself
had a one-line bug on the first run (`B5_EXC_ENABLED` cleared R8 with an XOR AFTER the mask's AND - the XOR sets Z too,
so it always said "off" and every toggle ran the unmount; fixed in the patch). Then the real limit, the floppy line's
old one: switching the line off takes the target away, but NOTHING on the Mac looks at SCSI ID 4 after the boot - the
Finder keeps the cached volume and it stays "accessible"; on brings a medium nobody asks about. So the toggle's effect
is seen at the next restart, until the Mac side watches the target: the "MegaMac Floppy" extension (`CORE/flpdrv/
flpinit.c`, a DRVR polling ID 1 each second with TEST UNIT READY, posting the disk-inserted event, ejecting with
START STOP UNIT) generalised to a second drive on ID 4 - then off = the volume vanishes, on = it returns, and a
Finder eject works (ejected(3) in the state word; the firmware's off/on brings it back through the 0 -> n step).
That is the next piece (Mac-side, Retro68). M9-exchmenu-R6 + fw/patched.bit = the REF.
**Steve (01:15): skip the live toggle - the volume mounts always; changing the folder means the card comes out, so
a restart happens anyway. The menu line stays as built (on by default, effective at a restart); the extension's
second drive on ID 4 is parked with the write-back.**

### 2026-12-24 (01:25): the menu line comes out; the volume is an inbox

Steve: the line in the help menu would only confuse (its effect shows at a restart), so it comes out again -
config.vhd back to 34 items, the C_MENU_* indexes back, the toggle code and the two stubs out of the firmware
(fixed ROM 32722, HEAP 0xC3E2), the state bits of all four targets STAY in the core (mac_scsi's 12-bit word).
The settings file resets once more (the hash is the 34-item one again). And no write-back: the volume is an
INBOX (card -> Mac); the Mac's way out is FTP (Retro FTP Server) or the SD tool application. The outbox idea
(a writable HFS image exported into a card folder at restart) is noted here in case it is ever wanted; the live
HFS-to-FAT translation is not. Build M9-exchin-R6 next, incremental from M9-exchmenu-R6.
**Renamed (01:35, Steve): the folder is `/megamac/inbox`, the volume "MegaMac Inbox" (the code keeps "exchange"); README
got the user paragraph (read-only, one way, the limits, FTP / the SD tool for the other direction). Build M9-exchin-R6
(the menu line out, the name in, the state bits kept) started 01:33 from M9-exchmenu-R6; the bench passes with the name.**
**Build M9-exchin-R6 (01:38): incremental from M9-exchmenu-R6, 30 min, +0.055 (hold +0.015), 88.0k LUTs, 189 BRAM,
fixed ROM 32723. Saved with fw/. Not on the board (ask first); the card's folder has to be `/megamac/inbox` now.**
**M9-exchin-R6 on the board (01:55): "MegaMac Inbox" with the folder's files after a core restart = the REF.** The
first boot found no `/megamac/inbox` (the folder was still "exchange"); after the rename a Finder restart and the
short reset did nothing - the inbox is built by the firmware at ITS start (and after a Disk:/Floppy: mount), so the
re-read needs the long reset press or a power cycle; README says so now.

### 2026-12-24: the overnight idle test, and the morning's four fixes (build M9-morning-R6)

**The A/UX idle test on M9-pcring-R6: 10 hours, no hang.** 40 `t` samples from 02:04 to 11:59 (`~/Desktop/megamac/
aux-idle-2026-12-24/samples.log`): the fetch counter grew at a steady rate in every interval, 36 samples caught the
idle loop at PC $548DC and 4 kernel code, the SONIC's CR read $0018 (RXEN) throughout and the received-frame counter
advanced every sample (100-250 frames a quarter hour, the LAN's broadcasts) - the wire was alive, which the earlier
hangs needed. Not a proof of a fix (the hang runs were on the irqdbg-era builds, this one has the chip and SD fixes
since), a clean sample; the retired-PC ring stays armed on the loaded build.

Then Steve's list, one core build + the firmware:

1. **The inbox under A/UX: a write sink** (`mac_scsi.vhd`). A/UX's boot with the inbox target present hung in a loop
   (scsi_boot.txt of the night: WRITE(6) 16 blocks at LBA 128 of ID 4 -> DATA PROTECT -> REQUEST SENSE -> again, 464
   of 512 records): the kernel's HFS code writes the volume's MDB area whatever MODE SENSE says. Now target 3 TAKES a
   write's data (states `S_SINK_B0/B1`: DATA OUT of every byte, 256 words a sector, GOOD after the last) and drops it;
   the range check stays, the other targets' DATA PROTECT stays. Found on the way: the per-target sense array and the
   `v_u` index were still `0 to 2` from the floppy era - target 3's REQUEST SENSE indexed past the array (synthesis made
   something of it; the bench stopped with a range fault). `tb_scsi` has the inbox: the first command's UNIT ATTENTION,
   a two-block write taken with nothing reaching the board, a write past the end refused, a metadata read at vbase + 5;
   its state signal was still 6 bits (the 12-bit word of 2026-12-24 night had not been bench-run). PASS.
2. **Close Menu one column in** (Steve: "just a bit offset compared to the others"; seen on an HDMI capture of the
   menu). config.vhd's "no rows" sentinel `OPTM_ROWS := (0 => 255)` - but OPTM_G_CLOSE IS 255, so `optmLayout` tagged
   the Close Menu item (and the submenus' "Back to main menu", group 255 too) as a row option and `OPTR_PRINT` drew it
   at the option column. The sentinel is 254 now (OPTM_AVAIL's too). A build.
3. **The drive LED blinks** (`mega65.vhd` `p_hd_led`): an access lights it for 50 ms as before; while accesses keep
   coming it goes dark 50 ms in every 200 (`C_HD_LED_PERIOD/ON`), so A/UX's newfs or a 500 MB FTP get blinks at 5 Hz
   instead of standing solid like a hang (the 2026-12-22 install looked hung for that reason).
4. **The remembered Disk: mount that did not come back** after last night's core switch (the firmware mounted
   `disk.img` where the line had `disk aux.img`), and Steve's wish that the help menu sees a Finder eject of the
   floppy - one firmware piece, `B3_MNT_STEP` in bank 3, called from HANDLE_CORE_IO's slice every iteration:
   (a) mac_scsi's state word (SCSI words $8006; the firmware never read it before) is polled for a rising ejected bit
   of the CD (bit 5) or the floppy (bit 6) = a START STOP UNIT from the Mac (the Finder's trash drag, the floppy
   extension, A/UX's eject): the image goes as the menu's <No disk> does (DISK_EJECT / FLOP_EJECT), the line's STATUS
   to IDLE (the framework's poll shows <Load>), AUTO_NAMES cleared, the settings file's key to "-" - before, the line
   kept the name and the next core start mounted the ejected image again. A firmware eject raises no edge (mac_scsi
   clears the bit when the size changes), and a Finder restart's eject of an extension-mounted floppy now forgets it,
   as a real Mac's drive would. (b) A settings text changed OUTSIDE the menu is saved as soon as the menu is closed:
   `B3_MOUNT_NOTE`/`MNT_NOTE_PATH` set `MNT_SAVE_PEND`, the slice calls `ROSM_SAVE` when `OPTM_ACTIVE` is 0 -
   **M2M exception 30 `optm-active`**: `options.asm` HELP_MENU sets `OPTM_ACTIVE` (shell_vars.asm) before OPTM_SHOW
   and clears it after ROSM_SAVE, so the core's main-loop task keeps off the card (and the browser's buffers) while
   the menu runs. The remote control's mount/eject and the Finder ejects were saved only at the NEXT menu close
   before. Whether (b) explains last night is open: the Disk: line's mount closes the menu through HELP_MENU, which
   saves CFGS_DIRTY - the test is a core restart on the current firmware (asked of Steve); if the mount comes back,
   the loss was the night's sequence (exchin's reset of the file at its first boot + the interrupted load). Also:
   DISK_AUTO's open failure was silent - it logs "MOUNT: cannot open <path>" now (`B3_MNT_LOGF`), and a Finder eject
   logs "MOUNT: unit ejected by the Macintosh: n". Fixed ROM 32746/32768 (22 free), bank 3 to $9A16, HEAP $C3E5.
   The `X`/`EX` aids stay in the ROM (the `X` parse is 16 words; nothing needs the room yet).

Build M9-morning-R6 incremental from M9-exchin-R6 (mac_scsi, mega65 and config.vhd changed; the firmware rides in).
**Build M9-morning-R6 (13:18-13:40, 22 min): +0.055 (hold +0.015), 88.0k LUTs, 189 BRAM, the four known Synth 8-4767
hits only; fixed ROM 32746, bank 3 2592 words. Saved with fw/.**

**On the board 15:18 (Steve's go) = the REF:** the firmware's boot log says `MOUNT: cannot open /megamac/cd.iso` and
`/megamac/floppy.img` (the fixed names, nothing remembered for those lines - the first time a failed auto-mount is
visible) and the Disk: line reads `disk aux.img`: the remembered mount CAME BACK after this load. So last night's loss
was not the save path (the file held the key through the night's menu closes, or the test today saved it): the open
case is the interrupted load / the settings file reset at exchin's first boot, and the logging now tells the next time.
Close Menu sits in the column of the lines above it (HDMI capture `~/Desktop/megamac/menu-morning.png`). A/UX 3.1 boots
from aux.img with the inbox mounted - "MegaMac Inbox" on A/UX's desktop, the kernel's PCs then the idle loop at $548DC
within two minutes, `scr=0018` with frames arriving (`boot-morning.png`): the write sink holds. The LED's blink
looks right to Steve so far. **15:56, Mac OS 7.6.1 booted from the menu:** a Finder eject of the CD printed
`MOUNT: unit ejected by the Macintosh: 0001` and the menu line went to `<Load>` ("works") - the last check of the
round, the floppy being the same code per unit.

**A/UX's screen depth (afternoon):** A/UX had come up in 256 greys after restarts where 256 colours had been set.
Facts: A/UX's Monitors panel never writes the PRAM (two `pramdump.py` readings, greys and colours, byte-identical;
the VIA1-filtered ring held only the ROM's RTC clock reads at kernel PCs), it writes the `scrn` resource into
`/mac/sys/System Folder/System` (mtime = the minute of the switch, seen in CommandShell), and the ROM's own apply
routine (ROM $27BA0: per entry gdFlags from the record, then InitGDevice with the saved mode, unconditionally) is
not the one at fault. 16 colours, thousands and - on a clean restart - 256 colours all came back; the losses were
restarts after crashes (the System file's write still in A/UX's buffer cache). Not a core matter.

**The browser's fatal after a second mount (16:10, firmware only, fw/patched.bit):** under 7.6.1 Steve mounted a CD
from the browser, ejected it in the Finder (the new eject path logged `unit ejected by the Macintosh: 0001`, the line
went to `<Load>`), and the NEXT selection in the browser stopped the core with the framework's "File selected in the
browser not found, error 0002". Not the eject: `B5_EXC_MOUNT` (2026-12-23) changes the home card handle's directory to
`/megamac/inbox` to build the inbox volume and afterwards put it back to the ROOT - but the file browser keeps its
listing cached between two openings (`_S_CONT_CHECK` reuses `FB_HEAD`) and `LOAD_IMAGE` opens the chosen name relative
to the handle's CURRENT directory, so after any mount or eject (each remounts the inbox) a second pick from a subfolder
listing opened in the root. Now the handle's `FAT32$DEV_AD_1STCLUS` pair is saved at the mount's entry (`EXC_ADSAVE`)
and restored at every exit (`_EM_ADRES`, also behind a missing folder); `EXC_ROOT` is gone. RULE: nothing outside the
browser may leave the browser's card handle in another directory - save and restore the AD words around any
`FAT32$CD`. (A path `f32_fopen`, as PRAM_SAVE's, is safe: the library's CD_OR_OF opens without moving the handle,
or the PRAM saves of every Mac OS session would have broken the browser long ago.)

**And the same bug is the "disk= not remembered" of last night (16:20):** Steve's own switch (shut down, the Disk:
line to the other HD image, the Mac reboots itself) to 7.6.1 at 15:55 was not saved either - the reload at 16:05
booted A/UX again. `B3_PLI` runs `DISK_PREP` (which remounts the inbox: the handle to the root) BEFORE
`B3_MOUNT_NOTE`, and `MNT_PATHOF` builds the path by scanning the handle's CURRENT directory for the file's entry: an
image in a subfolder is not found in the root, `_MP_FAIL`, no note, the old key stays (silently). All of Steve's
HD images live in `/megamac`, so EVERY Disk: note since the inbox (2026-12-23) failed, and `disk=aux.img` is a key
saved before it: this morning's "the remembered mount came back" was that stale key, last night's "loss" the same
failure. The AD restore in `B5_EXC_MOUNT` fixes the three symptoms; the test is a Disk: switch followed by a core
reload. **Board 16:30 (fw/patched.bit):** a CD mounted from the browser, trashed in the Finder (the line empty in
the help menu), another mounted - the fatal is gone. **16:14: the Disk: switch to 7.6.1 and a reload of the bitstream came back in
7.6.1 with the remembered CD (the inbox report's disk extents 0045 -> 001C): the note is saved again. Fix
board-confirmed for all three symptoms; fw/patched.bit on M9-morning-R6 = the REF's firmware.**

**Transmit retest (16:40):** the REF carries the retired-PC ring and the freeze trigger (`pcring.py` reads sane PCs
on it; both went into mac_trace before the exchin build), so no core change: `HFE000000FE000000` armed on the running
board. Steve trashed Transmit's folder and preferences, reinstalled, had iCab up on amiga-news first (EtherTalk and
the browser configured, unlike the 23rd's tries): the application shows Purchase / Enter Serial, but the first-launch
registration window of the first install does NOT come back (its gate is elsewhere - another preferences file, or
Internet Config), and Enter Serial from the menu thanked him with no hang. Decision (Steve): parked like the idle
hang until something reproduces it; the trigger stays armed.

**The plan from here (Steve, 2026-12-24 16:50):** four speed items, then the 0.5 release: (1) the clock - 45 MHz,
the band being the data ATC's RAM-to-issue path; (2) the L2 - a store a clock and a line store, a MOVE16 line write
as two SDRAM slots, free-running slots, open row (the latency round 1 proposal's items 4, 5a, 5b, 5c); (3) a second
outstanding branch prediction, so a tight loop's branch is predicted every turn; (4) Quake - the span drawer and
the doubled scan-out register (built in M9-pf-R6, untested), then the board numbers. Then v0.5 from that REF.


### 2026-12-24 (evening): L2 and SDRAM latency, round 3 - the stores (items 4, 5a) begin

**Why:** Steve's plan of 16:50: the four speed items, then v0.5; the L2 items first. The round-1 proposal's items 4
(the L2's store pace) and 5a (a line write in two SDRAM slots) are the pair that moves the MOVE16 destination and
every dirty push: today a line store is unrolled into four queue entries that go in one every FOUR clocks (the L2's
store machine takes two clocks a store plus the hand-over clock), and on the SDRAM every longword write is ONE
16-state slot (two CAS into the open row), four slots a line = 23.6 CPU clocks, which the next line's read waits
behind. A dirty push is worse still: `ap040_cache.v`'s C_PUSH presents its four longwords as four separate stores
with a handshake each (`push_out` gives `m_line` = 0).

**The design (what is being built):**
1. **`ap040_l2.v`: a store a clock.** The store machine becomes a two-stage pipeline: the tag of store n is read in
   the clock it is presented (port B's tag read is combinational from `s_addr`), its lanes are written in the next
   clock while store n+1's tag is read - the tag RAM's port B is read-only for stores (the sweep and the
   invalidation write it), the data lanes' port B writes, so the two never meet. A crossing store (a long at offset
   13..15, a word at 15) takes one more clock for its second line and drops `s_rdy` in the clock it is presented
   (the island decides on `s_rdy` a clock ahead, as before). New output `s_quiet` = no store in flight: the
   island's lookups and allocations wait for it (`l2_srdy && !l2_swe` was that rule when a store held `s_rdy` low
   for its two clocks; now `s_rdy` stays high through a stream of stores). The island's store push needs only
   `l2_srdy` - back-to-back stores, one a clock. No line port on the L2: the unrolled pieces arrive one a clock,
   which is what the queue's push costs anyway.
2. **The island: the four pieces of a line store coalesce on the bus side.** The queue entry gets two bits (a
   piece of a line store, and which); the bus side, finding piece 0 of a RAM line at the head, waits for the four
   pieces (they are pushed in consecutive clocks: the prefetch entry is held back while a line store is presented,
   nothing else can get between them, and the head's pieces can never be blocked by a full queue because
   everything in front of the head has been popped), presents ONE fast-port line write (`fp_line` with `fp_we`,
   the other three longwords on a new `fp_wline[95:0]` output, threaded mac_bus.v -> main.vhd -> mega65.vhd ->
   mac_sdram.vhd -> sdram_ctrl's `fpWL`) and pops four. VRAM line stores (the ROM's MOVE16 copies into the screen)
   keep popping a piece per `fpv_wr` strobe - the adapter takes longwords.
3. **The L1's dirty push as ONE line store** (`ap040_cache.v` C_PUSH): the four longwords are in pbuf0..3 before the
   push starts anyway; present them once with `m_line`, `m_wline` = pbuf1..3, and take one ack (the island acks a
   line store with its fourth piece): four handshakes of ~4 clocks become one presentation and four pushes in
   consecutive clocks.
4. **`sdram_ctrl.v`: burst writes, a line in two slots.** The mode register's write-burst-length bit (bit 9, "single
   location") goes to 0: writes burst four words like the reads. A single write presents its word (or its two halves
   as burst words 0 and 1 - no second CAS) and masks the rest of the burst with DQM = 11 at states 4..8; a line
   write is two slots of ACTIVE + WRITE with auto precharge + four words each, as the line read is two slots, the
   acknowledge at the second slot's WRITE. Timing at 56.75 MHz (17.6 ns a clock, the IS42S16320F-7): a masked or
   full burst's last word is sampled at state 9.5, tWR 2 clocks and tRP 15 ns end at state 15.5, the next slot's
   ACTIVE is sampled at 17.5. The chipset slot (mac_sdram's writer) and the dm port's single writes mask the same way.
   Proof: a new chip-level bench, `CORE/sim/mac/sdram_chip.sv` (a 4-bank 16-bit SDRAM that decodes the command
   bus at its clock and checks tRCD, tRP, tRAS, tRC, tWR, tRFC, the burst and the DQM latencies, keeping the data)
   + `tb_sdram_ctrl.sv` driving the REAL controller's fp, dm and chipset ports against a reference array - the
   first bench of sdram_ctrl.v itself (the island benches model the port behaviourally; their models take the line
   write as two slots too).
The free-running slots (5b) and the open row (5c) come after these on the same bench. Measured on `run_lat.sh`
(whose runner now compiles `esp_model.sv`, and takes a fresh snapshot with `FRESH=1`) and `pipe4c.s`.

**First results (evening):** `tb_l2` passes with the pipeline cases (four stores in four clocks, a crossing store
with a store behind it, byte and word stores back to back). `tb_sdram_ctrl` - the controller against the chip
model - 840 checks, no data error, no timing violation (masked single writes, lines in two slots, the dm port's and
the chipset's writers, 214 refreshes between them); on the way the model had its read latency one clock late and
its read-valid flag cleared by a leftover branch (both the model's, not the controller's). `run_lat.sh` on the
island with the L2 pipeline, the piece coalescing and the push as a line (the fresh baseline = round 2's numbers):

| window | before | lat3 |
|---|---|---|
| 1..6 loads, code, MOVE16 strided / L2 sources | 12.5 / 37.6 / 24.9 / 25.0 / 18.1 | unchanged |
| 7 MOVE16, strided SDRAM source | 49.8 | 49.1 |
| 8 MOVE16, L2 source (the four destination writes were the floor) | 25.35 | **16.09** |
| 9 MOVE16 sequential, cold | 43.9 | **29.7** |

(the proposal said warm ~14, cold ~28). The battery and the elab check run next.

**Two holes the battery found (18:05, both fixed before the build):** (1) `tb_funimp_isl` tripped the L2's own
check "an allocation while a store to the same index is between its tag read and its write": the prefetch's
allocation is decided in clock t and writes the tag in t+1, and a store pushed in that same clock t is presented
to the L2 in t+1 - with the pipeline the store's tag read is in t+1 too, on the other port, and returns the OLD
tag, so the store's bytes miss the new line and the L2 holds a stale line (before the pipeline the store's tag
read came a clock later and saw the new tag; the check's old condition, `s_st != 0`, did not even fire for that
clock). Now `pf_alloc` is not decided in a clock that pushes a store (`!(n_go && n_write && !n_board)`). (2) The
stale battery's caches-off program timed out at its first marker: the walker and the fill have priority over
the master's request in the queue, so a table walk (or an instruction fill) could be pushed between two pieces of a
line store, and the bus side would coalesce the wrong four entries - the line written with a walker's words and the
walker's read swallowed as a piece, which is a deadlock. Now `ln_busy` (a line store with pieces still to push)
holds the walker and the fill back, and the bus side checks that the three entries behind piece 0 are its siblings
(piece bits, the line address, pieces 1, 2, 3 in order) before it coalesces - anything else goes as a single write.
RULE for the queue: an entry that the bus side interprets together with its neighbours must be pushed with nothing
between them, and the bus side must verify the neighbours anyway.

**Build M9-lat3-R6 (18:09-18:58, incremental from M9-morning-R6, NO_REF_SYNTH): +0.025 (hold +0.015), 88.8k LUTs
(+750), 189 BRAM, the four known Synth 8-4767 hits, no phantom loops.** Saved with fw/. It holds the L2 pipeline, the
piece coalescing with both fixes, the push as a line and the controller's burst writes, but NOT the handshake mark
(made after its synthesis had read the sources): **M9-lat3b-R6** = the mark, incremental from it. The second battery
(after the fixes): run.sh, dmastress 6/6, misalign, misalign_nc green; the stale programs green at 16 KB so far; the
caches-off stale program `p101_mxnc` times out at the bench's 60 ms default on the OLD sources too (marker 0 there,
marker 1 here: it is slow, not broken) - it runs with `+tmo=400` for the record. pfstress 6/6 green but its two
push cases' worst DMA coherency wait 2201 bus clocks (77 us) against 1469 / 1678 before and 141 against 370 without
pushes: the handshake waited for an EMPTY queue, which a push stream now keeps fed (the SDRAM drains a line in two
slots while the pushes arrive one a clock). **dc-mark:** the CPU side records its write pointer at the done toggle
(`c_dc_mark`), the bus side (`b_dc_mark`, registered; the toggle's three stages come later) lets the agent go once
its read pointer has reached or passed the mark (a distance above 8 = passed: the queue holds at most 8) with the
port idle and no pieces left to skip - the entries queued before the handshake have reached the port, which is what
the rule (sonic-coh) needs; the wait is bounded by the queue's depth instead of the sweep.

**Build M9-lat3b-R6 (19:00-19:38, incremental from M9-lat3-R6): +0.090 (hold +0.015), 88.8k LUTs, DRC clean;
saved with fw/ = the candidate.** The pfstress run of 19:10 compiled the mark in: the no-push case's worst DMA wait
141 -> 40 bus clocks, the push cases 2201 -> 1651 / 1962 (old 1678 / 1469): what is left is the cache's own CPUSHA
sweep serialising the agent's lookup (C_SWEEP/C_PUSH hold the coherency request until the sweep ends) - a cache-side
item for a later round: let the lookup in between the sweep's lines. Second battery complete: run.sh, dmastress 6/6,
misalign, misalign_nc, pfstress 6/6, upstream 86/86, funimp 16/16, rand 4 seeds; and a third battery on the final
sources with the mark (run.sh, dmastress 8/8 with worst DMA waits 32..48 bus clocks where they were 69..76, pfstress
6/6, funimp 16/16, rand 4 seeds): all green, 20:44. The stale programs green at 16 KB
except the caches-off variants (`p1_nc`, `p101_mxnc`, `p201_nc`: timeouts at marker 0/1 with the PC in the bench's
ROM-area code, the same on the old sources - a property of those variants, never part of the recorded runs).

**On the board (21:24, Steve's go): M9-lat3b-R6 boots 7.6.1 to the Finder with the disk and the remembered CD.**
Speedometer on 7.6.1 (NOT the reference system; a 7.5.3 run follows for the real comparison): CPU 2.58, Graf 0.86,
Disk 3.87, Math 30.43, PR 1.79; KWhet 10.29, Dhry 2.18, Towers 2.40, Quicksort 2.29, Bubble 1.98, Queens 2.01,
Puzzle 2.47, Permute 2.09, Int. Matrix 3.21, Sieve 2.48, integer average 3.14; FPU FFT 1.03, KWhet 1.35, Matrix 1.20,
average 1.19; B&W 0.87, 2 bit 0.74, 4 bit 1.07, 8 bit 1.80, 16 bit 2.05, Color Ave. 1.31 (the 7.5.3 reference on
M9-esp2/morning: CPU 2.51, integer 3.10, FPU 1.18, 8 bit 1.74, 16 bit 2.03, Color Ave. 1.32).

**Speedometer on 7.5.3 (21:33) = the comparison that counts, M9-lat3b-R6 against M9-morning-R6 = the REF now:** CPU
2.51 -> 2.58, Graf 0.84, Disk 3.60, Math 30.44, PR 1.75; KWhet 10.46, Dhry 2.22, Towers 2.42, Quicksort 2.29, Bubble
1.98, Queens 2.02, Puzzle 2.48, Permute 2.08, Int. Matrix 3.19, Sieve 2.49, integer average 3.10 -> 3.16; FPU 1.18 ->
1.19; B&W 0.87, 2 bit 0.75, 4 bit 1.12, **8 bit 1.74 -> 1.88 (+8 %), 16 bit 2.03 -> 2.18 (+7 %)**, Color Ave. 1.32 ->
1.36. The colour rows are the system's MOVE16 copy loop (its destination lines now two SDRAM slots instead of four),
the CPU and integer rows the pushes. Quake demo1 not measured yet. **Committed as the lat3 round.** Next in the plan:
5b (free-running slots) and 5c (open row) on tb_sdram_ctrl, then the second branch prediction.


### 2026-12-24 (night): round 3, items 5b and 5c - free-running slots and the open row (sdram_ctrl's scheduler)

**Why:** the round-1 accounting: a fast-port access waits 0..5.9 CPU clocks for the 7 MHz grid's state 0 (3 on
average), and every access ends with an auto precharge, so a line in the row just used costs two full slots again.
The grid is Amiga chipset legacy: in MegaMac the chipset port is mac_sdram's maintenance writer and the firmware's
read window (both hold a request for whole 7 MHz periods and are idempotent), the 16-bit CPU port carries the
island's misaligned accesses through cpu_cache_new (a handshake, no grid), and the fp/dm ports are toggles.

**The design: an event-driven scheduler on the same IOB timing.** `sdram_state` keeps running (sd_clk = its bit 0, a
56.75 MHz clock; no re-sync to c_7m any more), commands and write data go out in EVEN sysclk cycles and are sampled
at the end of the following odd one, read data is sampled at the end of odd cycles into `sdata_reg` exactly as
before (a READ issued in even cycle t has its words in sdata_reg at t+6, t+8, t+10, t+12). Per bank: open flag and
row, countdowns in SDRAM clocks for tRCD (1), tRAS (3), tWR (CAS+5 for the burst's last word + 2), tRP (1), and
"the read burst is out" (CAS+5) before a PRECHARGE; two bus countdowns: after a READ at t the next READ may go at
t+4 and the next WRITE at t+6 (one clock of turnaround behind the read's last word), after a WRITE at w the next
READ or WRITE at w+4; tRFC 4 after a REFRESH. An access is bank/row/column/words: the row open = CAS at once (the
open-row policy: no auto precharge, A10 = 0; a different row = PRECHARGE, ACTIVE, CAS), a line = two CAS four clocks
apart in the one open row. Reads in flight are a two-entry queue (`rb0` receiving, `rb1` issued) with their
captures routed to the fp/dm line registers, chipRD/chip48 or the TG68K cache's fill pulse; writes feed a
three-word data pipeline behind the CAS word. Refresh every ~2.25 us (a 256-sysclk timer, as the old 16-slot count):
PRECHARGE ALL once every bank's tRAS/tWR/read-out countdowns are at 0, REFRESH once tRP is, then tRFC. Priority: a
refresh due, the access in progress, then the chipset port (served once per presentation: `chip_done` until the
port goes idle), the write buffer, the fp/dm front end, the cache's read. The acks keep their meaning: a write at
its (last) CAS, a read at its last word. The init sequence is untouched. The chip model (sdram_chip.sv) gets the
bank-PRECHARGE-during-a-burst check and tRRD; bus contention shows as X in the data compare.

**Built and proven (22:00):** `sdram_ctrl.v`'s slot machine is the scheduler. On the way: the slot counter had
no reset value (the c_7m re-sync was what zeroed it in simulation), the read receiver waited one even cycle too
long (the first word is in sdata_reg three even cycles after the CAS cycle), and a single write must burst from
the longword's own column where a read bursts from its 8-byte half (the first version wrote the upper longword of
a half two columns low). `tb_sdram_ctrl`: 840 checks, no data error, no timing violation; the same traffic in 350 ms
of simulated time instead of 484, 1552 activates instead of 2307 (the open row), 155 refreshes.
**`tb_move16` runs the REAL controller on the chip model now** (sd_load/sd_sync copy the bench's image into and
out of `chip.mem`, the 16-bit bus path reads and writes the chip; `run_lat.sh`/`run_move16.sh` compile sdram_ctrl.v,
cpu_cache_new.v, sdram_chip.sv, dpram_stub.v; tb_lat_trace's S line shows the scheduler): `run_lat.sh`, lat3b ->
with the scheduler: 1 L1 hit 4.07 -> 4.06, 2 L2 hit 12.52 -> 12.23, **3 a strided SDRAM load 37.56 -> 29.77,
4 sequential loads 24.94 -> 19.01, 5 the code stream 24.97 -> 19.07**, 6 code from the L2 18.05, **7 MOVE16 strided
43.66 (49.13), 8 MOVE16 from the L2 16.08, 9 MOVE16 cold 29.68 -> 25.90**; a line read's toggle-to-ack 11.1 -> 6.6
bus clocks, the destination verified, no chip error. Round 1's proposal for 5b + 5c said -3 average per access and
half a line's cost in a stream: the strided load got 7.8, the sequential 5.9.

**Build M9-lat3c-R6 (22:06-22:41, incremental from M9-lat3b-R6) FAILED timing by 1.58 ns** on the 113.5 MHz
clock: the cache's read request through the selection's priority chain and address decode, the bank timers indexed
by the chosen bank, into the command and data registers - 11 logic levels and 7.3 ns of routing (the incremental
placement scattered the new cells). Fix: the selection is registered a cycle ahead (a chosen request goes into
`cur_*` in one even cycle, its first command follows in the next; the step logic sees registers only), and the
countdowns are exact (a value N-1 set in cycle t allows the action in cycle t+N; they were one cycle conservative).
`tb_sdram_ctrl` 840 checks clean, 137 refreshes (309 ms of traffic). Build M9-lat3d-R6 from M9-lat3b-R6 next.
`run_lat.sh` on it: 1 4.06, 2 12.17, **3 29.14, 4 19.00, 5 19.05**, 6 18.05, **7 40.01, 8 16.08, 9 22.62** (lat3b:
4.07 / 12.52 / 37.56 / 24.94 / 24.97 / 18.05 / 49.13 / 16.09 / 29.68) - the registered selection costs nothing visible
(the bus countdowns hide it) and the exact countdowns gain another clock or two; a line read's toggle-to-ack 5.8 bus
clocks (11.1 under the slot machine).
**Build M9-lat3d-R6 (22:43-23:08, incremental from M9-lat3b-R6): +0.042 (hold +0.018), 89.0k LUTs, saved with
fw/ = the candidate for the board.** Not yet loaded.
**On the board (23:15): M9-lat3d-R6 boots 7.5.3 to the Finder** - the ROM came in through the scheduler's
chipset port, the disk and the CD mounted. Speedometer 7.5.3 against lat3b: CPU 2.58 (2.58), Graf 0.83, Disk 2.98
(3.60; that row has swung 3.06..3.87 lately - to be repeated), Math 30.44, PR 1.71; KWhet 10.49, Dhry 2.22, Towers
2.42, Quicksort 2.28, Bubble 1.98, Queens 2.02, Puzzle 2.48, Permute 2.08, Int. Matrix 3.20, Sieve 2.49, integer
average 3.16 (3.16); FPU 1.19 (1.19); B&W 0.88, 2 bit 0.76, 4 bit 1.12, 8 bit 1.94 (1.88), 16 bit 2.16 (2.18), Color
Ave. 1.37 (1.36). Flat where the loops fit the caches, as the windows said; the scheduler's gains are the streams
that miss the L2 - Quake demo1 and the unstuff are the board measures still to take. M9-lat3d-R6 = the REF. Next in
the plan: a second outstanding branch prediction, then Quake. Noted for a later round: the cache's CPUSHA sweep
holding the DMA's lookup (~1650-1960 bus clocks worst in pfstress).


### 2026-12-24 (late night): bp2 - a second outstanding branch prediction

**Why:** the bp round's leftover: the BTB keeps ONE prediction outstanding (`m_v`, from the predicted fetch's issue
until ID takes the marked word), and a loop whose fetch runs a whole turn ahead of ID (the body fits the six-word
queue) has the next turn's fetch of its backward bne issued while this turn's marked word is still in the queue - no
lookup (`bhit` needs `!m_v`), the fetch runs past the bne, ID's taken guess redirects at emit: the short windows
alternate 5 and 6 clocks a turn (the .57/.58 fractions), ~0.5 a turn on every tight loop.

**Design (`ap040_inst_fetch.v`):** two prediction entries, m0 the older and m1 the newer; `bhit` needs only `!m1_v`;
a new prediction goes behind the older one. ID takes the marked words in fetch order, so the ending prediction is
always m0: its target and fetch address are what decode sees (`m_tgt`, `m_fa`, the qpc step at the marked word); at
the end m1 moves up (a new prediction in the same clock goes to m1 if m1 was occupied, else to m0); a redirect clears
both. The store-into-code ranges: [q_lo, m0_end) as before, then one superset range behind the first jump - from the
lower of the two targets to the higher of m1_end and fpc (two streams [m0_tg, m1_end) and [m1_tg, fpc) as one; a
store into the gap costs an unneeded flush, nothing else). `run_bp.sh` compiles the real controller and the chip
model now (tb_move16 needs them since 5b/5c); the baseline and the new windows run on two private copies.

**Quake demo1 on M9-lat3d-R6 (23:27, Steve): 968 frames, 105.40 ms a frame, 9.5 fps** - "320x200 (3D view 320x152),
320x200 doubled, scan-out, direct": the DAFB's doubled scan-out register (SCAN, 2026-12-08) in use on the board for
the first time, and the frame against the last records 124.19 ms (M9-esp2, the predictor on) / ~119 (lat2): -15 % /
-11 % for lat3 + the scheduler, where Speedometer's cache-resident loops showed nothing. The profile: screen 101.4 ms
of which R_RenderView 99.2 - setup + mark leaves 5.0, world BSP + edges 18.1, brush models 3.8, scan edges 51.7 (edge
sort + span gen 9.2, draw surfaces 42.5 = surface cache build 7.5 + spans/z/sky/water 35.0), alias models + sprites
10.0, view model 6.2, particles 1.7; 2D 2.2, blit 0.03, sound 2.0, client 1.7. The span drawer (35 ms, a third of the
frame) is the plan's Quake item.
**The unstuff on M9-lat3d-R6 (Steve, 00:20): about 4:38** (4:54 on l1k16, ~4:49 on lat2): the SDRAM path's 4 %, as Quake's.

**bp2's first run (`run_bp.sh`, baseline -> two predictions):** 2 beq never taken 5.57 -> 5.07, 3 always taken 5.07 ->
4.58, 7 taken 7 of 8 7.57 -> 6.71, 13 beq first 4.56 -> 4.06, 14 if/else-if 7.07 -> 6.08, 15 phases 7.14 -> 6.66 - the
half clock on every tight loop - but **4 alternating 5.57 -> 6.07 and 5 period-32 5.59 -> 5.92**. A speculative global
history in the fetch unit (the table entries carry "a conditional branch" and "backward", the lookup shifts the
guess into `gh_s`, the next index hashes with it, a redirect puts the real history back, an unspeculated branch's
outcome goes in at its resolution; `bpb` carried through id_t) did not change 4 (6.07) and made 5 and 7 worse (6.37,
7.38). The instrumented run (`BP2TRACE`: every lookup, issue, update and redirect) showed the real mechanism: every
direction verdict in window 4 is RIGHT, but the alternating beq's BTB entry is now in use (the loop's bne held the
one slot before), and the BTB knows only "taken last time": on a not-taken turn ID meets a BTB-marked word guessed
not taken, redirects to the fall-through and drops the entry (`fix`); on the next taken turn there is no entry, ID
redirects to the target and relearns - a redirect every turn. Fix (below): the fetch unit follows a BTB hit on a word
the direction table calls a conditional branch only if the table says taken; the counters arrive a clock after the
issue, so the jump is provisional for that clock (the fetch holds), then confirmed or cancelled (the in-flight
fetch keeps its words, the fall-through is the next address, the provisional entry is dropped, the BTB entry stays).
**The provisional jump (00:40) cost more than it saved** - run_bp: 9 the span body 10.1 -> 13.1, 14 the if/else-if
chain 6.1 -> 9.7, 13 4.1 -> 5.7, 3 4.6 -> 5.2, and window 4 still 6.10: the one-clock hold after every BTB hit is
not absorbed by the queue in the fetch-bound shapes, and the alternating case needs more than the hold anyway (the
not-taken turn still pays something). Both experiments reverted (`git checkout` of the four files, the two-prediction
edit re-applied); the speculative history and `bpb` are out, the trace prints too. **What stands: the plain second
outstanding prediction**, which wins half a clock to a clock on the loop shapes (2, 3, 7, 13, 14, 15) and loses half
a clock on the two data-dependent patterns in a tight loop (4, 5) - noted in the fetch unit's header as a known cost;
the proper cure is a BTB hit qualified by the direction table AT the fetch, which needs the table read a clock
earlier (the next fetch address instead of the fetch PC register: fpc + 4 or the BTB's target, both flops - a later
round). Battery, stale, elab on it; then the build.
**Build M9-bp2-R6 (23:47-00:29, incremental from M9-lat3d-R6): +0.023 (hold +0.018), 89.2k LUTs; saved with fw/.**
run_bp.sh on the final sources = the first bp2 run (2 5.07, 3 4.58, 4 6.07, 5 5.92, 7 6.71, 13 4.06, 14 6.08, 15 6.66,
the rest as the baseline); elab clean; the battery runs (run.sh and dmastress green so far). Not yet on the board.
**Battery on bp2 (01:12): run.sh, dmastress 8/8, misalign, misalign_nc, pfstress 6/6 (the same worst waits as lat3d),
upstream 86/86, funimp 16/16, rand 4 seeds - no failure, no mismatch; stale 16 programs green at 16 KB, the three
caches-off variants time out as they always have.** M9-bp2-R6 is ready for the board (ask first).
**On the board (01:14): M9-bp2-R6 boots 7.5.3 to the Finder.** Speedometer against lat3d: CPU 2.58 (2.58), Graf
0.84, Disk 2.96 (2.98), Math 30.44, PR 1.71; KWhet 10.49, Dhry 2.22, Towers 2.42, Quicksort 2.35 (2.28), Bubble 1.98,
Queens 2.02, Puzzle 2.48, Permute 2.08, Int. Matrix 3.20, Sieve 2.54 (2.49), integer average 3.18 (3.16); FPU 1.19;
B&W 0.89, 2 bit 0.77, 4 bit 1.13, 8 bit 1.94, 16 bit 2.21 (2.16), Color Ave. 1.39 (1.37). M9-bp2-R6 = the REF.
The Disk row - 3.60 on lat3b, 2.98 and 2.96 on the two scheduler builds - is DROPPED (Steve, 2026-12-25 01:30): the
tray card runs in SPI mode after a JTAG load unless it was re-inserted (M2M exception 29's note) and in native 4-bit mode
otherwise, and the Disk row measures the card, not the SDRAM; the controller's 16-bit CPU port keeps no open question.
**Quake demo1 on M9-bp2-R6 (Steve, 01:27): 105.35 ms a frame, 9.5 fps = lat3d's 105.40** - the second prediction is flat
there (spans 35.02, world BSP 18.02, surface cache 7.50, alias 9.98, edge sort 9.18, gun 6.17, setup 4.94, brush 3.82,
sound 2.12; the frame is 968 frames of demo1 at 640x480). Next of the plan: Quake's span drawer.

**The span drawer sized (2026-12-25 01:50, from the replay `~/megamac-builds/quake-r2` run h0 = the release program at full
height on the l1k16 + predictor RTL, six demo1 frames, `lst.py h0 ... D_DrawISpans`):** `D_DrawISpans` is 29.5 ms a frame of the
replay's 121.3 (the board's 35.0 "spans, z, sky, water" adds Turbulent8 + its span 4.1 and D_DrawBatch/D_SetISpans 2.4).
Inside it, per frame: the pixel loop 11.7 ms (six instructions a pixel, 1.8 clocks each = 10.1 a pixel for 48,640 pixels;
the 0.8 above the instruction count is the texel line misses on the `or.w` before each `move.b (a5,dN.l),(a1)+`), the
z fill 5.4 (the pair store `move.l d0,(a2)+` waits 4.1 clocks in the write buffer: the z-buffer's lines miss and drain, 0.9 ms;
the span-to-span branch 32 clocks = the next span record's miss + a push, 1.3 ms), and the PER-SPAN PATH 12.3 ms = 273 clocks
for each of the ~1,650 spans (29 pixels a span on average, half of them 16 pixels or shorter): ~165 instructions and two
20-clock DIVU.L (the start and the end point of every span, a third for every 16..64-pixel block) - 2.4 ms in the divides
alone. No single lever: a reciprocal table + Newton step for the divides ~0.8 ms, the z fill as MOVE16 line stores ~1 ms, a
cheaper short-span path (the gradient from q^2 instead of a second end point) ~0.5 ms, and a rewrite of the per-span path
might reach -4..-5 ms more with the picture to re-verify (CRCs). Together -6..-7 ms of 105 = ~6 % at best for a day of
assembly, the same gain the 45 MHz clock would give the whole machine. Decision pending with Steve ("if we can, sure, if
not we move on").

### 2026-12-25 (night): the clock - the band on M9-bp2-R6, and idgather

Steve: "Move on, 45 MHz" (the drawer parked at its sizing). **The band, measured again** (`~/megamac-builds/M9-bp2-R6/tim/band.tcl`:
`report_timing -slack_lesser_than 2.2 -max_paths 1000 -unique_pins` on the post-route checkpoint; the cap of 1000 is hit
inside 1.8 ns, histogram in 0.2 ns bins from 0: 92, 110, 74, 103, 91, 135, 133, 97, 165): 819 of the 1000 start at the data
ATC's fast-path RAM (`g_dfp.datc_reg_1`), 145 at the main ATC RAM (`atc_ram/mem_reg_3`), 21 at EA-fetch's class register, 13
at ID's source-register field. By sink: the instruction fetch's registers (`q` 126, `m0_*` 188, `m1_*` 94, `f_fa` 39, `fpc` 32,
`qh/qc/qm/qv/qerr` ~100, `infl*`) and the fetch address into the bus unit (`mem_addr` 64, `ifp_a` 35, the instruction
RAMs' addresses ~90) = about 770 paths of ONE chain: the fast path's verdict (`dfp_pa` -> `dfp_rdata`, 17 ns) -> the read's
answer into EA-fetch (`rd_data_c` -> `rts_odd`/`rdz_pc`) -> `eaf_stall` (21 ns) -> `ea_stall` -> ID's `consume_nf`/`emit` ->
its redirect (`id_redirect_valid`, or EA-calc's `eac_redir_v` gated by the same stall) -> IF's request, the fetch issue
(`f_req` -> `f_gnt` -> the BTB's new prediction `m0_*`, `fpc`, `infl`) and the fetch address -> `mem_addr` (28 ns at 23.79
+ skew). The other two: the main ATC's verdict into the read queue (`dq_a` 36, `sp_*` 67, `mem_wdata` 17; min 0.91 ns) and the
early read's address into the forwarding search (`fw_data` 32, `fw_ok`; min 0.41: regfile read -> EA add -> `dfp_addr` ->
the compares). 45.4 MHz (1135/25, 22.03 ns) needs 1.76 ns on all three; 43.65 (1135/26) 0.88.

**idgather** (`ap040_decode.v`, `ap040_ea_calc.v`): nothing IF takes from ID hangs on THIS clock's stall any more. ID keeps
gathering a completing instruction's words into `wbuf` under a stall (exactly its `tot`; a faulted one all offered), holds
it (`rdone`) and emits it when the stall ends; its redirect (a predicted branch, an RTS the RAS predicts, a marked word
ending another instruction) and the BTB's learn/fix happen in the COMPLETION clock (`cplt1 = done_i && !flush && !rdone
&& !bad_mk`), once, with the direction table's counters and `bnt` of that clock latched (`h_*`) for the emit. So
`consume`/`consume_nf` lose their `stall_in` term (a held instruction takes nothing: `need` is 0), `mk_in` too, and
`id_redirect_valid`/`learn`/`fix` use `cplt1` instead of `emit`; `emit` itself still needs `!stall_in` (the hand-over
register). EA-calc's JMP/JSR redirect (`eac_redir_v`) fires in the first clock the target is known whether or not EA-fetch
takes the instruction (`eac_rdone` until it moves on, `!ea_stall`); older redirects (flush) still win. First red: the stale programs jumped to garbage at an RTS after a `jsr d16(pc)` - EA-calc's redirect now fires while the
JSR still waits in ID's output register (the hand-over register id_o), and the flush that redirect raises (`flush_id`)
cleared that register: the JSR was never executed, its return address never pushed. ID now has `flush_out` (the core's
`flush_eac`: the redirects OLDER than the instruction in id_o) for the output register and `flush` for its gathering
state; and bad_mk, which may fire under a stall now, no longer clears the output register either. p30 green with it
(a lesson on the way: `run_stale.sh build` compiles the copy `prep` made, so a source edit needs `prep` again).
Benches running on that: run_bp, the battery, stale, and the pipe/lat windows old (git HEAD) against new (`pipewin.sh`).
**Benches on idgather (02:14-):** run.sh 24 passes, dmastress, misalign and misalign_nc green, run_bp's fifteen windows
identical to bp2's (three within 0.01 of a clock), pipe.s and pipe4 old against new within a few clocks of 10^4..10^5
(clock-neutral where nothing stalls, as intended); the stale suite green so far but for the known caches-off timeouts;
elab_check clean. **Build M9-idg-R6** (idgather at 42.04 MHz, incremental from M9-bp2-R6, NO_REF_SYNTH): **met timing
at +0.089** (cpu_clk +0.089; bp2 +0.023), 89,083 LUTs, 189 BRAM, Synth 8-4767 x 4 as expected. Saved with fw/; its band
measured next (`~/megamac-builds/M9-idg-R6/tim/band.tcl`).
**The band on M9-idg-R6 (03:24, the same analysis):** the data ATC's fast-path RAM is GONE as a source (1 path of the
1000; 819 before). What remains inside 2.0 ns (histogram 8, 153, 122, 111, 131, 99, 63, 107, 112, 94): (1) 429 paths from
EA-fetch's class register through EX's ALU and flags (`fw_ccr`: a Bcc's condition from the CMP in front of it, forwarded)
-> `br_taken`/`bp_res_taken` -> `redir_now` -> **`eaf_redir_soon` -> `fetch_hold` (IF_SOON)** -> `f_req` -> the fetch issue
and the BTB's new prediction (`m0_*` at +0.089, `f_fa`, `fpc`, `mem_addr`): the gap-clock hold carries the branch resolution
into the fetch request - IF_SOON = 0 removes it (the 2026-12-07 hang under it is being retested); (2) 407 paths from IF's
own `qcnt` -> `q_v0` -> ID's `avail` -> the length and instruction decode from the offered words (`lenf`/`decf`, 10 ns) ->
`complete`/`cplt1` -> `id_redirect_valid` (24 ns) -> **IF's queue entries** (`q`/`qh`/`qc` D and CE: the redirect's clearing
of every entry, +0.147) and `m0/m1`; (3) 120 from the main ATC into the read queue (`dq_a`, `sp_*`, `mem_wdata`; min 1.45
now); (4) 43 from EX's `sr_v` through `ra_c` (which A7) -> the regfile read -> EA-fetch's `rd_addr` -> `dfp_addr` -> the
forwarding compares -> `fw_data` (+0.188): the early read's address formed and searched in one clock.
**Queue by count (`ap040_inst_fetch.v`):** a redirect empties the queue by `qcnt` alone - the per-entry clearing of
`qerr/qm/qv` under `redirect_valid` is gone (entries behind a count of 0 are never read: ID's `avail`, `mk_in` and
`consume_nf` are 0, the first words to arrive are written at index 0); 83 + 48 + 10 of (2)'s paths ended at those D inputs.
**The upstream suite's `tb_ap040_pipe_sup` failed on idgather** ("BSR broken in user mode"): the BENCH's word bound -
IF's `PROG_WORDS` (40 there; no bound in the real core) counts words handed to ID, and a held instruction's words that a
flush then drops (each serialising MOVEC's successor, five times) now count too, so IF handed ID nothing after the MOVE
to SR. ID exports `dropped` (wcnt at a flush or bad_mk) and IF takes it off `issued`: 86/86 again.
**pipe4 old -> new:** windows 1, 2, 10, 11 (the C calls) 33938 -> 32914, 27834 -> 26810, 33863 -> 32838, 27722 -> 26700
(-3 %), the rest identical; pipe.s identical.
**IF_SOON = 0 (03:45):** on today's RTL the six DMA-stress cases pass with the gap-clock hold off (the 2026-12-07 hang at
$BA1C does not come back: the fetch issued in the gap clock is dropped by the redirect as any fetch in flight), so 0 is the
default now in the island, the compat and the core. **The clock: `clk.vhd` CLKOUT2_DIVIDE 27 -> 25 = 45.4 MHz** (1135 MHz /
25; the XDC's generated clock follows the MMCM; nothing but comments and `lat_events.py` named the 42.04). The final sources
(idgather, flush_out, dropped, the queue by count, IF_SOON 0, 45.4 MHz) go through the whole set again: battery, stale,
run_bp, pipewin, elab_check - then the build.
**M9-clk45-R6, the fresh build at 45.4 MHz (04:0x-):** the FIRST placement met SETUP - WNS +0.143 - and failed the
HyperRAM's RWDS hold by 19 ps (WHS -0.019, the read-capture hold gate the script re-rolls for, as M9-fpout2-R6's three
re-rolls did); re-roll 1 (place ExtraTimingOpt) running. So the island's band fits 22.03 ns after idgather + the queue by
count + IF_SOON 0, with margin to spare on the first try. The final-source benches so far: run.sh, dmastress, misalign,
misalign_nc (15 min: with IF_SOON 0 it runs right at the runner's 900 s limit - the first standalone try printed no verdict,
a rerun with an hour passed in 15 min), run_bp identical, pipe.s identical, upstream 86/86 (before IF_SOON 0; rerun in
the battery), elab clean; pfstress, upstream, funimp, rand, stale and pipe4/pipe4c/lat still running.
**The final-source battery (03:45-05:12) is green:** run.sh, dmastress 6/6, misalign, misalign_nc, pfstress, upstream 86/86,
funimp 16, rand 4 seeds - no FAIL, no MISMATCH; run_bp identical, pipe.s identical, pipe4 -3 % on the C-call windows.
The 45.4 MHz build: the first placement RESULT TIMING-FAILED WNS +0.031 / WHS -0.019, re-roll 1 WNS +0.143 / WHS -0.019
(the same RWDS hold both times), re-roll 2 (place ExtraTimingOpt) running.
**Windows on the final sources (pipewin, old = bp2's RTL):** pipe.s and lat.s identical in every window (within a clock or
two of 10^4), pipe4 windows 1/2/10/11 -3 % (33938 -> 32914, 27834 -> 26810, 33863 -> 32838, 27722 -> 26700: the C call
frames, where a completing instruction waited for the stall before), pipe4c the C call 33867 -> 32843 and the Byte sieve
193960 -> 193448, the rest identical; run_bp identical. Nothing worse anywhere.
**The RWDS hold lottery (04:00-07:30):** the 45.4 MHz re-rolls land setup and the HyperRAM read-capture hold
independently - roll 1 +0.143 / -0.019, roll 2 +0.055 / -0.128, roll 3 +0.047 / -0.044, roll 4 setup -0.785 with the hold
at +0.049 - and the gate needs both (HR_HOLD_MIN 0.050: the 12 ps builds showed sparkles, 2026-11-01). A REF chain
inherits a good I/O placement; a fresh build rolls it. So **REF_REUSE** (`impl_margin.tcl`, `docker-build.sh`): a
`get_cells` filter whose cells are reused AND FIXED from the reference checkpoint (`read_checkpoint -incremental
-reuse_objects -fix_objects`) while everything else places fresh with the normal margin - here
`IS_PRIMITIVE && (NAME =~ *i_hyperram* || NAME =~ *hr_rwds*)` from M9-idg-R6 (hr_rwds hold 0.23 along bp2's chain).
Running in the worktree `~/megamac-wt5` (b70ef54 + the uncommitted sources) beside the main checkout's re-rolls.
**M9-clk45-R6 MET on the first placement with REF_REUSE (07:51, 31 min): WNS +0.154, WHS +0.036, hr_rwds read-capture hold
0.247 ns** - the island at 45.4 MHz (22.03 ns) with the HyperRAM block's placement fixed from M9-idg-R6. The main
checkout's lottery (re-roll 4 at setup -0.785 after routing) is stopped. Saved as `~/megamac-builds/M9-clk45-R6` with fw/.
NOT loaded: Steve's call.
**M9-clk45-R6 on the board (Steve loaded it 11:34; Finder up; Speedometer 7.5.3 at 11:44, bp2 in brackets): CPU 2.79
(2.58), Graf 0.86 (0.84), Disk 2.99 (2.96), Math 32.89 (30.44), PR 1.78 (1.71); KWhet 11.39 (10.49), Dhry 2.45 (2.22),
Towers 2.62 (2.42), Quicksort 2.56 (2.35), Bubble 2.16 (1.98), Queens 2.20 (2.02), Puzzle 2.72 (2.48), Permute 2.31
(2.08), Int. Matrix 3.47 (3.20), Sieve 2.75 (2.54), integer average 3.46 (3.18, +8.8 %); FPU FFT 1.11, KWhet 1.48,
Matrix 1.29, FPU average 1.29 (1.19); B&W 0.91 (0.89), 2 bit 0.78 (0.77), 4 bit 1.17 (1.13), 8 bit 2.03 (1.94), 16 bit
2.27 (2.21), Color Ave. 1.43 (1.39); headline 1.432. The clock's 8.0 % on every CPU-bound row, idgather's share on top of
it in the integer average; the colour rows (the VRAM path, the main clock) +3 %. M9-clk45-R6 = the REF.** The stale suite's
generated set (148 programs x 2 configurations) is still running: 78 passes, 11 timeouts (all caches-off variants, the
known class), 0 failures at 11:40. Quake demo1 and the unstuff on it still to take.
**Quake demo1 on M9-clk45-R6 (Steve, 11:47; bp2 in brackets): 97.01 ms a frame, 10.3 fps (105.35, 9.5: -7.9 %)** - the
clock's share on a CPU-bound frame: spans/z/sky/water 32.31 (35.02), world BSP + edges 16.57 (18.02), surface cache 6.93
(7.50), alias 9.18 (9.98), edge sort 8.42 (9.18), gun 5.65 (6.17), setup 4.58 (4.94), brush 3.49 (3.82), 2D 2.06, sound
1.88 (2.12); 968 frames, 320x200 doubled, scan-out, direct. The 1.0 release program, unchanged.

### 2026-12-25 (midday): the 512 KB L2

Steve, with 176 of 365 block RAM tiles free on M9-clk45-R6 and the 3D unit dropped for good ("a Quadra never had one"):
the L2 to 512 KB. `mac_bus.v` `.L2_IDX(15)` (14 = 256 KB since 2026-10-26, when the tiles were kept for the 3D unit and
Ethernet; M5-64a-R6 ran 512 KB once; `ap040_l2.v` is parametric, tag 28 - IDX bits, the reset sweep 2^IDX clocks). The
island benches tb_dmastress, tb_move16 and tb_funimp_isl follow the board (L2_IDX 15; tb_l2's default is 15, the stale
suite's board15 is it). The record's expectation: the Quake replay of 2026-12-08 gave 512 KB "2..3 % at best with a warm
L2"; MacBench 17 -> 18 on 2026-10-26. Build M9-l2k512-R6 fresh at 45.4 MHz with REF_REUSE from M9-clk45-R6: **met on the first placement, WNS +0.014**
(tight), WHS +0.013, hr_rwds hold 0.247 (the reuse works a second time), 88,567 LUTs, **259.5 block RAM tiles** (189
before), Synth 8-4767 x 4. dmastress on the 512 KB island green (6/6 + misalign + auxbf; misalign_nc rerun with an hour).
Saved with fw/; the mouse build goes incrementally from it. NOT loaded: Steve's call.
**The unstuff on M9-clk45-R6 (Steve, 12:10): about 4:14** (lat3d/bp2 ~4:38, l1k16 4:54, r5h 4:58, r4b 5:53, r3b 8:06):
-8.6 %, the clock's share again - the three board numbers of the round all say the island simply runs 8 % faster.

### 2026-12-25 (afternoon): a 1351 mouse and the smoothing toggle (mouse-1351)

Steve, after Marathon at 100 % held ~11 fps but the mouse felt odd: can MegaMac take z486's mouse detection so that Amiga
mice AND 1351 mice work - and make the smoothing a help-menu toggle; both go into 0.5. **`mac_mouse.vhd`** (from z486's
`pc_mouse.vhd`, the PS/2 half left there): the paddle lines (POT X pin 9, POT Y pin 5; `main_pot1_x/y_i` arrived in
mega65.vhd from the framework all along, inverted, an open line 0) read mid-range (a SID value of 4..251) for G_DETECT_MS
(100 ms) make it a 1351 (`c1351`), open for five times as long or a step on pins 2..4 an Amiga mouse again; a reading
(settled 8 clocks after the framework's per-bit crossing) moves the mouse by the difference of the SID value's bits 6..1
to the last one (-32..31 an axis; x right +, y up + as z486 measured with a mouSTer in c1351 mode, ADB's dy down + so
dy -= it); in 1351 mode the quadrature decode is off (pin 1 is the right button then, which the Mac has no use for), pin
6 the button in both. **Smoothing** (`smooth_i`): a reading's counts go out one a tick (~1 us), evenly over the time the
reading before took to come (z486's p_smooth DDA, at most ~16 ms; a reading every ~10 ms) - the ADB report every ~11 ms
otherwise takes two readings at once and none the next; off, a reading lands whole. Generics `G_CLK_HZ` (28.375 MHz)
and `G_DETECT_MS`. Threaded: main.vhd `pot1_x_i/pot1_y_i/mouse_smooth_i`, mega65.vhd `C_MENU_MOUSE_SMOOTH` = 31. **The
help menu:** " Mouse smoothing" at line 31 (OPTM_G_MSMOOTH 12, single-select, on by default), Debug/About/Close move to
32..34, OPTM_SIZE 35; `MENU_HEAP_SIZE` 768 -> 800 (demand ~778 by the firmware's formula, 754 by a recount - both fit),
both `HEAP_SIZE` -32. The settings file's signature changes with the menu: the saved settings AND the remembered
disk=/cd=/floppy= mounts are reset once at the first boot of the new core (cfg-signature). Bench `tb_mouse_1351.vhd`
(in run.sh; G_CLK_HZ 1 MHz, G_DETECT_MS 5): the Amiga steps, the detection at 5 ms, a reading whole (+3/-3), the switch
back on an H step, the smoothed reading (0 of 3 after 100 us, all after 20 ms), the button - PASS; tb_mac_mouse_ext still
PASS. A 1351's directions are UNMEASURED on the board (z486's convention taken); if an axis runs backwards, a flip is a
one-line change. Goes into the build after the 512 KB L2's.
**M9-l2k512-R6 on the board (Steve loaded it 12:53; Speedometer 12:57): identical to clk45** - CPU 2.79, integer average
3.46, FPU 1.29, colour 1.43, Disk 3.01 (2.99); Speedometer's loops fit the 16 KB L1s and never see the L2's size (as on
l1k16 -> lat2). The streaming tests decide: Quake demo1 and the unstuff.
**Build M9-mouse-R6 (incremental from M9-l2k512-R6, 89.5 % of the nets reused): met, WNS +0.034 (the reference's +0.014
passed on and a little more), WHS +0.013, hr_rwds hold 0.247.** Saved with fw/ (the 35-item menu's firmware). NOT loaded.
At its first boot the settings file is re-created (the menu's signature changed): the HDMI/monitor choices and the
remembered disk/cd/floppy mounts have to be picked once more.
**Quake demo1 on M9-l2k512-R6 (Steve, 13:36): 94.26 ms a frame, 10.6 fps (97.01 / 10.3 on clk45: -2.8 %, the 2026-12-08
replay's "2..3 % with a warm L2" to the decimal):** spans/z/sky/water 31.60 (32.31), world BSP + edges 16.03 (16.57),
surface cache 6.55 (6.93), alias 8.94 (9.18), edge sort 8.35 (8.42), gun 5.51 (5.65), setup 4.46 (4.58), brush 3.46
(3.49), sound 1.80 (1.88). **M9-l2k512-R6 = the REF** (boots, Speedometer flat as expected, Quake -2.8 %); the unstuff on
it still to take.
**The unstuff on M9-l2k512-R6 (Steve, 13:50): about 4:13** (4:14 on clk45): flat - StuffIt's decoder is in the L1s and its
tables are read back from the 256 KB already; the L2's size shows in Quake alone.
**M9-mouse-R6 on the board (Steve loaded it 13:51; the settings file re-created, the mounts picked once): "both mice work"**
- the Amiga mouse and the 1351 (the directions as z486's convention, no flip needed), and Marathon at 100 % "barely drops
under 13 fps now" (~11 on clk45: the 512 KB L2 suits its frame copy and sprites). M9-mouse-R6 = the REF. The smoothing
toggle's effect on the feel is not separately reported.

### 2026-12-25 (14:00): the mouse speed and the Mouse submenu (mouse-speed)

Steve: take z486's mouse speed too and make a Mouse submenu with the speed and the smoothing. **`mac_mouse.vhd`**: z486's
`faster` - every count of either mouse (a quadrature step, a smoothed count, a whole reading) times 1, 1.5 (every other
count doubled, `half_x/half_y`), 2 or 3 (`speed_i`, 2 bits), then the +/-63 clamp; p_dec forms the port's counts
(`d_x/d_y`) first and scales once. **The menu:** " Mouse: %s" submenu at line 31 (the standard summary shows the first
group's choice: "Mouse: 1x"), headline "Mouse", the speed radio 1x / 1.5x / 2x / 3x (33..36, OPTM_G_MSPEED 13, 1x
default), a line, " Smoothing" (38, OPTM_G_MSMOOTH), a line, "Back to main menu" (40); Debug/About/Close at 41..43,
OPTM_SIZE 44. mega65.vhd `C_MENU_MOUSE_15X/2X/3X` (34..36) -> `main_mouse_speed` -> main.vhd `mouse_speed_i`;
`C_MENU_MOUSE_SMOOTH` 38. `MENU_HEAP_SIZE` 800 -> 928 (44 items, 3 submenus: demand ~899 by the firmware's formula, 875
by the recount), both `HEAP_SIZE` -128. The settings file resets once more. Bench: tb_mouse_1351 with the three speeds
on the Amiga steps (6, 8, 12 for four) - PASS, tb_mac_mouse_ext PASS. Build incrementally from M9-mouse-R6.
**The window (Steve's photo of M9-mouse-R6's menu, 14:20): "Close Menu" sat on the bottom border** - the main page has 15
items now and the headline's separator (OPTM_HEADLINE_LINE, no item of its own) takes a row: `OPTM_DY` 15 -> 16 (the
HDMI page is 12 rows, Monitor 11, Mouse 10). **Build M9-mouse2-R6 (the Mouse submenu with the speed, OPTM_DY 16;
incremental from M9-mouse-R6): met, WNS +0.038, WHS +0.013, hr_rwds 0.247.** Saved with fw/. NOT loaded.
**M9-mouse2-R6 on the board (Steve loaded it 15:03): "mouse speed works"; the submenu and the taller window as built.
M9-mouse2-R6 = the REF.** Steve: find a better roll (the margin since l2k512 is +0.014..+0.038), then the 0.5 release
notes and the README.

### 2026-12-25 (15:30): A/UX does not boot at 45.4 MHz - its delay calibration wraps (self-loop)

Steve: "A/UX actually 3.1, but not sure it loads anymore". On M9-mouse2-R6 the Mac spun at $55D12..$55D64, SR $2708, no
VRAM or Ethernet activity, the ring full of VIA1 T2 reads (the low byte down by 2 a turn, the high byte $6D). The code
(`ramdump.py -d 0x55D00`): A/UX's delay calibration - `add.w d2,d2` doubles a 16-bit count, `jsr ([a2])` runs `dbra
d0,*` d2 times between two T2 reads, `cmpi.w #$492,d1 / bcs` doubles again until the run lasts $492 = 1170 VIA ticks
= 1.494 ms (783.36 kHz). Our island runs a self-looping dbra at 2.06 clocks a turn (bp.s window 10, the BTB's path):
32768 turns = 1.487 ms at 45.4 MHz - under the 1.494 by 0.4 % - so d2 doubled once more to 65536, wrapped to 0, and the
loop never ended (d0 = 0: one turn, 0 ticks, double 0 ...). At 42.04 MHz the same 32768 turns took 1.605 ms and the
calibration ended there (A/UX booted on every build up to bp2); a real 68040 takes 3 clocks per taken DBcc (2.46 ms
per 32768 at 40 MHz) and never meets this. **Fix (`ap040_decode.v` `self`):** a branch whose target is its own
address gets no BTB entry (learn and fix both) - nothing but a delay loop branches to itself - so each turn goes
through ID's own redirect (4..5 clocks: 32768 turns ~3 ms, the calibration ends with margin). Every other loop is
untouched (the BTB serves branches to other addresses as before). run_bp on it: window 10 (`dbra d7,.l`) shows the
new cost; the rest must be identical. The two placement rolls restarted with it (and CORE_VERSION "0.5").
**Three tries for the 3 clocks (15:40-16:20, bp.s window 10 = `dbra d7,.l`):** (1) no BTB entry for a self-branch: 2.06
still - the loop was never the BTB's, ID's own redirect refetches the word in two clocks as well; (2) ID holds the
completion one clock: 2.06 - the hold fell into a stalled clock, and with the BTB entry IF fed the queue with the next
copy of the word every clock anyway, so the loop ran at ID's consume rate; (3) the emit held one clock instead: 2.06 -
the emit only shifted, the period is the refetch's. **What works: (1) + (2) together** - no BTB entry (each turn needs a
real redirect: two clocks) and the completion held a clock (the redirect a clock later: three). `self_br` on the raw
words (a displacement of -2: `bra.s *` 60FE, the word and long forms, `dbra Dn,*` 51Cx FFFE), `self_hold`, `self_q`;
run_bp: **window 10 3.05 clocks a turn** (a real 68040's 3), the other fourteen identical; upstream 86/86. A/UX's
calibration: 32768 turns = 2.2 ms > 1.494 ms, the count stops doubling at 32768. The battery runs on it; the two rolls
restarted (REF_REUSE from M9-mouse2-R6, margins 0.4 and 0.6).
**The rolls' spread (the pair started 15:44, three minutes after the decoder's last edit - so on the FINAL sources, which
I first misread as an intermediate state - done 16:30): margin 0.4 -> WNS +0.064, margin 0.6 -> +0.017** (hold +0.029 /
+0.045, hr_rwds 0.247 both) - the bigger margin did not place better. A second pair started 16:35 (margins 0.4 = the
same build again, Vivado being deterministic, and 0.5). **The battery on the final sources (15:45-17:15): green** -
run.sh, dmastress 6/6, misalign, misalign_nc, pfstress, upstream 86/86, funimp, rand; the stale suite's long run
continues on the 03:45 sources.
**The second pair (16:35-17:20): margin 0.4 -> +0.064 again (deterministic), margin 0.5 -> +0.016.** Best of four:
the 0.4 placement, **WNS +0.064, WHS +0.029, hr_rwds 0.247 = M9-rel05-R6** (CORE_VERSION "0.5", the self-loop fix,
the Mouse submenu, the 512 KB L2, 45.4 MHz), saved with fw/ as the release candidate. NOT loaded: Steve's call; the
A/UX boot is its first test.
**M9-rel05-R6 on the board (Steve loaded it 17:59): "AUX boots again"** - the self-loop fix confirmed where it mattered;
the depth fell back to greys (A/UX's own setting, as on the 24th: not the core's PRAM). **M9-rel05-R6 = the REF and the
0.5 release build.**
**Speedometer on M9-rel05-R6 (Steve, 18:10, System 7.5): CPU 2.79, integer average 3.46, FPU 1.29, Color Ave. 1.45 (1.43),
Disk 3.87 (2.99: the card's mode again), headline 1.449** - identical to clk45/l2k512 on every CPU row: the self-loop fix
costs the benchmarks nothing (none of their loops branch to themselves).
**Quake demo1 on M9-rel05-R6 (Steve, 18:13): 94.30 ms, 10.6 fps** (94.26 on l2k512: identical) - the release build's
numbers are the L2 build's. Steve: "so far seems normal / fine".

### 2026-12-25 (night): the SD host's native bus - sd-stop-after-block there too

Steve asked whether MegaPPC's 1dbc398 (branch `mach64`) and its board result e96160f concern this core. They do.
MegaPPC found, on a native 4-bit card at 50 MHz with the Mac reading its disks, that every firmware mount failed with
`FAT32$ERR_CHAIN` (wrong FAT data, no error from the controller, no retry) - 0 of 30 on G20 - and none failed with
the Mac in reset or the card in SPI mode. The native read path had what the SPI path had before 2026-12-11 (M2M
exception 29): a run parked in `N_RD_START` for ring room (`e_room` = 0, the SD clock stopped) and preempted by a
QNICE command went to CMD12 at once, with the card holding the next block ready; the card then answers the next
read wrongly. The fix is the SPI rule: take the one ready block and drop it (`p_drop`: not stored, not counted, the
engine asks for it again), then CMD12 behind a whole block. G21 with it: 30 of 30.

MegaMac's `sdhost.vhd` differs from MegaPPC's pre-fix file in comments only (13 diff lines), so the native states
are the identical code; the patch applied cleanly (`git apply` of the commit's sdhost.vhd hunk, four edits:
`N_RD_CMD` clears p_drop, `N_RD_START` sets it instead of stopping, `N_RD_DATA` skips the store, `N_RD_NEXT` sends
the stop without counting). Our engine parks there the same way (the IDE engine's ring, `e_limit_q`), and the
preempting QNICE accesses exist (a menu mount, PRAM_SAVE, the settings save, the ATA server's FAT reads for the
floppy's virtual blocks and fragmented images) - the symptom would be a failed mount or a silently wrong block
through the firmware. Our board runs did not meet it because the tray card is in SPI mode after the MEGA65's own
boot or a JTAG load; only a card re-inserted with the machine on runs native (Steve's Disk-row 3.87 runs were such
cards). Benches: `run_sdhost.sh` and `run_sdhost_qmix.sh` (results below); the card model answers the stale block in
SPI mode only, so neither bench is red without the fix - the board decides, as it did on MegaPPC. Needs a core
build (0.5.1's first item); the 0.5 release carries the fault on the native bus.
**Benches (00:35): `run_sdhost.sh` 8/8, `run_sdhost_qmix.sh` 36/36** (the native cases preempt the parked runs and check the data; the dropped block costs one block's clocks). Committed; the build is 0.5.1's.
**Build M9-sdnat-R6 (00:35, incremental from M9-rel05-R6, 35 min): WNS +0.118, WHS +0.007, hr_rwds 0.247, 88.8k LUTs, the four
expected Synth 8-4767; saved with fw/. Not on the board: Steve is on 8.1 (the inbox and the clock questions, the next entry).**

### 2026-12-26 (00:00-01:30): 8.1's missing inbox, a wrong clock, and the sdnat build's hang

Steve booted Mac OS 8.1 (installed over 7.5.3; the disk image has two 1 GB "MacOS" HFS partitions) and saw no
"MegaMac Inbox" on the desktop and a clock 1 h 25 min behind. Three threads, all read off the running board over
serial (ramdump of low memory, the `X` sectors, the trace status), none needing a photo:

**The clock.** The Mac's seconds at $20C tick one a second (46 in 47 host seconds; the divider is mac_io's on the
28.375 MHz clock) and stood at 2026-12-27 07:50 - Steve's time-zone changes in Date & Time had moved them by then (8.1
shifts the clock by the zone difference, as it should). The seed is right: at the 00:20 core start the firmware's
"PRAM: clock valid 1 062612260020 E754B8D5" line = 26-12-26 00:20 and E754B8D5 = 2026-12-26 00:20:37, and 8.1 then
showed the right time. So something wrote the clock between the 17:59 load and the 8.1 boot; the MEGA65's battery
clock was right (its BASIC showed 00:18:46 at 00:18); MegaPPC and z486 only read it. Writer unknown; A/UX had not run.
**The inbox.** The firmware's half was fine: `X00000002` served the MDB ("MegaMac Inbox", 264 blocks of 16 KB, 2 root
items, locked). The drive queue at $308 (DrvQEl: qLink, qType, dQDrive, dQRefNum, ...) held drives of refnum -33 (ID
0, twice: the two partitions), -36 (the CD-ROM driver) and -34 (the MegaMac Floppy extension), none of -37: the ROM
had loaded no usable driver from ID 4, or the driver queued nothing. The 8.1 disk's DDM (read with the new `X` +
bit 31: one driver, ddBlock 64, ddSize 32, ddType 1; a five-entry map) passes the borrow's checks, so the borrow was
not it. **The ROM's scan, recorded (`CORE/tools/bootscan.py`: the firmware's `r` and a dump 3.9 s later - the ring
is reset by the re-mount's hold until ~3.5 s and the System's reads wrap it by 4.3 s; a Finder restart cannot
record the scan at all, and the single-shot watch gives up on the `r` byte itself):** for every target the ROM
reads the DDM, the driver's 32 blocks (one READ(6)), the map entries (READ(6) 1, 2, 1, 2, 3), then the loaded
driver reads the map (READ(10) 1..n), the DDM and entries 1, 2 again, and for the disk goes on to block 96 (the
HFS partition's boot blocks: the volume is queued) - for the inbox it stops after entry 3, the HFS entry, and the
ROM moves to the CD. The driver is the 8.1 disk's own; its map entries carry pmPartStatus C00000B7 (the startup
one) and 40000037 - bit 30 - where the synthetic entry had 000000B7: the driver updated by 8.1's installer queues
only partitions with bit 30 set, the 7.5.3 disk's older driver ignores it. **Fix: `B3_FLOP_VBLOCK` writes
0x400000B7** (the floppy line's map too). Board-confirmed 01:28 on M9-rel05-R6 + fw/patched-inbox2.bit: "MegaMac
Inbox" on 8.1's desktop, drive 8 refnum -37 of 8454 blocks in the queue, the clock right. Also in that firmware:
`B3_FLOP_DRIVER` tries every DDM driver entry (the first 68000 one of at most 64 blocks, at most 8) and `X` with
bit 31 reads a Disk: image block (the word order: AS_EXCBLK holds lo, then hi - the first version tested the low
word). The lessons for the serial tools: the 'g'/'G' watch spin ends on ANY serial byte (so a dump or a reset
command disarms it) and the main loop stands still meanwhile (the menu key dead = a watch armed); the DMA-record
flag and the filters are re-applied by TRF_RESTORE after the firmware's `r` and MAC_RESET, and the ring's pointer
is reset by the ROM load's hold (`main_reset_m2m_i`), so the first records of a boot are the scan's.
**M9-sdnat-R6 (the native-bus SD fix) hung 8.1's boot** at 00:33 on the card in native mode (re-inserted at 00:19):
the desktop pattern with an empty menu bar, the Finder the current process in its event loop (the jGNEFilter hook
in the PC ring, no windows, DSErrCode 0, no SCSI traffic, the clock ticking), where M9-rel05-R6 with the same
firmware boots. 0.5.1 waits for that: a second try, and the card in SPI mode, are the next steps; the SD fix stays
committed (the benches are green) but off the board.

### 2026-12-26 (12:20-12:45): M9-sdnat-R6 booted nine times on the native card

Steve's slot: M9-sdnat-R6 with `fw/patched-inbox2.bit` (the REF's firmware) JTAG-loaded at 12:21:37, 8.1 to the
Finder with the inbox at 12:23 (the HDMI capture; the firmware's `d` dump gives the SD hosts' register 6 as its
51st and 52nd words: tray slot 0035 = native 4-bit, high speed, ready, no retries; back slot 0004, no card). Then
eight firmware `r` resets 110 s apart with a capture ~100 s after each (`bootloop.sh` in the session's scratchpad:
`sercmd.py r`, the capture, `sercmd.py d`): every boot reached the Finder, the menu bar and the inbox icon
pixel-identical to the first picture (boot 8 was caught on 8.1's "not shut down properly" dialog - Steve had
pressed Return on it himself the other seven times - and matched after a Return through `macmon.py key RETURN`),
the card native every time. So 9 of 9 today against 1 hang of 1 last night (00:33, with the first inbox firmware,
before bit 30; rel05 booted with that firmware once). Steve's call: the core is fine, the hang is blamed on the
broken inbox of that firmware - **M9-sdnat-R6 + fw/patched-inbox2.bit = the REF and the 0.5.1 core**. The next
unattended loop should send the Return itself ~60 s after the reset.

### 2026-12-26 (12:45-14:00): Mac OS 8.1's virtual memory, Photoshop's type 3 and a halt, hlt-dbg

The first VM run on the core (Memory control panel: 128 MB on System7, Built-in 60 MB): the boot and the Finder
through the MMU's mapping are fine. Photoshop 3.0.5 at a 100000 K partition quit at launch with a TYPE 3 (illegal
instruction), launched at 10000 K, launched again at 100000 K (slow = paging), then HUNG while opening a picture.
The hang read over serial: the trace header says `h=01` = the island's double-fault HALT, `sr=2000` (supervisor, M
clear: every exception frame goes to the application's a7), `iq=5051` (ph 5 = P_HALT, irq_req set), the last retired
PC $4083D318 in the ROM's region-combine routine ($4083D250: `link a6,#-$56`, StackSpace through $594 (the OS's
patched vector, $38237E), d0 = (free stack - $640) / 5 capped at $7530, FIVE buffers carved out of the stack with
`suba.w d0,a7` and `move.w #$7FFF,(a0)` written into each - the retired ring ends at $4083D312, the second buffer's
write; the next would be the third's at $4083D31A). The ring's last bus entries: Photoshop's stores (PC $01BC0260)
and the System's low-memory reads; no bus error (`be=0`). Vector 2 ($8) = $00486E26, the VM Manager's fault handler
(fifteen `bsr.b` entry stubs). The last fast-port address `at=001BFFE0` = physical $BFFE0, a page of `00 00 00 20`
(a Photoshop tile).

What a double fault needs on the island (`ap040_ea_fetch.v`): a read fault in P_EXC/P_RTE/P_RESET (`aerr_dbl`), a
store fault on an exception-frame store or in those phases (`wf_dbl`), a posted store's bus error (`st_fatal`), or
an odd vector-2/3 handler. The interrupt entry (`irq_go`) waits for EX and WB (`older_busy`), so an interrupt racing
a store in WB is out. Apple's VM glossary says the interrupt stack is HELD so that an exception frame - "especially
a bus error exception stack frame caused by a page fault" - can never page-fault, so under Mac OS VM a frame push
never faults on a real 68040 and this halt is the core's to explain; the halt record the core lacked is now there:

**hlt-dbg:** `ap040_ea_fetch.v` latches at the first transition into P_HALT `dbg_hlt` = {reason[3:0], x_irq,
x_step[2:0], x_vec[7:0]} (1 aerr_dbl, 2 wf_dbl on a frame store, 3 wf_dbl in P_EXC/RTE/RESET, 4 st_fatal, 5 an odd
vector), `dbg_hlt_a` = the faulting address (the WB store's `wb_st_a` for 2/3/4, the first exception's `x_addr` for
1, the handler for 5) and `dbg_hlt_sp` = the frame's SP; threaded core -> compat (`debug_status` [175:96] in place
of d2/d1/d0) -> island -> mac_bus -> main -> mega65 -> `mac_trace.vhd` (fetched with the PC, status words 40..44, the
status CDC 45 words - the elab check caught the cdc_stable generic still at 40); the firmware's `t` prints them as
` h=RRRRAAAAAAAASSSSSSSS` behind ` iq=` (fixed ROM 32766/32768 - the next text goes to rodata). tb_vinv passes with
the ports; elab OK. Build M9-hltdbg-R6 incremental from M9-sdnat-R6 (14:02): WNS +0.015, WHS +0.007, 88.96k LUTs, 259.5 BRAM tiles, saved with fw/ (15:21); not yet on the board. Then: VM on, Photoshop at 100000 K,
a picture - and `t` at the halt.

### 2026-12-26 (15:22-16:00): the halt record read, round 2 of hlt-dbg

M9-hltdbg-R6 loaded 15:22 (Steve's OK): 8.1 boots to the Finder, the `t` dump's record reads
` h=0000 00000000 00000000` on the running Mac. Steve reproduced the Photoshop halt (VM 128 MB,
the 100000 K partition, opening a picture) - the SAME halt as 13:xx: `pc=4083D318`,
`at=001BFFE0`, `iq=5051`, `sr=2000`, the retired-PC ring ending at `4083D312`, and now the
record:

    h=2002 07F7B294 07F7B294

= reason 2 (`wf_dbl` with `wb_stf.exc`: an EXCEPTION-FRAME STORE faulted), the exception in
progress = vector 2 (an access fault), x_step 0, the frame store at 07F7B294 = the frame's SP.
So: the `move.w d0,(a0)` at $4083D31A (the third of the region routine's five stack buffers,
`a0 = -$c(a6)`) took an access fault, and the 60-byte format-7 frame for it, pushed at
a7 - 60 = 07F7B294, faulted too - a7 at the fault was 07F7B2D0.

That a7 is nowhere near the application's stack. The low memory of the halted Mac
(`ramdump`): MemTop $108 = 06772F80, BufPtr $10C = 07F3C1F8, HeapEnd $114 = 07CA74A4,
ApplLimit $130 = 07CA74B4, CurrentA5 $904 = 07D29EB8, CurStackBase $908 = 07CBF4B0, CurApName
= "Adobe Photoshop 3.0.5" - the 100000 K partition is 018BF4B0..07CBF4B0 (exactly 0x6400000),
its stack 07CA74B4..07CBF4B0 (86 KB). 07F7B2D0 is 2.7 MB above the partition's top and
258 KB ABOVE BufPtr, in the ~800 KB the ROM and the VM Manager keep for themselves at the top
of the 128 MB logical space. `StackSpace` (a7 - ApplLimit) answered ~2.9 MB there, so the
routine took the full 5 x $7530 = 150 KB of "stack" below that a7, and the third buffer's
page was not mapped (writable).

The retired-PC ring (`q`, 2048 entries) gives the call chain into the routine: Photoshop's
code (01B9xxxx, 01C4Dxxx, 01BBE7xx) -> QuickDraw ($408361D0, $40836330, $4082C6D4,
$408363A8) -> a region op at $40831420 -> the trap dispatcher ($0002D89C, $408099B0) -> code
at $00486864 (the VM Manager's area: vector 2's handler is $00486E26) -> $001246B4 ->
$0002D350 -> the Memory Manager ($4080D448, $40887830; a heap walk of 458 + 277
instructions) -> back through $40809A26 -> $4083142C -> $408363F6 -> $4083D250 (the routine)
-> StackSpace through system-heap patches ($0038237E, $0023D74A, $001CC28E, ROM $4080D2BE)
-> D2A4..D312 -> the halt at D31A. Nothing between the trap's return and the routine could
have moved a7; so either the VM Manager's code at $00486864 ran the Memory Manager call on a
stack of its own above BufPtr and did not switch back (the region op then continued on it),
or a7 was already there. Both halts are at the same place with the same values =
deterministic.

What the ring of bus cycles holds: the newest entries are the Memory Manager's write of
GZRootHnd ($328, PC $0006BA4E) and Photoshop's own stores (01E57xxx); the I/O write to
50F03C13 with 0808 that looked like the fault is the ring's OLDEST entry (the ring prints
from the write pointer = oldest first).

The MMU tables could not be walked: the top 1 MB of physical RAM (03B00000..03BFFFFF, 4.3
min over serial) holds only the ROM's identity map (a 128-entry table at 03BFF800 whose
entries 03BFxx0A point at 256-byte page tables of 8 KB pages, 00000039, 00002039, ...), not
the VM Manager's 128 MB tables, and a 60 MB dump would take 4.3 hours. Reading the stack at
07F7B2D0 needs the translation.

**hlt-dbg2** (the second round, no bench change): the record grows by the exception in
progress's own address (`x_addr`) and its SSW/WB3S word (`x7[3]`), and by the MMU's live
URP, SRP, TC, DTT0, DTT1 - the compat's `debug_status2` (which nothing read) = {hlt_fa,
hlt_ss, urp, srp} and a new `debug_mmu` = {tc, dtt0, dtt1}, through the island, mac_bus.v,
main.vhd (`dbg_cpu_hlt_fa_o`, `dbg_cpu_hlt_ss_o`, `dbg_cpu_mmu_o` 160 bits), mega65.vhd,
mac_trace (words 45..58, 59 status words, the read window to 58), the firmware's h= run
19 words. `CORE/tools/mmuwalk.py` decodes the run (`--rec`), walks the tables over
`ramdump.py` (SRP in supervisor mode, DTT transparent hits, 4/8 KB pages, indirect
descriptors) and dumps logical memory (`--dump LA N`). tb_vinv passes, elab OK. Build
M9-hltdbg2-R6 incremental from M9-hltdbg-R6 (15:49; done 18:13: WNS +0.005, WHS +0.007, 89.3k
LUTs, 259.5 BRAM tiles, four Synth 8-4767 as expected, saved with fw/). Then: reproduce once
more, `t`, walk 07F7B2D0 and the buffers, dump the stack at the halt, and look at $00486864's code.

Read while the build routed (the system-heap code at 00486000..0048E000 from the halted Mac):
the module owning the stack switch at 0048B8B0 is the PROCESS MANAGER - its exception catcher
at 00486584 records the vector index in $AF0 and reports it through `_SysError` (the "error
10/11" dialogs), asks GetCurrentProcess (`_OSDispatch` $37), keeps a per-process exception
vector table at -$5AA(a5); 0048B8B0 switches to the Process Manager's own system stack
(-$4DA(a5)) and sets HeapEnd from -$4DE(a5). 00486786 is a dispatcher that, for selector $10 at
4(a7) with the nesting count -$4E0(a5) at zero, switches to that stack, copies the caller's
parameters over, calls the routine, copies the results back and restores (004867F6). So a7 =
07F7B2D0 may be a legitimate BufPtr reservation made at boot (above the final BufPtr under VM),
and the question is why the page at 07F7B000, which had just taken the region routine's own
pushes, refused the exception frame store 60 bytes below: a corrupt translation, a
write-protected descriptor or an island fault on that store - round 2's fault address, SSW and
table walk decide.

**On the board (19:04): M9-hltdbg2-R6 loaded, 8.1 to the Finder, the record reads** (live: TC $8000 = 4 KB
pages, DTT0 F900C060, DTT1 807FC040, URP = SRP = 00068000 - the VM Manager's tables in low memory; the
walker verified against low memory and the ROM). **The halt did NOT recur in two Photoshop runs**, so it
is not deterministic. Read meanwhile from the running Mac: the Process Manager's system stack (-$4DA(a5),
a5 = $B7C = 07F3BAD8) is 07F3ADEC, BELOW BufPtr - so the halt's a7 was not that stack; the logical band
07F40000..07F97FFF is UNUSED in this boot (pointer-table entry $7D with U = 0, every page descriptor
00000020), while 07F98000..07FFFFFF is a resident, written block (frames 01E05000, 01E57000, ... the
boot-time BufPtr reservations VM moved to the top of the logical space; 07F9E000 only read). The bus-error
vector chain at logical 0 ($8 -> 004865D6 -> -$5AA(a5) -> ROM 408026F0 -> SysError) has no VM handler:
VM runs from its own vector table through the VBR.

**The geometry of the halt, re-read:** `CORE/sim/mac/move16_asm/vmstk.s` (4 KB pages, the ROM routine's
shape: link, movem, the saved a7, StackSpace through $594, five buffers of $7530 carved by `suba.w`, a
word into each) halted the island on the bench at first - because the five suba.w lower a7 by 150 KB
BEFORE the store into buffer 3 faults, and the frame then goes to a page 150 KB below the entry stack,
which the program had left invalid. With that page mapped both variants PASS (one faulting store; two
back to back: FA = the first). So the record means: frame SP 07F7B294 => a7 at the fault 07F7B2D0 =>
the ENTRY a7 was 07F9FF3A (link -4, -$56, movem 32, 5 x $7530), just under 07FA0000 inside the resident
block; buffers 1 and 2 (07F98990, 07F91460) were writable, buffer 3 (07F89F30) was not, and the frame
landed in the untouched band - a double fault on any 68040. The question is who runs Photoshop's code
with a7 just below 07FA0000: a ~32 KB stack at the top of the reservations, i.e. most likely the VM
Manager's own handler stack - an interrupt arriving while VM waits for a page-in would run its handler
(a VBL task of Photoshop's?) on that stack, and a QuickDraw region call there carves 150 KB from a 32 KB
stack. Decisive at the next halt: `mmuwalk.py --rec <t's h= run> --dump 07F9FF3A 198` = the return chain
above the entry a7.

**FOUND on the running Mac (20:30-21:00), without another halt:** the top of that stack region, read at
07F9FF00..07FA0000, holds PHOTOSHOP return addresses (01BA9312, 01BB2DE2, 01BB3782, 01C84444, 01C8E15C ...)
under a system frame returning to 001C716A. The code there (`001C7154`): save a5, load a5 from the caller's
globals, `jsr ([$30,a5])` (SR to 7), save StkLowPt into $20C(a5) and clear it, save a7 into $1E4(a5),
**`movea.l $80(a5),a7`** - a stack switch - run `001C9A0C` (an interrupt service reading a SIM's I/O state:
phases, flags), switch back, `clr.b $9f(a5)`. The 21 KB block at 001C7000 carries the strings "NCR 53c96",
"Apple Computer", "Got Modify Data Pointer Message", "IPCOpen", "SetIPC", "MyIntEntry", "MyDTCompl",
"DrvrVBLTask", "Mystackspace": **SCSI Manager 4.3's 53C96 SIM/XPT**. Its StackSpace patch `Mystackspace`
(001CC28E, the third patch in the halt's StackSpace chain 0038237E -> 0023D74A -> 001CC28E -> ROM 4080D2BE):
a0 = its globals (001D10B0); if a7 > $158(a0) or a7 < $15C(a0) -> the old StackSpace, else d0 = a7 - $15C(a0).
Live: $158 = 07F9E000, $15C = 07F9C000 - an 8 KB stack, the DEFERRED-TASK one (MyDTCompl). The switch at
001C7188 uses another block's $80 = the INTERRUPT stack, 07F9E000..07FA0000 (8 KB too; +174 = 07F98FE8,
+1BC = 07F9824C point into the structures below). The halt's ring took Mystackspace's `bhi` (C29A -> C2A6):
a7 = 07F9FEC0 lay ABOVE the deferred-task stack's top, on the interrupt stack, which no StackSpace patch
covers, so the ROM answered a7 - Photoshop's ApplLimit (2.2 MB), `divs #5` overflowed, the region routine
carved 5 x $7530 = 150 KB off an 8 KB stack and the first write below it faulted, with the frame 150 KB
below the stack in a page nobody had ever touched: a double fault.

So the chain is: Photoshop's asynchronous I/O (its scratch files) -> SCSI Manager 4.3 completes a request
at INTERRUPT time on its interrupt stack (a completion issued from a completion runs at interrupt time) ->
the File Manager's completion -> Photoshop's ioCompletion routine draws (a progress indicator) -> QuickDraw's
region routine ($4083D250) -> StackSpace unpatched for that stack -> 150 KB of buffers -> off the stack ->
the halt. Every step is software a real Quadra 800 with 8.1, SCSI Manager 4.3 and VM runs too; the island's
part (the double fault) is a 68040's. Not deterministic because it needs the region routine inside a
completion that happens to run at interrupt time. The bench `vmstk.s` has the shape (both variants PASS).
Open: whether a real machine takes the same completion-at-interrupt path (QEMU's q800 loads the same SCSI
Manager 4.3 for its 53C96: the cross-check), and whether Photoshop's launch-time type 3 is the same path.
Workaround meanwhile: Photoshop with VM off (Adobe's own advice for 3.0), or a partition that leaves VM idle.
Tools: `mmuwalk.py --dump` over the running Mac reads any logical address; the SCSI Manager block and
globals are in the scratchpad (c7000.bin, scsiglob.txt).

**QEMU cross-check (21:30, Steve's copy of the 8.1 disk at `~/Desktop/sdcard backup macs/megamac/disk81.img`,
`~/megamac-builds/vm-test/qemu.sh`: QEMU's q800 with the real Quadra 800 ROM, 64 MB, the Photoshop CD attached,
snapshot mode):** the image boots to the Finder, About This Computer says Mac OS 8.1, built-in 64 MB, virtual
memory 128 MB - the board's configuration. The first double-click on Photoshop 3.0.5 ended QEMU within 45 s:
`qemu: fatal: DOUBLE MMU FAULT`, PC 00027328 (system-heap code just below the VBR's table at 00027C16 = the VM
Manager's), SR 2010, A7 = ISP = 07FC7012 with A6 = A7, the fault at 07FC6FFE = the push below a7 crossing into
the non-resident page under a small stack at the top of the logical space (A4 07FC7074 above it), A5 07E2D738
(Photoshop's world). The same family as the board's halt - a system stack at the top of the 128 MB space running
off its resident page into VM's not-present marker - on a real ROM and QEMU's 68040, at launch, where the board
showed the type 3. So the configuration (8.1 + VM 128 MB on ~64 MB + Photoshop 3.0.5 at 100000 K) is broken in
software; the island is cleared of both the halt and, by the same evidence, the launch-time failure. Not every
detail matches (QEMU faults in VM's code at launch, the board in the ROM's region routine on the SCSI Manager's
stack while opening a picture), which is the non-determinism of what runs on which stack when.
**Second run with `-d int` (deterministic in QEMU, 2 of 2):** the exception log's last lines before the abort:
A-line traps at pc 0042F5D2 / 00437F70 with sp 07FC70B4 / 07FC7094 (system-heap code on the high stack, a5 =
07F66AD8 = the Process Manager's world in QEMU's layout), then `Access Fault pc=01cc1afc sp=07fc708c sr=2010`
(ssw 526, ea = pc: a code-page fault in PHOTOSHOP's code, running on that stack - the Process Manager runs the
launching application's code on its system stack), the VM handler at 000236A2 (sr 2714) with sp 07FC7016, and
`fault at 07fc6ffe`: the access fault's 60-byte frame crosses the page boundary 22 bytes below the SP into a
page that is not resident = the double fault. Exactly the board's shape with another stack: a system stack at
the top of the 128 MB space whose pages below are not resident, and a fault with the SP near its page's bottom.
The firmware's DSErrCode trigger on the board was disarmed afterwards. Verdict: Photoshop 3.0.5 under Mac OS
8.1's VM is broken in software on this ROM; run it with VM off (Adobe's advice). Logs: `~/megamac-builds/vm-test/
fault1.txt`, `fault2.txt`, `int.log`.

**The SimpleText report (22:00):** the reason Steve tried VM was a report of SimpleText crashing under 8.1 on
MegaMac; the reporter runs VM OFF with a 3 MB RAM disk. In QEMU with the same image (Memory panel: VM off,
RAM disk on at 3328K, restarted; the RAM Disk on the desktop) SimpleText creates a document, saves it onto the
RAM disk, closes, reopens it from there, edits and saves again without trouble - which clears only the generic
path; the report needs its action and error number, and the MegaMac-specific pieces (the QDAccel text path,
the RAM disk at the top of the SDRAM across a restart) can only be tried on the board. QEMU driving notes for
next time (`vm-test/qmp.py`): Command shortcuts are unreliable (Cmd-W worked once, Cmd-O/Cmd-D/Cmd-S never),
so menus by press-and-drag; the ADB mouse is relative with Mac OS's tracking curve - re-anchor the pointer
at the corner (`move -2000 -2000`, then four 1-px dummy moves because the first move after a jump is lost),
then `mv` (6-px steps) with the target scaled by 1.5; Return opens the Open dialog's selection; typing in the
Finder renames the selected icon (snapshot mode saved the image).

The cheap cross-check still open: Mac OS 8.1 + VM 128 MB + Photoshop 3.0.5 at 100000 K in
QEMU's q800 (`~/Downloads/M68kMac/Adobe Photoshop Deluxe.toast`, the quake-test image) - the
same hang there = the software; a working Photoshop there = the core.

### 2026-12-27: performance counters on the board (perf)

Steve asked whether the CPU and memory side had ever been measured - misses, things taking too many
clocks. They had, three ways (the trace's counters of what leaves the L1s, the bench windows clock by
clock, the Quake replay on the RTL), but two things never: the L1 hit and miss rates of REAL software,
and where a running Mac's clocks go (no stall accounting on the board - the PC sampler says which
code, not why). So: sixteen 48-bit event counters, read over the serial monitor.

**The island exports an event vector** (`dbg_perf[15:0]`, clk_cpu, one bit = one count that clock):
`ap040_pipe_core.v` bits 0..8 - a clock (ce), an instruction retired (the ret-ring's `dbg_ret`), a
micro-op committed (`commit && !wb_hold` = EX productive), WB holding a store (`wb_hold`: the FIFO
full or a synchronous store waiting), EA-fetch waiting for a read (new `dbg_memwait` = `rd_pend ||
rq1_v`, `ap040_ea_fetch.v`), the pipe EMPTY (`!q_v0` and nothing in EA-calc/EA-fetch/EX: a fetch
miss or a redirect's refill), a back-end redirect (`flush_id` = EX, EA-fetch, EA-calc, the SMC
refetch: a flush), ID's guessed-taken redirect, a conditional branch resolved (`bp_res_v`); the
compat's bits 9..12 and 15 - an instruction fetch served (`ifp_hit`, the fast path's ANSWER clock,
or the slow path's `mm_ack && mm_instr`), an instruction line fill started (`fill_req` rising with
`mm_instr`: the slow-path request is level-held until its ack, so its kind is valid in the fill's
first clock), a data access served (`dfp_hit` or `mm_ack && !mm_instr` - a store's ack counts once),
a data line fill started (write-allocate too), a table walk started (`mm_walk` rising); the island's
13/14 - an L2 lookup judged (`l2_look && l2_done`, one clock per lookup since `l2_look` clears
there) and a hit. Threaded island -> `mac_bus.v` -> `main.vhd` `dbg_cpu_perf_o` -> `mega65.vhd` ->
`mac_trace.vhd perf_i`, like the ret-ring's pulse.

**mac_trace counts them at the CPU clock** (`perf_cnt`, 16 x 48 bits, free-running from power-up:
the tool takes differences; 48 bits never wrap - 32 would have, retired instructions at ~22 M/s wrap
in 195 s). A QNICE write into the trace's **window 4** toggles a request (`perf_t_q`, synchronised
into the CPU clock) that copies all sixteen into `perf_snap` in one clock; the snapshot crosses to the
QNICE clock through `cdc_stable` (it changes only on request, the firmware reads ~10 us later) and
window 4's words 0..47 are counter n at words 3n (bits 47..32), 3n+1, 3n+2. Windows 0..3 were taken
(the ring, the status words - 59 of 64 used - the PC ring, the retired ring). ~800 counter flops +
the snapshot + the CDC's three copies, off every critical path (one flop load per event net).
Bench `CORE/sim/mac/tb_perf.vhd` + `run_perf.sh` (in run.sh): known patterns for 70000 clocks
(past 65536, so word 1 carries a bit), the snapshot, the values, the word order, a second snapshot.

**The firmware's `u`** prints `PERF ` + the 16 values as 12 hex digits each. The fixed ROM has 2
words left, so no new CMP/RBRA there: the serial dispatcher's fall-through for an UNKNOWN letter
(`RBRA _HCIO_RET` after the 'n' compare) now goes to `_HCIO_RC` = bank 3's `B3_RC_CMD` with R9 the
letter, which gained `'u' -> _RC_PERF` (write window 4 word 0, 64 loop turns, puts/puthex x 48)
and an EXPLICIT 'b' compare: its k/c/b path took any other letter as 'b' and would have written a
stray byte into the mouse button word - now any unknown letter returns. Bank 3 2614 -> 2675 words,
the fixed ROM 32766 as before. `CORE/tools/perfstat.py`: two snapshots (Enter between them, or `-i
seconds`), the difference with the derived figures - CPI/IPC, the clock breakdown (EX busy, store
hold, read wait, pipe empty, other; the stall terms can overlap), fetch and data miss rates, the L2's
hit rate and SDRAM misses, redirects/ID redirects/Bcc/walks per 1000 instructions, everything per
second (45.4 MHz). `--one` = the raw counters, `--raw` both snapshots.

Elab OK, tb_vinv PASS with the new ports, tb_perf PASS. **The first two builds placed at -5.56 ns**
(incremental from M9-hltdbg2-R6 at 70 % reuse, AND a fresh placement with REF_REUSE: the same figure
twice = a logic path, not congestion): window 4's read was a VARIABLE PART-SELECT of the 768-bit
snapshot (`perf_q(767 - v_w * 16 downto ...)`), which Vivado builds as a six-level 768-bit shifter,
straight into QNICE's falling-edge read with its half-period budget (hard rule 4: 10 ns). Now the
snapshot is an ARRAY of 64 words and the word is registered on the falling edge from it, as `q_win`
is (a 64:1 mux of 16 bits, two LUT levels). Rule: a QNICE read path never takes a variable
part-select; pick from an array and register on the falling edge. tb_perf passes unchanged. **The
third build still placed at -5.54 ns, TNS -7082 -> -207:** the read mux was most of it, the rest the
EVENT BITS - the fast paths' hits, `mm_ack`, the L2's `l2_hit` (combinational on the RAM outputs
since lat2), retire/wb_hold through the bus unit, `flush_id` through EX's resolution are the latest
signals of the CPU clock, and they went unregistered across the whole hierarchy into mac_trace's
48-bit adders. Now every producer registers its bits (`dbg_perf_q` in the core, `pf_q` in the
compat, `pf_l2_q` in the island) and mac_trace registers the vector once more (`perf_r`) before the
increments; a count arrives two clocks late, which no difference notices. Rule: a debug export of a
verdict is registered where it is made - the ret-ring's single `dbg_ret` got away with it, sixteen
did not. tb_perf and tb_vinv pass. **The fourth placement estimate was IDENTICAL (-5.540 / -206.564)**,
so the events were never on the path; a second Vivado opened the placed checkpoint
(`report_timing` on `mega65_r6_physopt.dcp`, `CORE/sim/mac/work/perf/paths.tcl`, 3 minutes) and
named it: `perf_t_q_reg` (QNICE clock, falling edge) -> `perf_t_s_reg[0]` (cpu_clk), requirement
0.044 ns = the two clocks' worst-case edge alignment, slack -5.648 - the snapshot request toggle is
the design's FIRST fabric path between cpu_clk and qnice_clk and nothing constrained it (common.xdc's
cdc_stable bound queries `get_generated_clocks` before CORE.xdc creates cpu_clk, so the 768-bit
snapshot's cdc_stable was uncovered too). CORE.xdc: `set_max_delay -datapath_only 20` for the
cpu_clk <-> qnice_clk pair, both directions, as the cpu_clk <-> main_clk pair. The island's -2.6 ns
paths behind it were the incremental placer disturbed by a path it could never fix. Lesson for next
time: when a placement fails by the same odd figure twice, read the path from the placed checkpoint
before guessing (two builds were spent on guesses). With the constraint the incremental placement from
M9-hltdbg2-R6 still estimated -1.53 ns at 75 % reuse (the ~5k new flops disturbed it; its route swung
between +0.25 and -3.0 and was killed), so the snapshot lost its 768-bit cdc_stable (the QNICE side
reads the snapshot register directly: it changes only at the request, 10 us before the reads, and the
clock pair is bounded now - 2.3k flops less) and **M9-perf-R6 was placed FRESH with REF_REUSE from
M9-hltdbg2-R6 in the second worktree (~/megamac-wt5, main's diff applied): WNS +0.024, WHS +0.043, the
RWDS hold 0.247, 89.4k LUTs, 259.5 BRAM, the usual four Synth 8-4767; saved with fw/.**

**On the board (2026-12-27, Steve's go): boots to the Finder, `u` answers, perfstat.py end to end = the
REF.** The first readings (Mac OS 8.1; the clock counter gives 45.40 MHz over every interval, so counter 0
and the interval arithmetic are right; two 10 s idle samples were identical to the fourth digit):

| 10-20 s samples | ROM boot (caches off) | Finder idle, VM on | Finder idle, VM off | Quake demo1 |
|---|---|---|---|---|
| instructions/s | 3.1 M | 9.6 M | 5.9 M | 20.4 M |
| CPI | 14.8 | 4.7 | 7.7 | 2.23 |
| EX busy / store hold / read wait / pipe empty | 10/14/78/0 % | 23/3/37/22 % | 15/1/29/33 % | 47/4/40/1 % |
| instruction fetches filling a line | 0 | 8.1 % | 17.5 % (1.3 M/s) | 0.3 % (65k/s) |
| data accesses filling a line | 0 | 9.0 % | 13.1 % | 4.0 % (385k/s) |
| L2 hit / SDRAM misses a second | - | 94.6 % / 65k | 99.6 % / 5.8k | 65.3 % / 156k |
| per 1000 instructions: redirects / ID redirects / Bcc / walks | 2/0/177/0 | 63/89/200/4.6 | 89/146/136/0.25 | 17.5/43/87/0.15 |

What they say. (1) **Quake's code fits the I-cache** (one fill per 300 instructions) and its time is the
data side: 385k line fills a second, 156k of them to the SDRAM; at ~30 CPU clocks an SDRAM miss and ~12 an
L2 hit that is ~16 % of the clocks, so most of the 40 % "read wait" is the L1 hit latency itself (every
load is outstanding two or more clocks; `memwait` counts hits too). 1.05 micro-ops an instruction. The
L2's 65 % under Quake (512 KB) is the level the next memory work has to move: Quake's working set (the
BSP, the surface cache, the frame) is bigger than the L2. (2) **The idle Finder STREAMS its code**: 17.5 %
of fetches fill a line = one fill every 4.6 instructions = one per 16-byte line, i.e. almost no reuse in
the 16 KB I-cache, all of it from the L2 (99.6 %). Quake's 0.3 % proves the counter is not inflated. Either
the idle loop's footprint (WaitNextEvent through the Process Manager, the Finder's idle, SystemTask
through every driver, the floppy extension's SCSI poll) exceeds 16 KB, or something invalidates the
I-cache every pass (an `_HWPriv`/CINVA in the loop - candidates: a Process Manager switch, an extension).
Idle costs nothing, but the same shape under an application would; `pcprof` (firmware `h`) during idle
names the loop, and a counter for CINV/CPUSH executions would settle it. OPEN. (3) The redirect counts
(89 back-end, 146 at ID per 1000 idle instructions) fit Mac OS's A-trap dispatch: an exception and an RTE
per trap, `jmp (a0)` dispatches - every one a redirect. (4) VM on costs idle 4.6 walks per 1000
instructions (0.25 with it off); under Quake 0.15.

**The idle Finder's streaming code, FOUND the same afternoon: `_HLock` flushes both caches.** Tools: three
`q` dumps of the idle Finder (2048 retired PCs each) and a 15 s `h` profile. The rings say the idle loop
REPEATS inside 2048 instructions (ring 1's last quarter saw no new PC): a period of ~700-850 instructions over
212-246 distinct 16-byte lines = ~4 KB of code, which fits the 16 KB I-cache four times over - so the
footprint explanation was dead and an invalidation the lead. The profile's hottest PC (10.0 %, the next
one 1.8 %) is `$40885030`, and capstone over the rings' ROM PCs found ONE cache instruction in the loop,
at `$40885032`: the ROM's jCacheFlush routine (`nop / cpusha bc / rts`, installed into low-memory `$6F4`
when CPUFlag = 4 at `$4088500C`). Its caller every time: the ROM's 68040 patch of **`_HLock`** -
`$4080D634`/`$4080D640` `bra.l` out of the Memory Manager to `$40887800`/`$4088780C` (24-/32-bit mode),
which sets the lock bit (`bset.b #7` of the block's flags; the `bclr.b #7` behind them at `$4080D65E` is
`_HUnlock`, the nil-handle path returns -109) and then, on a 68040 only (`cmpi.b #4, $12F.w`),
`jsr ([$6F4])`: Apple flushes BOTH caches on every HLock, because a handle locked may be code about to
run (the Segment Loader and every plug-in loader lock before they jump). The idle Finder locks handles
~4000-6000 times a second (1-2 flushes per 2048 instructions at 5.9 M/s), and each `cpusha bc` on the
island = the sweep (512 rows at 16 KB, a dirty row pushed as a line store first: the profile's 11.3 % in
the flush routine's bucket) + the whole working set refilled from the L2 (one I fill per line of the
loop = the 1.3 M fills a second, plus ~120 D fills per flush): roughly 60-70 % of the idle clocks. A real
Quadra pays it too, with 4 KB caches and the 040's own CPUSHA (a few hundred clocks), and its idle
Finder does the same ~5000 HLocks a second; ours loses more because the caches are four times the size
and copyback pushes cost ~4 clocks each. Idle is free, but every toolbox-heavy program (the Finder's
copies, the Resource Manager, browsers, word processors - anything that HLocks in its inner loop) pays
the same flush + refill per HLock; Quake does not (0.3 % I fills: no HLock in its loop).

The island today (`ap040_cache.v` header): the I-cache is not snooped by CPU stores, as on the 68040,
and every CINV/CPUSH variant invalidates the WHOLE selected cache (over-invalidation is architecturally
safe); CPUSH pushes the dirty rows first. Ways out, for a decision: (a) **hardware I/D coherence** - a
store that hits an I-cache line invalidates it (the I bank's tags looked up by the store stream, or
the existing snoop port), and an I fill that misses looks the D-cache up and takes the dirty line (the
dmacoh handshake does this for DMA already) - then CINVA IC / CPUSHA's IC half are redundant and the
CPUSH's push half is redundant too (every other reader of memory - the SONIC, the RAM-copy reader -
goes through the coherency handshake; the firmware's `R` window is the one stale reader, a debug tool),
so `cpusha bc` could keep its semantics in hardware at near-zero cost (no sweep, no refill): the biggest
single gain left for Mac OS code, but a correctness-grade change (a day of RTL, the stale suite and
run_stale.sh race programs with code written and executed, a build). (b) **a cheaper sweep alone**
(epoch bits in the tags for a one-clock invalidate; the dirty push stays) saves the sweep's ~11 %, not
the refill's ~50 %. (c) **a ROM-file patch** of the HLock patch (`$4088781C bne.b` -> `bra.b`, or
jCacheFlush -> `rts`) removes the flush entirely but breaks the contract code loaders rely on
(LoadSeg's CODE resources would run stale from the I-cache); only as an upper-bound EXPERIMENT (we load
the ROM from a file, so it costs a card write and a restart, no build). First: measure a toolbox-heavy
workload's I-fill rate with perfstat (a Finder folder copy, Speedometer's graphics rows) to size the
gain on real work before (a). History: this entry.

**Sized on Speedometer's 8-bit QuickDraw test (the same afternoon, 12 s):** 10.1 M instructions/s, CPI 4.5;
EX busy 23 %, **read wait 55 %**, pipe empty 12 %; I fills 2.8 % (309k/s), D fills 11.4 % (613k/s), L2 96 %,
11k SDRAM misses/s; 59 redirects, 96 ID redirects, 174 Bcc per 1000. Three `q` rings: two caught pure drawing
loops in RAM (one of them a SINGLE 16-byte line for all 2048 instructions, no flush), the third a Toolbox
stretch with 3 flushes in 2048 instructions (one per ~700, above idle's rate). The `h` profile (15 s): the
flush routine's bucket 2.8 % (idle 11.3 %), the top buckets Speedometer's own loop at $18120..$1815F (23 %)
and QuickDraw's ROM at $40829F9C / $4082FFE0 / $4082B104 / $4083BC7x. So HLock's flushes cost this test
~10-13 % (the sweep 2.8 % + refills ~8-10 %), and its dominant term is the screen's read-modify-write
through the VRAM path (the 55 % read wait) - the vramfp prefetcher's territory, not the caches'. Verdict
for (a): most of idle and ~a tenth of Toolbox-heavy drawing; worth doing, after the VRAM read latency.

### 2026-12-27 (evening): icoh - a coherent instruction cache, CPUSHA without the refill

Steve: do it. Design (`CPU040_OPTS` bit 12 = 4096 -> 8127; island `ICOH`, compat `AP040_ICOH`, cache `ICOH`;
0 = today's RTL, clock for clock):

**The invariant the hardware keeps: no line is ever both valid in the instruction bank and stale.** Three
rules in `ap040_cache.v`:
1. **Every write to memory checks the instruction bank** (the I-checker, `ic_*`): a store the cache takes
   (`c_acc`: the C_IDLE acceptance and the st-acc PASS-accept, line stores included) and every DMA snoop
   (`s_stb`) read the row {1, set} of the TAG RAM through its port B - unused until now (port B stopped
   writing with plan S1b) - and, when port B of the valid RAM is free, the row's valid bits; the next
   clock compares the four tags with the write's tag (valid unknown = all valid, conservative) and a
   match records a row clear (`ic_inv_pend/ic_inv_row`), served through the existing port-B clear mux
   (`inv_*`, lowest priority). A snoop and a store in one clock: the snoop reads, the store's check goes
   to a one-entry redo slot (`icr_*`) that reads in the next free clock and wins over a new store's
   check (which takes the slot in turn); a store crossing a line queues its second line there too. A
   second match while a clear of ANOTHER row is pending, or a check with the slot full, ESCALATES
   (`ic_esc`): the instruction rows are swept clean (the old sweep over the I half, from C_IDLE) -
   rare and cheap against today's every-HLock sweep. The IFP's `icol` already refuses a hit in the edge
   that clears its row.
2. **An instruction miss over a dirty data line pushes it first**: in C_LOOK a miss of the instruction
   bank whose set has dirty data ways (`dsum`) goes through C_WLOOK in "I mode" (`wl_imode`: the walker's
   look-up state reads the data row {0, set} and compares the dirty ways' tags with `r_tag` instead of
   `wk_addr`); a match pushes that way (C_PUSH, back to C_IDLE, the request is level-held and comes
   round again with `il_chk` set, so the fill then goes out), no match returns to C_IDLE with `il_chk`
   set; `il_chk` falls with the request's ack. A bypassing instruction read (IE clear, a non-cacheable
   code page) pushes the set's dirty ways as a bypassing data read does (`bp_acc` drops `!c_instr`).
   The island orders the push before the fill by construction: a store handed over enters the L2's
   store pipeline in the hand-over clock (`n_go` with `l2_srdy`) and a fill's lookup waits for
   `l2_quiet`.
3. **The cache maintenance instructions** (`cinv_req`): with only the instruction cache selected, done
   as soon as the I-checker is idle (`ic_busy` = a check in flight, a clear pending, the redo slot, an
   escalation) - no sweep, nothing dropped: the contract "after the CINV the writes before it are
   visible to the fetch" holds because every one of those writes has been checked by then. With the
   data cache selected, the sweep walks the DATA rows only (256 clocks, `sweep_dsel`), pushes the dirty
   ones (as today) and CLEARS NOTHING (`sweep_clr` is off for the data bank under ICOH); CINV DC (drop
   without push) is treated as CPUSH DC, as today. `cinv_done` waits for the checker at the end
   (`cinv_dsw`: the data sweep is done, the checker not yet). The core's BTB clear on CINV IC stays.
   `cpusha bc` = HLock's flush thus costs the 256-row push sweep and nothing else: the working set stays
   in both caches. Preserved: the SONIC's and the RAM-copy reader's coherency handshakes (they read the
   data cache live), QDAccel's `cpusha dc` + `pushed` trick (a CPUSH DC still pushes), the firmware's `R`
   window (as before, stale for dirty lines until a push), A/UX's page-outs (physical coherence).

Not done on purpose: a flash invalidate of the I bank (epoch bits) - unneeded once the invalidate is
gone; a faster data sweep (skip clean rows by dsum) - a later round, the sweep is ~3 % of Speedometer's
drawing and ~11 % of idle. Benches: the island battery with ICOH (the island's default is 1; the stale
suite gets an `icoh0` configuration), new directed programs in `move16_asm/`: code written then executed
with `cpusha bc` / `cinva ic` / no flush at all (rule 2), code written by MOVE16, a DMA write into
executed code (tb_dmastress's DMA), CACR off/on around written code. History: this entry.

**Implemented the same evening** (`ap040_cache.v` ICOH; compat `AP040_ICOH`, island `ICOH` = 1 by default so
every bench runs it, `mac_bus.v` bit 12, main.vhd 8127). The directed program `move16_asm/icoh.s` on
tb_dmastress (which gained a program-driven DMA write of a longword, marker 13, a raw memory read, marker 14,
`P_ICOH`, `+icesc=N` = a forced escalation every N bus clocks, and the checker's event counters in its PASS
line): eleven tests - a stub rewritten by a store 32 times and called after `cpusha bc` / `cinva ic` /
`cinvl ic`; the line dirtied beside the code first; the code line written by MOVE16; 32 fresh lines never
executed (the store leaves them dirty, `cinva ic`, the fetch); a write-through page; code written by DMA
(the handshake pushes a dirty line first) with `cinva ic` or `cpusha bc`; the instruction cache DISABLED
(the bypassing fetch over the dirty data line, with and without `cpusha dc`), then enabled with `cinva ic`;
a burst of eight stores into eight cached stubs and one `cpusha bc`; and `cpusha dc` verified against raw
memory. **Green with ICOH at 16 KB**, with DMA and interrupts off and under the storm (321 row clears, 21
redo-slot reads, 112 I-mode look-ups of which 80 pushed; 0 escalations from the traffic - hence `+icesc`).
**Red on the lifted cache** (`P_ICOH=0`): the `cinva ic` variant returns the previous stub (d0 = 32 at
k = 1) - the code was dirty in the data cache and the fill read memory, as a real 040 does; rule 2 is what
makes it pass. A lesson from the first version of the program: a "store, then call, with NO maintenance"
variant fails on ICOH too, and rightly - the posted store can still sit in the bus unit's FIFO when the
jump's target fetch hits the instruction bank; that is the case CINV exists for (P_CINV drains the FIFO,
`bus_idle`, then waits for the checker), and ICOH promises cheap maintenance, not none. tb_vinv PASS; the
battery and the elaboration check running; build M9-icoh-R6 next (fresh with REF_REUSE: the island grew a
structure).

**The escalation path had a bug the traffic never reached** (found by `+icesc=3000`, which hung the program at a
`cpusha bc`): the new C_IDLE branch sat in the if-chain but not in `idle_go`, `rd_accept`, `wr_accept_upd` and
`store_inv`, so in the clock the FSM left for the escalation sweep the cache could still raise `c_acc` for a store
it never latched - a lost store. Rule: a new C_IDLE branch gates EVERY acceptance term (`ic_esc_go`). With the
fix: `+icesc=3000` under the storm PASS (27 escalations, 302 clears, 20 redo reads), `+icesc=700` with DMA and
interrupts off PASS (176 escalations). ELAB R6 OK. **Build M9-icoh-R6** (fresh with REF_REUSE from M9-perf-R6;
Vivado declined the incremental synthesis as expected): WNS +0.007, WHS +0.031, the RWDS hold 0.247, 89.3k LUTs
(M9-perf-R6 89.4k: the checker is a port-B read, four comparators and a few flops), 259.5 BRAM, zero phantom
Synth 8-295 loops; saved with fw/. Battery so far: dmastress 6/6 at 16 KB, misalign and auxbf PASS; misalign_nc
(the caches-off program) printed nothing inside run_dmastress.sh's 900 s timeout with three simulations sharing
the Mac and PASSES rerun alone (16 KB, the fixed cache);
pfstress 6/6, the stale suite (board16 / icoh0), funimp, rand and run.sh still running.

**On the board (2026-12-27 ~15:00, Steve's go): M9-icoh-R6 boots Mac OS 8.1 to the Finder, keyboard and mouse fine,
Quake runs.** perfstat, the idle Finder over 10 s: CPI 7.7 -> 2.76, 5.9 -> 16.4 M instructions/s (the same idle loop
2.8x faster), instruction fetches filling a line 17.5 % -> 0.2 % (1.3 M -> 54k fills/s), data accesses filling a line
13.1 % -> 0.2 %, L2 lookups 1.57 M -> 70k a second: HLock's flushes no longer empty the caches. Quake demo1 over 20 s:
CPI 2.233 vs 2.227, I fills 0.3 %, D fills 4.1 %, L2 68 % - identical, as predicted (no HLock in its loop); Quake's own profile: 968 frames at
92.02 ms a frame, 10.9 fps (94.26 on M9-l2k512-R6; Steve's Quake build may be slightly newer either way, so the
2.4 % is within that noise), scan edges 49.4 % (spans/z/sky/water 33.1 %, edge sort + span gen 9.0 %), world BSP +
edges 17.5 %, alias models 9.8 %, view model 6.0 %, surface cache 7.2 %, setup 4.4 %. Speedometer
under MAC OS 8.1 (every earlier record is 7.5.3, so the colour rows are not comparable): CPU 2.79, Graf 0.85, Disk
4.35, Math 32.87, PR 1.84; KWhet 11.50, Dhry 2.34, Towers 2.62, Quicksort 2.56, Bubble 2.17, Queens 2.18, Puzzle 2.72,
Permute 2.31, Int Matrix 3.50, Sieve 2.74, integer average 3.46 (= clk45); FPU 1.11/1.48/1.32, average 1.30; B&W 1.05,
2 bit 0.87, 4 bit 0.65, 8 bit 1.92, 16 bit 1.69, Color Ave. 1.24; headline 1.237. The CPU and integer rows are
clk45's to the digit (no regression); B&W and 2 bit are UP (0.77 -> 1.05, 0.68 -> 0.87: the ROM's drawing keeps its
caches now), 4 bit and 16 bit down (0.98 -> 0.65, 2.18 -> 1.69) - 8.1's QuickDraw, as the 7.5.3 run then showed. **Speedometer
under 7.5.3 (15:02), against M9-l2k512-R6's record: B&W 0.77 -> 1.03, 2 bit 0.68 -> 0.87, 4 bit 0.98 -> 1.34, 8 bit
1.94 -> 2.51, 16 bit 2.18 -> 2.30, Color Ave. 1.43 -> 1.61; Graf 0.86; CPU 2.79, integer average 3.48, FPU 1.30, Disk
3.58 - every drawing row up 6-37 %, the CPU rows unchanged.** The
redirect counts stand (idle 95 back-end / 149 ID per 1000: the A-trap dispatch), so the next idle term is the
exception path, not the caches.

**The stale suite then found a LATENT fast-path hazard that ICOH uncovers (the same evening).** `run_stale.sh` p1
failed on every ICOH-on configuration (board16, board15, l1k16) at scenario 249 (`move16`) and passed on HEAD; the
bisect (five variants, one feature reverted each) named the keep-valid sweep, and the sub-bisect (`v5a`) that alone
keeping the data rows valid after a `cpusha` is enough to fail. A probe of the four lines in a private copy of the
cache showed every step right - the misaligned store's merge, the MOVE16 line read (C_LRD), the MOVE16 line store
into the RESIDENT destination (C_MERGEL, three beats with the right words), the longword store's merge - and then
the check's read of longword 2 never reached the FSM: the data fast path answered it. A MOVE16 line store that
HITS is posted (acknowledged at acceptance, popped from the bus unit's FIFO) and lands longwords 1..3 over the
three C_MERGEL clocks AFTER that; a read of the line launched meanwhile finds nothing pending to collide with
(the FIFO's line-store overlap test is right, the entry is just gone) and the fast path's refusal rule - a write
to the lookup's own index in the launch edge, everything else "judged by the overlap test" - assumes a store's
data is in the arrays a clock after it leaves the FIFO, which holds for every store but a line store's beats.
Before ICOH the destination line of a MOVE16 was practically never resident (the sweeps emptied the cache), the
read missed in the fast path and waited behind the store in the FSM: hidden since move16line (2026-10-30).
Mac OS's BlockMove (two MOVE16 a turn) followed by a read of the copied bytes can meet it on a build with ICOH
and resident lines - M9-icoh-R6 on the board has the hazard. **Fix** (`g_dfp`): `mergel_act` = a line store's
merge clock or C_MERGEL refuses the fast path in the launch edge (`g_col`) and the answer clock (`d_busy_now`):
the read takes the slow path, which waits for the beats. The simplified reproductions (`move16_asm/ml16.s`,
`ml16b.s` = scenario 249 with the source clean/dirty/re-read) passed even without the fix - the hazard needs the
read's early launch to land inside the three-clock window, which p1's surrounding code happened to do; ml16b stays
as a regression of the merged-line values. The battery runs again on the fixed file (dmastress, icoh/ml16,
pfstress, stale p1..p11 on board16 + icoh0 + race, funimp, rand, run.sh); build M9-icoh2-R6 after it.

### 2026-12-27 (16:00): the idle mouse hang on 0.5 - the CSR's joystick bits

Steve booted the flashed 0.5, left it idle and came back to a dead mouse (an Amiga-mode mouSTer).
Read live, nothing reset: two `q` rings three seconds apart showed different code (the system heap,
then the Finder's) - the CPU alive; `macmon.py mouse 80 60` between two HDMI captures moved the
pointer (the diff box the size of a cursor moved 80 right and 60 down) - the ADB report path alive,
the port's own counts the dead part; re-plugging the adapter changed nothing; a 1351-mode mouSTer on
the same port WORKED; the Amiga one was dead again; a help menu opened and closed from the remote
control (`macmon.py keys HELP` twice) brought the Amiga mouse BACK. The menu's close is the one thing
that ORs `M2M$CSR_KBD_JOY` into the CSR (options.asm); the framework's debouncer gates the direction
and fire pins by `csr_joy1_o` and leaves the paddle lines alone - so the CSR's joystick bits had been
cleared while the Mac idled, which hides an Amiga mouse (pins 1..4) and spares a 1351 (the paddles).
The firmware clears them in two places only: the menu's entry (`RP_OPTM_START`, restored at its close)
and the reset path (`RP_SYSTEM_START`, restored by shell.asm's start); nothing else writes the CSR with
a mask on those bits (every `M2M$CSR` access in M2M/rom and m2m-rom.asm read); the flip of the ports is
a constant 0; QNICE's register is written by the CPU alone. So: a stray CPU write to 0xFF00, or a path
not yet seen. **The watch (firmware, in the 0.5.1 candidate):** `B3_MNT_STEP` (the idle slice) checks
the three bits while no menu runs (`OPTM_ACTIVE` 0); off = prints `JOYOFF` + the CSR's value once and
ORs them back - the symptom cured on the spot, the value naming the writer (a value with bit 3 kept
and bits 4..5 clear is a mask; a value with other bits changed a stray store). Next: Steve idles 0.5.1
with the serial log running. Also learned: the 1351-mode adapter is the test for "the gate or the
decoder", and the help menu the cure without a restart.

### 2026-12-27 (16:30): a garbled 800x600 Thousands screen under 8.1 on 0.5 - transient, open

Steve's photo (Mac OS 8.1, Monitors & Sound at 800x600/56 Hz, Thousands): every display row holds a
complete Mac row (832 pixels), a garbage stripe (the row's 32-pixel pad) and the first ~192 pixels of
the next row; the desktop fills the top ~81 % of the picture, the rest unwritten VRAM. That is the
exact signature of a scaler at 2048-byte rows and 768 lines reading a frame drawn at 1664-byte rows
and 600 lines (1664/2048 = 0.81). After "switching around a bit" the screen was fine, so the geometry
was not stuck: the switch's intermediate state was latched - `mac_dafb.vhd` sets the width and
height only at a CTRL1/CTRL2 write (the stride and the depth are taken continuously), and 8.1's
driver may write the registers in an order 7.5's does not. Not the RAM disk (RAM, not VRAM). Capture
method for the next time: the trace ring on the video board (`tracedump.py -c v`), the depth
switch, `t`: the driver's register writes in order name the combination the core latched. A fix
would re-run the lookup on every register of the mode (CTRL1, CTRL2, the depth, the base) rather
than on the CTRL writes alone, once the order is known. Also noted: on the 1024x768 and the other
fixed monitor types the lookup takes the size from the sense alone, so a driver offering 800x600 on
them would be shown wrong at every depth - the 800x600 strides ($0D0/$1A0/$340) could be honoured
there too.

**FOUND the same hour (Steve: "it's when I set 1024x768 in Monitors"): the help menu's Monitor line.** The
Monitor submenu sets the type the ROM senses at the next restart, but `mac_dafb.vhd` read `mon_i` LIVE at
every CTRL write: the menu moved to 1024x768, the next depth switch wrote CTRL1/2, the lookup took the
1024x768 geometry (2048-byte rows, 768 lines) while 8.1's driver, which sensed VGA at boot, kept its
800x600 registers - the photo's pattern exactly, and after the restart (the ROM senses 1024x768 and
configures it) everything was fine. Fix: the type the ROM SENSED is latched at the ROM's read of the
SENSE register (`m_mon`, also at a reset) and the lookup takes that; the menu changes what the next
sense returns, nothing before. tb_dafb: the ROM senses before each mode in the bench now (as the ROM
does), plus the case "the menu moves to 1024x768 after the sense: the VGA 800x600 mode keeps its
geometry; a new sense, then 1024x768". PASS. In the 0.5.1 candidate (M9-icoh4-R6). Steve's wish: a
monitor "that works for anything" as MegaPPC's - possible only if the Quadra ROM's DAFB driver has a
multiscan sense entry with several timings (the VGA entry has two); to be read out of the ROM's driver
table with capstone, and the core's geometry would then follow the DAFB timing registers (the strides
alone cannot tell 640x480 from 1024x768 at one depth), learned from one trace capture per mode.
`move16_asm/ml16.s` (the MOVE16 line store into an absent / clean / dirty resident line, every longword
read back, the memory read raw) passes on the fixed cache: its two earlier hangs were the test's own
(a register clobbered, then its loop marker reaching the bench's request code 14).

**Battery 2 on the final cache (2026-12-27, 15:25-18:01), all green:** dmastress 6/6 at 16 KB + misalign, auxbf
(misalign_nc separately: PASS); icoh.s (DMA/IRQ off, the storm, the storm + forced escalations), ml16 (DMA/IRQ off),
ml16b (both); pfstress 6/6; stale p1..p8/p10/p11 on board16 (512 KB L2, 16 KB L1s, ICOH), p1..p3 on icoh0, the race
program; funimp 4/4; rand 4 seeds (the same checksums as before the fix); run.sh every bench. **M9-icoh4-R6 = the
0.5.1 candidate on the board (17:2x): boots 8.1, Speedometer the same as icoh's, 35 min with idle stretches and no
JOYOFF on the serial line (the PRAM save every 5 min the only firmware activity).** Builds of the day: M9-perf-R6
(+0.024, perf counters), M9-icoh-R6 (+0.007, the coherent cache - carries the MOVE16 hazard), M9-icoh2-R6 (+0.259,
+ the fast-path fix), M9-icoh3-R6 (+0.221, + help text, 0.5.1, the CSR watch), M9-icoh4-R6 (+0.274, + the latched
monitor sense) = the REF.

### 2026-12-27 (18:10): a multiscan monitor for MegaMac? The ROM and Apple's sense codes

Steve's wish: one monitor type that offers every resolution, as MegaPPC's. The Quadra 800 ROM
(`~/Desktop/megamac/quadra800.rom`): the DAFB driver `.Display_Video_Apple_DAFB` is a DRVR at $0FB6EC
(open $A0, control $360, status $BDA, close $B96); the built-in video declaration area ($0F2FB2..)
names the machines ("Macintosh A..J, AA Built-In Video") and NINE monitor types - Portrait, RGB
(12"), Two-Page, 16" Color, Hi-Res, RGB Portrait, 21" Color, 19" RGB, LCD - plus the VGA/SVGA pair
without a name string; no "Multiple Scan" anywhere in the ROM (February 1993: the Multiple Scan
displays came in 1994). So the ROM driver alone cannot do it. Apple's Technote HW 30 (via the Tech
Info Library text copy) gives the codes: the multiple-scan displays are TYPE-6 extended monitors - the
3-bit code 110 (Hi-Res) plus an extended read (drive one sense line low, read the other two): Multiple
Scan 14 = 00/00/11, Multiple Scan 16 (what the Multiple Scan 17 presents) = 00/10/11, Multiple Scan 21
(the Multiple Scan 20) = 10/00/11, in the order "sense 2 low: 1&0 / sense 1 low: 2&0 / sense 0 low:
2&1"; their resolution tables: MS14 640x480 + 832x624, MS16 those + 1024x768, MS21 those + 1152x870
(the frame rates 66.67 / 74.55 / 74.93 / 75.08 Hz, i.e. the classic monitors' timings - the DAFB has
those already). The existing type-7 monitors in `mac_dafb.vhd` (VGA 01/01/11, 16" 10/11/01, 19"
11/10/10) are modelled with a 3-bit "ext" diode mask; a type-6 monitor needs the three two-bit answers
as given. **Whether Mac OS 7.5+/8.1 drives a multiscan display on a Quadra 800's DAFB is a software
question** (Apple's Display Enabler added multiscan sResources for the 1993 Quadras, which the ROM
driver then serves); the cheap and decisive test: a help-menu line "Multiple Scan 17" = type 6 with
00/10/11 (a `sense_read` branch with the answer triplet, `mon_i` "110"), then see what 8.1's Monitors
& Sound offers. If it lists 640x480 / 832x624 / 1024x768 the second half follows: the core's
geometry from the DAFB timing registers (the strides alone cannot tell 640x480 from 1024x768 at one
depth), learned from one trace capture per mode. Not built yet.

### 2026-12-27 (18:30): "Reset PRAM (zap)" in the help menu

Steve's 8.1 RAM disk (3 MB, a PRAM setting) came back under the 7.6.1 install CD as an unreadable disk
that cannot be ejected (a RAM disk's driver re-presents it); the ROM's zap by hand (MEGA = Command, ALT =
Option, + P + R through the boot) failed - four keys at once on the MEGA65's matrix, or the timing - while
the same four keys held through the firmware's `r` reset from the remote control worked at once (the RC
register is OR-ed over the matrix and survives the core's reset). So: a menu line, main page item 42
"Reset PRAM (zap)" (`OPTM_G_ZAP` 13, momentary; OPTM_SIZE 45, OPTM_DY 17; the heap demand 923 of
MENU_HEAP_SIZE 928). The firmware: `OSM_SEL_POST` became a FAR_CALL stub to bank 3's `B3_OSM_SEL_POST`
(the fixed ROM was at 32766/32768: 7 words freed, 32759 now), which opens the trace page or runs `B3_ZAP`:
the four key-down words into the RC register, the core reset as `r` does, `ZAP_CNT` = 15260 ticks of
IO$CYC_MID (~20 s); `B3_MNT_STEP` counts the ticks down in the idle slice and writes the four key-up
words at zero. `ZAP_CNT` is cleared in `B3_PREP_START`. Build M9-icoh5-R6 (incremental from icoh4).


### 2026-12-27 (night): a fresh 7.6.1 install crashes at its first boot - Open Transport/PPP 1.0, not the core

Steve made a fresh Mac OS 7.6.1 "this Macintosh" install on an empty image (HD SC Setup 7.3.5's
driver, the installer running on M9-icoh4-R6): Disk First Aid clean, then an **address error at
"Starting Up"** on every boot (a type 3 once while browsing the Extensions Manager on a Shift boot
that did register). The old 7.6.1 and 8.1 images boot on the same core and PRAM. Six hours of
suspects, in the order they fell:

- **Not the core:** the same crash on M9-perf-R6 (before icoh) and on M9-frztrig-R6 (before the inbox
  volume), and **QEMU's Quadra 800 with the real ROM crashes the same image** at the same point of the
  boot ("Starting Up", a bus error there). Not the SD writes or the installer's tome expansion on the
  island either: every file of the fresh System Folder is byte-identical to the old image's copy (the
  OT libraries included; fonts, Apple Menu Options and the ASLM prefs differ by their own bookkeeping),
  the System file resource for resource (one 'vm  ' resource with the volume's name, one 2-byte
  difference in 'gpch' 222 = an ATA-manager detail that led nowhere: $AAF1 is the ATA Manager's trap).
- **The crash code** (the firmware's single-shot watch on the DSErrCode write with value 2, armed
  right after the firmware `r`, froze the retired-PC ring at the fault; RAM read with ramdump.py and
  the heap region's strings): `OpenTpt Remote Access 68K` (Open Transport/PPP 1.0, an ASLM 'libr'),
  code resource 'cd19' 2 at +$868: a constructor allocates an object, stores the class's vtable
  pointer at +$12c, memsets +8..+$2C, and the caller then calls a method through +$12c - garbage
  on the board. In QEMU the SAME function faults a few instructions earlier: its first callee
  returns with a4 trashed (`EFF0203C`). Both are stack/register damage inside the library's
  startup, not a wrong value from the hardware.
- **Not the date** (QEMU with `-rtc base=1997`), **not the RAM size** (QEMU with 32 MB), not the
  Serial Arbitrator alone. **Only that one file:** the image with `OpenTpt Remote Access 68K` moved
  into "Extensions (Disabled)" boots to the Finder in QEMU with Open Transport, the Modem library,
  the Serial Arbitrator and the PPP/Modem panels in place (`~/megamac-builds/vm-test/bisect/nora.img`
  = Steve's `install_test.img` with that one move, for the card).
- **Why the old image never saw it:** an upgrade over the 7.5.3 install kept CLASSIC networking
  (MacTCP DNR in its System Folder); Open Transport's 68K libraries, OT/PPP's among them, load only
  under Open Transport. 8.1 ships Remote Access 3.1 instead.

Open: why Apple's library misbehaves on a Quadra 800 in QEMU and on ours alike (1997 Quadras ran
this install). The next step, if wanted, is the callee at 'cd19' 2 +$BC18 under QEMU's gdb stub
(`CORE/sim`-free: `~/megamac-builds/vm-test/qemu.sh -s -S`, `scratchpad/rsp.py` is a 60-line GDB
remote client; QEMU's data watchpoints work, its code breakpoints did not fire for RAM code).

Tool lessons, expensive ones: (1) **the firmware takes ONE serial byte per main-loop slice**:
`macmon.py raw` bursts a whole command and loses characters - every 16-digit filter/trigger I sent
that way was silently dropped (the include filter `fF9800000FFFFF000` only looked right by luck);
send paced (20 ms a character, `scratchpad/sersend.py`). (2) A block reader over `X` must wait for
the WHOLE reply ("\n\r") before the next command: a lost leading `X` lets the hex digits run as
commands, and `D` among them announces the firmware's 4096-sector dummy disk = the Mac's "?" icon
twice tonight; `d` (lowercase) only prints. (3) The hardware freeze trigger `H` compares Macintosh-bus
cycles only: a low-memory write such as DSErrCode never fires it; the firmware's `g` watch does.
(4) The VBL handler touches four DAFB registers every 16 ms, so a DAFB ring holds 4 s unless the
include filter stops at $0FF (`fF9800000FFFFFF00`). (5) A boot's DAFB register trace from both images:
the ROM's driver (a RAM copy at $8A32) initialises once, then the System's `.Display_Video_Apple_DAFB`
(DRVR 123, NOT the ROM's code) takes over on the old image - a red herring for this crash, but the
record of how 7.6.1 drives the DAFB.

**2026-12-28 (00:30): board-confirmed on M9-icoh5-R6** - nora.img (the fresh 7.6.1 with `OpenTpt Remote
Access 68K` disabled) boots on 0.5 and on the candidate; a fresh **Mac OS 8.1 default install** (Open
Transport and Remote Access 3.1 as the installer puts them) boots from the disk, the whole install written
over the native 4-bit SD bus (host register `0035`) - the reporter's "Invalid sibling link" on 0.5 is not
reproduced by a native-bus fresh install here. The release notes recommend 8.1 for a fresh install.

### 2027-01-02: the card's file system checked at a mount (mntchk)

**Why.** nobruinfo (Discord) keeps getting a damaged System on a fresh 8.1 install: Disk First Aid's
"Invalid sibling link" (the catalog B-tree's node links), then after a restart a Sad Mac `0000000F /
00007FFF`, earlier "bus errors and other stuff every time". The codes: class `000F` = a software
exception during the boot, the detail = the System Error number that would have gone into a bomb dialog
had the System been up - `7FFF` = 32767 = dsSysErr, the "general system error", which the ROM raises when
something fundamental fails before the System runs; on a Quadra nearly always a damaged startup disk.
`0F/0001` would be dsBusError, the same family. Steve cannot reproduce it, and his answer rules the known
bug out: 0.5.1, the card in the slot since power-on (SPI mode, whose read bug 0.5 had already fixed; the
native twin is 0.5.1's), Standard HFS with Apple's driver partition, a dd image. What is left is how the
files reach the card: every one of them through a development branch of mega65-ftp over the network (he
will not use a card reader), which does its own FAT32 allocation. MegaMac reads an image's cluster chain
once at the mount (`FAT32$FILE_MAP`) and the IDE engine then reads and writes those card sectors
directly, so a FAT the uploader left wrong - a chain that does not end where the file does, two files
sharing clusters - lands the Mac's writes in the wrong sectors, and nothing on our side said so.
FILE_MAP refused only a chain that ends early.

**The SD write path reviewed first** (in case he did everything right): `sdhost.vhd` waits for the
card's data response token and the programming busy on both buses, a rejected or missing response goes
to S_FAIL, `ide_engine.vhd` then sets `fin_err` (the Mac gets the error) and counts it; a preempted
multi-block write resumes from the block it reached. No silent hole there.

**The check** (`CORE/m2m-rom/mntchk.asm` + `mntchk_vars.asm`, code bank 3, included like the exchange
module; `MAP_CHECKED` = the fixed ROM's stub, replacing the plain `FAT32$FILE_MAP` call in DISK_PREP - the
disk, the CD, the ROM file, a cue's FILE - and in FLOP_PREP, the unit in R11):

1. the chain's end: after FILE_MAP, `FAT32$FILE_SEEK` to the file's last byte (the handle's current
   cluster is then the chain's last; DISK_PREP's and FLOP_PREP's seek to the end afterwards continues
   from there) and `_F32_FATNEXT` on that cluster: a data cluster there = the chain runs on past the
   file's end (`MCK_E_LONG` 0x0E11); 0, 1 or the bad-cluster marker 0x0FFFFFF7 (which the library counts
   as a data cluster, so it is tested apart) = the FAT does not even own the file's last cluster, the
   next upload takes it (`MCK_E_FREE` 0x0E12);
2. the overlap: a single-extent image against the single-extent images mounted at the time (`MCK_VAL`/
   `MCK_RANGE` per unit, first and last cluster; DISK_EJECT, FLOP_EJECT and FLOP_AWAY clear a unit; a
   refused image's unit is void from the check's start; never against itself) = `MCK_E_OVL` 0x0E13 with
   the other line's name (Disk / CD / Floppy). Fragmented images are recorded and compared with nothing
   (the firmware keeps the maps in the IDE board's write-only window; Steve's and the reporter's files are
   one extent each).

A verdict refuses the mount as any mount error does (`MCK_MSG` -> the browser's message, built in
`MCK_BUF` from the bank's texts, every line under 37 characters), and at the start `MCK_WARN_SHOW`
(bank 3, after the three MNT_STARTs in B3_PREP_START) shows a refused start-up image's path and message
on the screen until a key, as CFG_SIGWARN shows a reset settings file; DISK_AUTO logs the path and the
message on the serial line (before: the message only; "cannot open" unchanged). FLOP_PREP's map errors
were all "too fragmented" before; now only FAT32$ERR_MAPSIZE is. Room: DISK_AUTO moved from the fixed
ROM into bank 3 (every caller is there; the MNT_LOG_FAIL stub went with it) - fixed ROM 32759 -> 32714
of 32768, bank 3 2827 -> 3758 of 4096, 212 variable words (HEAP 0xC4BD, + HEAP_SIZE = 0xF4BD against
the stack's 0xF8E0). The extra seek costs one FAT sector read per 128 clusters, what FILE_MAP costs.

**Bench** `CORE/sim/mntchk/run.sh` (the exchange bench's shape: the module in the QNICE emulator on a
generated FAT32 image, 512 B / 4 KB / 32 KB clusters): `gen.py` makes GOOD (5 clusters), FRAG (rewired
through the gaps of deleted files - mtools allocates contiguously behind everything), LONG (one cluster
appended after the last, itself ended), FREE (the last entry 0), BADC (0x0FFFFFF7), SHORT (the chain cut
after 2 of 4: FILE_MAP's own ERR_CHAIN), CROSS / CROSS2 (directory entries pointing at the tails of GOOD /
GOOD2: a cross-link both chains end cleanly - the only shape the chain check cannot see), EMPTY, ONE
(100 bytes); `harness.asm` runs MCK_CHECK as the firmware does, with ejects between; `compare.py` holds
19 records (the codes, the extents, the message texts and their line widths). 19/19 at every size.
Learned: the QNICE `.lis` address is the four-hex column behind the line counter (B3_MNT_LOGF `9AEA`).

**A second round, if his card is clean:** the overlap check cannot see a cross-link with a file that is
not mounted (a second image, an ISO lying on the card); a FAT scan at the mount (every entry's referrer
counted) would, at ~2 s per 4 MB of FAT over SPI. The discriminating tests he can run over the network
meanwhile: upload the image, upload another big file, download the first again and compare checksums
(a changed file = the uploader cross-links); and, once the Mac reports the sibling link, download the
image and run Disk First Aid on it in an emulator (damaged there too = the card's data; clean = MegaMac
and mega65-ftp disagree about the file's clusters).

**Board-confirmed 2027-01-02 01:35** on M9-icoh5-R6 + `fw/patched-mntchk.bit` (a JTAG load): boots to the
Finder with the remembered disk and the inbox through the checked DISK_PREP, a floppy image mounted over the
remote control goes through FLOP_PREP's check and appears on the desktop, ejected again. The verdict paths
are the bench's (Steve's card is sound); a damaged image on a card is the reporter's to produce.
