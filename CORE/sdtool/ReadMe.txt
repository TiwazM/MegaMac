MegaMac SD Card Tool

Lists the /megamac folder of the MEGA65's SD card and copies files from
it to the Macintosh. Copy the application to your hard disk and open it.

- Open: enter a folder (or double-click it). Up: back to the parent.
- Copy to Mac...: copies the selected file (or double-click it) to a place
  you choose. A MacBinary file (.bin) is decoded on the way: data fork,
  resource fork, type and creator. Other files get a type by their name
  (.txt, .hqx, .sit, .img, .dsk, .iso) - use StuffIt Expander for .hqx.

32-Bit Addressing must be on (Memory control panel), as for everything
else on MegaMac. The folder is the home SD card's /megamac, the one with
the ROM and the disk image; put the files there with your computer.

A whole folder of files at once: make an HFS image on your computer with
hfsutils and mount it on the core's CD: line like a CD (read-only):
  dd if=/dev/zero of=files.iso bs=1m count=100
  hformat -l "Files" files.iso
  hmount files.iso
  hcopy -m some.bin :        (MacBinary: keeps the forks)
  hcopy -r other.sit :       (any other file, as is)
  hcopy -t notes.txt :       (a text file)
  humount
