MegaMac milestones
==================

The plan as it was set on 2026-10-21 and how far it got; the dated detail of
every step is in [developers/fantasy-mac.md](developers/fantasy-mac.md).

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
| M8 | Speed: the instruction fetch, the load/store side, the forwarding, the write-allocate cache, the page walks; the 16 KB L1 caches | done (2026-12-04 to 12-11): Speedometer's integer average 1.85 -> 3.05, Quake 139 -> 123 ms a frame |
| M9 | The L2/SDRAM latency, the branch direction predictor, the FPU's exception frames; the 0.4 preview | done (2026-12-12 to 12-16): the predictor on by default once two chip and board faults under its timing were found and fixed; Quake 114 ms a frame; the preview package |
| next | For 0.5: a boot order choice in the help menu as the z486 core has (disk, CD, floppy; the ROM's own CD boot is still unreliable). The drive LED: a blinker (a fixed short pulse per command with a forced off gap) instead of the engine's busy level, which stays solid under A/UX's back-to-back commands and looks like a hang (Steve, 2026-12-22). The help menu's "Close Menu" line sits one column right of the others (the text has the same leading space; the menu code adds one) - fix with the next build. The Quake span drawer, text and dithers on the blitter at every depth, System 7.5.5 and 7.6, Virtual Memory, the serial port | |
