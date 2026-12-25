MegaMac 0.5 - release notes
===========================

The first numbered release of the 68040 colour Macintosh core for the MEGA65
R6, built on 2026-12-25 from the 0.4 preview of 2026-12-16 and nine days of
work on top of it. What is in it runs on one R6 with System 7.5.3 and 7.5.5
installations, A/UX 3.1, and the applications and games listed below; that
is still the whole test base, so expect rough edges.

What is in the package
----------------------

| File | What |
|---|---|
| `megamac-0.5.cor` | the core for the MEGA65's flash utility (slot of your choice) |
| `megamac-0.5.bit` | the same core for a JTAG load (`m65` / `m65rs jtag bit`) |
| `megamac/megamac-0.5.cfg` | the settings file, defaults; put it in `/megamac` on the SD card |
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
5. `/megamac/megamac-0.5.cfg` and `/megamac/splash.bin` from the package;
   `/megamac/megamac-tools.iso` for the `CD:` line later.
6. After the first boot from the disk: Memory control panel, 32-Bit Addressing
   on, restart. Without it the Mac sees 8 MB of the 60.

The core creates `/megamac/pram.bin` itself (the 256 PRAM bytes, so the Mac's
settings survive a power cycle). Optional: `/megamac/floppy.img`, a raw
800K/1.4M image on the `Floppy:` line (bootable if it holds a System; the
"MegaMac Floppy" extension from the tools CD mounts a later one without a
restart), and a folder `/megamac/inbox`, which the Mac sees as the read-only
disk "MegaMac Inbox". The images chosen on the `Disk:`, `CD:` and `Floppy:`
lines are remembered in the settings file and come back at the next start.

Coming from the 0.4 preview: the settings file is `megamac-0.5.cfg` now (the
menu grew, so the old file would be refused), and the PRAM file carries over.

What works
----------

* System 7.5.3 and 7.5.5 from the SD card: the ROM boots the disk image,
  60 MB of RAM with 32-bit addressing, the MMU on, the FPU, the caches. A/UX
  3.0.1 installs from its CD image and floppy and boots to its Finder.
* Colour at every depth from Black & White to Thousands at the Quadra 800's
  resolutions (640x480, 832x624, 1024x768, 1152x870, 512x384; 800x600 under
  the VGA monitor's Options), Millions at 640x480; HDMI shows the three
  60 Hz modes 1:1 and the others inside a frame. The start-up chime and the
  Sound Manager; the MEGA65 keyboard by its labels.
* The mouse: an Amiga mouse (or a USB mouse behind a mouSTer in Amiga mode)
  or a Commodore 1351 (or a mouSTer in its C64 mode) on the joystick port,
  told apart by the core. The help menu's `Mouse:` submenu sets the speed
  (1x, 1.5x, 2x, 3x) and the smoothing of a 1351's readings.
* Ethernet through the MEGA65's port: EtherTalk and MacTCP (a router or a
  server on the LAN is needed for zones; a plain DHCP network is fine for
  MacTCP with the name server set to "." and Default). FTP transfers of
  hundreds of MB run clean.
* The hard disk and a CD-ROM from image files on the card; `.cue`/`.bin`
  images with one data track on the `CD:` line; a raw floppy image on the
  `Floppy:` line as a removable, bootable SCSI disk; the inbox folder as a
  read-only disk.
* QuickDraw on the blitter: the `QDAccel INIT` extension from the tools CD
  takes solid fills, pattern fills, copies, inverts and text at 8 and 4 bit;
  optional.
* Files from the card: the `SD Card Tool` application lists `/megamac` and
  copies files to the Mac (MacBinary decoded), with a progress line and a
  Cancel; the inbox folder is the simpler way in.
* Speed, Speedometer 4 against a Quadra 605 (= 1.0): CPU 2.8, the integer
  average 3.5, FPU 1.3, colour 1.4 (every integer row above the Quadra
  840AV's record, the FPU above it too). Quake (a port of the 68k source)
  runs demo1 at 10.6 fps at 320x200; Marathon stays near 13 fps at 100 %.
* Tried on this build or the days before it: Speedometer 4, Infini-D 3.5,
  Photoshop, Myst, The 7th Guest (installed from its CD image), StuffIt
  Expander, iCab, Fetch, Transmit, Quake, Marathon, Duke Nukem 3D, Doom,
  Space Junkie, A/UX 3.1 with its Finder and CommandShell.

New since the 0.4 preview
-------------------------

* **The 68040 runs at 45.4 MHz** (42.04 in the preview): every CPU-bound
  program 8 % faster. What made the clock close was taking the data cache's
  verdict off the instruction decoder's and fetcher's paths.
* **The second-level cache is 512 KB** (256 in the preview): Quake 3 %
  faster, Marathon smoother; no cost to anything else.
* **The SDRAM controller is an event-driven scheduler** with open rows and
  burst writes, and the caches write a line at a time: the programs that
  stream through memory gained 4-10 % (Quake 124 to 105 ms a frame before
  the clock change, StuffIt's unstuff 4:49 to 4:38).
* The fetch unit keeps a second branch prediction in flight: tight loops lose
  half a clock a turn.
* **The mouse** - the 1351 next to the Amiga mouse, the speed and the
  smoothing (above).
* **The inbox**: `/megamac/inbox` on the card as the read-only disk "MegaMac
  Inbox" on the desktop (about 200 files in 16 folders, ASCII names).
* **A bootable floppy image** (`Startup Disk` can pick it, or hold
  MEGA+ALT+Shift+DEL), and the **mounts are remembered** in the settings
  file: the `Disk:`, `CD:` and `Floppy:` choices come back after a restart.
* A Finder eject (Put Away) of the CD or the floppy now reaches the menu line,
  and a `<No disk>` entry at the top of the CD and floppy browsers ejects from
  the menu. The drive LED blinks under continuous activity.
* The CD-ROM driver sized its drive from the raw table of contents, which the
  core did not answer: every file beyond 1.9 MB of a CD gave "disk error"
  (The 7th Guest's installer). Fixed.
* The SD card host: a card left in the middle of a read, a failed native or
  SPI initialisation tried again, and a transfer the firmware interrupted
  could leave the card answering zeros for a whole block ("System file may
  be damaged" at a boot, a bad sector in a disk image). All three fixed.
* A/UX 3.1 panicked in its kernel at a bit-field through a memory-indirect
  address (the CPU wrote the pointer's bytes); fixed, and A/UX installs and
  boots. At 45 MHz its delay calibration loop then ran faster than a real
  68040's and wrapped its count: a branch to itself no longer gets a branch
  target entry, so delay loops cost what they cost on the real chip. Its idle hang with the Ethernet cable in did not come back in a
  10-hour run on the later builds.
* The menu's `Close Menu` and `Back` lines were drawn one column in; fixed.

Known limits and issues
-----------------------

* One R6 and a few installations have run it; expect rough edges.
* No serial port, no Virtual Memory, no sound input, no LocalTalk; EtherTalk
  shows "no zones" without an AppleTalk router.
* Disk Copy 4.2 images are refused on the `Floppy:` line (strip the 84-byte
  header first, or `CORE/tools/raw2dc42.py` the other way); NDIF images too.
* "Unreadable disk, 2,047.9 GB" at some boots is the imageless floppy or CD
  target at the ROM's scan: Eject.
* Millions above 640x480 starves the memory and the picture breaks up.
* 1152x870 is shown as 1080p at 30 Hz: a monitor that cannot take it stays
  dark - hold Help while switching the MEGA65 on to reset the settings.
* Transmit 1.6 can spin after its serial-number dialog on a fresh install
  (the application, not the core, as far as the trace shows); Fetch is fine.
* A 1351's axes were set by one mouse; should one run backwards, say so.

How to report a problem
-----------------------

The core's firmware answers on the MEGA65's USB serial port (115200 8N1,
the FTDI's second channel) and can dump the CPU trace, the PRAM and the
Macintosh RAM; the tools under `CORE/tools/` read them. A report with the
System version, the extensions on, and what was done when it failed is the
most useful thing; a `t` dump from the serial port right after a failure
is the next.
