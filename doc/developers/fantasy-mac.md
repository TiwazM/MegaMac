# Fantasy Mac on Megamiga - plan (2026-10-20)

This fork (`Megamac`, Steve Hanff / Tiwaz) turns the Megamiga Amiga core for
the MEGA65 R6 into a 68040 colour Macintosh that Apple never built. Johan
Smolinski's Megamiga stays the `upstream` remote: CPU, SDRAM, RTG and IDE
fixes are pulled from there; nothing merges back.

Status: plan agreed, decisions below taken. No HDL has been changed yet; M0 (stock R6 build) is done, M1 is next.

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
- Colour framebuffer from day one, QuickDraw acceleration later.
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
| SONIC ethernet | `$50F0A000` (+PROM `$50F08000`) | Not present at first; VIA2 must report no card. |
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
| M2 | ROM + RAM + VIA1/VIA2 + interrupt glue + stubs: the ROM runs to the point of probing video/SCSI (visible in a QNICE debug trace or simulation). |
| M3 | Framebuffer: happy Mac / "?" floppy icon on HDMI (ROM video driver via DAFB emulation or our patched driver on RTG VRAM). ADB keyboard and mouse move the cursor. |
| M4 | Boots Mac OS 7.1 from an SD-backed disk image (option A or B). PRAM persists. |
| M5 | **Release 1: System 7.5.5** boots and runs from a stock install on the SD card: sound, PRAM, keyboard, mouse, colour video; MMU on. SCC serial over PMOD, Virtual Memory, 7.6 and 8.1 come after the release. |
| M6 | QuickDraw acceleration: a Mac-side driver/INIT replaces the QuickDraw bottleneck procs (StdRect, StdBits, CopyBits) and hands fills/blits to `rtg_blitter`. Then grow the blitter into the fantasy GPU. |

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
