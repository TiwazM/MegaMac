# CORE/rtl_mac - Verilog taken into MegaMac

Copied on 2026-10-21 from the Minimig submodule CORE/Minimig_MiSTerMEGA65
(johansmolinski/Minimig_MiSTerMEGA65, branch develop, commit
eebc3142d1b3267f34ef2c66e7adbc4a85306c95), so that MegaMac can patch them for the
Macintosh bus without carrying the whole Amiga chipset. Every change to an
original file carries a dated "MegaMac" comment with the original kept.

- ap040_island.v, ap040/  the AP68040 pipelined core and its bus island
  (Adam Polkosnik, Renee Cousins, Paul Honig; GPL-2.0-or-later / GPL-3.0-or-later,
  see the file headers and AGENTS.md "cpu040")
- sdram_ctrl.v, cpu_cache_new.v  Minimig's SDRAM controller (GPL)
- rtg.v  the RTG register block (Megamiga); out of the projects since 2026-10-22, the DAFB
  model (vhdl/mac_dafb.vhd) drives the framebuffer instead; kept for reference
- amiga_clk.v  the 7.09 MHz phase generator the SDRAM controller is slotted on
- bram.vhd  the dual-port RAMs (dpram) the SDRAM controller cache uses (Minimig)
- via6522.vhd  the 6522 VIA (Gideon Zweijtzer, GPL 3.0), as used by MiSTer-devel/MacPlus_MiSTer
  (rtl/via6522.vhd, master of 2026-10-21). MegaMac 2026-10-22: three ports for an external
  transceiver (`sr_o`, `sr_load_i`/`sr_load_data_i`, `sr_done_i`), marked "MegaMac" in the
  code; unconnected they leave the VIA as it was - except that a write of the shift
  register no longer clears its interrupt flag (QEMU's VIA behaviour, which the ROM's ADB
  handshake relies on)
