MegaMac - a 68040 colour Macintosh for the MEGA65
=================================================

MegaMac is an FPGA core for the [MEGA65](https://mega65.org) that builds the
old-school Macintosh Apple never shipped: one 68040 at 42 MHz with MMU, FPU and
caches, 32 MB of RAM, a colour framebuffer with a blitter, and a hard disk
served from the SD card, all behind the MEGA65's HDMI port, keyboard and menu.
The first release target is **System 7.5.5**.

**Status: pre-alpha, under construction.** Nothing to download yet. The core
builds, boots the Quadra 800 ROM from the SD card and runs it through its
self-test, VIA and PRAM initialisation; the Macintosh video, keyboard, mouse
and disk are the next milestones. Progress, design and the open decisions are
in [doc/developers/fantasy-mac.md](doc/developers/fantasy-mac.md).

| Milestone | What | State |
|---|---|---|
| M0 | Stock Megamiga builds with Vivado 2026.1 in Docker and runs on the R6 | done (2026-10-21) |
| M1 | Amiga chipset out; the CPU island on a Macintosh bus, ROM and RAM in the SDRAM, the RTG framebuffer, the IDE engine, the menu and the firmware | done (2026-10-21) |
| M2 | VIA1/VIA2, interrupt glue, the I/O slice, RTC/PRAM, SONIC, SCSI chip and ADB transceiver models, a CPU trace (screen and serial) with the PC | done (2026-10-22): the ROM reaches its boot-device scan |
| M3 | Framebuffer: the happy Mac on HDMI; ADB keyboard and mouse | the ROM's "no boot disk" screen (640x480, 8 bit, the DAFB model) is in the framebuffer (2026-10-22); keyboard and mouse devices built, untested |
| M4 | Boots Mac OS from a disk image on the SD card; PRAM persists | the SCSI disk and CD-ROM targets behind the 53C96 and the "Disk:" / "CD:" menu lines are built and proven on the board with a zero-sector disk (2026-10-23: the ROM reads block 0 through the whole SCSI path and keeps scanning for a bootable device); the plan is to boot Apple's install CD and install onto a blank image from inside the Mac - the images on the SD card are the next test |
| M5 | **Release 1: System 7.5.5** from a stock install: sound, PRAM, keyboard, mouse, MMU on; Color QuickDraw with the Macintosh pixel formats from 1-bit to 32-bit colour | |
| M6 | QuickDraw acceleration: rectangle fills, bitmap copies and scrolling go to the blitter | |
| M7 | The fantasy GPU: 2D acceleration beyond the blitter, then a Voodoo 1 inspired, Glide compatible 3D unit if the FPGA has room | |

What you need
-------------

* A MEGA65 **R6** (the R4 and R5 projects are kept in sync but untested; the
  R3 has no SDRAM and cannot run MegaMac).
* For the disk (M4, untested): a blank image file for the hard disk (`mkfile 500m
  disk.img` on a Mac, or `dd if=/dev/zero of=disk.img bs=1m count=500`) and the
  `.iso`/`.toast` of a bootable System 7.5 install CD; as `/megamac/disk.img` and
  `/megamac/cd.iso` they are mounted at start, other files through the `Disk:` and
  `CD:` menu lines. The Mac formats the blank image itself (Apple HD SC Setup or
  Drive Setup from the CD) and installs onto it.
* A Quadra 800 ROM image (the 1 MB ROM with checksum `F1ACAD13`, shared by
  the Centris 610/650 and Quadra 800) as `/megamac/quadra800.rom` on the SD
  card. The ROM is Apple's and is **not** part of MegaMac.
* Later: a Macintosh system install on a disk image.

What it is made of
------------------

MegaMac is a fork of [Megamiga](https://github.com/johansmolinski/Megamiga) by
Johan Smolinski, the Amiga core for the MEGA65 that grew out of sy2002's
[AExp](https://github.com/sy2002/AExp). The Amiga chipset is gone; what stays
is the machinery around it:

* the [MiSTer2MEGA65](https://github.com/sy2002/MiSTer2MEGA65) framework and
  the [QNICE](https://github.com/sy2002/QNICE-FPGA) firmware (menu, SD card,
  FAT32, HDMI/VGA output, HyperRAM)
* the [AP68040-pipelined](https://github.com/ranzbak/AP68040-pipelined) CPU
  by Adam Polkosnik, Renee Cousins and Paul Honig, in Megamiga's bus island
  with its 32-bit path into the SDRAM
* Minimig's SDRAM controller, Megamiga's RTG graphics card with its blitter
  (the Macintosh framebuffer), and the IDE/SD sector engine (the hard disk)

New for the Macintosh, in `CORE/vhdl/` and `CORE/rtl_mac/`: the bus wrapper
(`mac_bus.v`), the SDRAM map with the ROM loader (`mac_sdram.vhd`), the I/O
slice with two 6522 VIAs, the RTC/PRAM chip and the interrupt glue
(`mac_io.vhd`, `mac_rtc.vhd`; the VIA is Gideon Zweijtzer's from
[MacPlus_MiSTer](https://github.com/MiSTer-devel/MacPlus_MiSTer)), and the
CPU trace (`mac_trace.vhd`). QEMU's q800 machine was the reference for the
Quadra's I/O.

Building
--------

Vivado 2026.1 runs in a Docker container on the developer's Mac; `CORE/docker-build.sh R6`
builds the R6 bitstream (about 20 minutes), `CORE/elab_check.tcl` is a quick
RTL elaboration. The engineering notes for the port are in
[doc/developers/fantasy-mac.md](doc/developers/fantasy-mac.md), the rules of
the house in [AGENTS.md](AGENTS.md). Megamiga's own documentation (its README,
version history and the Amiga user guides in `doc/`) is kept in
[doc/megamiga/](doc/megamiga/) and `doc/` for reference while the fork is
young; it describes the Amiga core, not MegaMac.

Licence
-------

GNU GPL v3, see [LICENSE](LICENSE); parts under other free licences as
marked in the sources. Credits in [AUTHORS](AUTHORS). Macintosh and Apple
are trademarks of Apple Inc.; MegaMac is not affiliated with Apple.
