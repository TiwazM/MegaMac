MegaMac - a 68040 colour Macintosh for the MEGA65
=================================================

MegaMac is an FPGA core for the [MEGA65](https://mega65.org) that builds the
old-school Macintosh Apple never shipped: one 68040 at 42 MHz with MMU, FPU and
caches, 60 MB of RAM, a colour framebuffer with a blitter, sound, and a hard disk
and CD-ROM served from the SD card, all behind the MEGA65's HDMI port, keyboard
and menu. It boots the Quadra 800 ROM. The first release target is
**System 7.5.5**.

**Status: alpha, under construction, nothing to download yet.** On the
developer's MEGA65 R6 the core formats a blank disk image with Apple HD SC
Setup, installs System 7.5.3 from the CD image and boots from the installed
disk to the Finder, with 60 MB of RAM, colour at every depth from Black &
White to Thousands at the Quadra 800's resolutions, the start-up chime and the
Sound Manager's sounds, a mouse and keyboard, Ethernet (EtherTalk and MacTCP
over the MEGA65's port), files copied in from the SD card, and settings that
survive a power cycle. Speedometer 4 puts it level with a Quadra 800 on the
integer tests, at 0.94 of the floating-point mark of a Quadra 605 (the 800:
0.98) and at two thirds of the 800 on QuickDraw, which is what the blitter is
for next. Progress, design notes and the open items are in
[doc/developers/fantasy-mac.md](doc/developers/fantasy-mac.md).

| Milestone | What | State |
|---|---|---|
| M0 | Stock Megamiga builds in Docker and runs on the R6 | done (2026-10-21) |
| M1 | Amiga chipset out; the CPU island on a Macintosh bus, ROM and RAM in the SDRAM, the RTG framebuffer, the IDE engine, the menu and the firmware | done (2026-10-21) |
| M2 | VIA1/VIA2, interrupt glue, the I/O slice, RTC/PRAM, SONIC, SCSI chip and ADB transceiver models, a CPU trace (screen and serial) with the PC | done (2026-10-22) |
| M3 | Framebuffer: the Macintosh picture on HDMI; ADB keyboard and mouse | done (2026-10-22) |
| M4 | Boots Mac OS from a disk image on the SD card; PRAM persists | **done (2026-10-25)**: the 53C96 SCSI chip with a hard disk and a CD-ROM target served by the SD sector engine; HD SC Setup formats the image, the installer fills it, the Mac boots from it; the Z8530 and EASC models (sound, including the ROM's CD-XA compressed chime); the 256 PRAM bytes in `/megamac/pram.bin`, the clock from the MEGA65's battery RTC; 60 MB of RAM in the four banks the ROM sizes and packs |
| M5 | **Release 1 feature set**: the SD Card Tool lists the SD card and copies files to the Mac; Ethernet (the built-in SONIC on the MEGA65's PHY: EtherTalk, MacTCP); Color QuickDraw with the Macintosh pixel formats from 1-bit to 16-bit at the Quadra's resolutions; the 68040's FPU and caches brought up to speed; a round of real use | **done (2026-11-01)**: the SD Card Tool (2026-10-25), colour at every depth and resolution of the Quadra 800's table (2026-10-26), Ethernet with EtherTalk and MacTCP (2026-10-28, hardened under a frame flood 2026-10-30), the data cache's misaligned path, MOVE16 as a line path and the L2 pacing (2026-10-30/31), three rounds on the FPU hand-over (2026-10-26 to 11-01). System 7.5.3 is the system under test; the 7.5.5 update is deliberately left for later so the test conditions stay the same |
| M6 | QuickDraw acceleration: rectangle fills, bitmap copies and scrolling go to the blitter | |
| M7 | The fantasy GPU: 2D acceleration beyond the blitter, then a Voodoo 1 inspired, Glide compatible 3D unit if the FPGA has room | |

What you need
-------------

* A MEGA65 **R6** (the R4 and R5 projects are kept in sync but untested; the
  R3 has no SDRAM and cannot run MegaMac). HDMI for the picture; sound comes
  out of the HDMI port and the analog jacks.
* A Quadra 800 ROM image (the 1 MB ROM with checksum `F1ACAD13`, shared by
  the Centris 610/650 and Quadra 800) as `/megamac/quadra800.rom` on the SD
  card. The ROM is Apple's and is **not** part of MegaMac.
* A blank image file for the hard disk (`mkfile 500m disk.img` on a Mac, or
  `dd if=/dev/zero of=disk.img bs=1m count=500`) and the `.iso`/`.toast` of a
  bootable System 7.5 install CD. As `/megamac/disk.img` and `/megamac/cd.iso`
  they are mounted at start, other files through the `Disk:` and `CD:` menu
  lines. The Mac formats the blank image itself: boot the CD, run Apple HD SC
  Setup (it accepts the disk as a Conner CFA540S), initialise, then install
  System 7.5.3 onto it. Drive Setup refuses the Quadra 800; HD SC Setup is the
  tool.
* After the first boot from the disk, turn **32-Bit Addressing on** in the
  Memory control panel and restart: in 24-bit mode the Mac uses only 8 MB of
  the 60 and shows the rest as "System Software". The setting is in PRAM and
  stays.

The settings file (`/megamac/megamac-0.4-pre1.cfg`, a copy comes in the release
package) and the PRAM file are created by the core when they are missing.

Display
-------

The core's `Monitor:` submenu chooses the display the ROM senses at the
Macintosh's next restart, one resolution each as on a real Quadra: 640x480
VGA, 832x624, 1024x768, 1152x870, 512x384 and 640x480 at 66 Hz. The depth
(Black & White to Millions) is set in the Mac's own Monitors control panel;
800x600 is the VGA monitor's second timing and sits under its **Options**
button (choose it there, restart; the Mac remembers it in PRAM, which the
core keeps on the SD card). HDMI follows the picture: 640x480, 800x600, 1024x768 and 512x384 are
shown 1:1, 832x624 pixel for pixel inside a 1024x768 frame, 1152x870 inside
1080p at 30 Hz (a monitor that cannot take 1080p: turn `Native resolution`
off and pick 1024x768 in the HDMI menu). Millions is for 640x480 only; above
that it exceeds the HyperRAM's bandwidth and the picture breaks up.

If a display mode leaves the monitor dark, the menu is dark with it: **hold
Help while switching the MEGA65 on**, or while holding its reset button long
(the long press restarts the core's firmware, a short one only the Macintosh),
and the settings go back to their defaults, VGA and 720p.

The start shows the MegaMac logo instead of a black screen while the ROM
loads and the disks mount: put `CORE/splash/splash.bin` on the card as
`/megamac/splash.bin`. Any picture does: `CORE/tools/make_splash.py
picture.png splash.bin` turns a PNG (up to 1024x1024, RGB or RGBA) into the
file; it is shown pixel for pixel in the middle of the screen until the Mac
draws its first screen. No file, no logo.

Files from the SD card
----------------------

The SD Card Tool (`CORE/sdtool`, an application for the Macintosh) lists
the `/megamac` folder of the home SD card and copies files from it to the
Mac: a MacBinary file (`.bin`) is decoded into its forks, type and creator,
other files get a type by their name. It comes on `megamac-tools.iso`, an
HFS CD image made by `CORE/sdtool/build.sh` (Retro68 in Docker, hfsutils):
put it on the card, mount it on the `CD:` line, drag the tool to the hard
disk. The same CD carries `CPU Info`, which shows the 68040's cache and
MMU registers as the running system set them. The core side is Megamiga's shared folder: the firmware answers
MiSTer's file-system protocol through 8 KB of shared memory at `$50F3C000`.
The `CD:` line takes any HFS volume image, so a folder of files made with
hfsutils (`hformat`, `hcopy`) on your computer mounts as a read-only CD too.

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
  (the Macintosh framebuffer), and the IDE/SD sector engine (the hard disk and
  the CD-ROM)

New for the Macintosh, in `CORE/vhdl/` and `CORE/rtl_mac/`: the bus wrapper
(`mac_bus.v`) and the RAM map of the four banks (`mac_rammap.v`), the SDRAM
map with the ROM loader (`mac_sdram.vhd`), the I/O slice with two 6522 VIAs,
the RTC/PRAM chip, the memory-controller registers and the interrupt glue
(`mac_io.vhd`, `mac_rtc.vhd`; the VIA is Gideon Zweijtzer's from
[MacPlus_MiSTer](https://github.com/MiSTer-devel/MacPlus_MiSTer)), the ADB
devices (`mac_adb.vhd`, `mac_keyboard.vhd`, `mac_mouse.vhd`), the 53C96 SCSI
chip and its targets (`mac_esp.vhd`, `mac_scsi.vhd`), the Z8530 serial chip
(`mac_scc.vhd`), the EASC sound chip with the CD-XA decompressor
(`mac_asc.vhd`), the DAFB video model (`mac_dafb.vhd`, `mac_vexp.vhd`), the
PRAM window for the firmware (`mac_pram_bridge.vhd`) and the CPU trace
(`mac_trace.vhd`). QEMU's q800 machine was the reference for the Quadra's I/O.
Every model has a bench under `CORE/sim/mac/` (`run.sh`, nvc and iverilog).

Building
--------

Vivado 2022.2 runs in a Docker container on the developer's Mac:
`VIVADO_VER=2022.2 CORE/docker-build.sh R6` builds the R6 bitstream (about 40
minutes; with `REF=<a saved build>` incrementally in 15 to 25),
`CORE/elab_check.tcl` is a quick RTL elaboration, `CORE/synth_asc.tcl` and
`synth_io.tcl` synthesise one block out of context in minutes.
`CORE/patch_firmware.sh` puts a firmware-only change into a saved build without
synthesis. The engineering notes are in
[doc/developers/fantasy-mac.md](doc/developers/fantasy-mac.md), the rules of
the house in [AGENTS.md](AGENTS.md). Megamiga's own documentation (its README,
version history and the Amiga user guides in `doc/`) is kept in
[doc/megamiga/](doc/megamiga/) and `doc/` for reference while the fork is
young; it describes the Amiga core, not MegaMac.

For bring-up the firmware answers single letters on the MEGA65's USB serial
port (115200 baud): `t` dumps the CPU trace, `r` resets the Mac, `d` prints
the disk, trace and interrupt state, `p` and `m` the PRAM, `s`/`S`/`P` the
screen; `CORE/tools/tracedump.py` and `screenshot.py` wrap them.

Licence
-------

GNU GPL v3, see [LICENSE](LICENSE); parts under other free licences as
marked in the sources. Credits in [AUTHORS](AUTHORS). Macintosh and Apple
are trademarks of Apple Inc.; MegaMac is not affiliated with Apple.
