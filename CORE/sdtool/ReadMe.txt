MegaMac SD Card Tool

Lists the MEGA65's SD card (/megamac is the folder with the ROM and the
disk images) and copies files from it to the Macintosh. Copy the application to your hard disk and open it.

- Open: enter a folder (or double-click it). Up: back to the parent.
- Copy to Mac...: copies the selected file (or double-click it) to a place
  you choose. Shift-click a range or command-click single files to copy
  several at once: then you choose the folder (the name in the dialog is
  ignored) and each file keeps its name. A MacBinary file (.bin) is decoded on the way: data fork,
  resource fork, type and creator. Other files get a type by their name
  (.txt, .hqx, .sit, .img, .dsk, .iso) - use StuffIt Expander for .hqx.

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
  blits (QDBench: 2 to 2.6 times the ROM's speed at every length). The mouse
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
