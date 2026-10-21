MegaMac versions
================

No release yet. Development milestones (details in
`doc/developers/fantasy-mac.md`):

* **M0** (2026-10-21): stock Megamiga 0.6.4 built with Vivado 2026.1 in Docker,
  hardware-confirmed on the MEGA65 R6.
* **M1** (2026-10-21): the skeleton. Amiga chipset, floppy, cartridges, network and
  profiles removed; the AP68040 island on a Macintosh bus (`mac_bus.v`), the
  Quadra 800 ROM and 32 MB of RAM in the SDRAM (`mac_sdram.vhd`), the RTG
  framebuffer, the IDE engine, an 18-line menu with the ROM loader. Shows the
  grey desktop and the MegaMac menu on the board.
* **M2** (2026-10-21, in progress): VIA1/VIA2 on the E clock, the interrupt
  glue, stubs for the rest of the I/O slice, the CPU trace page. The ROM runs
  its RAM test and VIA setup; the RTC/PRAM chip (2026-10-22) lets it past the
  PRAM read that used to send it to a heap at `$38000000`.

Megamiga's version history is in `doc/megamiga/VERSIONS.md`.
