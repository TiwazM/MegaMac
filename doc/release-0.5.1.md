MegaMac 0.5.1 - release notes
=============================

A maintenance release three days after 0.5 (built 2026-12-27, released 2026-12-28), with one fix every user of 0.5 may
need and one change every user will feel. The test base is the same one R6 with
System 7.5.3, 7.6.1 and 8.1 installations and A/UX 3.1.

What changed since 0.5
----------------------

**The SD card on the native 4-bit bus (the fix).** 0.5 fixed a bug in the SD
host for cards in SPI mode: a multi-block read interrupted by a firmware access
to the card sent the stop command one block too early, and the card answered
the NEXT read with 512 zeros and a valid CRC, no error. The same shape existed
on the native 4-bit bus, which a card uses when it was inserted while the
MEGA65 was already on. A Macintosh installing a System onto the disk image on
such a card can read a catalog node as zeros and write it back, which Disk First
Aid then reports as "Invalid sibling link" on the fresh install; the firmware
side shows as a FAT32 chain error at a mount. Fixed on both buses. If 0.5 gave
you a broken catalog right after an install, this is the likely cause; a card
inserted before power-on was never affected.

**The coherent instruction cache.** Mac OS's 68040 ROM flushes both caches on
every `_HLock` (`cpusha bc`), about 5000 times a second with an idle Finder,
and the core refilled its 16 KB caches from the second-level cache after each
one. The caches now keep themselves coherent with every write (stores and DMA
check the instruction bank; an instruction fetch over dirty data takes the
dirty data first), so the flush pushes dirty lines and drops nothing. The
Finder's idle loop runs 2.8x the instructions a second; Speedometer under
7.5.3: B&W 0.77 -> 1.03, 2 bit 0.68 -> 0.87, 4 bit 0.98 -> 1.34, 8 bit 1.94 ->
2.51, 16 bit 2.18 -> 2.30 (Quadra 605 = 1.0); the CPU rows are unchanged, and
so is Quake, which never locks a handle in its loop. The 68040's contract
stands: code written to memory needs its CINV/CPUSH before it runs; the
instructions are merely cheap now.

**A latent read hazard after MOVE16.** A MOVE16 line store into a line the data
cache held could be followed, within three clocks, by a read of that line
answered with the line's old contents by the cache's fast path. Only reachable
once lines survive a flush, i.e. with the change above; fixed with it.

**The help menu's Monitor line** changes the monitor the ROM senses at the
next restart, and nothing before: on 0.5 the picture followed the new choice
at once while the Mac's driver kept the registers of the monitor it had
sensed at boot, so a depth change after moving the line showed the frame with
the wrong geometry (every row with the next row's start, the bottom fifth
garbage) until the restart.

**The idle mouse hang.** An Amiga-mode mouse (a mouSTer in Amiga mode) went
dead after the Mac had idled for a while, a 1351-mode one kept working, and
opening and closing the help menu brought the Amiga mouse back: the core's
keyboard-and-joystick enable bits had been cleared by a write nobody has
found yet. The firmware now watches them in its idle slice and restores them
on the spot, reporting the stray value once on the serial line (`JOYOFF`),
which will name the writer.

**Reset PRAM (zap)** in the help menu: the ROM's own PRAM zap (Command, Option,
P and R held through a restart), which is hard to do by hand on the MEGA65's
keyboard. The core holds the four keys for twenty seconds through a reset.
A RAM disk set up under one System and then unreadable under another is the
case it was made for.

**The help screen** fits its window: the lines of 0.5 were clipped at the
right edge.

**The inbox under Mac OS 8.1.** The `/megamac/inbox` folder (shown to the Mac
as the read-only volume "MegaMac Inbox") was missing from 8.1's desktop: the
disk driver 8.1 installs mounts only partitions whose map entry carries the
mount bit. Set for the inbox and the floppy line.

**For developers:** sixteen hardware performance counters of the CPU island
(serial `u`, `CORE/tools/perfstat.py`: CPI, the stall breakdown, miss rates,
the second-level cache's hit rate), and the island's halt record (`t` prints
`h=`; `CORE/tools/mmuwalk.py` walks the VM tables of a running Mac).

Package
-------

As 0.5, with the names `megamac-0.5.1.cor`, `megamac-0.5.1.bit` and
`megamac/megamac-0.5.1.cfg`. The settings file is a new one: the remembered
disk, CD and floppy mounts are forgotten once; the images on the card are
untouched.

Known
-----

- Photoshop 3.0.5 under Mac OS 8.1 with virtual memory on dies at its launch
  or when opening a picture, on this core and in QEMU's Quadra alike: the
  configuration is broken in software (the SCSI Manager's interrupt stack and
  the Process Manager's launch both overrun under VM on a 68040). Run it with
  virtual memory off.

- **A fresh Mac OS 7.6.1 "this Macintosh" install crashes at its first boot.** An address error at "Starting Up" on every boot (the same install crashes in QEMU's Quadra 800): the
installer's Open Transport/PPP 1.0 library `OpenTpt Remote Access 68K` fails in its startup under Open
Transport. Not the core, not the card. Move that one file from Extensions into "Extensions (Disabled)"
(from another System, or choose Custom Install without Open Transport/PPP), and the install boots; an
upgrade over an older System that keeps classic networking never loads it. **A fresh Mac OS 8.1 default
install boots and runs** (board-confirmed 2026-12-28 on the 0.5.1 core, written on the native 4-bit SD
bus), so 8.1 is the recommended fresh install; 7.6.1 with the one file moved aside is the other way.

0.5.1a: the card's file system checked at a mount (firmware update, 2027-01-02)
--------------------------------------------------------------------------------

The same core with a firmware change only: `megamac-0.5.1a.cor` / `.bit` replace
the 0.5.1 files; the settings file, the splash and the tools ISO are the same.

MegaMac reads an image's cluster chain from the card's FAT once, at the mount,
and then reads and writes those card sectors directly. If the tool that put the
file on the card left the FAT wrong, the Macintosh's writes land in the wrong
sectors and the System on the image ends up with a damaged directory (Disk First
Aid: "Invalid sibling link"; a restart can end in a Sad Mac 0000000F/00007FFF)
with nothing saying why. Now every mount of the disk, the CD, the ROM file and
the floppy checks two things and refuses the image with a message that names
the cause when they fail:

- the chain's end: the file's last cluster must be marked as the chain's end in
  the FAT, not point at one more cluster and not be marked free or bad;
- the overlap: an image in one piece must not share clusters with another image
  mounted at the time (the disk, the CD, the floppy).

A refused image at start-up shows its path and the message on the screen until
a key is pressed; in the file browser the message appears as for any other
mount error. The fix is on the computer: check the card's file system (`chkdsk`
on Windows, `fsck.fat` on Linux, First Aid on a Mac) and copy the image again.
A sound card never sees the message. Mounting takes one more walk of the
image's cluster chain, the same as building the map.
