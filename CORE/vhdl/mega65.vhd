----------------------------------------------------------------------------------
-- MegaMac: the core for the MiSTer2MEGA65 framework (MEGA65_Core)
--
-- Increment M1 (2026-10-21): the Macintosh machine (main.vhd: AP68040 island on the
-- Macintosh bus, RTG registers, video timing), the memory (mac_sdram.vhd: 1 MB ROM +
-- 63 MB RAM in the board SDRAM), the IDE board with its SD sector engine, the RTG board
-- memory in HyperRAM with the write combiner and the blitter, the RTG native-resolution
-- HDMI switch, the ROM loader device and a small menu. The entity's ports are Megamiga's,
-- unchanged, so the M2M board tops (with their fork exceptions) are untouched; what the
-- Macintosh does not use is tied off here.
--
-- Derived from Megamiga's mega65.vhd (Johan Smolinski, AExp by sy2002; GPL v3).
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library xpm;
use xpm.vcomponents.all;                        -- (the remote control's FIFOs, 2026-12-11)

library work;
use work.globals.all;
use work.types_pkg.all;
use work.video_modes_pkg.all;
use work.qnice_csr_pkg.all;
use work.sdhost_pkg.all;

entity MEGA65_Core is
generic (
   G_BOARD : string                                         -- Which platform are we running on.
);
port (
   --------------------------------------------------------------------------------------------------------
   -- QNICE Clock Domain
   --------------------------------------------------------------------------------------------------------

   -- Get QNICE clock from the framework: for the vdrives as well as for RAMs and ROMs
   qnice_clk_i             : in  std_logic;
   qnice_rst_i             : in  std_logic;

   -- Video and audio mode control
   qnice_dvi_o             : out std_logic;              -- 0=HDMI (with sound), 1=DVI (no sound)
   qnice_video_mode_o      : out video_mode_type;        -- Defined in video_modes_pkg.vhd
   qnice_osm_cfg_scaling_o : out std_logic_vector(8 downto 0);
   qnice_scandoubler_o     : out std_logic;              -- 0 = no scandoubler, 1 = scandoubler
   qnice_audio_mute_o      : out std_logic;
   qnice_audio_filter_o    : out std_logic;
   qnice_zoom_crop_o       : out std_logic;
   qnice_ascal_mode_o      : out std_logic_vector(1 downto 0);
   qnice_ascal_polyphase_o : out std_logic;
   qnice_ascal_triplebuf_o : out std_logic;
   qnice_retro15kHz_o      : out std_logic;              -- 0 = normal frequency, 1 = retro 15 kHz frequency
   qnice_csync_o           : out std_logic;              -- 0 = normal HS/VS, 1 = Composite Sync

   -- Flip joystick ports
   qnice_flip_joyports_o   : out std_logic;

   -- On-Screen-Menu selections
   qnice_osm_control_i     : in  std_logic_vector(255 downto 0);

   -- QNICE general purpose register
   qnice_gp_reg_i          : in  std_logic_vector(255 downto 0);

   -- Core-specific devices
   qnice_dev_id_i          : in  std_logic_vector(15 downto 0);
   qnice_dev_addr_i        : in  std_logic_vector(27 downto 0);
   qnice_dev_data_i        : in  std_logic_vector(15 downto 0);
   qnice_dev_data_o        : out std_logic_vector(15 downto 0);
   qnice_dev_ce_i          : in  std_logic;
   qnice_dev_we_i          : in  std_logic;
   qnice_dev_wait_o        : out std_logic;

   --------------------------------------------------------------------------------------------------------
   -- HyperRAM Clock Domain
   --------------------------------------------------------------------------------------------------------

   hr_clk_i                : in  std_logic;
   hr_rst_i                : in  std_logic;
   hr_core_write_o         : out std_logic;
   hr_core_read_o          : out std_logic;
   hr_core_address_o       : out std_logic_vector(31 downto 0);
   hr_core_writedata_o     : out std_logic_vector(15 downto 0);
   hr_core_byteenable_o    : out std_logic_vector( 1 downto 0);
   hr_core_burstcount_o    : out std_logic_vector( 7 downto 0);
   hr_core_readdata_i      : in  std_logic_vector(15 downto 0);
   hr_core_readdatavalid_i : in  std_logic;
   hr_core_waitrequest_i   : in  std_logic;
   hr_high_i               : in  std_logic;  -- Core is too fast
   hr_low_i                : in  std_logic;  -- Core is too slow

   --------------------------------------------------------------------------------------------------------
   -- Video Clock Domain
   --------------------------------------------------------------------------------------------------------

   video_clk_o             : out std_logic;
   video_rst_o             : out std_logic;
   video_ce_o              : out std_logic;
   video_ce_ovl_o          : out std_logic;
   video_red_o             : out std_logic_vector(7 downto 0);
   video_green_o           : out std_logic_vector(7 downto 0);
   video_blue_o            : out std_logic_vector(7 downto 0);
   video_vs_o              : out std_logic;
   video_hs_o              : out std_logic;
   video_hblank_o          : out std_logic;
   video_vblank_o          : out std_logic;
   video_fl_o              : out std_logic;  -- interlace field flag for ascal weave deinterlacing

   -- M2M-UPSTREAM rtg-framebuffer (Megamiga 2026-10-09): the RTG graphics card - ascal shows
   -- the framebuffer in HyperRAM instead of the Amiga picture while fb_ena_o = '1' (HDMI only:
   -- the analog output keeps the Amiga picture). Core clock domain, slowly changing.
   fb_ena_o                : out std_logic;
   fb_hsize_o              : out std_logic_vector(11 downto 0);
   fb_vsize_o              : out std_logic_vector(11 downto 0);
   fb_format_o             : out std_logic_vector( 5 downto 0);
   fb_base_o               : out std_logic_vector(31 downto 0);  -- HyperRAM byte address
   fb_stride_o             : out std_logic_vector(13 downto 0);
   fb_pal_clk_o            : out std_logic;
   fb_pal_a_o              : out std_logic_vector( 7 downto 0);
   fb_pal_dw_o             : out std_logic_vector(23 downto 0);
   fb_pal_wr_o             : out std_logic;
   fb_pal_dr_i             : in  std_logic_vector(23 downto 0) := (others => '0');

   --------------------------------------------------------------------------------------------------------
   -- Core Clock Domain
   --------------------------------------------------------------------------------------------------------

   clk_i                   : in  std_logic;              -- 100 MHz clock

   -- Share clock and reset with the framework
   main_clk_o              : out std_logic;              -- CORE's 28.375 MHz clock
   main_rst_o              : out std_logic;              -- CORE's reset, synchronized

   -- M2M's reset manager provides 2 signals:
   --    m2m:   Reset the whole machine: Core and Framework
   --    core:  Only reset the core
   main_reset_m2m_i        : in  std_logic;
   main_reset_core_i       : in  std_logic;

   main_pause_core_i       : in  std_logic;

   -- On-Screen-Menu selections
   main_osm_control_i      : in  std_logic_vector(255 downto 0);

   -- QNICE general purpose register converted to main clock domain
   main_qnice_gp_reg_i     : in  std_logic_vector(255 downto 0);

   -- Audio output (Signed PCM)
   main_audio_left_o       : out signed(15 downto 0);
   main_audio_right_o      : out signed(15 downto 0);

   -- M2M Keyboard interface (incl. power led and drive led)
   main_kb_key_num_i       : in  integer range 0 to 79;  -- cycles through all MEGA65 keys
   main_kb_key_pressed_n_i : in  std_logic;              -- low active: debounced feedback: is kb_key_num_i pressed right now?
   main_kb_key_raw_n_i     : in  std_logic;              -- the same, also while the OSM is open (M2M osm-hotkey)
   main_power_led_o        : out std_logic;
   main_power_led_col_o    : out std_logic_vector(23 downto 0);
   main_drive_led_o        : out std_logic;
   main_drive_led_col_o    : out std_logic_vector(23 downto 0);

   -- OSM-open key selection (issue #8): the core decodes the "OSM: %s" radio and
   -- tells the framework's m2m_keyb which key(s) drive the menu-open bit
   -- (qnice_keys bit 7). Threaded core->framework->m2m_keyb, exactly like video_fl_o.
   osm_key_a_o             : out integer range 0 to 79;
   osm_key_b_o             : out integer range 0 to 79;
   osm_combo_o             : out std_logic;
   -- Megamiga (M2M-UPSTREAM osm-hotkey): '1' = the menu key must not open the menu now
   -- (CTRL+MEGA are held: CTRL+MEGA+HELP is the cartridge's freeze button)
   osm_block_o             : out std_logic;

   -- Joysticks and paddles input
   main_joy_1_up_n_i       : in  std_logic;
   main_joy_1_down_n_i     : in  std_logic;
   main_joy_1_left_n_i     : in  std_logic;
   main_joy_1_right_n_i    : in  std_logic;
   main_joy_1_fire_n_i     : in  std_logic;
   main_joy_1_up_n_o       : out std_logic;
   main_joy_1_down_n_o     : out std_logic;
   main_joy_1_left_n_o     : out std_logic;
   main_joy_1_right_n_o    : out std_logic;
   main_joy_1_fire_n_o     : out std_logic;
   main_joy_2_up_n_i       : in  std_logic;
   main_joy_2_down_n_i     : in  std_logic;
   main_joy_2_left_n_i     : in  std_logic;
   main_joy_2_right_n_i    : in  std_logic;
   main_joy_2_fire_n_i     : in  std_logic;
   main_joy_2_up_n_o       : out std_logic;
   main_joy_2_down_n_o     : out std_logic;
   main_joy_2_left_n_o     : out std_logic;
   main_joy_2_right_n_o    : out std_logic;
   main_joy_2_fire_n_o     : out std_logic;

   main_pot1_x_i           : in  std_logic_vector(7 downto 0);
   main_pot1_y_i           : in  std_logic_vector(7 downto 0);
   main_pot2_x_i           : in  std_logic_vector(7 downto 0);
   main_pot2_y_i           : in  std_logic_vector(7 downto 0);
   main_rtc_i              : in  std_logic_vector(64 downto 0);

   -- CBM-488/IEC serial port
   iec_reset_n_o           : out std_logic;
   iec_atn_n_o             : out std_logic;
   iec_clk_en_o            : out std_logic;
   iec_clk_n_i             : in  std_logic;
   iec_clk_n_o             : out std_logic;
   iec_data_en_o           : out std_logic;
   iec_data_n_i            : in  std_logic;
   iec_data_n_o            : out std_logic;
   iec_srq_en_o            : out std_logic;
   iec_srq_n_i             : in  std_logic;
   iec_srq_n_o             : out std_logic;

   -- MEGA65 internal floppy drive (Hardware Floppy feature): the 34-pin
   -- connector, threaded as plain wires from the board tops (M2M-UPSTREAM
   -- floppy-pins; the C64MEGA65 issue-#90 pattern). All active low. Drive B
   -- (f_motorb/f_selectb) stays tied '1' at the top level; the WRITE pins
   -- f_wdata/f_wgate are driven by physical_fdd_writer since WIP-V2-A9.
   f_wdata_o               : out std_logic;
   f_wgate_o               : out std_logic;
   f_motora_o              : out std_logic;
   f_selecta_o             : out std_logic;
   f_side1_o               : out std_logic;
   f_stepdir_o             : out std_logic;
   f_step_o                : out std_logic;
   f_density_o             : out std_logic;
   f_index_i               : in  std_logic;
   f_track0_i              : in  std_logic;
   f_writeprotect_i        : in  std_logic;
   f_rdata_i               : in  std_logic;
   f_diskchanged_i         : in  std_logic;

   -- SDRAM (R4/R5/R6 only: IS42S16320F, 32M x 16): the 8 MB Zorro II Fast RAM,
   -- threaded as plain wires from the board tops (M2M-UPSTREAM sdram-pins, the
   -- floppy-pins pattern). The R3 top has no SDRAM and leaves these unconnected;
   -- the R3 build then also ignores the Fast RAM menu bit (see C_HAS_SDRAM).
   sdram_clk_o             : out   std_logic;
   sdram_cke_o             : out   std_logic;
   sdram_ras_n_o           : out   std_logic;
   sdram_cas_n_o           : out   std_logic;
   sdram_we_n_o            : out   std_logic;
   sdram_cs_n_o            : out   std_logic;
   sdram_ba_o              : out   std_logic_vector(1 downto 0);
   sdram_a_o               : out   std_logic_vector(12 downto 0);
   sdram_dqml_o            : out   std_logic;
   sdram_dqmh_o            : out   std_logic;
   sdram_dq_io             : inout std_logic_vector(15 downto 0);

   -- PMOD headers (R4/R5/R6 only): the Amiga serial port on PMOD1, threaded as
   -- plain wires from the board tops (M2M-UPSTREAM pmod-pins, the floppy-pins
   -- pattern). All pins stay high-Z and both headers unpowered unless the
   -- "Serial port on PMOD" menu item is on. The R3 top leaves these unconnected.
   p1lo_io                 : inout std_logic_vector(3 downto 0);
   p1hi_io                 : inout std_logic_vector(3 downto 0);
   p2lo_io                 : inout std_logic_vector(3 downto 0);
   p2hi_io                 : inout std_logic_vector(3 downto 0);
   pmod1_en_o              : out   std_logic;
   pmod2_en_o              : out   std_logic;

   -- Ethernet PHY KSZ8081 (R4/R5/R6 only): the network card (eth_card.vhd), threaded as plain
   -- wires from the board tops (M2M-UPSTREAM eth-pins, the floppy-pins pattern). The R3 top
   -- leaves these unconnected.
   eth_clock_o             : out   std_logic;
   eth_led2_o              : out   std_logic;
   eth_mdc_o               : out   std_logic;
   eth_mdio_io             : inout std_logic;
   eth_reset_o             : out   std_logic;
   eth_rxd_i               : in    std_logic_vector(1 downto 0) := "00";
   eth_rxdv_i              : in    std_logic := '0';
   eth_rxer_i              : in    std_logic := '0';
   eth_txd_o               : out   std_logic_vector(1 downto 0);
   eth_txen_o              : out   std_logic;

   -- The engine port of the SD host controller (M2M-UPSTREAM sd-host, sdhost_pkg; QNICE
   -- clock domain): the IDE board's sector engine streams HDF sectors through it
   sd_eng_i                : in    std_logic_vector(63 downto 0) := (others => '0');
   sd_eng_o                : out   std_logic_vector(75 downto 0);

   -- C64 Expansion Port (aka Cartridge Port)
   cart_en_o               : out std_logic;  -- Enable port, active high
   cart_phi2_o             : out std_logic;
   cart_dotclock_o         : out std_logic;
   cart_dma_i              : in  std_logic;
   cart_reset_oe_o         : out std_logic;
   cart_reset_i            : in  std_logic;
   cart_reset_o            : out std_logic;
   cart_game_oe_o          : out std_logic;
   cart_game_i             : in  std_logic;
   cart_game_o             : out std_logic;
   cart_exrom_oe_o         : out std_logic;
   cart_exrom_i            : in  std_logic;
   cart_exrom_o            : out std_logic;
   cart_nmi_oe_o           : out std_logic;
   cart_nmi_i              : in  std_logic;
   cart_nmi_o              : out std_logic;
   cart_irq_oe_o           : out std_logic;
   cart_irq_i              : in  std_logic;
   cart_irq_o              : out std_logic;
   cart_roml_oe_o          : out std_logic;
   cart_roml_i             : in  std_logic;
   cart_roml_o             : out std_logic;
   cart_romh_oe_o          : out std_logic;
   cart_romh_i             : in  std_logic;
   cart_romh_o             : out std_logic;
   cart_ctrl_oe_o          : out std_logic; -- 0 : tristate (i.e. input), 1 : output
   cart_ba_i               : in  std_logic;
   cart_rw_i               : in  std_logic;
   cart_io1_i              : in  std_logic;
   cart_io2_i              : in  std_logic;
   cart_ba_o               : out std_logic;
   cart_rw_o               : out std_logic;
   cart_io1_o              : out std_logic;
   cart_io2_o              : out std_logic;
   cart_addr_oe_o          : out std_logic; -- 0 : tristate (i.e. input), 1 : output
   cart_a_i                : in  unsigned(15 downto 0);
   cart_a_o                : out unsigned(15 downto 0);
   cart_data_oe_o          : out std_logic; -- 0 : tristate (i.e. input), 1 : output
   cart_d_i                : in  unsigned( 7 downto 0);
   cart_d_o                : out unsigned( 7 downto 0)
);
end entity MEGA65_Core;


architecture synthesis of MEGA65_Core is

---------------------------------------------------------------------------------------------
-- Clocks and reset (clk.vhd)
---------------------------------------------------------------------------------------------

signal main_clk               : std_logic;               -- 28.375 MHz, the Macintosh bus
signal main_clk4x             : std_logic;               -- 113.5 MHz, the SDRAM controller
signal main_clkcpu            : std_logic;               -- 45.4 MHz (clk.vhd CLKOUT2), the AP68040
signal main_rst               : std_logic;

---------------------------------------------------------------------------------------------
-- On-screen menu: bit = line number in config.vhd OPTM_ITEMS (make_rom.sh exports these)
---------------------------------------------------------------------------------------------

constant C_MENU_HDMI_720_60   : natural := 8;
constant C_MENU_HDMI_720_50   : natural := 9;
constant C_MENU_HDMI_640_60   : natural := 10;
constant C_MENU_HDMI_800_60   : natural := 11;
constant C_MENU_HDMI_1024_60  : natural := 12;
constant C_MENU_HDMI_DVI      : natural := 14;
constant C_MENU_RTG_NATIVE    : natural := 15;
constant C_MENU_MON_VGA       : natural := 20;   -- (21 is the "800x600: Mac Options" text line)
constant C_MENU_MON_16IN      : natural := 22;
constant C_MENU_MON_19IN      : natural := 23;
constant C_MENU_MON_21IN      : natural := 24;
constant C_MENU_MON_12IN      : natural := 25;
constant C_MENU_MON_HIRES     : natural := 26;
constant C_MENU_ETHERNET      : natural := 30;   -- M5 sonic: the PHY on/off (a static level into mac_eth)
constant C_MENU_MOUSE_15X     : natural := 34;   -- 2026-12-25 (from z486): the mouse's speed, every count times 1.5 (33: 1x, the default)
constant C_MENU_MOUSE_2X      : natural := 35;   -- ... times 2
constant C_MENU_MOUSE_3X      : natural := 36;   -- ... times 3
constant C_MENU_MOUSE_SMOOTH  : natural := 38;   -- 2026-12-25: a 1351 mouse's readings spread out (mac_mouse.vhd smooth_i)

---------------------------------------------------------------------------------------------
-- Core clock domain
---------------------------------------------------------------------------------------------

signal main_c7m               : std_logic;

-- 16-bit memory port of the Macintosh bus (SDRAM or the RTG board memory)
signal main_fram_sel          : std_logic;
signal main_fram_rtg          : std_logic;
signal main_fram_addr         : std_logic_vector(25 downto 1);
signal main_fram_state        : std_logic_vector(1 downto 0);
signal main_fram_we           : std_logic;
signal main_fram_uds_n        : std_logic;
signal main_fram_lds_n        : std_logic;
signal main_fram_wrdata       : std_logic_vector(15 downto 0);
signal main_fram_rddata       : std_logic_vector(15 downto 0);
signal main_fram_ready        : std_logic;
signal main_vexp_depth        : std_logic_vector(1 downto 0);
signal main_vexp_base         : std_logic_vector(21 downto 0);
signal main_vexp_lines        : std_logic_vector(11 downto 0);
signal main_vexp_stride       : std_logic_vector(13 downto 0);
signal main_vexp_size         : std_logic_vector(21 downto 0);
signal main_vexp_pitch        : std_logic_vector(13 downto 0);
signal vx_sel, vx_we, vx_lds_n, vx_uds_n, vx_ready : std_logic;
signal vx_addr                : std_logic_vector(21 downto 1);
signal vx_wrdata, vx_rddata   : std_logic_vector(15 downto 0);
signal main_sdram_fram_sel    : std_logic;
signal main_sdram_rddata      : std_logic_vector(15 downto 0);
signal main_sdram_ready       : std_logic;
signal main_vram_rddata       : std_logic_vector(15 downto 0);
signal main_vram_ready        : std_logic;
signal main_vram_rst          : std_logic;

-- the island's fp port
signal main_fp_req            : std_logic;
signal main_fp_we             : std_logic;
signal main_fp_walk           : std_logic;                 -- the counters (mac_trace)
signal main_l2_hits           : std_logic_vector(31 downto 0);
signal main_fp_line           : std_logic;
signal main_fp_addr           : std_logic_vector(25 downto 2);
signal main_fp_be             : std_logic_vector(3 downto 0);
signal main_fp_wdata          : std_logic_vector(31 downto 0);
signal main_fp_wline          : std_logic_vector(95 downto 0);   -- (lat3) a line write's longwords 1..3
signal main_fp_rdata          : std_logic_vector(127 downto 0);
signal main_fp_ack            : std_logic;
-- M5 (2026-10-27): the VRAM through the fast port (mac_vramfp.vhd): the island's VRAM toggle
signal main_fpv_req           : std_logic;
signal main_fpv_ack           : std_logic;
signal main_fpv_rdata         : std_logic_vector(31 downto 0);
signal main_fpv_rline         : std_logic_vector(127 downto 0);   -- a VRAM line fill's answer (vramwt)
signal main_fpv_wr            : std_logic;                        -- a fire-and-forget VRAM write (vramff)
signal main_fpv_wfull         : std_logic;
signal vfp_sel, vfp_we, vfp_lds_n, vfp_uds_n, vfp_wr : std_logic;
signal vfp_addr               : std_logic_vector(21 downto 1);
signal vfp_wrdata, vfp_rddata : std_logic_vector(15 downto 0);
signal vfp_ready, vfp_strm, vfp_ready_c : std_logic;
-- blit-drain (2026-12-08): the CPU's VRAM writes still on the core side (vramfp's queue and stream, the
-- expander, rtg_vram's pending write) - the blitter's start waits until none is left (the old quiet
-- condition saw only the FIFO's output and the combiner: a cursor restore of 64 longwords was still
-- queued when a marquee's XOR read the bytes under it - the Finder's leftover frame pieces)
signal vfp_wr_idle, vx_idle, vram_wr_idle : std_logic;
signal main_vram_wr_idle           : std_logic := '0';     -- registered on the core clock
signal hr_core_idle_m, hr_core_idle_s : std_logic := '0';  -- ... two flops into the HyperRAM clock
attribute ASYNC_REG : string;
attribute ASYNC_REG of hr_core_idle_m, hr_core_idle_s : signal is "TRUE";
signal vfp_acc_wr, vfp_acc_rd : std_logic;              -- the VRAM fast-port requests taken (the trace's counters)
signal vlf_req, vlf_valid, vlf_done : std_logic;         -- the read cache's line fetch (mac_vramfp -> rtg_vram)
signal vlf_half, vlf_a4, vlf_take : std_logic;           -- ... a half fetch, the take handshake (prefetch, 2026-12-08)
signal vlf_addr               : std_logic_vector(21 downto 5);
signal vlf_data               : std_logic_vector(15 downto 0);
signal vx_strm, vx_ready_c    : std_logic;

-- IDE DMA into the SDRAM
signal ide_dm_req             : std_logic;
signal ide_dm_we              : std_logic;
signal ide_dm_line            : std_logic;
signal ide_dm_addr            : std_logic_vector(25 downto 2);
signal ide_dm_be              : std_logic_vector(3 downto 0);
signal ide_dm_wdata           : std_logic_vector(31 downto 0);
signal ide_dm_ack             : std_logic;
-- M5 (2026-10-28): the SONIC's DMA (the dm port, which the IDE board never used) and the PHY side
signal sn_dm_req, sn_dm_we, sn_dm_ack : std_logic;
signal sn_dm_line             : std_logic;               -- (ram-copy)
signal main_dm_rdata          : std_logic_vector(127 downto 0);
signal rl_data                : std_logic_vector(127 downto 0);
signal rl_req, rl_ack         : std_logic;
signal sn_dm_addr             : std_logic_vector(25 downto 2);
signal sn_dm_be               : std_logic_vector(3 downto 0);
signal sn_dm_wdata            : std_logic_vector(31 downto 0);
signal eth_clk50, eth_rst50   : std_logic;
signal eth_rx_start, eth_rx_valid, eth_rx_end, eth_rx_ok : std_logic;
signal eth_rx_byte            : std_logic_vector(7 downto 0);
signal eth_tx_start, eth_tx_busy : std_logic;
signal eth_tx_len, eth_tx_addr : unsigned(10 downto 0);
signal eth_tx_data            : std_logic_vector(7 downto 0);
signal eth_mac                : std_logic_vector(47 downto 0);
signal eth_mdio_out, eth_mdio_oe, eth_phy_rst_n : std_logic;
signal eth_dbg                : std_logic_vector(47 downto 0);
signal eth_dbg2               : std_logic_vector(79 downto 0);   -- sonic-dmalat
signal eth_dma                : std_logic_vector(69 downto 0);   -- sonic-dmatrace
signal eth_link               : std_logic_vector(2 downto 0);

-- IDE board on the Macintosh bus
signal main_ide_sel           : std_logic;
signal main_ide_rw            : std_logic;
signal main_ide_addr          : std_logic_vector(18 downto 1);
signal main_ide_uds_n         : std_logic;
signal main_ide_lds_n         : std_logic;
signal main_ide_wrdata        : std_logic_vector(15 downto 0);
signal main_ide_rddata        : std_logic_vector(15 downto 0);
signal main_ide_ready         : std_logic;
signal main_ide_rst           : std_logic;
signal main_mac_rst           : std_logic;         -- drive-rst (main.vhd): the machine's reset alone
-- 2026-12-11: the hardware ROM loader (mac_romload.vhd) owns the IDE board's core-side bus while
-- it runs (the Macintosh is held in reset then; the board's reset, which follows the Macintosh's,
-- is masked meanwhile); its request from the ROM device's window 0xFFFD, its state back
signal main_rld_busy          : std_logic;
signal main_rld_ok            : std_logic;
signal main_rld_failed        : std_logic;
signal main_rld_count         : std_logic_vector(15 downto 0);
signal main_rld_sel           : std_logic;
signal main_rld_rw            : std_logic;
signal main_rld_addr          : std_logic_vector(18 downto 1);
signal main_rld_wrdata        : std_logic_vector(15 downto 0);
signal main_ideb_sel          : std_logic;                       -- the board's bus: the loader's or main's
signal main_ideb_rw           : std_logic;
signal main_ideb_addr         : std_logic_vector(18 downto 1);
signal main_ideb_uds_n        : std_logic;
signal main_ideb_lds_n        : std_logic;
signal main_ideb_wrdata       : std_logic_vector(15 downto 0);
signal main_ideb_rst          : std_logic;
signal main_ide_ready_m       : std_logic;
signal main_rld_ld_we         : std_logic;
signal main_rld_ld_addr       : std_logic_vector(18 downto 0);
signal main_rld_ld_data       : std_logic_vector(15 downto 0);
signal main_rld_ld_rdy        : std_logic;
signal qnice_rld_go           : std_logic := '0';
signal qnice_rld_sectors      : std_logic_vector(15 downto 0) := (others => '0');
signal qnice_rld_state        : std_logic_vector(18 downto 0);  -- busy, ok, failed, count
signal qnice_rld_data         : std_logic_vector(15 downto 0);
-- 2026-12-11: the remote control (QNICE device C_DEV_MAC_RC, the serial monitor's k/c/b commands,
-- CORE/tools/macmon.py; after MegaPPC's / z486's): key events into a register of keys held from
-- outside, which is OR-ed over the MEGA65 keyboard's matrix scan (mac_keyboard sees the key as
-- pressed), and mouse motion / the button into mac_mouse's ext port; two FIFOs cross the clocks
signal qnice_rck_push         : std_logic := '0';
signal qnice_rck_we_d         : std_logic := '0';
signal qnice_rck_din          : std_logic_vector(8 downto 0) := (others => '0');   -- down & key
signal qnice_rck_count        : std_logic_vector(4 downto 0);
signal main_rck_empty         : std_logic;
signal main_rck_take          : std_logic;
signal main_rck_dout          : std_logic_vector(8 downto 0);
signal main_vkeys             : std_logic_vector(79 downto 0) := (others => '0');
signal main_kb_pressed_n_m    : std_logic;
signal qnice_rcm_push         : std_logic := '0';
signal qnice_rcm_we_d         : std_logic := '0';
signal qnice_rcm_din          : std_logic_vector(16 downto 0) := (others => '0');
signal qnice_rcm_btn          : std_logic := '0';
signal qnice_rcm_count        : std_logic_vector(4 downto 0);
signal main_rcm_empty         : std_logic;
signal main_rcm_take          : std_logic;
signal main_rcm_dout          : std_logic_vector(16 downto 0);
signal main_mouse_ext_stb     : std_logic := '0';
signal main_mouse_ext_dx      : std_logic_vector(7 downto 0) := x"00";
signal main_mouse_ext_dy      : std_logic_vector(7 downto 0) := x"00";
signal main_mouse_ext_btn     : std_logic := '0';
signal main_mouse_speed       : std_logic_vector(1 downto 0);   -- the help menu's Mouse speed (mac_mouse.vhd speed_i)
signal qnice_rc_data          : std_logic_vector(15 downto 0);
signal main_ide_irq           : std_logic;
signal main_ide_activity      : std_logic;
-- M5: the shared memory of the SD card folder (share_buf.vhd) on the Macintosh bus
signal main_shr_sel           : std_logic;
signal main_shr_rw            : std_logic;
signal main_shr_addr          : std_logic_vector(12 downto 1);
signal main_shr_uds_n         : std_logic;
signal main_shr_lds_n         : std_logic;
signal main_shr_wrdata        : std_logic_vector(15 downto 0);
signal main_shr_rddata        : std_logic_vector(15 downto 0);
signal main_shr_ready         : std_logic;
signal qnice_shr_ce           : std_logic;
signal qnice_shr_data         : std_logic_vector(15 downto 0);
signal main_iderom_read       : std_logic;
signal main_iderom_valid      : std_logic := '0';
constant C_HD_LED_HOLD        : natural := CORE_CLK_SPEED / 20;      -- 50 ms: an access lights the LED this long
constant C_HD_LED_PERIOD      : natural := CORE_CLK_SPEED / 5;       -- 200 ms: the blink period under continuous activity
constant C_HD_LED_ON          : natural := CORE_CLK_SPEED * 3 / 20;  -- 150 ms of it lit (the blinker, 2026-12-24)
signal main_hd_led            : std_logic := '0';
signal main_hd_led_cnt        : unsigned(23 downto 0) := (others => '0');
signal main_hd_blink          : unsigned(23 downto 0) := (others => '0');

-- RTG registers (main.vhd) and the blitter
signal main_rtg_format        : std_logic_vector(5 downto 0);
signal main_blt_sel           : std_logic;
signal main_blt_wr            : std_logic;
signal main_blt_rs            : std_logic_vector(7 downto 1);
signal main_blt_din           : std_logic_vector(15 downto 0);
signal main_blt_dout          : std_logic_vector(15 downto 0);
signal main_blt_busy          : std_logic;
signal main_blt_hold          : std_logic;   -- (blit-sweep) busy held until the data cache dropped its VRAM lines

-- the access trace (mac_trace.vhd)
-- pdma-fifo trace (2026-12-16): a pseudo-DMA access of the SCSI chip ($50F10100-$50F101FF and the $50F5 mirror) gets the
-- ESP FIFO's count/2 and read pointer in place of the entry's millisecond byte (the guess hunt: the way in vs the way out)
signal main_cpu_pc            : std_logic_vector(31 downto 0);   -- clk_cpu domain
signal main_cpu_sr            : std_logic_vector(15 downto 0);   -- (irq-dbg) clk_cpu domain
signal main_cpu_irq           : std_logic_vector(15 downto 0);
signal main_cpu_ret           : std_logic;                       -- (ret-ring) clk_cpu domain
signal main_cpu_ret_pc        : std_logic_vector(31 downto 0);
signal main_cpu_perf          : std_logic_vector(15 downto 0);   -- (perf, 2026-12-27) clk_cpu domain
signal main_cpu_halted        : std_logic;                       -- clk_cpu domain
signal main_cpu_hlt           : std_logic_vector(15 downto 0);   -- (hlt-dbg, 2026-12-26) clk_cpu domain: why the core halted,
signal main_cpu_hlt_a         : std_logic_vector(31 downto 0);   -- the faulting address, the frame's SP
signal main_cpu_hlt_sp        : std_logic_vector(31 downto 0);
signal main_cpu_hlt_fa        : std_logic_vector(31 downto 0);   -- (hlt-dbg2) the exception in progress: address, SSW word
signal main_cpu_hlt_ss        : std_logic_vector(31 downto 0);
signal main_cpu_mmu           : std_logic_vector(159 downto 0);  -- (hlt-dbg2) URP & SRP & TC & DTT0 & DTT1
signal main_trace_stb         : std_logic;
signal main_trace_addr        : std_logic_vector(31 downto 0);
signal main_trace_data        : std_logic_vector(15 downto 0);
signal main_trace_aux         : std_logic_vector(7 downto 0);   -- pdma-fifo trace (2026-12-16): the ESP FIFO's count/2 & read pointer
signal main_trace_auxv        : std_logic;                      -- ... the traced access is a pseudo-DMA one ($50F10100 or its $50F50100 mirror: mac_io ignores bit 18)
signal main_trace_rd          : std_logic;
signal main_trace_uds_n       : std_logic;
signal main_trace_lds_n       : std_logic;
signal main_dbg               : std_logic_vector(15 downto 0);
signal main_mon               : std_logic_vector(2 downto 0);   -- M5: the monitor on the DAFB's sense lines (the menu)
signal main_cpu_berr          : std_logic;
signal main_cpu_resetout_n    : std_logic;
signal qnice_trace_ce         : std_logic;
signal qnice_trace_data       : std_logic_vector(15 downto 0);

-- M4: the PRAM and clock window (C_DEV_MAC_PRAM -> mac_pram_bridge.vhd -> main -> mac_rtc.vhd)
signal qnice_pram_ce          : std_logic;
signal qnice_pram_data        : std_logic_vector(15 downto 0);
signal main_pram_req          : std_logic;
signal main_pram_op           : std_logic_vector(1 downto 0);
signal main_pram_addr         : std_logic_vector(7 downto 0);
signal main_pram_wdata        : std_logic_vector(7 downto 0);
signal main_pram_secs_w       : std_logic_vector(31 downto 0);
signal main_pram_rdata        : std_logic_vector(7 downto 0);
signal main_pram_ack          : std_logic;
signal main_pram_secs         : std_logic_vector(31 downto 0);
signal main_pram_dirty        : std_logic;

-- M4: the SCSI targets' configuration (C_DEV_MAC_SCSI -> mac_scsi.vhd)
signal qnice_scsi_cfg         : std_logic_vector(315 downto 0) := (others => '0');
signal qnice_scsi_data        : std_logic_vector(15 downto 0);
signal main_scsi_cfg          : std_logic_vector(315 downto 0);
signal main_scsi_state        : std_logic_vector(11 downto 0);    -- the units: locked, medium, ejected
signal qnice_scsi_state       : std_logic_vector(11 downto 0);    -- (word 6 of the device)
-- M5: the boot picture's register (C_DEV_MAC_SPLASH -> main -> mac_dafb.vhd)
signal qnice_splash           : std_logic_vector(24 downto 0) := (others => '0');   -- on & width & height
signal qnice_splash_data      : std_logic_vector(15 downto 0);
signal main_splash            : std_logic_vector(24 downto 0);
signal main_splash_act        : std_logic;
signal qnice_splash_act       : std_logic;

-- CPU state
signal main_cpu_cacr          : std_logic_vector(31 downto 0);
signal main_cpu_overlay       : std_logic;
signal main_dbg_cpu_addr      : std_logic_vector(31 downto 0);
signal main_dbg_cpu_state     : std_logic_vector(1 downto 0);

-- ROM loader
signal main_rom_ldng          : std_logic;
signal main_rom_busy          : std_logic;
signal main_rom_hold          : std_logic;

-- RTG board memory: Avalon from rtg_vram (core clock) to the HyperRAM clock
signal main_vram_avm_write         : std_logic;
signal main_vram_avm_read          : std_logic;
signal main_vram_avm_address       : std_logic_vector(31 downto 0);
signal main_vram_avm_writedata     : std_logic_vector(15 downto 0);
signal main_vram_avm_byteenable    : std_logic_vector(1 downto 0);
signal main_vram_avm_burstcount    : std_logic_vector(7 downto 0);
signal main_vram_avm_readdata      : std_logic_vector(15 downto 0);
signal main_vram_avm_readdatavalid : std_logic;
signal main_vram_avm_waitrequest   : std_logic;

---------------------------------------------------------------------------------------------
-- HyperRAM clock domain
---------------------------------------------------------------------------------------------

signal hr_vram_avm_write           : std_logic;
signal hr_vram_avm_read            : std_logic;
signal hr_vram_avm_address         : std_logic_vector(31 downto 0);
signal hr_vram_avm_writedata       : std_logic_vector(15 downto 0);
signal hr_vram_avm_byteenable      : std_logic_vector(1 downto 0);
signal hr_vram_avm_burstcount      : std_logic_vector(7 downto 0);
signal hr_vram_avm_readdata        : std_logic_vector(15 downto 0);
signal hr_vram_avm_readdatavalid   : std_logic;
signal hr_vram_avm_waitrequest     : std_logic;

signal hr_wc_avm_write             : std_logic;
signal hr_wc_avm_read              : std_logic;
signal hr_wc_avm_address           : std_logic_vector(31 downto 0);
signal hr_wc_avm_writedata         : std_logic_vector(15 downto 0);
signal hr_wc_avm_byteenable        : std_logic_vector(1 downto 0);
signal hr_wc_avm_burstcount        : std_logic_vector(7 downto 0);
signal hr_wc_avm_readdata          : std_logic_vector(15 downto 0);
signal hr_wc_avm_readdatavalid     : std_logic;
signal hr_wc_avm_waitrequest       : std_logic;

signal hr_blt_avm_write            : std_logic;
signal hr_blt_avm_read             : std_logic;
signal hr_blt_avm_address          : std_logic_vector(31 downto 0);
signal hr_blt_avm_writedata        : std_logic_vector(15 downto 0);
signal hr_blt_avm_byteenable       : std_logic_vector(1 downto 0);
signal hr_blt_avm_burstcount       : std_logic_vector(7 downto 0);
signal hr_blt_avm_readdata         : std_logic_vector(15 downto 0);
signal hr_blt_avm_readdatavalid    : std_logic;
signal hr_blt_avm_waitrequest      : std_logic;

signal hr_wcomb_flush              : std_logic;
signal hr_wcomb_idle               : std_logic;
signal hr_vram_quiet               : std_logic;

---------------------------------------------------------------------------------------------
-- QNICE clock domain
---------------------------------------------------------------------------------------------

-- ROM loader device: byte stream into mac_sdram, the M2M CSR in window 0xFFFF
signal qnice_rom_ce           : std_logic;
signal qnice_rom_wait         : std_logic;
signal qnice_ramrd_ce         : std_logic;                 -- the SDRAM read window (ramrd, window 0xFFFE of the ROM device)
signal qnice_ramrd_data       : std_logic_vector(15 downto 0);
signal qnice_rom_dev_ce       : std_logic;
signal qnice_rom_csr          : std_logic;
signal qnice_rom_csr_data     : std_logic_vector(15 downto 0);
signal qnice_rom_csr_wait     : std_logic;
signal qnice_rom_req          : std_logic_vector(3 downto 0);
signal qnice_rom_resp         : std_logic_vector(3 downto 0);
signal qnice_rom_ldng         : std_logic;

-- IDE board firmware interface and its SD engine port
signal qnice_ide_ce           : std_logic;
signal qnice_ide_line         : std_logic_vector(1 downto 0);   -- 0 Disk:, 1 CD:, 2 Floppy: (the CSR STATUS per line)
signal qnice_ide_data         : std_logic_vector(15 downto 0);
signal qnice_ide_wait         : std_logic;
signal qnice_ide_c2q          : t_sd_c2q;
signal qnice_ide_q2c          : t_sd_q2c;

-- RTG native resolution (C_MENU_RTG_NATIVE): the HDMI mode that shows the RTG screenmode
-- 1:1, as a code (C_RTGV_*), found in the core clock domain from the RTG registers and
-- carried into the QNICE clock domain, where it must stay the same for C_RTGV_SETTLE
-- cycles before HDMI follows it (the driver writes width, height and enable one after
-- the other, and every HDMI mode change makes the display resync).
constant C_RTGV_NONE          : std_logic_vector(2 downto 0) := "000";  -- scaled (the menu's HDMI mode)
constant C_RTGV_640           : std_logic_vector(2 downto 0) := "001";  --  640x480 @ 60 Hz
constant C_RTGV_800           : std_logic_vector(2 downto 0) := "010";  --  800x600 @ 60 Hz
constant C_RTGV_1024          : std_logic_vector(2 downto 0) := "011";  -- 1024x768 @ 60 Hz
constant C_RTGV_720P          : std_logic_vector(2 downto 0) := "100";  -- 1280x720 @ 60 Hz
constant C_RTGV_1080P         : std_logic_vector(2 downto 0) := "101";  -- 1920x1080 @ 30 Hz
-- MegaMac 2026-10-25: the Mac's 832x624 and 1152x870 have no HDMI mode of their own; they
-- are shown 1:1 in the middle of 1024x768 / 1080p30 (M2M exception fb-1to1)
constant C_RTGV_832           : std_logic_vector(2 downto 0) := "110";  --  832x624  in 1024x768 @ 60 Hz
constant C_RTGV_1152          : std_logic_vector(2 downto 0) := "111";  -- 1152x870  in 1920x1080 @ 30 Hz
constant C_RTGV_SETTLE        : natural := 5_000_000;                   -- 100 ms at 50 MHz
signal main_rtgv              : std_logic_vector(2 downto 0) := C_RTGV_NONE;
signal qnice_rtgv_cdc         : std_logic_vector(2 downto 0);
signal qnice_rtgv_last        : std_logic_vector(2 downto 0) := C_RTGV_NONE;
signal qnice_rtgv_cnt         : natural range 0 to C_RTGV_SETTLE := 0;
signal qnice_rtgv             : std_logic_vector(2 downto 0) := C_RTGV_NONE;
signal qnice_rtg_native       : std_logic;
signal qnice_video_mode       : video_mode_type;        -- the HDMI mode (also sets the menu's character size)

begin

   ---------------------------------------------------------------------------------------------
   -- Ports the Macintosh does not use (the entity is Megamiga's, for the board tops)
   ---------------------------------------------------------------------------------------------

   cart_ctrl_oe_o       <= '0';
   cart_addr_oe_o       <= '0';
   cart_data_oe_o       <= '0';
   cart_en_o            <= '1';
   cart_reset_oe_o      <= '0';
   cart_game_oe_o       <= '0';
   cart_exrom_oe_o      <= '0';
   cart_nmi_oe_o        <= '0';
   cart_irq_oe_o        <= '0';
   cart_roml_oe_o       <= '0';
   cart_romh_oe_o       <= '0';
   cart_phi2_o          <= '0';
   cart_reset_o         <= '1';
   cart_dotclock_o      <= '0';
   cart_game_o          <= '1';
   cart_exrom_o         <= '1';
   cart_nmi_o           <= '1';
   cart_irq_o           <= '1';
   cart_roml_o          <= '0';
   cart_romh_o          <= '0';
   cart_ba_o            <= '0';
   cart_rw_o            <= '0';
   cart_io1_o           <= '0';
   cart_io2_o           <= '0';
   cart_a_o             <= (others => '0');
   cart_d_o             <= (others => '0');
   iec_reset_n_o        <= '1';
   iec_atn_n_o          <= '1';
   iec_clk_en_o         <= '0';
   iec_clk_n_o          <= '1';
   iec_data_en_o        <= '0';
   iec_data_n_o         <= '1';
   iec_srq_en_o         <= '0';
   iec_srq_n_o          <= '1';
   main_joy_1_up_n_o    <= '1';
   main_joy_1_down_n_o  <= '1';
   main_joy_1_left_n_o  <= '1';
   main_joy_1_right_n_o <= '1';
   main_joy_1_fire_n_o  <= '1';
   main_joy_2_up_n_o    <= '1';
   main_joy_2_down_n_o  <= '1';
   main_joy_2_left_n_o  <= '1';
   main_joy_2_right_n_o <= '1';
   main_joy_2_fire_n_o  <= '1';

   -- the MEGA65's floppy drive: deselected, motor off, no writes
   f_wdata_o            <= '1';
   f_wgate_o            <= '1';
   f_motora_o           <= '1';
   f_selecta_o          <= '1';
   f_side1_o            <= '1';
   f_stepdir_o          <= '1';
   f_step_o             <= '1';
   f_density_o          <= '1';

   -- PMOD headers unpowered and high-Z
   p1lo_io              <= (others => 'Z');
   p1hi_io              <= (others => 'Z');
   p2lo_io              <= (others => 'Z');
   p2hi_io              <= (others => 'Z');
   pmod1_en_o           <= '0';
   pmod2_en_o           <= '0';

   -- M5 (2026-10-28): the Ethernet PHY behind the SONIC (mac_eth.vhd: Megamiga's RMII MAC,
   -- its 50/200 MHz MMCM, the PHY management, the address from the DNA)
   i_eth : entity work.mac_eth
      port map (
         sys_clk_i     => clk_i,
         clk50_o       => eth_clk50,
         rst50_o       => eth_rst50,
         phy_rxd_i     => eth_rxd_i,
         phy_crsdv_i   => eth_rxdv_i,
         phy_txd_o     => eth_txd_o,
         phy_txen_o    => eth_txen_o,
         phy_mdc_o     => eth_mdc_o,
         phy_mdio_i    => eth_mdio_io,
         phy_mdio_o    => eth_mdio_out,
         phy_mdio_oe_o => eth_mdio_oe,
         phy_reset_n_o => eth_phy_rst_n,
         enable_i      => main_osm_control_i(C_MENU_ETHERNET),
         mac_o         => eth_mac,
         mac_valid_o   => open,
         link_o        => eth_link,
         rx_start_o    => eth_rx_start,
         rx_valid_o    => eth_rx_valid,
         rx_byte_o     => eth_rx_byte,
         rx_end_o      => eth_rx_end,
         rx_ok_o       => eth_rx_ok,
         tx_start_i    => eth_tx_start,
         tx_len_i      => eth_tx_len,
         tx_addr_o     => eth_tx_addr,
         tx_data_i     => eth_tx_data,
         tx_busy_o     => eth_tx_busy
      ); -- i_eth
   eth_clock_o          <= eth_clk50;
   eth_led2_o           <= '0';
   eth_mdio_io          <= eth_mdio_out when eth_mdio_oe = '1' else 'Z';
   eth_reset_o          <= eth_phy_rst_n;

   osm_block_o          <= '0';

   ---------------------------------------------------------------------------------------------
   -- Clocks, resets, LEDs, menu key
   ---------------------------------------------------------------------------------------------

   clk_gen : entity work.clk
      port map (
         sys_clk_i         => clk_i,           -- expects 100 MHz
         core_speed_i      => "00",
         main_clk_o        => main_clk,        -- 28.375 MHz
         main_clk4x_o      => main_clk4x,      -- 113.5 MHz for the SDRAM controller
         main_rst_o        => main_rst,        -- synchronized
         cpu_clk_o         => main_clkcpu      -- 45.4 MHz for the AP68040 (42.04 until 2026-12-25)
      ); -- clk_gen

   main_clk_o  <= main_clk;
   main_rst_o  <= main_rst;
   video_clk_o <= main_clk;
   video_rst_o <= main_rst;

   main_power_led_o     <= '1';
   main_power_led_col_o <= x"0000FF" when main_reset_m2m_i else x"00FF00";
   main_drive_led_o     <= main_hd_led;
   main_drive_led_col_o <= x"FF0000";

   -- the drive LED (the blinker, 2026-12-24): an access lights it for C_HD_LED_HOLD; while
   -- accesses keep coming it goes dark for 50 ms every 200 ms, so that a long transfer
   -- (A/UX's newfs, a 500 MB FTP get) blinks instead of standing solid like a hang
   p_hd_led : process (main_clk)
      variable v_recent : boolean;
   begin
      if rising_edge(main_clk) then
         if main_ide_activity = '1' then
            main_hd_led_cnt <= to_unsigned(C_HD_LED_HOLD, main_hd_led_cnt'length);
         elsif main_hd_led_cnt /= 0 then
            main_hd_led_cnt <= main_hd_led_cnt - 1;
         end if;
         v_recent := main_ide_activity = '1' or main_hd_led_cnt /= 0;
         if not v_recent or main_hd_blink = C_HD_LED_PERIOD - 1 then
            main_hd_blink <= (others => '0');
         else
            main_hd_blink <= main_hd_blink + 1;
         end if;
         if v_recent and main_hd_blink < C_HD_LED_ON then
            main_hd_led <= '1';
         else
            main_hd_led <= '0';
         end if;
      end if;
   end process p_hd_led;

   osm_key_a_o <= 67;                               -- Help opens the menu
   osm_key_b_o <= 67;
   osm_combo_o <= '0';

   ---------------------------------------------------------------------------------------------
   -- The Macintosh
   ---------------------------------------------------------------------------------------------

   i_main : entity work.main
      port map (
         clk_main_i           => main_clk,
         clk_cpu_i            => main_clkcpu,
         reset_soft_i         => main_reset_core_i,
         reset_hard_i         => main_reset_m2m_i,
         pause_i              => main_pause_core_i,
         rom_hold_i           => main_rom_hold,
         c7m_o                => main_c7m,
         fram_sel_o           => main_fram_sel,
         fram_rtg_o           => main_fram_rtg,
         fram_addr_o          => main_fram_addr,
         fram_state_o         => main_fram_state,
         fram_we_o            => main_fram_we,
         fram_uds_n_o         => main_fram_uds_n,
         fram_lds_n_o         => main_fram_lds_n,
         fram_data_o          => main_fram_wrdata,
         fram_data_i          => main_fram_rddata,
         fram_ready_i         => main_fram_ready,
         fp_req_o             => main_fp_req,
         fp_we_o              => main_fp_we,
         fp_walk_o            => main_fp_walk,
         l2_hits_o            => main_l2_hits,
         fp_line_o            => main_fp_line,
         fp_addr_o            => main_fp_addr,
         fp_be_o              => main_fp_be,
         fp_data_o            => main_fp_wdata,
         fp_wline_o           => main_fp_wline,
         fp_data_i            => main_fp_rdata,
         fp_ack_i             => main_fp_ack,
         fpv_req_o            => main_fpv_req,
         fpv_ack_i            => main_fpv_ack,
         fpv_rdata_i          => main_fpv_rdata,
         fpv_rline_i          => main_fpv_rline,
         fpv_wr_o             => main_fpv_wr,
         fpv_wfull_i          => main_fpv_wfull,
         dm_req_o             => sn_dm_req,
         dm_we_o              => sn_dm_we,
         dm_addr_o            => sn_dm_addr,
         dm_be_o              => sn_dm_be,
         dm_data_o            => sn_dm_wdata,
         dm_rdata_i           => main_dm_rdata,          -- (ram-copy) the DMA port's own line copy
         dm_ack_i             => sn_dm_ack,
         dm_line_o            => sn_dm_line,           -- (ram-copy) the reader's line reads
         rl_data_o            => rl_data,
         rl_req_o             => rl_req,
         rl_ack_i             => rl_ack,
         eth_clk50_i          => eth_clk50,
         eth_rst50_i          => eth_rst50,
         eth_rx_start_i       => eth_rx_start,
         eth_rx_valid_i       => eth_rx_valid,
         eth_rx_byte_i        => eth_rx_byte,
         eth_rx_end_i         => eth_rx_end,
         eth_rx_ok_i          => eth_rx_ok,
         eth_tx_start_o       => eth_tx_start,
         eth_tx_len_o         => eth_tx_len,
         eth_tx_addr_i        => eth_tx_addr,
         eth_tx_data_o        => eth_tx_data,
         eth_tx_busy_i        => eth_tx_busy,
         eth_mac_i            => eth_mac,
         eth_dbg_o            => eth_dbg,
         eth_dbg2_o           => eth_dbg2,
         eth_dma_o            => eth_dma,
         vram_fastwr_i        => vfp_wr,
         ide_sel_o            => main_ide_sel,
         ide_rw_o             => main_ide_rw,
         ide_addr_o           => main_ide_addr,
         ide_uds_n_o          => main_ide_uds_n,
         ide_lds_n_o          => main_ide_lds_n,
         ide_data_o           => main_ide_wrdata,
         ide_data_i           => main_ide_rddata,
         ide_ready_i          => main_ide_ready_m,
         ide_rst_o            => main_ide_rst,
         mac_rst_o            => main_mac_rst,
         ide_irq_i            => main_ide_irq,
         shr_sel_o            => main_shr_sel,
         shr_rw_o             => main_shr_rw,
         shr_addr_o           => main_shr_addr,
         shr_uds_n_o          => main_shr_uds_n,
         shr_lds_n_o          => main_shr_lds_n,
         shr_data_o           => main_shr_wrdata,
         shr_data_i           => main_shr_rddata,
         shr_ready_i          => main_shr_ready,
         scsi_cfg_i           => main_scsi_cfg,
         scsi_state_o         => main_scsi_state,
         rtg_ena_o            => fb_ena_o,
         rtg_hsize_o          => fb_hsize_o,
         rtg_vsize_o          => fb_vsize_o,
         rtg_format_o         => main_rtg_format,
         rtg_base_o           => fb_base_o,
         rtg_stride_o         => fb_stride_o,
         rtg_pal_a_o          => fb_pal_a_o,
         rtg_pal_dw_o         => fb_pal_dw_o,
         rtg_pal_wr_o         => fb_pal_wr_o,
         rtg_pal_dr_i         => fb_pal_dr_i,
         vexp_depth_o         => main_vexp_depth,
         vexp_base_o          => main_vexp_base,
         vexp_lines_o         => main_vexp_lines,
         vexp_stride_o        => main_vexp_stride,
         vexp_size_o          => main_vexp_size,
         vexp_pitch_o         => main_vexp_pitch,
         blt_sel_o            => main_blt_sel,
         blt_wr_o             => main_blt_wr,
         blt_rs_o             => main_blt_rs,
         blt_din_o            => main_blt_din,
         blt_dout_i           => main_blt_dout,
         blt_busy_i           => main_blt_busy,
         blt_hold_o           => main_blt_hold,
         trace_stb_o          => main_trace_stb,
         trace_addr_o         => main_trace_addr,
         trace_data_o         => main_trace_data,
         trace_rd_o           => main_trace_rd,
         trace_uds_n_o        => main_trace_uds_n,
         trace_aux_o          => main_trace_aux,
         trace_lds_n_o        => main_trace_lds_n,
         dbg_o                => main_dbg,
         mon_i                => main_mon,
         splash_i             => main_splash,
         splash_act_o         => main_splash_act,
         cpu_berr_o           => main_cpu_berr,
         cpu_resetout_n_o     => main_cpu_resetout_n,
         cpu_cacr_o           => main_cpu_cacr,
         cpu_overlay_o        => main_cpu_overlay,
         dbg_cpu_addr_o       => main_dbg_cpu_addr,
         dbg_cpu_state_o      => main_dbg_cpu_state,
         dbg_cpu_pc_o         => main_cpu_pc,
         dbg_cpu_sr_o         => main_cpu_sr,
         dbg_cpu_irq_o        => main_cpu_irq,
         dbg_cpu_ret_o        => main_cpu_ret,
         dbg_cpu_ret_pc_o     => main_cpu_ret_pc,
         dbg_cpu_perf_o       => main_cpu_perf,
         dbg_cpu_halted_o     => main_cpu_halted,
         dbg_cpu_hlt_o        => main_cpu_hlt,
         dbg_cpu_hlt_a_o      => main_cpu_hlt_a,
         dbg_cpu_hlt_sp_o     => main_cpu_hlt_sp,
         dbg_cpu_hlt_fa_o     => main_cpu_hlt_fa,   -- (hlt-dbg2)
         dbg_cpu_hlt_ss_o     => main_cpu_hlt_ss,
         dbg_cpu_mmu_o        => main_cpu_mmu,
         video_ce_o           => video_ce_o,
         video_ce_ovl_o       => video_ce_ovl_o,
         video_red_o          => video_red_o,
         video_green_o        => video_green_o,
         video_blue_o         => video_blue_o,
         video_vs_o           => video_vs_o,
         video_hs_o           => video_hs_o,
         video_hblank_o       => video_hblank_o,
         video_vblank_o       => video_vblank_o,
         video_fl_o           => video_fl_o,
         audio_left_o         => main_audio_left_o,
         audio_right_o        => main_audio_right_o,
         pram_req_i           => main_pram_req,
         pram_op_i            => main_pram_op,
         pram_addr_i          => main_pram_addr,
         pram_wdata_i         => main_pram_wdata,
         pram_secs_i          => main_pram_secs_w,
         pram_rdata_o         => main_pram_rdata,
         pram_ack_o           => main_pram_ack,
         pram_secs_o          => main_pram_secs,
         pram_dirty_o         => main_pram_dirty,
         kb_key_num_i         => main_kb_key_num_i,
         kb_key_pressed_n_i   => main_kb_pressed_n_m,         -- (the remote control's keys OR-ed in, 2026-12-11)
         joy_1_up_n_i         => main_joy_1_up_n_i,
         joy_1_down_n_i       => main_joy_1_down_n_i,
         joy_1_left_n_i       => main_joy_1_left_n_i,
         joy_1_right_n_i      => main_joy_1_right_n_i,
         joy_1_fire_n_i       => main_joy_1_fire_n_i,
         mouse_ext_stb_i      => main_mouse_ext_stb,
         mouse_ext_dx_i       => main_mouse_ext_dx,
         mouse_ext_dy_i       => main_mouse_ext_dy,
         mouse_ext_btn_i      => main_mouse_ext_btn,
         pot1_x_i             => main_pot1_x_i,
         pot1_y_i             => main_pot1_y_i,
         mouse_smooth_i       => main_osm_control_i(C_MENU_MOUSE_SMOOTH),
         mouse_speed_i        => main_mouse_speed,
         joy_2_up_n_i         => main_joy_2_up_n_i,
         joy_2_down_n_i       => main_joy_2_down_n_i,
         joy_2_left_n_i       => main_joy_2_left_n_i,
         joy_2_right_n_i      => main_joy_2_right_n_i,
         joy_2_fire_n_i       => main_joy_2_fire_n_i
      ); -- i_main

   fb_format_o  <= main_rtg_format;
   fb_pal_clk_o <= main_clk;

   ---------------------------------------------------------------------------------------------
   -- The CPU access trace: the last 1024 16-bit bus cycles and the counters, for the
   -- firmware's "Debug: CPU trace" page (C_DEV_MAC_TRACE)
   ---------------------------------------------------------------------------------------------

   main_trace_auxv <= '1' when (main_trace_addr and x"FFFBFF00") = x"50F10100" else '0';

   i_mac_trace : entity work.mac_trace
      port map (
         clk_i          => main_clk,
         rst_i          => main_reset_m2m_i,
         stb_i          => main_trace_stb,
         addr_i         => main_trace_addr,
         data_i         => main_trace_data,
         rd_i           => main_trace_rd,
         uds_n_i        => main_trace_uds_n,
         lds_n_i        => main_trace_lds_n,
         aux_i          => main_trace_aux,
         auxv_i         => main_trace_auxv,
         dbg_i          => main_dbg,
         fp_stb_i       => main_fp_req,
         fp_walk_i      => main_fp_walk,
         fp_line_i      => main_fp_line,
         l2_hits_i      => main_l2_hits,
         vw_i           => vfp_acc_wr,
         vr_i           => vfp_acc_rd,
         eth_i          => "0000000000000" & eth_link & eth_dbg,
         eth2_i         => eth_dbg2,
         dma_i          => eth_dma,
         fp_addr_i      => main_fp_addr,
         fp_we_i        => main_fp_we,
         fp_wdata_i     => main_fp_wdata,
         overlay_i      => main_cpu_overlay,
         resetout_n_i   => main_cpu_resetout_n,
         berr_i         => main_cpu_berr,
         cpu_clk_i      => main_clkcpu,
         pc_i           => main_cpu_pc,
         halted_i       => main_cpu_halted,
         sr_i           => main_cpu_sr,
         irq_i          => main_cpu_irq,
         ret_i          => main_cpu_ret,
         ret_pc_i       => main_cpu_ret_pc,
         perf_i         => main_cpu_perf,
         hlt_i          => main_cpu_hlt,
         hlt_a_i        => main_cpu_hlt_a,
         hlt_sp_i       => main_cpu_hlt_sp,
         hlt_fa_i       => main_cpu_hlt_fa,   -- (hlt-dbg2)
         hlt_ss_i       => main_cpu_hlt_ss,
         mmu_i          => main_cpu_mmu,
         qnice_clk_i    => qnice_clk_i,
         qnice_rst_i    => qnice_rst_i,
         qnice_addr_i   => qnice_dev_addr_i,
         qnice_data_i   => qnice_dev_data_i,
         qnice_ce_i     => qnice_trace_ce,
         qnice_we_i     => qnice_dev_we_i,
         qnice_data_o   => qnice_trace_data
      ); -- i_mac_trace

   -- M5: the monitor the Macintosh ROM senses on the DAFB (one resolution each; the ROM
   -- looks at its start, so a change takes effect at the Macintosh's next restart).
   -- 800x600 is the VGA sense ("000") with the ROM driver's second timing, chosen in the
   -- Mac's Monitors > Options and kept in PRAM (mac_dafb tells the two timings apart).
   -- the mouse's speed (z486's pc_mouse.vhd: 1x, 1.5x, 2x, 3x) from the Mouse submenu's radio
   main_mouse_speed <= "11" when main_osm_control_i(C_MENU_MOUSE_3X)  = '1' else
                       "10" when main_osm_control_i(C_MENU_MOUSE_2X)  = '1' else
                       "01" when main_osm_control_i(C_MENU_MOUSE_15X) = '1' else
                       "00";
   main_mon <= "001" when main_osm_control_i(C_MENU_MON_16IN)  = '1' else
               "010" when main_osm_control_i(C_MENU_MON_19IN)  = '1' else
               "011" when main_osm_control_i(C_MENU_MON_21IN)  = '1' else
               "100" when main_osm_control_i(C_MENU_MON_12IN)  = '1' else
               "101" when main_osm_control_i(C_MENU_MON_HIRES) = '1' else
               "000";

   ---------------------------------------------------------------------------------------------
   -- M4: the firmware's window into the Macintosh PRAM and clock (C_DEV_MAC_PRAM): the
   -- 256 bytes go to /megamac/pram.bin on the SD card and come back at start, the
   -- seconds are seeded from the MEGA65's clock (main_rtc_i)
   ---------------------------------------------------------------------------------------------

   i_mac_pram_bridge : entity work.mac_pram_bridge
      port map (
         clk_i          => main_clk,
         rst_i          => main_reset_m2m_i,
         rtc_i          => main_rtc_i,
         h_req_o        => main_pram_req,
         h_op_o         => main_pram_op,
         h_addr_o       => main_pram_addr,
         h_wdata_o      => main_pram_wdata,
         h_secs_o       => main_pram_secs_w,
         h_rdata_i      => main_pram_rdata,
         h_ack_i        => main_pram_ack,
         secs_i         => main_pram_secs,
         dirty_i        => main_pram_dirty,
         qnice_clk_i    => qnice_clk_i,
         qnice_rst_i    => qnice_rst_i,
         qnice_addr_i   => qnice_dev_addr_i,
         qnice_data_i   => qnice_dev_data_i,
         qnice_ce_i     => qnice_pram_ce,
         qnice_we_i     => qnice_dev_we_i,
         qnice_data_o   => qnice_pram_data
      ); -- i_mac_pram_bridge

   ---------------------------------------------------------------------------------------------
   -- M5: the shared memory of the SD card folder (share_buf.vhd, Megamiga's shared folder):
   -- the Mac application writes a request (MiSTer's file-system protocol), the firmware
   -- (SHARE_STEP, code bank BANK_SHARE) answers it from /megamac on the home card through
   -- device C_DEV_MAC_SHARE
   ---------------------------------------------------------------------------------------------

   i_share_buf : entity work.share_buf
      port map (
         clk_i          => main_clk,
         rst_i          => main_ide_rst,               -- the Macintosh's reset
         sel_i          => main_shr_sel,
         rw_i           => main_shr_rw,
         uds_n_i        => main_shr_uds_n,
         lds_n_i        => main_shr_lds_n,
         addr_i         => main_shr_addr,
         data_i         => main_shr_wrdata,
         data_o         => main_shr_rddata,
         ready_o        => main_shr_ready,
         qnice_clk_i    => qnice_clk_i,
         qnice_addr_i   => qnice_dev_addr_i,
         qnice_data_i   => qnice_dev_data_i,
         qnice_ce_i     => qnice_shr_ce,
         qnice_we_i     => qnice_dev_we_i,
         qnice_data_o   => qnice_shr_data
      ); -- i_share_buf

   ---------------------------------------------------------------------------------------------
   -- M4: the SCSI targets' configuration, QNICE device C_DEV_MAC_SCSI (window 0, word
   -- addresses): 0 unit 0 flags (bit 0 present, 1 CD-ROM, 2 write-protected), 1/2 unit 0
   -- sectors lo/hi (512-byte sectors of the image), 3..5 the same for unit 1, 7..9 the floppy
   -- target, 10..13 its two bases in unit 0 (2026-11-07). The firmware
   -- writes the sectors first and the flags last (the flags first when it removes a unit);
   -- the words cross into the core clock through cdc_stable. mac_io.vhd / mac_scsi.vhd.
   ---------------------------------------------------------------------------------------------

   p_scsi_cfg : process (qnice_clk_i)
   begin
      if falling_edge(qnice_clk_i) then
         if qnice_dev_ce_i = '1' and qnice_dev_we_i = '1' and qnice_dev_id_i = C_DEV_MAC_SCSI and
            qnice_dev_addr_i(27 downto 12) = x"0000" then
            case qnice_dev_addr_i(4 downto 0) is
               -- the exchange target (2026-12-23): $12 flags (bit 0 present), $13/$14 its sectors lo/hi
               -- (the virtual blocks + the files' sectors), $15/$16 the unit-0 LBA of its virtual block
               -- 0, $17 the virtual blocks, $18/$19 the unit-0 LBA of its first file sector
               when "10010" => qnice_scsi_cfg(203)            <= qnice_dev_data_i(0);
               when "10011" => qnice_scsi_cfg(219 downto 204) <= qnice_dev_data_i;
               when "10100" => qnice_scsi_cfg(235 downto 220) <= qnice_dev_data_i;
               when "10101" => qnice_scsi_cfg(251 downto 236) <= qnice_dev_data_i;
               when "10110" => qnice_scsi_cfg(267 downto 252) <= qnice_dev_data_i;
               when "10111" => qnice_scsi_cfg(283 downto 268) <= qnice_dev_data_i;
               when "11000" => qnice_scsi_cfg(299 downto 284) <= qnice_dev_data_i;
               when "11001" => qnice_scsi_cfg(315 downto 300) <= qnice_dev_data_i;
               when "00000" => qnice_scsi_cfg(34 downto 32) <= qnice_dev_data_i(2 downto 0);
               when "00001" => qnice_scsi_cfg(15 downto 0)  <= qnice_dev_data_i;
               when "00010" => qnice_scsi_cfg(31 downto 16) <= qnice_dev_data_i;
               when "00011" => qnice_scsi_cfg(69 downto 67) <= qnice_dev_data_i(2 downto 0);
               when "00100" => qnice_scsi_cfg(50 downto 35) <= qnice_dev_data_i;
               when "00101" => qnice_scsi_cfg(66 downto 51) <= qnice_dev_data_i;
               -- the floppy target (2026-11-07): 7 flags (bit 0 present, 2 write-protected), 8/9 its
               -- sectors lo/hi (128 virtual blocks + the image), 10/11 the unit-0 LBA of its virtual
               -- block 0 (beyond the engine: the firmware's ATA server), 12/13 that of its image
               when "00111" => qnice_scsi_cfg(104 downto 102) <= qnice_dev_data_i(2 downto 0);
               when "01000" => qnice_scsi_cfg(85 downto 70)   <= qnice_dev_data_i;
               when "01001" => qnice_scsi_cfg(101 downto 86)  <= qnice_dev_data_i;
               when "01010" => qnice_scsi_cfg(120 downto 105) <= qnice_dev_data_i;
               when "01011" => qnice_scsi_cfg(136 downto 121) <= qnice_dev_data_i;
               when "01100" => qnice_scsi_cfg(152 downto 137) <= qnice_dev_data_i;
               when "01101" => qnice_scsi_cfg(168 downto 153) <= qnice_dev_data_i;
               -- cue/bin (2026-12-04): $E the CD image's raw sectors (0 ISO, 1 MODE1/2352, 2 MODE2/2352,
               -- 3 MODE2/2336), $10/$11 the image's byte of block 0 lo/hi (mac_scsi u1_raw_i/u1_rbase_i)
               when "01110" => qnice_scsi_cfg(170 downto 169) <= qnice_dev_data_i(1 downto 0);
               when "10000" => qnice_scsi_cfg(186 downto 171) <= qnice_dev_data_i;
               when "10001" => qnice_scsi_cfg(202 downto 187) <= qnice_dev_data_i;
               when others => null;
            end case;
         end if;
         if qnice_rst_i = '1' then
            qnice_scsi_cfg <= (others => '0');
         end if;
      end if;
   end process p_scsi_cfg;

   p_scsi_rd : process (all)
   begin
      case qnice_dev_addr_i(4 downto 0) is
         when "00000" => qnice_scsi_data <= x"000" & '0' & qnice_scsi_cfg(34 downto 32);
         when "00001" => qnice_scsi_data <= qnice_scsi_cfg(15 downto 0);
         when "00010" => qnice_scsi_data <= qnice_scsi_cfg(31 downto 16);
         when "00011" => qnice_scsi_data <= x"000" & '0' & qnice_scsi_cfg(69 downto 67);
         when "00100" => qnice_scsi_data <= qnice_scsi_cfg(50 downto 35);
         when "00101" => qnice_scsi_data <= qnice_scsi_cfg(66 downto 51);
         when "00110" => qnice_scsi_data <= x"0" & qnice_scsi_state;   -- read only: 1..0 locked, 3..2 medium, 5..4 ejected
         when "00111" => qnice_scsi_data <= x"000" & '0' & qnice_scsi_cfg(104 downto 102);
         when "01000" => qnice_scsi_data <= qnice_scsi_cfg(85 downto 70);
         when "01001" => qnice_scsi_data <= qnice_scsi_cfg(101 downto 86);
         when "01010" => qnice_scsi_data <= qnice_scsi_cfg(120 downto 105);
         when "01011" => qnice_scsi_data <= qnice_scsi_cfg(136 downto 121);
         when "01100" => qnice_scsi_data <= qnice_scsi_cfg(152 downto 137);
         when "10010" => qnice_scsi_data <= x"000" & "000" & qnice_scsi_cfg(203);   -- the exchange target (2026-12-23)
         when "10011" => qnice_scsi_data <= qnice_scsi_cfg(219 downto 204);
         when "10100" => qnice_scsi_data <= qnice_scsi_cfg(235 downto 220);
         when "10101" => qnice_scsi_data <= qnice_scsi_cfg(251 downto 236);
         when "10110" => qnice_scsi_data <= qnice_scsi_cfg(267 downto 252);
         when "10111" => qnice_scsi_data <= qnice_scsi_cfg(283 downto 268);
         when "11000" => qnice_scsi_data <= qnice_scsi_cfg(299 downto 284);
         when "11001" => qnice_scsi_data <= qnice_scsi_cfg(315 downto 300);
         when "01101" => qnice_scsi_data <= qnice_scsi_cfg(168 downto 153);
         when "01110" => qnice_scsi_data <= x"000" & "00" & qnice_scsi_cfg(170 downto 169);
         when "10000" => qnice_scsi_data <= qnice_scsi_cfg(186 downto 171);
         when "10001" => qnice_scsi_data <= qnice_scsi_cfg(202 downto 187);
         when others  => qnice_scsi_data <= (others => '0');
      end case;
   end process p_scsi_rd;

   i_cdc_scsi_state : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => 12,
         G_REGISTER_SRC => true
      )
      port map (
         src_clk_i     => main_clk,
         src_data_i    => main_scsi_state,
         dst_clk_i     => qnice_clk_i,
         dst_data_o    => qnice_scsi_state
      ); -- i_cdc_scsi_state

   i_cdc_scsi_cfg : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => 316,
         G_REGISTER_SRC => false              -- qnice_scsi_cfg is a register
      )
      port map (
         src_clk_i     => qnice_clk_i,
         src_data_i    => qnice_scsi_cfg,
         dst_clk_i     => main_clk,
         dst_data_o    => main_scsi_cfg
      ); -- i_cdc_scsi_cfg

   ---------------------------------------------------------------------------------------------
   -- M5 (2026-10-26): the boot picture's register, QNICE device C_DEV_MAC_SPLASH (window 0,
   -- word addresses): word 0 bit 0 = show the picture the firmware loaded into the VRAM's
   -- start (256-byte header, 16-bit pixels: SPLASH_LOAD in m2m-rom.asm), word 1 its width,
   -- word 2 its height; word 0 bit 1 reads back whether it is on the screen (mac_dafb.vhd
   -- ends it with the CPU's first screen). The words cross into the core clock through
   -- cdc_stable; the HDMI mode follows the monitor meanwhile (p_rtgv).
   ---------------------------------------------------------------------------------------------

   p_splash : process (qnice_clk_i)
   begin
      if falling_edge(qnice_clk_i) then
         if qnice_dev_ce_i = '1' and qnice_dev_we_i = '1' and qnice_dev_id_i = C_DEV_MAC_SPLASH and
            qnice_dev_addr_i(27 downto 12) = x"0000" then
            case qnice_dev_addr_i(3 downto 0) is
               when x"0" => qnice_splash(24)           <= qnice_dev_data_i(0);
               when x"1" => qnice_splash(23 downto 12) <= qnice_dev_data_i(11 downto 0);
               when x"2" => qnice_splash(11 downto 0)  <= qnice_dev_data_i(11 downto 0);
               when others => null;
            end case;
         end if;
         if qnice_rst_i = '1' then
            qnice_splash <= (others => '0');
         end if;
      end if;
   end process p_splash;

   p_splash_rd : process (all)
   begin
      case qnice_dev_addr_i(3 downto 0) is
         when x"0"   => qnice_splash_data <= x"000" & "00" & qnice_splash_act & qnice_splash(24);
         when x"1"   => qnice_splash_data <= x"0" & qnice_splash(23 downto 12);
         when x"2"   => qnice_splash_data <= x"0" & qnice_splash(11 downto 0);
         when others => qnice_splash_data <= (others => '0');
      end case;
   end process p_splash_rd;

   i_cdc_splash : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => 25,
         G_REGISTER_SRC => false              -- qnice_splash is a register
      )
      port map (
         src_clk_i     => qnice_clk_i,
         src_data_i    => qnice_splash,
         dst_clk_i     => main_clk,
         dst_data_o    => main_splash
      ); -- i_cdc_splash

   i_cdc_splash_act : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => 1,
         G_REGISTER_SRC => true
      )
      port map (
         src_clk_i     => main_clk,
         src_data_i(0) => main_splash_act,
         dst_clk_i     => qnice_clk_i,
         dst_data_o(0) => qnice_splash_act
      ); -- i_cdc_splash_act

   ---------------------------------------------------------------------------------------------
   -- The memory: ROM + RAM in the board SDRAM (mac_sdram.vhd); the instance names
   -- i_mac_sdram / i_sdram_ctrl are what CORE.xdc and build_bitstream.tcl look for
   ---------------------------------------------------------------------------------------------

   main_sdram_fram_sel <= main_fram_sel and not main_fram_rtg;
   main_fram_rddata    <= main_vram_rddata when main_fram_rtg = '1' else main_sdram_rddata;
   main_fram_ready     <= main_vram_ready  when main_fram_rtg = '1' else main_sdram_ready;

   i_mac_sdram : entity work.mac_sdram
      port map (
         clk_i          => main_clk,
         clk4x_i        => main_clk4x,
         rst_i          => main_rst,
         c7m_i          => main_c7m,
         fram_sel_i     => main_sdram_fram_sel,
         fram_state_i   => main_fram_state,
         fram_addr_i    => main_fram_addr,
         fram_uds_n_i   => main_fram_uds_n,
         fram_lds_n_i   => main_fram_lds_n,
         fram_data_i    => main_fram_wrdata,
         fram_data_o    => main_sdram_rddata,
         fram_ready_o   => main_sdram_ready,
         cpu_reset_n_i  => not main_ide_rst,
         cpu_cacr_i     => main_cpu_cacr(3 downto 0),
         fp_req_i       => main_fp_req,
         fp_we_i        => main_fp_we,
         fp_line_i      => main_fp_line,
         fp_addr_i      => main_fp_addr,
         fp_be_i        => main_fp_be,
         fp_data_i      => main_fp_wdata,
         fp_wline_i     => main_fp_wline,
         fp_data_o      => main_fp_rdata,
         fp_ack_o       => main_fp_ack,
         dm_req_i       => sn_dm_req,                  -- M5: the SONIC's DMA (the IDE board's engine never used the port)
         dm_we_i        => sn_dm_we,
         dm_line_i      => sn_dm_line,                 -- (ram-copy) '1' for the RAM reader's lines
         dm_addr_i      => sn_dm_addr,
         dm_be_i        => sn_dm_be,
         dm_data_i      => sn_dm_wdata,
         dm_ack_o       => sn_dm_ack,
         dm_data_o      => main_dm_rdata,
         qnice_clk_i    => qnice_clk_i,
         qnice_rst_i    => qnice_rst_i,
         qnice_addr_i   => qnice_dev_addr_i,
         qnice_data_i   => qnice_dev_data_i,
         qnice_ce_i     => qnice_rom_ce,
         qnice_we_i     => qnice_dev_we_i,
         qnice_wait_o   => qnice_rom_wait,
         rom_busy_o     => main_rom_busy,
         ld_we_i        => main_rld_ld_we,
         ld_addr_i      => main_rld_ld_addr,
         ld_data_i      => main_rld_ld_data,
         ld_rdy_o       => main_rld_ld_rdy,
         qnice_rd_ce_i  => qnice_ramrd_ce,
         qnice_rd_data_o => qnice_ramrd_data,
         sdram_clk_o    => sdram_clk_o,
         sdram_cke_o    => sdram_cke_o,
         sdram_ras_n_o  => sdram_ras_n_o,
         sdram_cas_n_o  => sdram_cas_n_o,
         sdram_we_n_o   => sdram_we_n_o,
         sdram_cs_n_o   => sdram_cs_n_o,
         sdram_ba_o     => sdram_ba_o,
         sdram_a_o      => sdram_a_o,
         sdram_dqml_o   => sdram_dqml_o,
         sdram_dqmh_o   => sdram_dqmh_o,
         sdram_dq_io    => sdram_dq_io
      ); -- i_mac_sdram

   ---------------------------------------------------------------------------------------------
   -- The IDE board (RIPPLE register layout, at $50F20000 on the Macintosh bus) with its SD
   -- sector engine straight on the framework's engine port (no second client, so no arbiter).
   -- Its boot ROM window answers all ones at once (no lide.rom: the Macintosh driver writes
   -- the board first, which maps the registers in).
   ---------------------------------------------------------------------------------------------

   p_iderom : process (main_clk)
   begin
      if rising_edge(main_clk) then
         main_iderom_valid <= main_iderom_read;
      end if;
   end process p_iderom;

   i_ide_board : entity work.ide_board
      generic map (
         G_ROM_BASE              => (others => '0'),
         G_RIPPLE_MAP            => false            -- ripple-map (ide_board.vhd): mac_scsi is no RIPPLE driver
      )
      port map (
         clk_i                   => main_clk,
         rst_i                   => main_ideb_rst,
         sel_i                   => main_ideb_sel,
         rw_i                    => main_ideb_rw,
         uds_n_i                 => main_ideb_uds_n,
         lds_n_i                 => main_ideb_lds_n,
         gayle_i                 => '0',
         dbg_cpu_i               => main_dbg_cpu_addr & main_dbg_cpu_state & "0" & x"0000000" & "0",
         addr_i                  => main_ideb_addr,
         data_i                  => main_ideb_wrdata,
         data_o                  => main_ide_rddata,
         ready_o                 => main_ide_ready,
         board_ena_o             => open,
         activity_o              => main_ide_activity,
         irq_o                   => main_ide_irq,
         ids_rdy_i               => '0',
         ids_we_o                => open,
         ids_data_o              => open,
         ids_last_o              => open,
         ids_cons_i              => "00",
         fmap_z2_i               => '0',
         fmap_ar3_i              => '0',
         fmap_z3_i               => '0',
         fmap_z3base_i           => (others => '0'),
         fmap_z3b_i              => '0',
         fmap_z3bbase_i          => (others => '0'),
         dm_req_o                => ide_dm_req,
         dm_we_o                 => ide_dm_we,
         dm_line_o               => ide_dm_line,
         dm_addr_o               => ide_dm_addr,
         dm_be_o                 => ide_dm_be,
         dm_data_o               => ide_dm_wdata,
         dm_rdata_i              => main_fp_rdata,
         dm_ack_i                => ide_dm_req,              -- M5: the port went to the SONIC; the engine takes no transfer anyway
         rom_avm_read_o          => main_iderom_read,
         rom_avm_address_o       => open,
         rom_avm_waitrequest_i   => '0',
         rom_avm_readdata_i      => x"FFFF",
         rom_avm_readdatavalid_i => main_iderom_valid,
         qnice_clk_i             => qnice_clk_i,
         qnice_rst_i             => qnice_rst_i,
         qnice_addr_i            => qnice_dev_addr_i,
         qnice_data_i            => qnice_dev_data_i,
         qnice_ce_i              => qnice_ide_ce,
         qnice_we_i              => qnice_dev_we_i,
         qnice_data_o            => qnice_ide_data,
         qnice_wait_o            => qnice_ide_wait,
         qnice_line_i            => qnice_ide_line,
         sd_slot_o               => qnice_ide_c2q(C2Q_SLOT),
         sd_ready_i              => qnice_ide_q2c(Q2C_READY),
         sd_gnt_i                => '1',
         sd_start_o              => qnice_ide_c2q(C2Q_START),
         sd_write_o              => qnice_ide_c2q(C2Q_WRITE),
         sd_addr_o               => qnice_ide_c2q(C2Q_ADDR),
         sd_count_o              => qnice_ide_c2q(C2Q_COUNT),
         sd_limit_o              => qnice_ide_c2q(C2Q_LIMIT),
         sd_abort_o              => qnice_ide_c2q(C2Q_ABORT),
         sd_busy_i               => qnice_ide_q2c(Q2C_BUSY),
         sd_done_i               => qnice_ide_q2c(Q2C_DONE),
         sd_error_i              => qnice_ide_q2c(Q2C_ERROR),
         sd_blk_i                => qnice_ide_q2c(Q2C_BLK),
         sd_rd_we_i              => qnice_ide_q2c(Q2C_RDWE),
         sd_rd_blk_i             => qnice_ide_q2c(Q2C_RDBLK),
         sd_rd_idx_i             => qnice_ide_q2c(Q2C_RDIDX),
         sd_rd_data_i            => qnice_ide_q2c(Q2C_RDDATA),
         sd_wr_blk_i             => qnice_ide_q2c(Q2C_WRBLK),
         sd_wr_idx_i             => qnice_ide_q2c(Q2C_WRIDX),
         sd_wr_data_o            => qnice_ide_c2q(C2Q_WRDATA)
      ); -- i_ide_board

   qnice_ide_line <= "01" when qnice_dev_id_i = C_DEV_MAC_IDE1 else
                     "10" when qnice_dev_id_i = C_DEV_MAC_IDE2 else
                     "00";

   sd_eng_o      <= qnice_ide_c2q;
   qnice_ide_q2c <= sd_eng_i;

   ---------------------------------------------------------------------------------------------
   -- The RTG board memory: 4 MB in HyperRAM at byte $400000 (rtg_vram.vhd G_BASE_WORD),
   -- reached by the CPU through the 16-bit port with main_fram_rtg = '1'; its Avalon master
   -- crosses to the HyperRAM clock, the write combiner gathers bursts, the blitter shares the
   -- framework's hr_core_* port through an arbiter. ascal reads the same HyperRAM in
   -- framebuffer mode (fb_* above, from the RTG registers in main.vhd).
   ---------------------------------------------------------------------------------------------

   main_vram_rst <= main_reset_core_i or main_rst;

   -- M5 (2026-10-27): the VRAM through the island's fast port - the block serves the island's
   -- VRAM toggle (the data lines shared with mac_sdram's port) through the pixel expander; the
   -- CPU's 16-bit VRAM cycles share the expander's port
   i_vramfp : entity work.mac_vramfp
      port map (
         clk_i      => main_clk,
         rst_i      => main_vram_rst or main_ide_rst,   -- with the VRAM adapter AND the CPU (the island's toggles)
         fpv_req_i  => main_fpv_req,
         fp_we_i    => main_fp_we,
         fp_line_i  => main_fp_line,
         fp_addr_i  => main_fp_addr,
         fp_be_i    => main_fp_be,
         fp_wdata_i => main_fp_wdata,
         fpv_rdata_o => main_fpv_rdata,
         fpv_rline_o => main_fpv_rline,
         fpv_ack_o  => main_fpv_ack,
         fpv_wr_i   => main_fpv_wr,
         fpv_wfull_o => main_fpv_wfull,
         c_sel_i    => main_fram_sel and main_fram_rtg,
         c_we_i     => main_fram_we,
         c_addr_i   => main_fram_addr(21 downto 1),
         c_lds_n_i  => main_fram_lds_n,
         c_uds_n_i  => main_fram_uds_n,
         c_data_i   => main_fram_wrdata,
         c_data_o   => main_vram_rddata,
         c_ready_o  => main_vram_ready,
         v_sel_o    => vfp_sel,
         v_we_o     => vfp_we,
         v_addr_o   => vfp_addr,
         v_lds_n_o  => vfp_lds_n,
         v_uds_n_o  => vfp_uds_n,
         v_data_o   => vfp_wrdata,
         v_data_i   => vfp_rddata,
         v_ready_i  => vfp_ready,
         v_strm_o   => vfp_strm,
         v_ready_c_i => vfp_ready_c,
         wr_o       => vfp_wr,
         acc_wr_o   => vfp_acc_wr,
         wr_idle_o  => vfp_wr_idle,
         acc_rd_o   => vfp_acc_rd,
         inval_i    => main_blt_busy,
         lf_req_o   => vlf_req,
         lf_addr_o  => vlf_addr,
         lf_half_o  => vlf_half,
         lf_a4_o    => vlf_a4,
         lf_take_i  => vlf_take,
         lf_data_i  => vlf_data,
         lf_valid_i => vlf_valid,
         lf_done_i  => vlf_done
      ); -- i_vramfp

   -- MegaMac: the pixel expander between the CPU and the VRAM (the 1/2/4-bit screens)
   i_vexp : entity work.mac_vexp
      port map (
         clk_i     => main_clk,
         rst_i     => main_vram_rst,
         depth_i   => main_vexp_depth,
         base_i    => main_vexp_base,
         stride_i  => main_vexp_stride,
         size_i    => main_vexp_size,
         pitch_i   => main_vexp_pitch,
         c_sel_i   => vfp_sel,                      -- M5: through mac_vramfp (the CPU's port and the fast port)
         c_we_i    => vfp_we,
         c_addr_i  => vfp_addr,
         c_lds_n_i => vfp_lds_n,
         c_uds_n_i => vfp_uds_n,
         c_data_i  => vfp_wrdata,
         c_data_o  => vfp_rddata,
         c_ready_o => vfp_ready,
         c_strm_i  => vfp_strm,
         c_ready_c_o => vfp_ready_c,
         idle_o    => vx_idle,
         v_sel_o   => vx_sel,
         v_we_o    => vx_we,
         v_addr_o  => vx_addr,
         v_lds_n_o => vx_lds_n,
         v_uds_n_o => vx_uds_n,
         v_data_o  => vx_wrdata,
         v_data_i  => vx_rddata,
         v_ready_i => vx_ready,
         v_strm_o  => vx_strm,
         v_ready_c_i => vx_ready_c
      ); -- i_vexp

   i_rtg_vram : entity work.rtg_vram
      port map (
         clk_i                 => main_clk,
         rst_i                 => main_vram_rst,
         sel_i                 => vx_sel,
         we_i                  => vx_we,
         addr_i                => vx_addr,
         lds_n_i               => vx_lds_n,
         uds_n_i               => vx_uds_n,
         data_i                => vx_wrdata,
         data_o                => vx_rddata,
         ready_o               => vx_ready,
         inval_i               => main_blt_busy,
         strm_i                => vx_strm,
         ready_c_o             => vx_ready_c,
         lf_req_i              => vlf_req,
         lf_addr_i             => vlf_addr,
         lf_half_i             => vlf_half,
         lf_a4_i               => vlf_a4,
         lf_take_o             => vlf_take,
         lf_data_o             => vlf_data,
         lf_valid_o            => vlf_valid,
         lf_done_o             => vlf_done,
         avm_write_o           => main_vram_avm_write,
         avm_read_o            => main_vram_avm_read,
         wr_idle_o             => vram_wr_idle,
         avm_address_o         => main_vram_avm_address,
         avm_writedata_o       => main_vram_avm_writedata,
         avm_byteenable_o      => main_vram_avm_byteenable,
         avm_burstcount_o      => main_vram_avm_burstcount,
         avm_readdata_i        => main_vram_avm_readdata,
         avm_readdatavalid_i   => main_vram_avm_readdatavalid,
         avm_waitrequest_i     => main_vram_avm_waitrequest
      ); -- i_rtg_vram

   i_avm_fifo_vram : entity work.avm_fifo
      generic map (
         G_WR_DEPTH     => 16,
         G_RD_DEPTH     => 32,                          -- a 16-word read-ahead burst, with room
         G_FILL_SIZE    => 1,
         G_ADDRESS_SIZE => 32,
         G_DATA_SIZE    => 16
      )
      port map (
         s_clk_i               => main_clk,
         s_rst_i               => main_vram_rst,
         s_avm_waitrequest_o   => main_vram_avm_waitrequest,
         s_avm_write_i         => main_vram_avm_write,
         s_avm_read_i          => main_vram_avm_read,
         s_avm_address_i       => main_vram_avm_address,
         s_avm_writedata_i     => main_vram_avm_writedata,
         s_avm_byteenable_i    => main_vram_avm_byteenable,
         s_avm_burstcount_i    => main_vram_avm_burstcount,
         s_avm_readdata_o      => main_vram_avm_readdata,
         s_avm_readdatavalid_o => main_vram_avm_readdatavalid,
         m_clk_i               => hr_clk_i,
         m_rst_i               => hr_rst_i,
         m_avm_waitrequest_i   => hr_vram_avm_waitrequest,
         m_avm_write_o         => hr_vram_avm_write,
         m_avm_read_o          => hr_vram_avm_read,
         m_avm_address_o       => hr_vram_avm_address,
         m_avm_writedata_o     => hr_vram_avm_writedata,
         m_avm_byteenable_o    => hr_vram_avm_byteenable,
         m_avm_burstcount_o    => hr_vram_avm_burstcount,
         m_avm_readdata_i      => hr_vram_avm_readdata,
         m_avm_readdatavalid_i => hr_vram_avm_readdatavalid
      ); -- i_avm_fifo_vram

   i_rtg_wcomb : entity work.rtg_wcomb
      port map (
         clk_i                 => hr_clk_i,
         rst_i                 => hr_rst_i,
         s_avm_write_i         => hr_vram_avm_write,
         s_avm_read_i          => hr_vram_avm_read,
         s_avm_address_i       => hr_vram_avm_address,
         s_avm_burstcount_i    => hr_vram_avm_burstcount,
         s_avm_writedata_i     => hr_vram_avm_writedata,
         s_avm_byteenable_i    => hr_vram_avm_byteenable,
         s_avm_waitrequest_o   => hr_vram_avm_waitrequest,
         s_avm_readdata_o      => hr_vram_avm_readdata,
         s_avm_readdatavalid_o => hr_vram_avm_readdatavalid,
         m_avm_write_o         => hr_wc_avm_write,
         m_avm_read_o          => hr_wc_avm_read,
         m_avm_address_o       => hr_wc_avm_address,
         m_avm_writedata_o     => hr_wc_avm_writedata,
         m_avm_byteenable_o    => hr_wc_avm_byteenable,
         m_avm_burstcount_o    => hr_wc_avm_burstcount,
         m_avm_readdata_i      => hr_wc_avm_readdata,
         m_avm_readdatavalid_i => hr_wc_avm_readdatavalid,
         m_avm_waitrequest_i   => hr_wc_avm_waitrequest,
         flush_i               => hr_wcomb_flush,
         idle_o                => hr_wcomb_idle
      ); -- i_rtg_wcomb

   -- the CPU path holds nothing for the board memory: FIFO output empty, combiner empty
   -- blit-drain: the core side idle (registered, then synchronised; the blitter's quiet window of 16
   -- HyperRAM clocks covers the FIFO's crossing, which is shorter than the flag's), the FIFO's
   -- output idle, the combiner idle
   p_wr_idle : process (main_clk)
   begin
      if rising_edge(main_clk) then
         main_vram_wr_idle <= vfp_wr_idle and vx_idle and vram_wr_idle;
      end if;
   end process p_wr_idle;
   p_core_idle_sync : process (hr_clk_i)
   begin
      if rising_edge(hr_clk_i) then
         hr_core_idle_m <= main_vram_wr_idle;
         hr_core_idle_s <= hr_core_idle_m;
      end if;
   end process p_core_idle_sync;
   hr_vram_quiet <= hr_wcomb_idle and hr_core_idle_s and not (hr_vram_avm_write or hr_vram_avm_read);

   i_rtg_blitter : entity work.rtg_blitter
      port map (
         m_clk_i               => main_clk,
         m_sel_i               => main_blt_sel,
         m_wr_i                => main_blt_wr,
         m_rs_i                => main_blt_rs,
         m_data_i              => main_blt_din,
         m_data_o              => main_blt_dout,
         m_busy_o              => main_blt_busy,
         m_hold_i              => main_blt_hold,
         rl_data_i             => rl_data,             -- (ram-copy) the source lines from main.vhd's reader
         rl_req_i              => rl_req,
         rl_ack_o              => rl_ack,
         h_clk_i               => hr_clk_i,
         h_rst_i               => hr_rst_i,
         h_quiet_i             => hr_vram_quiet,
         h_flush_o             => hr_wcomb_flush,
         h_busy_o              => open,
         avm_write_o           => hr_blt_avm_write,
         avm_read_o            => hr_blt_avm_read,
         avm_address_o         => hr_blt_avm_address,
         avm_writedata_o       => hr_blt_avm_writedata,
         avm_byteenable_o      => hr_blt_avm_byteenable,
         avm_burstcount_o      => hr_blt_avm_burstcount,
         avm_readdata_i        => hr_blt_avm_readdata,
         avm_readdatavalid_i   => hr_blt_avm_readdatavalid,
         avm_waitrequest_i     => hr_blt_avm_waitrequest
      ); -- i_rtg_blitter

   i_avm_arbit_rtg : entity work.avm_arbit
      generic map (
         G_PREFER_SWAP  => false,
         G_FREQ_HZ      => 100_000_000,
         G_ADDRESS_SIZE => 32,
         G_DATA_SIZE    => 16
      )
      port map (
         clk_i                  => hr_clk_i,
         rst_i                  => hr_rst_i,
         s0_avm_write_i         => hr_wc_avm_write,
         s0_avm_read_i          => hr_wc_avm_read,
         s0_avm_address_i       => hr_wc_avm_address,
         s0_avm_writedata_i     => hr_wc_avm_writedata,
         s0_avm_byteenable_i    => hr_wc_avm_byteenable,
         s0_avm_burstcount_i    => hr_wc_avm_burstcount,
         s0_avm_readdata_o      => hr_wc_avm_readdata,
         s0_avm_readdatavalid_o => hr_wc_avm_readdatavalid,
         s0_avm_waitrequest_o   => hr_wc_avm_waitrequest,
         s1_avm_write_i         => hr_blt_avm_write,
         s1_avm_read_i          => hr_blt_avm_read,
         s1_avm_address_i       => hr_blt_avm_address,
         s1_avm_writedata_i     => hr_blt_avm_writedata,
         s1_avm_byteenable_i    => hr_blt_avm_byteenable,
         s1_avm_burstcount_i    => hr_blt_avm_burstcount,
         s1_avm_readdata_o      => hr_blt_avm_readdata,
         s1_avm_readdatavalid_o => hr_blt_avm_readdatavalid,
         s1_avm_waitrequest_o   => hr_blt_avm_waitrequest,
         m_avm_write_o          => hr_core_write_o,
         m_avm_read_o           => hr_core_read_o,
         m_avm_address_o        => hr_core_address_o,
         m_avm_writedata_o      => hr_core_writedata_o,
         m_avm_byteenable_o     => hr_core_byteenable_o,
         m_avm_burstcount_o     => hr_core_burstcount_o,
         m_avm_readdata_i       => hr_core_readdata_i,
         m_avm_readdatavalid_i  => hr_core_readdatavalid_i,
         m_avm_waitrequest_i    => hr_core_waitrequest_i
      ); -- i_avm_arbit_rtg

   ---------------------------------------------------------------------------------------------
   -- RTG native resolution: which HDMI mode shows the RTG screenmode 1:1 (or exactly 2:1)
   ---------------------------------------------------------------------------------------------

   p_rtgv : process (main_clk)
      variable w, h : natural range 0 to 4095;
   begin
      if rising_edge(main_clk) then
         w := to_integer(unsigned(fb_hsize_o));
         h := to_integer(unsigned(fb_vsize_o));
         main_rtgv <= C_RTGV_NONE;
         if main_splash_act = '1' then         -- M5: the boot picture: the mode the
            case main_mon is                   -- monitor's resolution gets, so the mode
               when "001"         => main_rtgv <= C_RTGV_832;    -- stays when the Mac draws
               when "010" | "100" => main_rtgv <= C_RTGV_1024;
               when "011"         => main_rtgv <= C_RTGV_1152;
               when others        => main_rtgv <= C_RTGV_640;
            end case;
         elsif fb_ena_o = '1' then
            if    (w =  640 and h = 480) or (w = 320 and h = 240) then main_rtgv <= C_RTGV_640;
            elsif (w =  800 and h = 600) or (w = 400 and h = 300) then main_rtgv <= C_RTGV_800;
            elsif (w = 1024 and h = 768) or (w = 512 and h = 384) then main_rtgv <= C_RTGV_1024;
            elsif (w = 1280 and h = 720) or (w = 640 and h = 360) then main_rtgv <= C_RTGV_720P;
            elsif (w = 1920 and h = 1080) or (w = 960 and h = 540) then main_rtgv <= C_RTGV_1080P;
            elsif (w =  832 and h = 624) then main_rtgv <= C_RTGV_832;      -- MegaMac: 1:1 in 1024x768
            elsif (w = 1152 and h = 870) then main_rtgv <= C_RTGV_1152;     -- MegaMac: 1:1 in 1080p30
            end if;
         end if;
      end if;
   end process p_rtgv;

   i_cdc_rtgv : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => 3,
         G_REGISTER_SRC => false              -- main_rtgv is a register
      )
      port map (
         src_clk_i     => main_clk,
         src_data_i    => main_rtgv,
         dst_clk_i     => qnice_clk_i,
         dst_data_o    => qnice_rtgv_cdc
      ); -- i_cdc_rtgv

   p_rtgv_settle : process (qnice_clk_i)
   begin
      if rising_edge(qnice_clk_i) then
         if qnice_rtgv_cdc /= qnice_rtgv_last then
            qnice_rtgv_last <= qnice_rtgv_cdc;
            qnice_rtgv_cnt  <= 0;
         elsif qnice_rtgv_cnt /= C_RTGV_SETTLE then
            qnice_rtgv_cnt  <= qnice_rtgv_cnt + 1;
         else
            qnice_rtgv      <= qnice_rtgv_last;
         end if;
         if qnice_rst_i = '1' then
            qnice_rtgv_last <= C_RTGV_NONE;
            qnice_rtgv_cnt  <= 0;
            qnice_rtgv      <= C_RTGV_NONE;
         end if;
      end if;
   end process p_rtgv_settle;

   qnice_rtg_native <= '1' when qnice_osm_control_i(C_MENU_RTG_NATIVE) = '1' and qnice_rtgv /= C_RTGV_NONE else '0';

   -- the menu's HDMI mode (default 720p 60 Hz: the Macintosh is a 60 Hz machine), or the
   -- native mode of the framebuffer while it shows one of the 1:1 resolutions
   qnice_video_mode   <= C_VIDEO_HDMI_640_60   when qnice_rtg_native = '1' and qnice_rtgv = C_RTGV_640   else
                         C_VIDEO_SVGA_800_60   when qnice_rtg_native = '1' and qnice_rtgv = C_RTGV_800   else
                         C_VIDEO_SVGA_1024_60  when qnice_rtg_native = '1' and qnice_rtgv = C_RTGV_1024  else
                         C_VIDEO_HDMI_16_9_60  when qnice_rtg_native = '1' and qnice_rtgv = C_RTGV_720P  else
                         C_VIDEO_HDMI_1080_30  when qnice_rtg_native = '1' and qnice_rtgv = C_RTGV_1080P else
                         C_VIDEO_SVGA_1024_60  when qnice_rtg_native = '1' and qnice_rtgv = C_RTGV_832   else
                         C_VIDEO_HDMI_1080_30  when qnice_rtg_native = '1' and qnice_rtgv = C_RTGV_1152  else
                         C_VIDEO_HDMI_16_9_50  when qnice_osm_control_i(C_MENU_HDMI_720_50)   = '1' else
                         C_VIDEO_HDMI_640_60   when qnice_osm_control_i(C_MENU_HDMI_640_60)   = '1' else
                         C_VIDEO_SVGA_800_60   when qnice_osm_control_i(C_MENU_HDMI_800_60)   = '1' else
                         C_VIDEO_SVGA_1024_60  when qnice_osm_control_i(C_MENU_HDMI_1024_60)  = '1' else
                         C_VIDEO_HDMI_16_9_60;
   qnice_video_mode_o <= qnice_video_mode;

   qnice_dvi_o                <= qnice_osm_control_i(C_MENU_HDMI_DVI);        -- 0=HDMI (with sound), 1=DVI (no sound)
   qnice_scandoubler_o        <= '1';                                         -- analog: 31 kHz
   qnice_retro15kHz_o         <= '0';
   qnice_csync_o              <= '0';
   qnice_audio_mute_o         <= '0';
   qnice_audio_filter_o       <= '0';
   qnice_zoom_crop_o          <= qnice_rtg_native;
   -- the menu overlay's character size follows the HDMI mode (2026-10-25): the firmware
   -- lays the menu out on 80 columns of characters, so the 640- and 800-pixel modes get
   -- 8-pixel characters (vga_osm.vhd's scale index 8 = 50 %: the 8x8 font 1:1, crisp), the
   -- larger modes the full 16 (index 0, the font doubled). 800x600 had 10-pixel cells
   -- (index 6 = 63 %) until 2026-11-16: every fourth font row and column doubled, the
   -- strokes uneven and soft next to z486's menu, which only knows 50 % and 100 %.
   -- Megamiga has a menu option for this instead
   qnice_osm_cfg_scaling_o    <= "100000000" when qnice_video_mode = C_VIDEO_HDMI_640_60 or
                                                  qnice_video_mode = C_VIDEO_SVGA_800_60 else
                                 "000000001";
   qnice_ascal_mode_o         <= "00";
   qnice_ascal_polyphase_o    <= '0';
   qnice_ascal_triplebuf_o    <= '0';
   qnice_flip_joyports_o      <= '0';

   ---------------------------------------------------------------------------------------------
   -- QNICE devices: the ROM loader (byte stream into mac_sdram + the M2M CSR in window
   -- 0xFFFF, which holds the Macintosh in reset while the Shell loads) and the IDE board
   ---------------------------------------------------------------------------------------------

   qnice_rom_dev_ce <= qnice_dev_ce_i when qnice_dev_id_i = C_DEV_MAC_ROM else '0';

   i_rom_csr : entity work.qnice_csr
      generic map (
         G_ERROR_STRINGS => (others => "OK                 \n")
      )
      port map (
         qnice_clk_i          => qnice_clk_i,
         qnice_rst_i          => qnice_rst_i,
         qnice_addr_i         => qnice_dev_addr_i,
         qnice_data_i         => qnice_dev_data_i,
         qnice_ce_i           => qnice_rom_dev_ce,
         qnice_we_i           => qnice_dev_we_i,
         qnice_data_o         => qnice_rom_csr_data,
         qnice_wait_o         => qnice_rom_csr_wait,
         qnice_csr_o          => qnice_rom_csr,
         qnice_req_status_o   => qnice_rom_req,
         qnice_req_length_o   => open,
         qnice_resp_status_i  => qnice_rom_resp,
         qnice_resp_error_i   => x"0",
         qnice_resp_address_i => (others => '0')
      ); -- i_rom_csr

   qnice_rom_resp <= C_CSR_RESP_READY when qnice_rom_req = C_CSR_REQ_OK else C_CSR_RESP_IDLE;
   qnice_rom_ldng <= '1' when qnice_rom_req = C_CSR_REQ_LDNG else '0';

   i_cdc_rom_ldng : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => 1,
         G_REGISTER_SRC => true
      )
      port map (
         src_clk_i     => qnice_clk_i,
         src_data_i(0) => qnice_rom_ldng,
         dst_clk_i     => main_clk,
         dst_data_o(0) => main_rom_ldng
      ); -- i_cdc_rom_ldng

   main_rom_hold <= main_rom_ldng or main_rom_busy;

   ---------------------------------------------------------------------------------------------
   -- 2026-12-11: the hardware ROM loader. The ROM device's window 0xFFFD: word 0 written = the
   -- sector count, which starts a load (the firmware mounted the ROM file as engine unit 1
   -- first: ROM_LOAD in m2m-rom.asm); word 0 read = bit 0 busy, bit 1 ok, bit 2 failed; word 1
   -- = sectors done. The loader is the ATA host on the IDE board's core-side bus while it runs
   -- (mac_scsi's cycles are idle: the Macintosh is held in reset), and the board's reset - the
   -- Macintosh's - is masked for it.
   ---------------------------------------------------------------------------------------------

   p_rld_qnice : process (qnice_clk_i)
   begin
      if falling_edge(qnice_clk_i) then
         if qnice_dev_ce_i = '1' and qnice_dev_we_i = '1' and qnice_dev_id_i = C_DEV_MAC_ROM and
            qnice_dev_addr_i(27 downto 12) = x"FFFD" and qnice_dev_addr_i(11 downto 0) = x"000" then
            qnice_rld_sectors <= qnice_dev_data_i;
            qnice_rld_go      <= not qnice_rld_go;
         end if;
         if qnice_rst_i = '1' then
            qnice_rld_go <= '0';
         end if;
      end if;
   end process p_rld_qnice;

   qnice_rld_data <= x"000" & "0" & qnice_rld_state(2 downto 0) when qnice_dev_addr_i(3 downto 0) = x"0" else
                     qnice_rld_state(18 downto 3) when qnice_dev_addr_i(3 downto 0) = x"1" else
                     (others => '0');

   i_cdc_rld_state : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => 19,
         G_REGISTER_SRC => true
      )
      port map (
         src_clk_i                => main_clk,
         src_data_i(0)            => main_rld_busy,
         src_data_i(1)            => main_rld_ok,
         src_data_i(2)            => main_rld_failed,
         src_data_i(18 downto 3)  => main_rld_count,
         dst_clk_i                => qnice_clk_i,
         dst_data_o               => qnice_rld_state
      ); -- i_cdc_rld_state

   i_romload : entity work.mac_romload
      port map (
         clk_i          => main_clk,
         rst_i          => main_rst,
         start_i        => qnice_rld_go,                   -- (a toggle, synchronised inside)
         sectors_i      => qnice_rld_sectors,              -- (quasi-static before the toggle)
         busy_o         => main_rld_busy,
         ok_o           => main_rld_ok,
         failed_o       => main_rld_failed,
         count_o        => main_rld_count,
         ata_sel_o      => main_rld_sel,
         ata_rw_o       => main_rld_rw,
         ata_addr_o     => main_rld_addr,
         ata_data_o     => main_rld_wrdata,
         ata_data_i     => main_ide_rddata,
         ata_ready_i    => main_ide_ready,
         ld_we_o        => main_rld_ld_we,
         ld_addr_o      => main_rld_ld_addr,
         ld_data_o      => main_rld_ld_data,
         ld_rdy_i       => main_rld_ld_rdy
      ); -- i_romload

   main_ideb_sel    <= main_rld_sel    when main_rld_busy = '1' else main_ide_sel;
   main_ideb_rw     <= main_rld_rw     when main_rld_busy = '1' else main_ide_rw;
   main_ideb_addr   <= main_rld_addr   when main_rld_busy = '1' else main_ide_addr;
   main_ideb_wrdata <= main_rld_wrdata when main_rld_busy = '1' else main_ide_wrdata;
   main_ideb_uds_n  <= '0'             when main_rld_busy = '1' else main_ide_uds_n;
   main_ideb_lds_n  <= '0'             when main_rld_busy = '1' else main_ide_lds_n;
   main_ideb_rst    <= main_mac_rst and not main_rld_busy;   -- drive-rst: the machine's reset, not the RESET instruction
   main_ide_ready_m <= main_ide_ready and not main_rld_busy;

   ---------------------------------------------------------------------------------------------
   -- 2026-12-11: the remote control, QNICE device C_DEV_MAC_RC (window 0, word addresses): word 0
   -- written = a key event (bits 6..0 the MEGA65 key number as the matrix scan numbers it, bit 8
   -- = down), word 1 = mouse motion (bits 7..0 dx right +, 15..8 dy up +, signed counts), word 2
   -- = bit 0 the button held; words 0/1 read = the entries still in the FIFOs (16 hold). The keys
   -- held from outside are OR-ed over the keyboard's scan: mac_keyboard.vhd sees them as pressed
   -- (and typed keys release themselves only when the sender says so: macmon.py presses, waits a
   -- scan, releases). The mouse entries go into mac_mouse.vhd's ext port one a clock.
   ---------------------------------------------------------------------------------------------

   p_rc_qnice : process (qnice_clk_i)
   begin
      if falling_edge(qnice_clk_i) then
         qnice_rck_push <= '0';
         qnice_rcm_push <= '0';
         if qnice_dev_ce_i = '1' and qnice_dev_we_i = '1' and qnice_dev_id_i = C_DEV_MAC_RC and
            qnice_dev_addr_i(27 downto 12) = x"0000" then
            case qnice_dev_addr_i(3 downto 0) is
               when x"0" =>
                  qnice_rck_din  <= qnice_dev_data_i(8) & qnice_dev_data_i(7 downto 0);
                  qnice_rck_we_d <= '1';
                  qnice_rck_push <= not qnice_rck_we_d;       -- one push per write, however long it holds
               when x"1" =>
                  qnice_rcm_din  <= qnice_rcm_btn & qnice_dev_data_i;
                  qnice_rcm_we_d <= '1';
                  qnice_rcm_push <= not qnice_rcm_we_d;
               when x"2" =>
                  qnice_rcm_btn  <= qnice_dev_data_i(0);
                  qnice_rcm_din  <= qnice_dev_data_i(0) & x"0000";
                  qnice_rcm_we_d <= '1';
                  qnice_rcm_push <= not qnice_rcm_we_d;
               when others => null;
            end case;
         else
            qnice_rck_we_d <= '0';
            qnice_rcm_we_d <= '0';
         end if;
         if qnice_rst_i = '1' then
            qnice_rcm_btn <= '0';
         end if;
      end if;
   end process p_rc_qnice;

   qnice_rc_data <= x"00" & "000" & qnice_rck_count when qnice_dev_addr_i(3 downto 0) = x"0" else
                    x"00" & "000" & qnice_rcm_count when qnice_dev_addr_i(3 downto 0) = x"1" else
                    (others => '0');

   i_rck_fifo : xpm_fifo_async
      generic map (
         FIFO_MEMORY_TYPE    => "distributed",
         FIFO_WRITE_DEPTH    => 16,
         WRITE_DATA_WIDTH    => 9,
         READ_DATA_WIDTH     => 9,
         READ_MODE           => "fwft",
         FIFO_READ_LATENCY   => 0,
         WR_DATA_COUNT_WIDTH => 5,
         CDC_SYNC_STAGES     => 2,
         USE_ADV_FEATURES    => "0004"     -- wr_data_count only
      )
      port map (
         rst           => qnice_rst_i,
         wr_clk        => qnice_clk_i,
         wr_en         => qnice_rck_push,
         din           => qnice_rck_din,
         wr_data_count => qnice_rck_count,
         rd_clk        => main_clk,
         rd_en         => main_rck_take,
         dout          => main_rck_dout,
         empty         => main_rck_empty,
         sleep         => '0',
         injectsbiterr => '0',
         injectdbiterr => '0'
      ); -- i_rck_fifo

   main_rck_take <= not main_rck_empty;
   main_rcm_take <= not main_rcm_empty;

   p_main_rck : process (main_clk)
   begin
      if rising_edge(main_clk) then
         if main_rck_empty = '0' and to_integer(unsigned(main_rck_dout(6 downto 0))) < 80 then
            main_vkeys(to_integer(unsigned(main_rck_dout(6 downto 0)))) <= main_rck_dout(8);
         end if;
         if main_rst = '1' then
            main_vkeys <= (others => '0');
         end if;
      end if;
   end process p_main_rck;

   main_kb_pressed_n_m <= main_kb_key_pressed_n_i and not main_vkeys(main_kb_key_num_i);

   i_rcm_fifo : xpm_fifo_async
      generic map (
         FIFO_MEMORY_TYPE    => "distributed",
         FIFO_WRITE_DEPTH    => 16,
         WRITE_DATA_WIDTH    => 17,
         READ_DATA_WIDTH     => 17,
         READ_MODE           => "fwft",
         FIFO_READ_LATENCY   => 0,
         WR_DATA_COUNT_WIDTH => 5,
         CDC_SYNC_STAGES     => 2,
         USE_ADV_FEATURES    => "0004"     -- wr_data_count only
      )
      port map (
         rst           => qnice_rst_i,
         wr_clk        => qnice_clk_i,
         wr_en         => qnice_rcm_push,
         din           => qnice_rcm_din,
         wr_data_count => qnice_rcm_count,
         rd_clk        => main_clk,
         rd_en         => main_rcm_take,
         dout          => main_rcm_dout,
         empty         => main_rcm_empty,
         sleep         => '0',
         injectsbiterr => '0',
         injectdbiterr => '0'
      ); -- i_rcm_fifo

   p_main_rcm : process (main_clk)
   begin
      if rising_edge(main_clk) then
         main_mouse_ext_stb <= '0';
         if main_rcm_empty = '0' then
            main_mouse_ext_stb <= '1';
            main_mouse_ext_dx  <= main_rcm_dout(7 downto 0);
            main_mouse_ext_dy  <= main_rcm_dout(15 downto 8);
            main_mouse_ext_btn <= main_rcm_dout(16);
         end if;
         if main_rst = '1' then
            main_mouse_ext_btn <= '0';
         end if;
      end if;
   end process p_main_rcm;

   core_specific_devices : process(all)
   begin
      qnice_dev_data_o <= x"EEEE";
      qnice_dev_wait_o <= '0';
      qnice_rom_ce     <= '0';
      qnice_ramrd_ce   <= '0';
      qnice_ide_ce     <= '0';
      qnice_trace_ce   <= '0';
      qnice_pram_ce    <= '0';
      qnice_shr_ce     <= '0';

      case qnice_dev_id_i is

         when C_DEV_MAC_ROM =>
            if qnice_rom_csr = '1' then
               qnice_dev_data_o <= qnice_rom_csr_data;
               qnice_dev_wait_o <= qnice_rom_csr_wait;
            elsif qnice_dev_addr_i(27 downto 12) = x"FFFE" then      -- the SDRAM read window (ramrd)
               qnice_ramrd_ce   <= qnice_dev_ce_i;
               qnice_dev_data_o <= qnice_ramrd_data;
               qnice_dev_wait_o <= '0';
            elsif qnice_dev_addr_i(27 downto 12) = x"FFFD" then      -- the hardware ROM loader (2026-12-11)
               qnice_dev_data_o <= qnice_rld_data;
               qnice_dev_wait_o <= '0';
            else
               qnice_rom_ce     <= qnice_dev_ce_i;
               qnice_dev_data_o <= x"0000";
               qnice_dev_wait_o <= qnice_rom_wait;
            end if;

         -- (C_DEV_MAC_IDE1 / IDE2 are the same board: the "CD:" and "Floppy:" lines' devices;
         -- the board keeps the CSR load STATUS per line, qnice_ide_line below)
         when C_DEV_MAC_IDE | C_DEV_MAC_IDE1 | C_DEV_MAC_IDE2 =>
            qnice_ide_ce     <= qnice_dev_ce_i;
            qnice_dev_data_o <= qnice_ide_data;
            qnice_dev_wait_o <= qnice_ide_wait;

         -- the access trace: registered readout (falling edge), zero wait states
         when C_DEV_MAC_TRACE =>
            qnice_trace_ce   <= qnice_dev_ce_i;
            qnice_dev_data_o <= qnice_trace_data;

         -- M4: the PRAM and clock window
         when C_DEV_MAC_PRAM =>
            qnice_pram_ce    <= qnice_dev_ce_i;
            qnice_dev_data_o <= qnice_pram_data;

         -- M4: the SCSI targets' configuration
         when C_DEV_MAC_SCSI =>
            qnice_dev_data_o <= qnice_scsi_data;

         -- M5: the boot picture's register
         when C_DEV_MAC_SPLASH =>
            qnice_dev_data_o <= qnice_splash_data;

         -- 2026-12-11: the remote control (the FIFOs' fill levels read back)
         when C_DEV_MAC_RC =>
            qnice_dev_data_o <= qnice_rc_data;

         -- M5: the shared memory of the SD card folder: registered readout (falling edge)
         when C_DEV_MAC_SHARE =>
            qnice_shr_ce     <= qnice_dev_ce_i;
            qnice_dev_data_o <= qnice_shr_data;

         when others => null;
      end case;
   end process core_specific_devices;

end architecture synthesis;
