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

QuickDraw on the blitter (M6, 2026-11-01; sources in CORE/qdaccel):
- BlitTest: the blitter driven from the application, checks and timings. Run it first.
- QDBench: QuickDraw calls timed in a window, microseconds each. Run it before and
  after QDAccel.
- QDAccel: the accelerator. Leave it running (an alias in the Startup Items folder
  starts it with the system); its window counts the calls it took over and why the
  others went to the ROM. Click it to remove the patches and quit.
