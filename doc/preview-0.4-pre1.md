MegaMac 0.4-pre1 - preview release notes
========================================

The first MegaMac package that leaves the developer's desk: a preview, built on
2026-12-16, of the 68040 colour Macintosh core for the MEGA65 R6. It is a
preview because the core is still being measured and fixed every week; what is
in it works on one R6 with one System 7.5.3 installation and a handful of
applications, and that is the whole test base so far.

What is in the package
----------------------

| File | What |
|---|---|
| `megamac-0.4-pre1.cor` | the core for the MEGA65's flash utility (slot of your choice) |
| `megamac-0.4-pre1.bit` | the same core for a JTAG load (`m65` / `m65rs jtag bit`) |
| `megamac/megamac-0.4-pre1.cfg` | the settings file, defaults; put it in `/megamac` on the SD card |
| `megamac/splash.bin` | the start-up picture; optional |
| `megamac/megamac-tools.iso` | an HFS CD image with the Macintosh-side tools (below) |
| `README.md`, `doc/` | the documentation as of the build |

Not in the package, by necessity: the Quadra 800 ROM (Apple's; the 1 MB ROM
with checksum `F1ACAD13`), System 7.5 (Apple's; install it from your own CD
image), and the games and applications used for testing.

Setting up the card
-------------------

1. A FAT32 SD card in the MEGA65's tray slot, with a folder `/megamac`.
2. `/megamac/quadra800.rom` - your Quadra 800 ROM image.
3. `/megamac/disk.img` - a blank file for the hard disk (`dd if=/dev/zero
   of=disk.img bs=1m count=500` or `mkfile 500m disk.img`); up to 1 GB is
   tested. The Mac formats it on the first boot (Apple HD SC Setup from the
   install CD; Drive Setup refuses the Quadra 800).
4. `/megamac/cd.iso` - the `.iso`/`.toast` of a bootable System 7.5 install
   CD. Boot it, format the disk, install, restart from the disk.
5. `/megamac/megamac-0.4-pre1.cfg` and `/megamac/splash.bin` from the package;
   `/megamac/megamac-tools.iso` for the `CD:` line later.
6. After the first boot from the disk: Memory control panel, 32-Bit Addressing
   on, restart. Without it the Mac sees 8 MB of the 60.

The core creates `/megamac/pram.bin` itself (the 256 PRAM bytes, so the
Mac's settings survive a power cycle) and `/megamac/floppy.img` is optional
(a raw 800K/1.4M image on the `Floppy:` line, with the "MegaMac Floppy"
extension from the tools CD in the Extensions folder).

What works
----------

* System 7.5.3 (and 7.5.5) from the SD card: the ROM boots the disk image,
  60 MB of RAM with 32-bit addressing, the MMU on, the FPU, the caches.
* Colour at every depth from Black & White to Thousands at the Quadra 800's
  resolutions (640x480, 832x624, 1024x768, 1152x870, 512x384; 800x600 under
  the VGA monitor's Options), Millions at 640x480; HDMI shows the three
  60 Hz modes 1:1 and the others inside a frame. The start-up chime and the
  Sound Manager; the MEGA65 keyboard by its labels and the mouse.
* Ethernet through the MEGA65's port: EtherTalk and MacTCP (a router or a
  server on the LAN is needed for zones; a plain DHCP network is fine for
  MacTCP with the name server set to "." and Default).
* The hard disk and a CD-ROM from image files on the card; `.cue`/`.bin`
  images with one data track on the `CD:` line; a raw floppy image on the
  `Floppy:` line as a removable SCSI disk.
* QuickDraw on the blitter: the `QDAccel INIT` extension from the tools CD
  takes solid fills, pattern fills, copies, inverts and text at 8 and 4 bit
  (2-4x the ROM's drawing); optional.
* Files from the card: the `SD Card Tool` application lists `/megamac` and
  copies files to the Mac (MacBinary decoded); a copy shows its progress
  against the file's size and stops on Cancel, Esc or Cmd-period.
* Speed, Speedometer 4 against a Quadra 605 (= 1.0): CPU 2.6, the integer
  average 3.2, FPU 1.2, colour 1.3 (every integer row above the Quadra
  840AV's record). Quake (a port of the 68k source) runs at 8.8 fps at
  320x200.
* Tried on this build: Speedometer 4, Infini-D 3.5 (rendering at Best),
  Photoshop (Gaussian blur from 1 to 250 pixels), Myst (from its CD image),
  The 7th Guest (its installer and data files read from the CD image),
  StuffIt Expander, iCab, Quake, Marathon, Duke Nukem 3D (640x480, medium
  detail: fluid; its own fps counter shows nonsense), Doom, Space Junkie.

Known limits and issues
-----------------------

* One R6 and one installation have run it; expect rough edges.
* No serial port, no Virtual Memory, no sound input, no LocalTalk; EtherTalk
  shows "no zones" without an AppleTalk router.
* Disk Copy 4.2 images are refused on the `Floppy:` line (strip the 84-byte
  header first); NDIF images too.
* A Finder "Put Away" (Cmd-Y) of the CD or floppy is not seen by the menu:
  eject from the menu line's `<No disk>` entry when the Mac has let go.
* "Unreadable disk, 2,047.9 GB" at some boots is the imageless floppy or CD
  target at the ROM's scan: Eject.
* Millions above 640x480 starves the memory and the picture breaks up.
* 1152x870 is shown as 1080p at 30 Hz: a monitor that cannot take it stays
  dark - hold Help while switching the MEGA65 on to reset the settings.

Fixed in this build (December)
------------------------------

* The branch direction predictor is on: 3-5 % faster than the previous
  preview candidate on every integer test but one.
* Two faults found while switching it on: the IDE board ate the first
  task-file write after a reset, and the SCSI chip model raised its
  transfer-done and phase-change interrupts in one clock, which the ROM's
  driver turned into "no disk" depending on the CPU's timing. Both fixed.
* The FPU's exception frames for an enabled OPERR/SNAN/overflow on FMOVE OUT
  and on arithmetic (Infini-D 3.5's "type 1" on rendering).

How to report a problem
-----------------------

The core's firmware answers on the MEGA65's USB serial port (115200 8N1,
the FTDI's second channel) and can dump the CPU trace, the PRAM and the
Macintosh RAM; the tools under `CORE/tools/` read them. A report with the
System version, the extensions on, and what was done when it failed is the
most useful thing; a `t` dump from the serial port right after a failure
is the next.
