MegaMac - a 68040 colour Macintosh for the MEGA65
=================================================

MegaMac is an FPGA core for the [MEGA65](https://mega65.org) that builds the
old-school Macintosh Apple never shipped: one 68040 at 45 MHz with MMU, FPU and
caches (16 KB + 16 KB first level, 512 KB second level), 60 MB of RAM, a colour framebuffer with a blitter, sound, and a hard disk
and CD-ROM served from the SD card, all behind the MEGA65's HDMI port, keyboard
and menu. It boots the Quadra 800 ROM. The first release target is
**System 7.5.5**.

**Status: release 0.5.1** (2026-12-28) **+ the 0.5.1a firmware update** (2027-01-02: the card's file system checked at a mount; `doc/release-0.5.1.md` has what changed since 0.5, `doc/release-0.5.md` the package,
the card setup, what works, what is new since the 0.4 preview and the known
limits). On the developer's R6 the core boots System 7.5 from a disk image it
formatted itself, with 60 MB of RAM, colour at every depth from Black & White
to Thousands at the Quadra 800's resolutions, the start-up chime and the Sound
Manager, keyboard and mouse (an Amiga mouse or a 1351), Ethernet (EtherTalk
and MacTCP), a CD-ROM and a bootable floppy from image files, a folder of the
SD card as a read-only disk, QuickDraw on the blitter, and settings that
survive a power cycle. A/UX 3.1 installs and boots. Speedometer 4 puts it
above a Quadra 840AV on every integer test (CPU 2.8 and an integer average of
3.5 against a Quadra 605's 1.0; the 840AV: 1.6 and 2.3), above it on the FPU
(1.3 against 1.2) and behind it on the 1-bit and 2-bit drawing rows, which are
the ROM's own against the video memory. Infini-D, Photoshop, Myst, Quake (a
port, 10.6 fps) and Marathon run. The milestones so far are in
[doc/milestones.md](doc/milestones.md); the design notes, the engineering log
and the open items in
[doc/developers/fantasy-mac.md](doc/developers/fantasy-mac.md).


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

The settings file (`/megamac/megamac-0.5.1.cfg`, a copy comes in the release
package) and the PRAM file are created by the core when they are missing; the
images chosen on the `Disk:`, `CD:` and `Floppy:` lines are remembered in it.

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

Mouse
-----

The joystick port takes an Amiga mouse (or a USB mouse behind a mouSTer in
its Amiga mode) or a Commodore 1351 (or a mouSTer in its C64 mode); the core
tells them apart by the paddle lines and switches by itself. The help menu's
`Mouse:` submenu sets the speed - every count times 1, 1.5, 2 or 3 - and
`Smoothing`, which spreads a 1351's readings evenly over the time between
them instead of landing each whole in one ADB report (on by default; it does
nothing for an Amiga mouse). The left button is pin 6 for both; the Mac has
no use for a second button.

Inbox: files from the SD card
-----------------------------

A folder `/megamac/inbox` on the SD card appears on the Mac's desktop as the
disk "MegaMac Inbox", mounted by the Mac's own driver at every start (the
`Disk:` image must be mounted, the inbox borrows its driver). Put archives,
disk images, text or pictures there from any computer, with one level of
subfolders; the Mac gets a file type from the extension (`.sit`, `.hqx`,
`.bin`, `.img`, `.iso`, `.txt`, `.gif`, ...), so StuffIt Expander and Disk
Copy open them by double-click. It is a one-way road and **read-only**: what
the Mac writes to it is dropped (A/UX writes its volume header at every boot
and expects that to work; nothing reaches the card), and the card's folder is
read once when the core starts, so changing it means taking the card out and then restarting the
core: a **long press** of the reset button or a power cycle (a Finder restart
or a short press restarts only the Macintosh and keeps the old inbox). Up to
about 200 files
in 16 folders, ASCII names, 31 characters. For the other direction (the Mac
to the world) use FTP over the Ethernet port, or the SD tool application of
the tools CD, which writes into the card's shared folder.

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
screen; `CORE/tools/tracedump.py` and `screenshot.py` wrap them; `CORE/tools/macmon.py`
types, moves the mouse, mounts and ejects from the serial port (a remote control).

Licence
-------

GNU GPL v3, see [LICENSE](LICENSE); parts under other free licences as
marked in the sources. Credits in [AUTHORS](AUTHORS). Macintosh and Apple
are trademarks of Apple Inc.; MegaMac is not affiliated with Apple.
