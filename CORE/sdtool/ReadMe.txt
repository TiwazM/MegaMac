MegaMac tools CD - 0.4-pre1 (2026-12-16)

This CD comes with the MegaMac core for the MEGA65. Mount it on the help
menu's "CD:" line (/megamac/megamac-tools.iso on the SD card) and drag what
you need to the hard disk. Everything here is MegaMac's own and free; the
sources are in CORE/sdtool, CORE/qdaccel, CORE/flpdrv and CORE/fputest of
the repository. The MegaMac Floppy and QDAccel INIT extensions go into the
System Folder (they land in Extensions), then restart.

What is on it:
- SD Card Tool: files from the SD card to the Mac (below).
- QDAccel INIT and its checks (QDAccel, QDBench, TextCheck, PatCheck,
  BlitTest): QuickDraw on the blitter (below).
- MegaMac Floppy: the driver for the "Floppy:" line (below).
- CPU Info: the 68040's cache and MMU registers as the running system set
  them (the CACR, the transparent translation and the root pointers).
- FPU Test: a self-checking stress test of the FPU and its exception frames;
  run it after a core update if floating-point software misbehaves.
- SONIC Test: a test of the Ethernet chip model (the SONIC) and its driver:
  loopback frames through the chip, the DMA and the cache coherency.

SD Card Tool

Lists the MEGA65's SD card (/megamac is the folder with the ROM and the
disk images) and copies files from it to the Macintosh. Copy the application to your hard disk and open it.

- Open: enter a folder (or double-click it). Up: back to the parent.
- Copy to Mac...: copies the selected file (or double-click it) to a place
  you choose. Shift-click a range or command-click single files to copy
  several at once: then you choose the folder (the name in the dialog is
  ignored) and each file keeps its name. A MacBinary file (.bin) is decoded on the way: data fork,
  resource fork, type and creator. Other files get a type by their name
  (.txt, .hqx, .sit, .img, .dsk, .iso) - use StuffIt Expander for .hqx.
- While a copy runs the status line shows the KB done of the file's total
  and the Copy button reads Cancel: click it, or press Esc or Cmd-period,
  to stop the copy (the partial file is deleted). A copy goes through the
  core's firmware 4 KB at a time and is slow: hundreds of megabytes take a
  long time, so cancel rather than wait.

32-Bit Addressing must be on (Memory control panel), as for everything
else on MegaMac. The card is the home SD card, the one with the ROM and
the disk image; put the files anywhere on it with your computer.

A whole folder of files at once: make an HFS image on your computer with
hfsutils and mount it on the core's CD: line like a CD (read-only):
  dd if=/dev/zero of=files.iso bs=1m count=100
  hformat -l "Files" files.iso
  hmount files.iso
  hcopy -m some.bin :        (MacBinary: keeps the forks)
  hcopy -r other.sit :       (any other file, as is)
  hcopy -t notes.txt :       (a text file)
  humount

QuickDraw on the blitter (M6, 2026-11-01 .. 11-15; sources in CORE/qdaccel):
- QDAccel INIT: the accelerator, an extension - drag it into the System
  Folder (it goes to Extensions) and restart. Fills, pattern fills and
  screen copies go to the MEGA65's blitter, from old-style (black and white)
  ports too; on a core of 2026-11-14 or later also the inverts (selections,
  the caret) and the Or/Xor/Bic modes, and no cache flush after a blit (the
  core does it). Text too, since 2026-11-15: each glyph is rendered once by
  the ROM into a cache in the video memory, then every string is a few small
  blits; since December the ROM's own drawing is 4-20 times faster, so the
  blitter's gains are now the solid fills, copies, inverts and dithers
  (1.9-4.4x) and short strings; long strings go to the ROM (a cap of 12
  characters at 8 bit, the monitor's setting). At 4 bit (16 colours) the
  fills, copies, inverts, dithers and text run on the blitter too. The mouse
  button held during the start skips the extension.
- QDAccel: its monitor - the calls it took over and why the others went to
  the ROM. Click: everything on/off. t: text on the blitter on/off. + and -:
  the shortest string the blitter takes (8). q: quit.
- TextCheck: draws 17 kinds of text with the ROM and with the blitter and
  compares the screen. Run it once after installing a new extension.
- QDBench: QuickDraw calls timed, microseconds each, with the ROM and with
  the blitter side by side (the blitter column always includes text).
- PatCheck: the same comparison for pattern fills, for an old-style
  port's rectangles and copies, and for the raster operations (InvertRect,
  the pen modes, CopyBits srcOr/srcXor/srcBic); each line says how many
  the blitter did. BlitTest: the blitter alone, checks and timings.

The Floppy: line (2026-11-08; sources in CORE/flpdrv):
- MegaMac Floppy: an extension - drag it into the System Folder (it goes
  to Extensions) and restart. It is the driver for the help menu's "Floppy:"
  line: a raw floppy image (.img, .image, .dsk; whole sectors, no Disk Copy
  header) you pick there appears on the desktop a second later like an
  inserted disk, read and write; drag it to the Trash to eject it, then pick
  the next one. Without the extension the line mounts nothing visible.
  The Disk: image must be mounted and the floppy image on the same SD card.
  Raw images only: a Disk Copy 4.2 file (84-byte header) or an NDIF image is
  refused with a message - strip the header on your computer (dd bs=84
  skip=1), or wrap a raw image for Disk Copy with CORE/tools/raw2dc42.py.
  The help menu does not see a Finder eject: the "<No disk>" entry at the
  top of the Floppy: browser ejects the image on the core's side.
