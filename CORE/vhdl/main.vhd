----------------------------------------------------------------------------------
-- MegaMac: the Macintosh machine (core clock domain)
--
-- Increment M2 (2026-10-21): + the Quadra 800 I/O slice (mac_io.vhd: VIAs, interrupts, ID,
-- djMEMC, IOSB, stubs) and the access trace. M1: the AP68040 island behind the Macintosh bus (mac_bus.v),
-- the RTG register block (the framebuffer the HDMI picture comes from), the 7 MHz phase
-- the SDRAM controller is slotted on, and a video timing generator for the framework's
-- analog output and OSM. No VIA, SCC, ADB, sound yet (M2); the IDE board, the SDRAM and
-- the RTG memory live in mega65.vhd and are reached through the ports below.
--
-- Derived from Megamiga's main.vhd (Johan Smolinski, AExp by sy2002; GPL v3).
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.video_modes_pkg.all;

entity main is
   port (
      clk_main_i              : in  std_logic;                  -- 28.375 MHz
      clk_cpu_i               : in  std_logic;                  -- 45.4 MHz (the island; 42.04 until 2026-12-25)
      reset_soft_i            : in  std_logic;
      reset_hard_i            : in  std_logic;
      pause_i                 : in  std_logic;
      rom_hold_i              : in  std_logic;                  -- ROM being loaded: hold the CPU

      -- 7 MHz phase for the SDRAM controller (amiga_clk c1)
      c7m_o                   : out std_logic;

      -- 16-bit memory port: SDRAM (misaligned) and the RTG board memory
      fram_sel_o              : out std_logic;
      fram_rtg_o              : out std_logic;
      fram_addr_o             : out std_logic_vector(25 downto 1);
      fram_state_o            : out std_logic_vector(1 downto 0);
      fram_we_o               : out std_logic;
      fram_uds_n_o            : out std_logic;
      fram_lds_n_o            : out std_logic;
      fram_data_o             : out std_logic_vector(15 downto 0);
      fram_data_i             : in  std_logic_vector(15 downto 0);
      fram_ready_i            : in  std_logic;

      -- the island's fp port (aligned longs, line fills) into the SDRAM
      fp_req_o                : out std_logic;
      fp_we_o                 : out std_logic;
      fp_walk_o               : out std_logic;                      -- the counters (mac_trace)
      l2_hits_o               : out std_logic_vector(31 downto 0);
      fp_line_o               : out std_logic;
      fp_addr_o               : out std_logic_vector(25 downto 2);
      fp_be_o                 : out std_logic_vector(3 downto 0);
      fp_data_o               : out std_logic_vector(31 downto 0);
      fp_data_i               : in  std_logic_vector(127 downto 0);
      fp_wline_o              : out std_logic_vector(95 downto 0);   -- (lat3) a line write's longwords 1..3
      fp_ack_i                : in  std_logic;
      fpv_req_o               : out std_logic;                     -- M5: the VRAM's own fast-port toggle (mac_vramfp.vhd)
      fpv_ack_i               : in  std_logic := '0';
      fpv_rdata_i             : in  std_logic_vector(31 downto 0) := (others => '0');
      fpv_rline_i             : in  std_logic_vector(127 downto 0) := (others => '0');   -- a VRAM line fill's answer (vramwt)
      fpv_wr_o                : out std_logic;                     -- a fire-and-forget VRAM write (vramff)
      fpv_wfull_i             : in  std_logic := '0';
      -- M5 (2026-10-28): the SONIC Ethernet controller (mac_sonic.vhd): the SDRAM's DMA port
      -- (mac_sdram dm_*) and the RMII MAC's streams (mac_eth.vhd in the parent, on its clock)
      dm_req_o                : out std_logic;
      dm_we_o                 : out std_logic;
      dm_addr_o               : out std_logic_vector(25 downto 2);
      dm_be_o                 : out std_logic_vector(3 downto 0);
      dm_data_o               : out std_logic_vector(31 downto 0);
      dm_rdata_i              : in  std_logic_vector(127 downto 0) := (others => '0');
      dm_ack_i                : in  std_logic := '0';
      dm_line_o               : out std_logic;                     -- (ram-copy) a 16-byte line read
      -- (ram-copy, 2026-11-16) the blitter's copy from RAM: mac_ramblit.vhd hands the source
      -- lines to rtg_blitter.vhd in the parent (toggle handshake, the engine's clock there)
      rl_data_o               : out std_logic_vector(127 downto 0);
      rl_req_o                : out std_logic;
      rl_ack_i                : in  std_logic := '0';
      eth_clk50_i             : in  std_logic := '0';
      eth_rst50_i             : in  std_logic := '1';
      eth_rx_start_i          : in  std_logic := '0';
      eth_rx_valid_i          : in  std_logic := '0';
      eth_rx_byte_i           : in  std_logic_vector(7 downto 0) := (others => '0');
      eth_rx_end_i            : in  std_logic := '0';
      eth_rx_ok_i             : in  std_logic := '0';
      eth_tx_start_o          : out std_logic;
      eth_tx_len_o            : out unsigned(10 downto 0);
      eth_tx_addr_i           : in  unsigned(10 downto 0) := (others => '0');
      eth_tx_data_o           : out std_logic_vector(7 downto 0);
      eth_tx_busy_i           : in  std_logic := '0';
      eth_mac_i               : in  std_logic_vector(47 downto 0) := x"0800074D3635";
      eth_dbg_o               : out std_logic_vector(47 downto 0);  -- CR, ISR, frames sent & received (the trace)
      eth_dbg2_o              : out std_logic_vector(79 downto 0);  -- sonic-dmalat: the DMA path's counters (the trace's words 32..36)
      eth_dma_o               : out std_logic_vector(69 downto 0);  -- sonic-dmatrace: the SONIC's DMA accesses (the trace's DMA entries)

      -- IDE board (ide_board.vhd in the parent)
      ide_sel_o               : out std_logic;
      ide_rw_o                : out std_logic;
      ide_addr_o              : out std_logic_vector(18 downto 1);
      ide_uds_n_o             : out std_logic;
      ide_lds_n_o             : out std_logic;
      ide_data_o              : out std_logic_vector(15 downto 0);
      ide_data_i              : in  std_logic_vector(15 downto 0);
      ide_ready_i             : in  std_logic;
      ide_rst_o               : out std_logic;
      -- MegaMac 2026-12-16 (drive-rst): the machine's reset alone, for the IDE board = the "drive"
      -- behind mac_scsi: a real SCSI disk keeps its task file when the CPU's RESET instruction
      -- resets the I/O chips (ide_rst_o carries that too; a reset landing inside mac_scsi's six
      -- register writes wiped the task file to the signature, device/head 0xA0)
      mac_rst_o               : out std_logic;
      ide_irq_i               : in  std_logic;
      -- M5: the shared memory of the SD card folder (share_buf.vhd in the parent) at
      -- $50F3C000-$50F3DFFF: mac_bus.v's ext port (ready until the select drops)
      shr_sel_o               : out std_logic;
      shr_rw_o                : out std_logic;
      shr_addr_o              : out std_logic_vector(12 downto 1);
      shr_uds_n_o             : out std_logic;
      shr_lds_n_o             : out std_logic;
      shr_data_o              : out std_logic_vector(15 downto 0);
      shr_data_i              : in  std_logic_vector(15 downto 0);
      shr_ready_i             : in  std_logic;
      -- M4: the SCSI targets' configuration (mega65.vhd's C_DEV_MAC_SCSI; mac_io.vhd)
      scsi_cfg_i              : in  std_logic_vector(315 downto 0) := (others => '0');   -- (cue/bin 2026-12-04: + the CD's raw words; 2026-12-23: + the exchange target)
      scsi_state_o            : out std_logic_vector(11 downto 0);   -- the units: locked, medium, ejected

      -- RTG framebuffer registers (-> the framework's fb_* ports)
      rtg_ena_o               : out std_logic;
      rtg_hsize_o             : out std_logic_vector(11 downto 0);
      rtg_vsize_o             : out std_logic_vector(11 downto 0);
      rtg_format_o            : out std_logic_vector( 5 downto 0);
      rtg_base_o              : out std_logic_vector(31 downto 0);
      rtg_stride_o            : out std_logic_vector(13 downto 0);
      rtg_pal_a_o             : out std_logic_vector( 7 downto 0);
      rtg_pal_dw_o            : out std_logic_vector(23 downto 0);
      rtg_pal_wr_o            : out std_logic;
      rtg_pal_dr_i            : in  std_logic_vector(23 downto 0);
      -- the pixel expander's mode (mac_vexp.vhd in the parent, from the DAFB)
      vexp_depth_o            : out std_logic_vector(1 downto 0);
      vexp_base_o             : out std_logic_vector(21 downto 0);
      vexp_lines_o            : out std_logic_vector(11 downto 0);
      vexp_stride_o           : out std_logic_vector(13 downto 0);
      vexp_size_o             : out std_logic_vector(21 downto 0);
      vexp_pitch_o            : out std_logic_vector(13 downto 0);
      -- the blitter registers (rtg_blitter.vhd in the parent)
      blt_sel_o               : out std_logic;
      blt_wr_o                : out std_logic;
      blt_rs_o                : out std_logic_vector( 7 downto 1);
      blt_din_o               : out std_logic_vector(15 downto 0);
      blt_dout_i              : in  std_logic_vector(15 downto 0);
      -- (blit-sweep, 2026-11-14) the blitter's busy; the hold the CMD register's busy bit
      -- gets until the island's data cache has dropped its VRAM lines after a command
      blt_busy_i              : in  std_logic := '0';
      blt_hold_o              : out std_logic;

      -- the access trace (mac_trace.vhd in the parent)
      trace_stb_o             : out std_logic;
      trace_addr_o            : out std_logic_vector(31 downto 0);
      trace_data_o            : out std_logic_vector(15 downto 0);
      trace_rd_o              : out std_logic;
      trace_uds_n_o           : out std_logic;
      trace_aux_o             : out std_logic_vector(7 downto 0);   -- pdma-fifo trace (2026-12-16): the ESP FIFO's count/2 & read pointer (mac_trace aux_i)
      trace_lds_n_o           : out std_logic;
      dbg_o                   : out std_logic_vector(15 downto 0);  -- the interrupt state for the firmware's 'd'
      mon_i                   : in  std_logic_vector(2 downto 0) := "000";  -- M5: the monitor on the DAFB's sense lines
      splash_i                : in  std_logic_vector(24 downto 0) := (others => '0');  -- M5: the boot picture: on & width & height (mac_dafb)
      splash_act_o            : out std_logic;                     -- it is on the screen
      vram_fastwr_i           : in  std_logic := '0';              -- M5: a VRAM write word through the fast port (mac_vramfp.vhd in mega65.vhd)
      cpu_berr_o              : out std_logic;
      cpu_resetout_n_o        : out std_logic;

      -- CPU state for the parent
      cpu_cacr_o              : out std_logic_vector(31 downto 0);
      cpu_overlay_o           : out std_logic;
      dbg_cpu_addr_o          : out std_logic_vector(31 downto 0);
      dbg_cpu_state_o         : out std_logic_vector(1 downto 0);
      dbg_cpu_pc_o            : out std_logic_vector(31 downto 0);  -- clk_cpu domain
      dbg_cpu_halted_o        : out std_logic;                      -- clk_cpu domain
      dbg_cpu_sr_o            : out std_logic_vector(15 downto 0);  -- (irq-dbg, 2026-12-22) clk_cpu domain: the SR
      dbg_cpu_irq_o           : out std_logic_vector(15 downto 0);  -- and the interrupt-entry terms (trace words 37, 38)
      dbg_cpu_ret_o           : out std_logic;                      -- (ret-ring, 2026-12-23) clk_cpu domain: an instruction retired
      dbg_cpu_ret_pc_o        : out std_logic_vector(31 downto 0);  -- this clock, its PC (the trace's retired-PC ring)
      dbg_cpu_perf_o          : out std_logic_vector(15 downto 0);  -- (perf, 2026-12-27) clk_cpu domain: the performance counters' events (mac_trace window 4)
      dbg_cpu_hlt_o           : out std_logic_vector(15 downto 0);  -- (hlt-dbg, 2026-12-26) clk_cpu domain: why the core halted,
      dbg_cpu_hlt_a_o         : out std_logic_vector(31 downto 0);  -- the faulting address and the frame's SP (trace words 40..44)
      dbg_cpu_hlt_sp_o        : out std_logic_vector(31 downto 0);
      dbg_cpu_hlt_fa_o        : out std_logic_vector(31 downto 0);  -- (hlt-dbg2) the exception in progress: address, SSW word
      dbg_cpu_hlt_ss_o        : out std_logic_vector(31 downto 0);
      dbg_cpu_mmu_o           : out std_logic_vector(159 downto 0); -- (hlt-dbg2) URP & SRP & TC & DTT0 & DTT1 (trace words 49..58)

      -- video to the framework (core clock)
      video_ce_o              : out std_logic;
      video_ce_ovl_o          : out std_logic;
      video_red_o             : out std_logic_vector(7 downto 0);
      video_green_o           : out std_logic_vector(7 downto 0);
      video_blue_o            : out std_logic_vector(7 downto 0);
      video_vs_o              : out std_logic;
      video_hs_o              : out std_logic;
      video_hblank_o          : out std_logic;
      video_vblank_o          : out std_logic;
      video_fl_o              : out std_logic;

      audio_left_o            : out signed(15 downto 0);
      audio_right_o           : out signed(15 downto 0);

      -- M4: the PRAM/clock host port (mac_pram_bridge.vhd in the parent -> mac_rtc.vhd)
      pram_req_i              : in  std_logic := '0';
      pram_op_i               : in  std_logic_vector(1 downto 0) := "00";
      pram_addr_i             : in  std_logic_vector(7 downto 0) := (others => '0');
      pram_wdata_i            : in  std_logic_vector(7 downto 0) := (others => '0');
      pram_secs_i             : in  std_logic_vector(31 downto 0) := (others => '0');
      pram_rdata_o            : out std_logic_vector(7 downto 0);
      pram_ack_o              : out std_logic;
      pram_secs_o             : out std_logic_vector(31 downto 0);
      pram_dirty_o            : out std_logic;

      -- MEGA65 keyboard and ports (unused until M2)
      kb_key_num_i            : in  integer range 0 to 79;
      kb_key_pressed_n_i      : in  std_logic;
      -- 2026-12-11: the mouse from outside (the remote control, mega65.vhd's C_DEV_MAC_RC) into mac_mouse
      mouse_ext_stb_i         : in  std_logic := '0';
      mouse_ext_dx_i          : in  std_logic_vector(7 downto 0) := x"00";
      mouse_ext_dy_i          : in  std_logic_vector(7 downto 0) := x"00";
      mouse_ext_btn_i         : in  std_logic := '0';
      -- 2026-12-25: the paddles (a 1351 mouse) and the help menu's smoothing toggle into mac_mouse
      pot1_x_i                : in  std_logic_vector(7 downto 0) := x"00";
      pot1_y_i                : in  std_logic_vector(7 downto 0) := x"00";
      mouse_smooth_i          : in  std_logic := '1';
      mouse_speed_i           : in  std_logic_vector(1 downto 0) := "00";   -- 1x, 1.5x, 2x, 3x
      joy_1_up_n_i            : in  std_logic;
      joy_1_down_n_i          : in  std_logic;
      joy_1_left_n_i          : in  std_logic;
      joy_1_right_n_i         : in  std_logic;
      joy_1_fire_n_i          : in  std_logic;
      joy_2_up_n_i            : in  std_logic;
      joy_2_down_n_i          : in  std_logic;
      joy_2_left_n_i          : in  std_logic;
      joy_2_right_n_i         : in  std_logic;
      joy_2_fire_n_i          : in  std_logic
   );
end entity main;

architecture synthesis of main is

   -- the Verilog modules (CORE/rtl_mac, CORE/vhdl/mac_bus.v)
   component amiga_clk is
      port (
         clk_28   : in  std_logic;
         clk7_en  : out std_logic;
         clk7n_en : out std_logic;
         c1       : out std_logic;
         c3       : out std_logic;
         cck      : out std_logic;
         eclk     : out std_logic_vector(9 downto 0);
         reset_n  : in  std_logic
      );
   end component amiga_clk;

   component mac_bus is
      generic (
         CPU040_OPTS : integer := 8127;
         L1_KB       : integer := 4
      );
      port (
         clk          : in  std_logic;
         clk_cpu      : in  std_logic;
         reset_n      : in  std_logic;
         ram_sel      : out std_logic;
         ram_rtg      : out std_logic;
         ram_addr     : out std_logic_vector(25 downto 1);
         ram_state    : out std_logic_vector(1 downto 0);
         ram_wr       : out std_logic;
         ram_uds_n    : out std_logic;
         ram_lds_n    : out std_logic;
         ram_din      : out std_logic_vector(15 downto 0);
         ram_dout     : in  std_logic_vector(15 downto 0);
         ram_ready    : in  std_logic;
         fp_req       : out std_logic;
         fp_walk      : out std_logic;
         l2_hits      : out std_logic_vector(31 downto 0);
         fp_we        : out std_logic;
         fp_line      : out std_logic;
         fp_addr      : out std_logic_vector(25 downto 2);
         fp_be        : out std_logic_vector(3 downto 0);
         fp_wdata     : out std_logic_vector(31 downto 0);
         fp_wline     : out std_logic_vector(95 downto 0);   -- (lat3) a line write's longwords 1..3
         fp_rdata     : in  std_logic_vector(127 downto 0);
         fp_ack       : in  std_logic;
         fpv_req      : out std_logic;
         fpv_ack      : in  std_logic;
         fpv_rdata    : in  std_logic_vector(31 downto 0);
         fpv_rline    : in  std_logic_vector(127 downto 0);
         fpv_wr       : out std_logic;
         fpv_wfull    : in  std_logic;
         snoop_stb    : in  std_logic;
         snoop_addr   : in  std_logic_vector(31 downto 0);
         dc_req       : in  std_logic;                      -- sonic-coh
         dc_we        : in  std_logic;
         dc_addr      : in  std_logic_vector(31 downto 0);
         dc_ack       : out std_logic;
         vinv_req     : in  std_logic;                      -- blit-sweep
         vinv_ack     : out std_logic;
         rtg_aen      : out std_logic;
         rtg_rd       : out std_logic;
         rtg_wr       : out std_logic;
         djmemc_bases : in  std_logic_vector(31 downto 0);
         rtg_rs       : out std_logic_vector(11 downto 1);
         rtg_din      : out std_logic_vector(15 downto 0);
         rtg_dout     : in  std_logic_vector(15 downto 0);
         rtg_ready    : in  std_logic;
         blt_sel      : out std_logic;
         blt_dout     : in  std_logic_vector(15 downto 0);
         io_sel       : out std_logic;
         io_rw        : out std_logic;
         io_addr      : out std_logic_vector(17 downto 1);
         io_uds_n     : out std_logic;
         io_lds_n     : out std_logic;
         io_din       : out std_logic_vector(15 downto 0);
         io_dout      : in  std_logic_vector(15 downto 0);
         io_ack       : in  std_logic;
         ide_sel      : out std_logic;
         ide_rw       : out std_logic;
         ide_addr     : out std_logic_vector(18 downto 1);
         ide_uds_n    : out std_logic;
         ide_lds_n    : out std_logic;
         ide_din      : out std_logic_vector(15 downto 0);
         ide_dout     : in  std_logic_vector(15 downto 0);
         ide_ready    : in  std_logic;
         ipl_n        : in  std_logic_vector(2 downto 0);
         trace_stb    : out std_logic;
         trace_addr   : out std_logic_vector(31 downto 0);
         trace_data   : out std_logic_vector(15 downto 0);
         trace_rd     : out std_logic;
         trace_uds_n  : out std_logic;
         trace_lds_n  : out std_logic;
         berr         : out std_logic;
         reset_out_n  : out std_logic;
         cacr         : out std_logic_vector(31 downto 0);
         overlay      : out std_logic;
         dbg_addr     : out std_logic_vector(31 downto 0);
         dbg_state    : out std_logic_vector(1 downto 0);
         dbg_pc       : out std_logic_vector(31 downto 0);
         dbg_halted   : out std_logic;
         dbg_sr       : out std_logic_vector(15 downto 0);
         dbg_ret      : out std_logic;
         dbg_ret_pc   : out std_logic_vector(31 downto 0);
         dbg_perf     : out std_logic_vector(15 downto 0);
         dbg_irq      : out std_logic_vector(15 downto 0);
         dbg_hlt      : out std_logic_vector(15 downto 0);
         dbg_hlt_a    : out std_logic_vector(31 downto 0);
         dbg_hlt_sp   : out std_logic_vector(31 downto 0);
         dbg_hlt_fa   : out std_logic_vector(31 downto 0);   -- (hlt-dbg2)
         dbg_hlt_ss   : out std_logic_vector(31 downto 0);
         dbg_mmu_urp  : out std_logic_vector(31 downto 0);
         dbg_mmu_srp  : out std_logic_vector(31 downto 0);
         dbg_mmu_tc   : out std_logic_vector(31 downto 0);
         dbg_mmu_dtt0 : out std_logic_vector(31 downto 0);
         dbg_mmu_dtt1 : out std_logic_vector(31 downto 0)
      );
   end component mac_bus;


   signal mac_rst          : std_logic := '1';     -- registered system reset (core clock)
   signal cpu_reset_n      : std_logic;
   signal cpu_reset_out_n  : std_logic;
   signal c1, c3, cck      : std_logic;
   signal clk7_en, clk7n_en : std_logic;
   signal eclk             : std_logic_vector(9 downto 0);

   signal rtg_aen, rtg_rd, rtg_wr, rtg_ready, rtg_rst : std_logic;
   signal bus_uds_n, bus_lds_n : std_logic;
   signal dafb_irq         : std_logic;
   signal dafb_ena         : std_logic;
   signal djmemc_bases     : std_logic_vector(31 downto 0);
   signal dafb_dbg         : std_logic_vector(5 downto 0);
   signal shr_addr18       : std_logic_vector(18 downto 1);   -- M5: mac_bus's ext address, bits 12..1 go out
   signal io_dbg           : std_logic_vector(3 downto 0);
   signal kbd_valid, kbd_up, kbd_pop : std_logic;
   signal kbd_code         : std_logic_vector(6 downto 0);
   signal kbd2_valid, kbd2_up, kbd_pop2 : std_logic;       -- the second key transition per ADB poll
   signal kbd2_code        : std_logic_vector(6 downto 0);
   signal kbd_mods         : std_logic_vector(5 downto 0);  -- the modifiers held (register 2)
   signal mouse_dx, mouse_dy : signed(7 downto 0);
   signal mouse_btn, mouse_take : std_logic;
   signal rtg_rs           : std_logic_vector(11 downto 1);
   signal rtg_din, rtg_dout : std_logic_vector(15 downto 0);
   signal blt_sel          : std_logic;

   signal ipl_n            : std_logic_vector(2 downto 0);
   signal io_sel, io_rw, io_uds_n, io_lds_n, io_ack : std_logic;
   signal sn_wr, sonic_irq : std_logic;                       -- M5: the SONIC
   signal sn_rdata         : std_logic_vector(15 downto 0);
   signal sn_snoop_stb     : std_logic;
   signal sn_snoop_addr    : std_logic_vector(31 downto 0);
   signal sn_dc_req, sn_dc_we, sn_dc_ack : std_logic;        -- sonic-coh
   -- (ram-copy) the SONIC's and the RAM reader's requests to the SDRAM's DMA port and the
   -- island's coherency handshake, one at a time each (the arbiters below)
   signal sn_dm_req, sn_dm_we, sn_dm_ack : std_logic := '0';
   signal sn_dm_addr       : std_logic_vector(25 downto 2);
   signal sn_dma           : std_logic_vector(69 downto 0);   -- the SONIC's DMA records (sonic-dmatrace)
   signal scsi_log         : std_logic_vector(69 downto 0);   -- the SCSI commands (scsi-log): both into eth_dma_o
   signal sn_dm_be         : std_logic_vector(3 downto 0);
   signal sn_dm_data       : std_logic_vector(31 downto 0);
   signal rb_dm_req, rb_dm_ack : std_logic := '0';
   signal rb_dm_addr       : std_logic_vector(25 downto 2);
   signal rb_dc_req, rb_dc_ack : std_logic := '0';
   signal rb_dc_addr       : std_logic_vector(31 downto 0);
   signal dm_req, dm_busy, dm_owner : std_logic := '0';
   signal dc_req, dc_we, dc_ack, dc_busy, dc_owner : std_logic := '0';
   signal dc_addr          : std_logic_vector(31 downto 0) := (others => '0');
   signal rb_rst           : std_logic;
   -- (blit-sweep) the VRAM sweep: request toggle, its pending flag, a second command's end
   -- seen meanwhile, the island's answer toggle, the blitter's busy a clock ago
   signal vs_req, vs_pend, vs_again, vs_ack, blt_busy_d : std_logic := '0';
   signal sn_dc_addr       : std_logic_vector(31 downto 0);
   signal io_addr          : std_logic_vector(17 downto 1);
   signal io_din, io_dout  : std_logic_vector(15 downto 0);
   signal mac_io_rst       : std_logic;

begin

   ---------------------------------------------------------------------------
   -- Reset: the framework's resets, and the Shell loading the ROM
   ---------------------------------------------------------------------------
   reset_proc : process (clk_main_i)
   begin
      if rising_edge(clk_main_i) then
         mac_rst <= reset_hard_i or reset_soft_i or rom_hold_i;
      end if;
   end process reset_proc;

   cpu_reset_n <= not mac_rst;

   ---------------------------------------------------------------------------
   -- 7.09 MHz phase: the SDRAM controller schedules its slots on c1
   ---------------------------------------------------------------------------
   i_amiga_clk : amiga_clk
      port map (
         clk_28   => clk_main_i,
         clk7_en  => clk7_en,
         clk7n_en => clk7n_en,
         c1       => c1,
         c3       => c3,
         cck      => cck,
         eclk     => eclk,
         reset_n  => '1'
      ); -- i_amiga_clk

   c7m_o <= c1;

   ---------------------------------------------------------------------------
   -- The CPU: the AP68040 island behind the Macintosh bus. The instance is named
   -- i_cpu_wrapper and the island inside it cpu_inst_p, so CORE.xdc's multicycle
   -- constraints towards the SDRAM controller keep matching.
   ---------------------------------------------------------------------------

   i_cpu_wrapper : mac_bus
      generic map (
         CPU040_OPTS => 8127, -- icoh (2026-12-27): 4031 + ICOH (4096) = the coherent instruction bank, CINV/CPUSH without the refill (HLock's cpusha bc ~5000/s at idle). M9 bp (2026-12-12): 959 + BP (1024) = the branch direction predictor's table + BP_NT (2048) = its not-taken GUESS, ON since M9-esp2-R6 boots to the Finder (2026-12-18): every guess-on build had dropped the disk at the ROM's scan, which was never the predictor - RIPPLE's dropped first write (ripple-map) and mac_esp's TC/INT order at a transfer's last chunk (esp-tcint/esp-tcint2), both met only by the guess's shift of the ROM's reads by a clock; history 2026-12-16..18. M8 round 5 item B (2026-12-06): 831 + LDX (128) = the late-operand dispatch over the read queue; round 2: 311 + RAS (8) + BTB (512)
         L1_KB       => 16    -- l1-size (2026-12-11): 16 KB instruction + 16 KB data first-level caches (4 KB a way, 256 sets; 4 = the lifted size)
      )
      port map (
         clk          => clk_main_i,
         clk_cpu      => clk_cpu_i,
         reset_n      => cpu_reset_n,
         djmemc_bases => djmemc_bases,
         ram_sel      => fram_sel_o,
         ram_rtg      => fram_rtg_o,
         ram_addr     => fram_addr_o,
         ram_state    => fram_state_o,
         ram_wr       => fram_we_o,
         ram_uds_n    => fram_uds_n_o,
         ram_lds_n    => fram_lds_n_o,
         ram_din      => fram_data_o,
         ram_dout     => fram_data_i,
         ram_ready    => fram_ready_i,
         fp_req       => fp_req_o,
         fp_we        => fp_we_o,
         fp_walk      => fp_walk_o,
         l2_hits      => l2_hits_o,
         fp_line      => fp_line_o,
         fp_addr      => fp_addr_o,
         fp_be        => fp_be_o,
         fp_wdata     => fp_data_o,
         fp_wline     => fp_wline_o,
         fp_rdata     => fp_data_i,
         fp_ack       => fp_ack_i,
         fpv_req      => fpv_req_o,
         fpv_ack      => fpv_ack_i,
         fpv_rdata    => fpv_rdata_i,
         fpv_rline    => fpv_rline_i,
         fpv_wr       => fpv_wr_o,
         fpv_wfull    => fpv_wfull_i,
         snoop_stb    => sn_snoop_stb,
         snoop_addr   => sn_snoop_addr,
         dc_req       => dc_req,                            -- (ram-copy) the arbiter's
         dc_we        => dc_we,
         dc_addr      => dc_addr,
         dc_ack       => dc_ack,
         vinv_req     => vs_req,
         vinv_ack     => vs_ack,
         rtg_aen      => rtg_aen,
         rtg_rd       => rtg_rd,
         rtg_wr       => rtg_wr,
         rtg_rs       => rtg_rs,
         rtg_din      => rtg_din,
         rtg_dout     => rtg_dout,
         rtg_ready    => rtg_ready,
         blt_sel      => blt_sel,
         blt_dout     => blt_dout_i,
         io_sel       => io_sel,
         io_rw        => io_rw,
         io_addr      => io_addr,
         io_uds_n     => io_uds_n,
         io_lds_n     => io_lds_n,
         io_din       => io_din,
         io_dout      => io_dout,
         io_ack       => io_ack,
         -- (M4: the IDE board belongs to the SCSI targets now; the CPU's window
         -- $50020000-$5003FFFF reads 0)
         ide_sel      => shr_sel_o,              -- M5: the shared memory (share_buf.vhd)
         ide_rw       => shr_rw_o,
         ide_addr     => shr_addr18,
         ide_uds_n    => shr_uds_n_o,
         ide_lds_n    => shr_lds_n_o,
         ide_din      => shr_data_o,
         ide_dout     => shr_data_i,
         ide_ready    => shr_ready_i,
         ipl_n        => ipl_n,
         trace_stb    => trace_stb_o,
         trace_addr   => trace_addr_o,
         trace_data   => trace_data_o,
         trace_rd     => trace_rd_o,
         trace_uds_n  => bus_uds_n,
         trace_lds_n  => bus_lds_n,
         berr         => cpu_berr_o,
         reset_out_n  => cpu_reset_out_n,
         cacr         => cpu_cacr_o,
         overlay      => cpu_overlay_o,
         dbg_addr     => dbg_cpu_addr_o,
         dbg_state    => dbg_cpu_state_o,
         dbg_pc       => dbg_cpu_pc_o,
         dbg_halted   => dbg_cpu_halted_o,
         dbg_sr       => dbg_cpu_sr_o,
         dbg_irq      => dbg_cpu_irq_o,
         dbg_ret      => dbg_cpu_ret_o,
         dbg_ret_pc   => dbg_cpu_ret_pc_o,
         dbg_perf     => dbg_cpu_perf_o,
         dbg_hlt      => dbg_cpu_hlt_o,
         dbg_hlt_a    => dbg_cpu_hlt_a_o,
         dbg_hlt_sp   => dbg_cpu_hlt_sp_o,
         dbg_hlt_fa   => dbg_cpu_hlt_fa_o,                 -- (hlt-dbg2)
         dbg_hlt_ss   => dbg_cpu_hlt_ss_o,
         dbg_mmu_urp  => dbg_cpu_mmu_o(159 downto 128),
         dbg_mmu_srp  => dbg_cpu_mmu_o(127 downto 96),
         dbg_mmu_tc   => dbg_cpu_mmu_o(95 downto 64),
         dbg_mmu_dtt0 => dbg_cpu_mmu_o(63 downto 32),
         dbg_mmu_dtt1 => dbg_cpu_mmu_o(31 downto 0)
      ); -- i_cpu_wrapper

   cpu_resetout_n_o <= cpu_reset_out_n;

   ---------------------------------------------------------------------------
   -- The Quadra 800 I/O slice: VIA1, VIA2, machine ID bits, djMEMC, IOSB, the
   -- stubs, and the interrupt glue (mac_io.vhd)
   ---------------------------------------------------------------------------
   mac_io_rst <= not (cpu_reset_n and cpu_reset_out_n);

   -- M5 (2026-10-28): the SONIC Ethernet controller at slice offset $08000 (PROM) / $0A000
   -- (registers), the DMA into the SDRAM, the MAC's streams from the parent
   i_sonic : entity work.mac_sonic
      port map (
         clk_i          => clk_main_i,
         rst_i          => mac_io_rst,
         reg_addr_i     => io_addr(13 downto 1),
         reg_wr_i       => sn_wr,
         reg_data_i     => io_din,
         reg_data_o     => sn_rdata,
         irq_o          => sonic_irq,
         mac_i          => eth_mac_i,
         djmemc_bases_i => djmemc_bases,
         dm_req_o       => sn_dm_req,                       -- (ram-copy) through the arbiter
         dm_we_o        => sn_dm_we,
         dm_addr_o      => sn_dm_addr,
         dm_be_o        => sn_dm_be,
         dm_data_o      => sn_dm_data,
         dm_rdata_i     => dm_rdata_i,
         dm_ack_i       => sn_dm_ack,
         snoop_stb_o    => sn_snoop_stb,
         snoop_addr_o   => sn_snoop_addr,
         dc_req_o       => sn_dc_req,
         dc_we_o        => sn_dc_we,
         dc_addr_o      => sn_dc_addr,
         dc_ack_i       => sn_dc_ack,
         clk50_i        => eth_clk50_i,
         rst50_i        => eth_rst50_i,
         rx_start_i     => eth_rx_start_i,
         rx_valid_i     => eth_rx_valid_i,
         rx_byte_i      => eth_rx_byte_i,
         rx_end_i       => eth_rx_end_i,
         rx_ok_i        => eth_rx_ok_i,
         tx_start_o     => eth_tx_start_o,
         tx_len_o       => eth_tx_len_o,
         tx_addr_i      => eth_tx_addr_i,
         tx_data_o      => eth_tx_data_o,
         tx_busy_i      => eth_tx_busy_i,
         dbg_o          => eth_dbg_o,
         dbg2_o         => eth_dbg2_o,
         dma_o          => sn_dma
      ); -- i_sonic

   -- the trace's DMA entries: the SONIC's accesses, and the SCSI commands between them (scsi-log,
   -- 2026-12-04; a command in the same clock as a DMA record is lost - they never coincide in
   -- practice, the driver waits for its data)
   eth_dma_o <= sn_dma when sn_dma(69) = '1' else scsi_log;

   -- (ram-copy, 2026-11-16) the RAM side of the blitter's copy from RAM
   i_ramblit : entity work.mac_ramblit
      port map (
         clk_i          => clk_main_i,
         rst_i          => rb_rst,
         blt_sel_i      => blt_sel,
         blt_wr_i       => rtg_wr,
         blt_rs_i       => rtg_rs(7 downto 1),
         blt_din_i      => rtg_din,
         djmemc_bases_i => djmemc_bases,
         dm_req_o       => rb_dm_req,
         dm_addr_o      => rb_dm_addr,
         dm_rdata_i     => dm_rdata_i,
         dm_ack_i       => rb_dm_ack,
         dc_req_o       => rb_dc_req,
         dc_addr_o      => rb_dc_addr,
         dc_ack_i       => rb_dc_ack,
         rl_data_o      => rl_data_o,
         rl_req_o       => rl_req_o,
         rl_ack_i       => rl_ack_i,
         busy_o         => open
      ); -- i_ramblit

   -- the SDRAM's DMA port and the island's coherency handshake, each one client at a time: the
   -- SONIC first when both ask in the same clock (its frames must not wait behind a frame copy's
   -- thousands of lines... they wait a line at most: the ports alternate between pending clients)
   dm_req_o <= dm_req;
   rb_rst   <= not cpu_reset_n;
   p_dm_arb : process (clk_main_i)
   begin
      if rising_edge(clk_main_i) then
         if dm_busy = '0' then
            if sn_dm_req /= sn_dm_ack and (dm_owner = '1' or rb_dm_req = rb_dm_ack) then
               dm_busy   <= '1';
               dm_owner  <= '0';
               dm_req    <= not dm_req;
               dm_we_o   <= sn_dm_we;
               dm_line_o <= '0';
               dm_addr_o <= sn_dm_addr;
               dm_be_o   <= sn_dm_be;
               dm_data_o <= sn_dm_data;
            elsif rb_dm_req /= rb_dm_ack then
               dm_busy   <= '1';
               dm_owner  <= '1';
               dm_req    <= not dm_req;
               dm_we_o   <= '0';
               dm_line_o <= '1';
               dm_addr_o <= rb_dm_addr;
               dm_be_o   <= (others => '0');
               dm_data_o <= (others => '0');
            end if;
         elsif dm_ack_i = dm_req then
            dm_busy <= '0';
            if dm_owner = '0' then
               sn_dm_ack <= not sn_dm_ack;
            else
               rb_dm_ack <= not rb_dm_ack;
            end if;
         end if;
         if cpu_reset_n = '0' then
            dm_busy   <= '0';
            sn_dm_ack <= sn_dm_req;
            rb_dm_ack <= rb_dm_req;
         end if;
      end if;
   end process p_dm_arb;

   p_dc_arb : process (clk_main_i)
   begin
      if rising_edge(clk_main_i) then
         if dc_busy = '0' then
            if sn_dc_req /= sn_dc_ack and (dc_owner = '1' or rb_dc_req = rb_dc_ack) then
               dc_busy  <= '1';
               dc_owner <= '0';
               dc_req   <= not dc_req;
               dc_we    <= sn_dc_we;
               dc_addr  <= sn_dc_addr;
            elsif rb_dc_req /= rb_dc_ack then
               dc_busy  <= '1';
               dc_owner <= '1';
               dc_req   <= not dc_req;
               dc_we    <= '0';
               dc_addr  <= rb_dc_addr;
            end if;
         elsif dc_ack = dc_req then
            dc_busy <= '0';
            if dc_owner = '0' then
               sn_dc_ack <= not sn_dc_ack;
            else
               rb_dc_ack <= not rb_dc_ack;
            end if;
         end if;
         if cpu_reset_n = '0' then
            dc_busy   <= '0';
            sn_dc_ack <= sn_dc_req;
            rb_dc_ack <= rb_dc_req;
         end if;
      end if;
   end process p_dc_arb;

   i_mac_io : entity work.mac_io
      port map (
         clk_i      => clk_main_i,
         rst_i      => mac_io_rst,
         sel_i      => io_sel,
         rw_i       => io_rw,
         addr_i     => io_addr,
         uds_n_i    => io_uds_n,
         lds_n_i    => io_lds_n,
         data_i     => io_din,
         data_o     => io_dout,
         ack_o      => io_ack,
         ipl_n_o    => ipl_n,
         slot_irq_i => dafb_irq,
         sn_rdata_i => sn_rdata,
         sn_wr_o    => sn_wr,
         sonic_irq_i => sonic_irq,
         kbd_valid_i  => kbd_valid,
         kbd_up_i     => kbd_up,
         kbd_code_i   => kbd_code,
         kbd2_valid_i => kbd2_valid,
         kbd2_up_i    => kbd2_up,
         kbd2_code_i  => kbd2_code,
         kbd_pop_o    => kbd_pop,
         kbd_pop2_o   => kbd_pop2,
         kbd_mods_i   => kbd_mods,
         mouse_dx_i   => mouse_dx,
         mouse_dy_i   => mouse_dy,
         mouse_btn_i  => mouse_btn,
         mouse_take_o => mouse_take,
         auxmode_o  => open,
         via1_irq_o => open,
         via2_irq_o => open,
         dbg_o      => io_dbg,
         djmemc_bases_o => djmemc_bases,
         audio_l_o  => audio_left_o,
         audio_r_o  => audio_right_o,
         pram_req_i   => pram_req_i,
         pram_op_i    => pram_op_i,
         pram_addr_i  => pram_addr_i,
         pram_wdata_i => pram_wdata_i,
         pram_secs_i  => pram_secs_i,
         pram_rdata_o => pram_rdata_o,
         pram_ack_o   => pram_ack_o,
         pram_secs_o  => pram_secs_o,
         pram_dirty_o => pram_dirty_o,
         scsi_cfg_i   => scsi_cfg_i,
         ata_sel_o    => ide_sel_o,
         ata_rw_o     => ide_rw_o,
         ata_addr_o   => ide_addr_o,
         ata_uds_n_o  => ide_uds_n_o,
         ata_lds_n_o  => ide_lds_n_o,
         ata_data_o   => ide_data_o,
         ata_data_i   => ide_data_i,
         ata_ready_i  => ide_ready_i,
         scsi_act_o   => open,
         scsi_state_o => scsi_state_o,
         scsi_log_o   => scsi_log,
         esp_dbg_o    => trace_aux_o
      ); -- i_mac_io

   -- the ADB devices' sources: the MEGA65 keyboard and the DB9 mouse
   i_keyboard : entity work.mac_keyboard
      port map (
         clk_i           => clk_main_i,
         rst_i           => mac_io_rst,
         key_num_i       => kb_key_num_i,
         key_pressed_n_i => kb_key_pressed_n_i,
         ev_valid_o      => kbd_valid,
         ev_up_o         => kbd_up,
         ev_code_o       => kbd_code,
         ev2_valid_o     => kbd2_valid,
         ev2_up_o        => kbd2_up,
         ev2_code_o      => kbd2_code,
         ev_pop_i        => kbd_pop,
         ev_pop2_i       => kbd_pop2,
         mods_o          => kbd_mods
      ); -- i_keyboard

   i_mouse : entity work.mac_mouse
      port map (
         clk_i    => clk_main_i,
         rst_i    => mac_io_rst,
         up_n_i   => joy_1_up_n_i,
         down_n_i => joy_1_down_n_i,
         left_n_i => joy_1_left_n_i,
         right_n_i=> joy_1_right_n_i,
         fire_n_i => joy_1_fire_n_i,
         take_i   => mouse_take,
         ext_stb_i=> mouse_ext_stb_i,
         ext_dx_i => mouse_ext_dx_i,
         ext_dy_i => mouse_ext_dy_i,
         ext_btn_i=> mouse_ext_btn_i,
         pot_x_i  => pot1_x_i,
         pot_y_i  => pot1_y_i,
         smooth_i => mouse_smooth_i,
         speed_i  => mouse_speed_i,
         dx_o     => mouse_dx,
         dy_o     => mouse_dy,
         btn_o    => mouse_btn
      ); -- i_mouse

   -- peripherals reset with the machine and with the RESET instruction; the drive (the IDE
   -- board) with the machine alone (drive-rst, see the port)
   ide_rst_proc : process (clk_main_i)
   begin
      if rising_edge(clk_main_i) then
         ide_rst_o <= not (cpu_reset_n and cpu_reset_out_n);
         mac_rst_o <= mac_rst;
      end if;
   end process ide_rst_proc;

   ---------------------------------------------------------------------------
   -- RTG framebuffer registers at $F9800100 (the Amiga's $B80100) and the blitter
   -- at $F9800800: rtg.v completes every cycle in its window with the same timing
   -- (writes at once, reads one clock later), so only the read data is switched
   -- in mac_bus. A reset switches the framebuffer off.
   ---------------------------------------------------------------------------
   rtg_rst <= not (cpu_reset_n and cpu_reset_out_n);
   trace_uds_n_o <= bus_uds_n;
   trace_lds_n_o <= bus_lds_n;

   blt_sel_o <= blt_sel;
   blt_wr_o  <= rtg_wr;

   -- (blit-sweep, 2026-11-14) when a blitter command ends, the island's data cache drops
   -- the VRAM lines it holds (they are write-through copies of what the blitter just
   -- overwrote): vs_req toggles to the island, vs_ack toggles back ~3 us later, and the
   -- CMD register's busy bit stays set meanwhile (blt_hold_o -> rtg_blitter m_hold_i), so
   -- a program that waits for busy = 0 reads fresh pixels without flushing the cache. A
   -- command that ends while a sweep is pending gets its own sweep afterwards (vs_again).
   -- The hold covers the clock the registered busy bit falls (blt_busy_d).
   p_sweep : process (clk_main_i)
   begin
      if rising_edge(clk_main_i) then
         blt_busy_d <= blt_busy_i;
         blt_hold_o <= vs_pend or blt_busy_d;
         if cpu_reset_n = '0' then
            vs_req   <= '0';
            vs_pend  <= '0';
            vs_again <= '0';
         elsif blt_busy_d = '1' and blt_busy_i = '0' then
            if vs_pend = '0' then
               vs_req  <= not vs_req;
               vs_pend <= '1';
            else
               vs_again <= '1';
            end if;
         elsif vs_pend = '1' and vs_ack = vs_req then
            if vs_again = '1' then
               vs_req   <= not vs_req;
               vs_again <= '0';
            else
               vs_pend <= '0';
            end if;
         end if;
      end if;
   end process p_sweep;
   blt_rs_o  <= rtg_rs(7 downto 1);
   blt_din_o <= rtg_din;
   dbg_o     <= "000000" & dafb_dbg & io_dbg;
   shr_addr_o <= shr_addr18(12 downto 1);

   rtg_ena_o <= dafb_ena;   -- (black until the CPU's first write into the board memory: mac_dafb)

   i_dafb : entity work.mac_dafb
      port map (
         clk_i    => clk_main_i,
         rst_i    => rtg_rst,
         aen_i    => rtg_aen,
         rd_i     => rtg_rd,
         wr_i     => rtg_wr,
         uds_n_i  => bus_uds_n,
         lds_n_i  => bus_lds_n,
         rs_i     => rtg_rs,
         din_i    => rtg_din,
         dout_o   => rtg_dout,
         ready_o  => rtg_ready,
         irq_o    => dafb_irq,
         dbg_o    => dafb_dbg,
         vram_wr_i => (fram_sel_o and fram_rtg_o and fram_we_o) or vram_fastwr_i,
         mon_i    => mon_i,
         spl_on_i => splash_i(24),
         spl_w_i  => splash_i(23 downto 12),
         spl_h_i  => splash_i(11 downto 0),
         spl_act_o => splash_act_o,
         ena_o    => dafb_ena,
         hsize_o  => rtg_hsize_o,
         vsize_o  => rtg_vsize_o,
         format_o => rtg_format_o,
         base_o   => rtg_base_o,
         stride_o => rtg_stride_o,
         pal_a_o  => rtg_pal_a_o,
         pal_dw_o => rtg_pal_dw_o,
         pal_wr_o => rtg_pal_wr_o,
         exp_depth_o => vexp_depth_o,
         exp_base_o  => vexp_base_o,
         exp_lines_o => vexp_lines_o,
         exp_stride_o => vexp_stride_o,
         exp_size_o   => vexp_size_o,
         exp_pitch_o  => vexp_pitch_o
      ); -- i_dafb

   ---------------------------------------------------------------------------
   -- Video for the framework's analog output and OSM (HDMI shows the framebuffer)
   ---------------------------------------------------------------------------
   i_video : entity work.mac_video_timing
      port map (
         clk_i    => clk_main_i,
         rst_i    => reset_hard_i,
         ce_o     => video_ce_o,
         ce_ovl_o => video_ce_ovl_o,
         hs_o     => video_hs_o,
         vs_o     => video_vs_o,
         hblank_o => video_hblank_o,
         vblank_o => video_vblank_o,
         red_o    => video_red_o,
         green_o  => video_green_o,
         blue_o   => video_blue_o
      ); -- i_video

   video_fl_o    <= '0';

end architecture synthesis;
