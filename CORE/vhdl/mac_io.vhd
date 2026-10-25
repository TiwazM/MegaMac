----------------------------------------------------------------------------------
-- MegaMac: the Quadra 800 I/O slice (increment M2, 2026-10-21)
--
-- The 256 KB I/O slice at $50000000 repeats through $50000000-$53FFFFFF (so the
-- Quadra's $50F00000.. addresses land here too); mac_bus.v hands every access to
-- it over as an offset within the slice (QEMU hw/m68k/q800.c is the reference):
--
--   $00000  VIA1  (6522, registers at reg * $200)        $0C000  SCC     (Z8530 model, below)
--   $02000  VIA2  (6522)                                  $0E000  djMEMC  (register file)
--   $08000  SONIC PROM (the Ethernet address)             $10000  SCSI 53C96 (stub: 0)
--   $0A000  SONIC (register model, no DMA)                $14000  ASC/EASC sound (mac_asc.vhd)
--   $0C000  SCC (Z8530, mac_scc.vhd: idle lines, level 4)
--   $10000  SCSI 53C96: mac_esp.vhd, with the disk and CD-ROM targets of mac_scsi.vhd (M4)
--   $18000  IOSB (register file)                          $1E000  SWIM (stub: 0)
--   $20000-$3FFFF  the IDE board (decoded in mac_bus.v, not here)
--
-- plus the machine ID long at $5FFFFFFC ($A55A2BAD, decoded in mac_bus.v as id_sel).
--
-- The VIAs run on the 783.36 kHz E clock; an access to them is held until the E
-- clock's falling edge, where the 6522 takes it (up to 1.3 us, like a real Mac).
-- Everything else answers the next clock. Byte registers sit on the even byte
-- (D15..D8); the answer is put on both halves.
--
-- VIA1 port A reads carry the Quadra 800 machine ID (bits $56 = $12, as QEMU
-- forces them); port B bit 6 (vMystery) selects the interrupt glue's A/UX mode.
-- Interrupts: VIA1 -> level 1 (A/UX: 6), VIA2 -> level 2; the 60.15 Hz VBL on
-- VIA1 CA1, the one-second tick on CA2. VIA2's CA1 and PA6 carry the built-in video's
-- interrupt, CA2/CB2 the SCSI chip's DRQ/IRQ, CB1 (ASC) is idle. The RTC/PRAM chip hangs on port B bits 0..2 (mac_rtc.vhd),
-- the ADB transceiver on the shift register (the VIA's transceiver ports), port B
-- bits 5..4 (state) and bit 3 (vADBInt) (mac_adb.vhd, with the keyboard and the mouse
-- from mac_keyboard.vhd / mac_mouse.vhd in main.vhd).
--
-- SONIC (DP83932, QEMU hw/net/dp8393x.c): 64 16-bit registers at a 4-byte stride
-- (either half of the long reads the register), the command register with QEMU's
-- semantics (RST/RXEN/RXDIS/ST/STP as states, HTX/TXP/RRRA/LCAM done at once, LCAM
-- sets ISR.LCD and TXP ISR.TXDN), ISR write-1-to-clear, SR = 4; no DMA, no packets,
-- no interrupt. The ROM polls the command register after a reset and hung on a chip
-- that read $FFFF. The PROM holds the bit-reversed Ethernet address 08:00:07:4D:36:35
-- and QEMU's checksum byte. A real SONIC on the MEGA65's Ethernet PHY comes later.
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mac_io is
   port (
      clk_i          : in  std_logic;                     -- 28.375 MHz
      rst_i          : in  std_logic;                     -- machine reset (active high)

      -- the slice bus from mac_bus.v
      sel_i          : in  std_logic;                     -- an access to the slice (level, until ack)
      rw_i           : in  std_logic;                     -- '1' = read
      addr_i         : in  std_logic_vector(17 downto 1); -- offset within the slice
      uds_n_i        : in  std_logic;
      lds_n_i        : in  std_logic;
      data_i         : in  std_logic_vector(15 downto 0);
      data_o         : out std_logic_vector(15 downto 0);
      ack_o          : out std_logic;                     -- one clock: data_o valid / write taken

      ipl_n_o        : out std_logic_vector(2 downto 0);  -- to the CPU (active low level)
      slot_irq_i     : in  std_logic := '0';              -- the built-in video's interrupt, high
      -- the ADB devices' sources
      kbd_valid_i    : in  std_logic := '0';
      kbd_up_i       : in  std_logic := '0';
      kbd_code_i     : in  std_logic_vector(6 downto 0) := (others => '0');
      kbd2_valid_i   : in  std_logic := '0';               -- the second transition (2026-10-25)
      kbd2_up_i      : in  std_logic := '0';
      kbd2_code_i    : in  std_logic_vector(6 downto 0) := (others => '0');
      kbd_pop_o      : out std_logic;
      kbd_pop2_o     : out std_logic;
      kbd_mods_i     : in  std_logic_vector(5 downto 0) := (others => '0');
      mouse_dx_i     : in  signed(7 downto 0) := (others => '0');
      mouse_dy_i     : in  signed(7 downto 0) := (others => '0');
      mouse_btn_i    : in  std_logic := '0';
      mouse_take_o   : out std_logic;
      auxmode_o      : out std_logic;
      via1_irq_o     : out std_logic;
      via2_irq_o     : out std_logic;
      dbg_o          : out std_logic_vector(3 downto 0);  -- VIA2 irq, IER CA1, the slot line, level 2 (the firmware's 'd')
      -- M4: the djMEMC bank bases (the low bytes of the registers $50F0E004..$50F0E010) for the RAM map
      djmemc_bases_o : out std_logic_vector(31 downto 0);
      -- M4: the sound (mac_asc.vhd)
      audio_l_o      : out signed(15 downto 0);
      audio_r_o      : out signed(15 downto 0);
      -- M4: the PRAM/clock host port (mac_rtc.vhd <- mac_pram_bridge.vhd in the parent)
      pram_req_i     : in  std_logic := '0';
      pram_op_i      : in  std_logic_vector(1 downto 0) := "00";
      pram_addr_i    : in  std_logic_vector(7 downto 0) := (others => '0');
      pram_wdata_i   : in  std_logic_vector(7 downto 0) := (others => '0');
      pram_secs_i    : in  std_logic_vector(31 downto 0) := (others => '0');
      pram_rdata_o   : out std_logic_vector(7 downto 0);
      pram_ack_o     : out std_logic;
      pram_secs_o    : out std_logic_vector(31 downto 0);
      pram_dirty_o   : out std_logic;
      -- M4: the SCSI targets (mac_scsi.vhd): their configuration and the ATA host port
      -- to the IDE board in the parent; bits 31..0 unit 0 sectors, 34..32 unit 0 flags
      -- (present, CD-ROM, write-protected), 66..35 / 69..67 the same for unit 1
      scsi_cfg_i     : in  std_logic_vector(69 downto 0) := (others => '0');
      ata_sel_o      : out std_logic;
      ata_rw_o       : out std_logic;
      ata_addr_o     : out std_logic_vector(18 downto 1);
      ata_uds_n_o    : out std_logic;
      ata_lds_n_o    : out std_logic;
      ata_data_o     : out std_logic_vector(15 downto 0);
      ata_data_i     : in  std_logic_vector(15 downto 0) := (others => '0');
      ata_ready_i    : in  std_logic := '0';
      scsi_act_o     : out std_logic;
      scsi_state_o   : out std_logic_vector(5 downto 0)    -- the units: locked, medium, ejected (mac_scsi.vhd)
   );
end entity mac_io;

architecture synthesis of mac_io is

   -- the E clock: 783360 Hz from 28.375 MHz, a fractional divider (exact on average)
   constant C_E_INC  : natural := 2 * 783360;
   constant C_E_MOD  : natural := 28_375_000;
   signal e_acc      : natural range 0 to C_E_MOD + C_E_INC := 0;
   signal e_phase    : std_logic := '0';
   signal e_rising   : std_logic := '0';
   signal e_falling  : std_logic := '0';

   -- VBL 60.15 Hz and the one-second tick
   constant C_VBL_PERIOD : natural := 471_738;              -- 28375000 / 60.15
   constant C_SEC_PERIOD : natural := 28_375_000;
   constant C_PULSE      : natural := 64;                   -- clocks the line stays low
   signal vbl_cnt    : natural range 0 to C_VBL_PERIOD - 1 := 0;
   signal sec_cnt    : natural range 0 to C_SEC_PERIOD - 1 := 0;
   signal vbl_n      : std_logic := '1';
   signal sec_n      : std_logic := '1';

   -- decode
   signal sel_via1, sel_via2, sel_djmemc, sel_iosb, sel_asc, sel_scc, sel_esp, sel_swim, sel_sonic : std_logic;
   signal via_reg    : std_logic_vector(3 downto 0);
   signal via_wen, via_ren : std_logic;
   signal via1_dout, via2_dout : std_logic_vector(7 downto 0);
   signal via1_dout_id : std_logic_vector(7 downto 0);

   -- VIA ports
   signal via1_pa_o, via1_pa_t, via1_pa_i : std_logic_vector(7 downto 0);
   signal via1_pb_o, via1_pb_t, via1_pb_i : std_logic_vector(7 downto 0);
   signal via2_pa_o, via2_pa_t, via2_pa_i : std_logic_vector(7 downto 0);
   signal via2_pb_o, via2_pb_t, via2_pb_i : std_logic_vector(7 downto 0);
   signal via1_irq, via2_irq : std_logic;
   signal via2_ier   : std_logic_vector(6 downto 0) := (others => '0');   -- a shadow of VIA2's IER
   signal via2_scsi_irq, via2_irq_all : std_logic;
   signal via1_pb_eff : std_logic_vector(7 downto 0);
   signal sec_tick   : std_logic := '0';
   signal rtc_data   : std_logic;
   signal via1_cb2_t : std_logic;
   signal via1_sr    : std_logic_vector(7 downto 0);
   signal adb_sr_load, adb_sr_done, adb_int_n : std_logic;
   signal adb_sr_data : std_logic_vector(7 downto 0);
   signal via1_sr_acc : std_logic;                        -- the VIA takes a shift register access now
   signal esp_stb    : std_logic := '0';
   signal esp_rdata  : std_logic_vector(15 downto 0);
   signal scc_stb    : std_logic := '0';
   signal scc_rdata  : std_logic_vector(7 downto 0);
   signal scc_irq    : std_logic;
   signal esp_irq, esp_drq, esp_wait : std_logic;
   -- the SCSI bus between the 53C96 and the targets
   signal scsi_sel_stb, scsi_sel_atn, scsi_sel_ok, scsi_bsy, scsi_tx_stb, scsi_tx_rdy : std_logic;
   signal scsi_rx_valid, scsi_rx_ack, scsi_msgacc, scsi_busrst : std_logic;
   signal scsi_sel_id : std_logic_vector(2 downto 0);
   signal scsi_phase  : std_logic_vector(2 downto 0);
   signal scsi_tx_data, scsi_rx_data : std_logic_vector(7 downto 0);

   -- access state machine
   type t_state is (S_IDLE, S_VIA_WAIT, S_VIA_DONE, S_ESP_WAIT, S_ASC_WAIT, S_ACK);
   signal esp_tmo    : unsigned(20 downto 0) := (others => '0');   -- a PDMA access the FIFO cannot serve: 74 ms, then it goes through
   signal state      : t_state := S_IDLE;
   signal ack        : std_logic := '0';
   signal dout       : std_logic_vector(15 downto 0) := (others => '0');

   -- register files: djMEMC 14 x 32 bit (slice $E000 + reg*4), IOSB 7 x 32 bit ($18000 + reg*$100),
   -- ASC registers $14800-$1481F (bytes)
   -- the djMEMC (decoder kind 13, $50F0E000; the ROM's path for the machine ID $A55A2BAD with
   -- VIA1 PA = Quadra 800): 64 long registers, read back as written. The ones that matter:
   -- $004 + 4n (n = 0..9) = the base of bank n in 4 MB units in the low byte (the ROM writes
   -- $100 + $10 * n before sizing - every bank in its own 64 MB window - and the sum of the
   -- sizes before it afterwards, so that RAM is contiguous), $02C = the top in 4 MB units.
   -- Banks 0..3 feed the RAM map (mac_rammap.v); the reset value puts them in their windows.
   type t_regs32 is array (0 to 63) of std_logic_vector(31 downto 0);
   function f_djmemc_reset return t_regs32 is
      variable v : t_regs32 := (others => (others => '0'));
   begin
      for n in 0 to 9 loop v(1 + n) := std_logic_vector(to_unsigned(16#100# + 16 * n, 32)); end loop;
      v(11) := x"FFFFFFFF";
      return v;
   end function;
   signal djmemc     : t_regs32 := f_djmemc_reset;
   type t_regs32_8 is array (0 to 7) of std_logic_vector(31 downto 0);
   signal iosb       : t_regs32_8 := (0 => x"00000001", others => (others => '0'));   -- CONFIG: BCLK 33 MHz
   type t_regs8 is array (0 to 31) of std_logic_vector(7 downto 0);
   signal asc_stb    : std_logic := '0';
   signal asc_rdata  : std_logic_vector(15 downto 0);
   signal asc_busy, asc_irq : std_logic;

   -- SONIC: CR (0) resets to RST|STP|RXDIS, SR (40) = 4, EOBC (19) = $02F8
   type t_regs16_64 is array (0 to 63) of std_logic_vector(15 downto 0);
   constant C_SONIC_INIT : t_regs16_64 := (0 => x"0094", 19 => x"02F8", 40 => x"0004", others => (others => '0'));
   signal sonic      : t_regs16_64 := C_SONIC_INIT;
   constant C_SONIC_PROM : t_regs8 := (0 => x"10", 1 => x"00", 2 => x"E0", 3 => x"B2", 4 => x"6C", 5 => x"AC",
                                       6 => x"00", 7 => x"7D", others => (others => '0'));

   signal auxmode    : std_logic;
   signal ipl        : unsigned(2 downto 0);

   function word32(v : std_logic_vector(31 downto 0); hi : std_logic) return std_logic_vector is
   begin
      if hi = '1' then return v(31 downto 16); else return v(15 downto 0); end if;
   end function;

begin

   ---------------------------------------------------------------------------
   -- E clock, VBL, one-second
   ---------------------------------------------------------------------------
   p_eclk : process (clk_i)
   begin
      if rising_edge(clk_i) then
         e_rising  <= '0';
         e_falling <= '0';
         if e_acc + C_E_INC >= C_E_MOD then
            e_acc   <= e_acc + C_E_INC - C_E_MOD;
            e_phase <= not e_phase;
            if e_phase = '0' then e_rising <= '1'; else e_falling <= '1'; end if;
         else
            e_acc <= e_acc + C_E_INC;
         end if;

         if vbl_cnt = C_VBL_PERIOD - 1 then vbl_cnt <= 0; else vbl_cnt <= vbl_cnt + 1; end if;
         if vbl_cnt < C_PULSE then vbl_n <= '0'; else vbl_n <= '1'; end if;
         if sec_cnt = C_SEC_PERIOD - 1 then sec_cnt <= 0; else sec_cnt <= sec_cnt + 1; end if;
         if sec_cnt < C_PULSE then sec_n <= '0'; else sec_n <= '1'; end if;
         if sec_cnt = 0 then sec_tick <= '1'; else sec_tick <= '0'; end if;
      end if;
   end process p_eclk;

   ---------------------------------------------------------------------------
   -- Decode (slice offset addr_i(17 downto 1))
   ---------------------------------------------------------------------------
   sel_via1   <= '1' when addr_i(17 downto 13) = "00000" else '0';   -- $00000-$01FFF
   sel_via2   <= '1' when addr_i(17 downto 13) = "00001" else '0';   -- $02000-$03FFF
   sel_sonic  <= '1' when addr_i(17 downto 13) = "00100" or addr_i(17 downto 13) = "00101" else '0'; -- $08000-$0BFFF
   sel_scc    <= '1' when addr_i(17 downto 13) = "00110" else '0';   -- $0C000-$0DFFF
   sel_djmemc <= '1' when addr_i(17 downto 13) = "00111" else '0';   -- $0E000-$0FFFF
   sel_esp    <= '1' when addr_i(17 downto 13) = "01000" else '0';   -- $10000-$11FFF
   sel_asc    <= '1' when addr_i(17 downto 13) = "01010" else '0';   -- $14000-$15FFF
   sel_iosb   <= '1' when addr_i(17 downto 13) = "01100" else '0';   -- $18000-$19FFF
   sel_swim   <= '1' when addr_i(17 downto 13) = "01111" else '0';   -- $1E000-$1FFFF

   via_reg <= addr_i(12 downto 9);                                   -- register = (offset >> 9) & 15

   ---------------------------------------------------------------------------
   -- The two VIAs
   ---------------------------------------------------------------------------
   via_wen <= '1' when state = S_VIA_WAIT and rw_i = '0' else '0';
   via_ren <= '1' when state = S_VIA_WAIT and rw_i = '1' else '0';

   i_via1 : entity work.via6522
      port map (
         clock    => clk_i,
         rising   => e_rising,
         falling  => e_falling,
         reset    => rst_i,
         addr     => via_reg,
         wen      => via_wen and sel_via1,
         ren      => via_ren and sel_via1,
         data_in  => data_i(15 downto 8),
         data_out => via1_dout,
         phi2_ref => open,
         port_a_o => via1_pa_o,
         port_a_t => via1_pa_t,
         port_a_i => via1_pa_i,
         port_b_o => via1_pb_o,
         port_b_t => via1_pb_t,
         port_b_i => via1_pb_i,
         ca1_i    => vbl_n,
         ca2_o    => open,
         ca2_i    => sec_n,
         ca2_t    => open,
         cb1_o    => open,
         cb1_i    => '1',
         cb1_t    => open,
         cb2_o    => open,
         cb2_i    => '1',
         cb2_t    => via1_cb2_t,
         sr_o           => via1_sr,
         sr_load_i      => adb_sr_load,
         sr_load_data_i => adb_sr_data,
         sr_done_i      => adb_sr_done,
         irq      => via1_irq
      ); -- i_via1

   -- VIA1 inputs: PA7 SCC WREQ (1 = none), PA6/PA4/PA2/PA1 the machine ID (forced on reads
   -- below), PB0 RTC data as the chip drives it, PB3 the ADB transceiver's vADBInt, the rest 1
   via1_pa_i <= x"92";
   via1_pb_i <= "1111" & adb_int_n & "11" & rtc_data;
   -- the Quadra 800 ID on reads of ORA (reg 1) and ORA without handshake (reg 15)
   via1_dout_id <= (via1_dout and not x"56") or x"12" when via_reg = x"1" or via_reg = x"F" else via1_dout;

   -- the port B bits as driven (an input bit reads its pull-up)
   via1_pb_eff <= (via1_pb_o and via1_pb_t) or (not via1_pb_t);
   auxmode     <= via1_pb_eff(6);
   auxmode_o   <= auxmode;

   -- the ADB transceiver: state on PB5..4, the VIA's shift register through its
   -- transceiver ports (the ACR's shift direction shows on cb2_t)
   via1_sr_acc <= '1' when state = S_VIA_WAIT and e_falling = '1' and sel_via1 = '1' and via_reg = x"A" else '0';
   i_adb : entity work.mac_adb
      port map (
         clk_i           => clk_i,
         rst_i           => rst_i,
         state_i         => via1_pb_eff(5 downto 4),
         sr_wr_i         => via1_sr_acc and not rw_i,
         sr_wdata_i      => data_i(15 downto 8),
         via_shift_out_i => via1_cb2_t,
         sr_i            => via1_sr,
         sr_load_o       => adb_sr_load,
         sr_data_o       => adb_sr_data,
         sr_done_o       => adb_sr_done,
         int_n_o         => adb_int_n,
         kbd_valid_i     => kbd_valid_i,
         kbd_up_i        => kbd_up_i,
         kbd_code_i      => kbd_code_i,
         kbd2_valid_i    => kbd2_valid_i,
         kbd2_up_i       => kbd2_up_i,
         kbd2_code_i     => kbd2_code_i,
         kbd_pop_o       => kbd_pop_o,
         kbd_pop2_o      => kbd_pop2_o,
         kbd_mods_i      => kbd_mods_i,
         mouse_dx_i      => mouse_dx_i,
         mouse_dy_i      => mouse_dy_i,
         mouse_btn_i     => mouse_btn_i,
         mouse_take_o    => mouse_take_o
      ); -- i_adb

   -- the ASC/EASC sound chip at $14000: the FIFOs, the registers at +$800, EASC extras at +$F00
   i_asc : entity work.mac_asc
      port map (
         clk_i     => clk_i,
         rst_i     => rst_i,
         stb_i     => asc_stb,
         addr_i    => addr_i(11 downto 1),
         rw_i      => rw_i,
         uds_n_i   => uds_n_i,
         lds_n_i   => lds_n_i,
         wdata_i   => data_i,
         rdata_o   => asc_rdata,
         busy_o    => asc_busy,
         irq_o     => asc_irq,
         audio_l_o => audio_l_o,
         audio_r_o => audio_r_o
      ); -- i_asc

   -- the Z8530 SCC at $0C020: channel B control/data at +0/+4, channel A at +2/+6
   i_scc : entity work.mac_scc
      port map (
         clk_i   => clk_i,
         rst_i   => rst_i,
         stb_i   => scc_stb,
         addr_i  => addr_i(2 downto 1),
         rw_i    => rw_i,
         wdata_i => data_i(15 downto 8),
         rdata_o => scc_rdata,
         irq_o   => scc_irq
      ); -- i_scc

   -- the SCSI controller: registers at $10000 + reg * 16, the pseudo-DMA window at $10100
   i_esp : entity work.mac_esp
      port map (
         clk_i      => clk_i,
         rst_i      => rst_i,
         stb_i      => esp_stb,
         pdma_i     => addr_i(8),
         reg_i      => addr_i(7 downto 4),
         rw_i       => rw_i,
         uds_n_i    => uds_n_i,
         lds_n_i    => lds_n_i,
         wdata_i    => data_i,
         rdata_o    => esp_rdata,
         wait_o     => esp_wait,
         irq_o      => esp_irq,
         drq_o      => esp_drq,
         sel_stb_o  => scsi_sel_stb,
         sel_id_o   => scsi_sel_id,
         sel_atn_o  => scsi_sel_atn,
         sel_ok_i   => scsi_sel_ok,
         bsy_i      => scsi_bsy,
         phase_i    => scsi_phase,
         tx_stb_o   => scsi_tx_stb,
         tx_data_o  => scsi_tx_data,
         tx_rdy_i   => scsi_tx_rdy,
         rx_valid_i => scsi_rx_valid,
         rx_data_i  => scsi_rx_data,
         rx_ack_o   => scsi_rx_ack,
         msgacc_o   => scsi_msgacc,
         busrst_o   => scsi_busrst
      ); -- i_esp

   -- the SCSI targets: the hard disk (ID 0) and the CD-ROM (ID 3), both images on the SD
   -- card behind the IDE board + sector engine of the parent (M4)
   i_scsi : entity work.mac_scsi
      port map (
         clk_i        => clk_i,
         rst_i        => rst_i,
         u0_present_i => scsi_cfg_i(32),
         u0_cdrom_i   => scsi_cfg_i(33),
         u0_wprot_i   => scsi_cfg_i(34),
         u0_sects_i   => scsi_cfg_i(31 downto 0),
         u1_present_i => scsi_cfg_i(67),
         u1_cdrom_i   => scsi_cfg_i(68),
         u1_wprot_i   => scsi_cfg_i(69),
         u1_sects_i   => scsi_cfg_i(66 downto 35),
         sel_stb_i    => scsi_sel_stb,
         sel_id_i     => scsi_sel_id,
         sel_atn_i    => scsi_sel_atn,
         sel_ok_o     => scsi_sel_ok,
         bsy_o        => scsi_bsy,
         phase_o      => scsi_phase,
         tx_stb_i     => scsi_tx_stb,
         tx_data_i    => scsi_tx_data,
         tx_rdy_o     => scsi_tx_rdy,
         rx_valid_o   => scsi_rx_valid,
         rx_data_o    => scsi_rx_data,
         rx_ack_i     => scsi_rx_ack,
         msgacc_i     => scsi_msgacc,
         busrst_i     => scsi_busrst,
         ata_sel_o    => ata_sel_o,
         ata_rw_o     => ata_rw_o,
         ata_addr_o   => ata_addr_o,
         ata_uds_n_o  => ata_uds_n_o,
         ata_lds_n_o  => ata_lds_n_o,
         ata_data_o   => ata_data_o,
         ata_data_i   => ata_data_i,
         ata_ready_i  => ata_ready_i,
         activity_o   => scsi_act_o,
         state_o      => scsi_state_o
      ); -- i_scsi

   -- the RTC/PRAM chip on PB0 (data), PB1 (clock), PB2 (enable, low)
   i_rtc : entity work.mac_rtc
      port map (
         clk_i       => clk_i,
         rst_i       => rst_i,
         sec_tick_i  => sec_tick,
         enb_n_i     => via1_pb_eff(2),
         sclk_i      => via1_pb_eff(1),
         data_i      => via1_pb_o(0),
         data_host_i => via1_pb_t(0),
         data_o      => rtc_data,
         h_req_i     => pram_req_i,
         h_op_i      => pram_op_i,
         h_addr_i    => pram_addr_i,
         h_wdata_i   => pram_wdata_i,
         h_secs_i    => pram_secs_i,
         h_rdata_o   => pram_rdata_o,
         h_ack_o     => pram_ack_o,
         secs_o      => pram_secs_o,
         dirty_o     => pram_dirty_o
      ); -- i_rtc

   i_via2 : entity work.via6522
      port map (
         clock    => clk_i,
         rising   => e_rising,
         falling  => e_falling,
         reset    => rst_i,
         addr     => via_reg,
         wen      => via_wen and sel_via2,
         ren      => via_ren and sel_via2,
         data_in  => data_i(15 downto 8),
         data_out => via2_dout,
         phi2_ref => open,
         port_a_o => via2_pa_o,
         port_a_t => via2_pa_t,
         port_a_i => via2_pa_i,
         port_b_o => via2_pb_o,
         port_b_t => via2_pb_t,
         port_b_i => via2_pb_i,
         ca1_i    => not slot_irq_i,  -- the slot interrupt line (the built-in video, port A bit 6)
         ca2_o    => open,
         ca2_i    => '1',             -- (SCSI DRQ: IFR bit 0 follows the level, see p_via2_scsi)
         ca2_t    => open,
         cb1_o    => open,
         cb1_i    => '1',             -- ASC: none
         cb1_t    => open,
         cb2_o    => open,
         cb2_i    => '1',             -- (SCSI IRQ: IFR bit 3 follows the level, see p_via2_scsi)
         cb2_t    => open,
         irq      => via2_irq
      ); -- i_via2

   -- VIA2 inputs: PA0-5 slot IRQs (1 = none), PA6 vRAM0 = 1, PA7 vRAM1 = 0 (QEMU: $7F);
   -- PB6 sound jack (1 = nothing inserted), the rest 0
   -- the built-in video's interrupt is port A bit 6 (QEMU VIA2_NUBUS_IRQ_INTVIDEO = 6; bits
   -- 0..5 are the NuBus slots 9..E, bit 7 = 0): on bit 0 the ROM took it for slot 9, found
   -- no handler and died with system error 51, "unserviceable slot interrupt" (2026-10-22)
   via2_pa_i <= '0' & not slot_irq_i & "111111";
   via2_pb_i <= x"40";

   via1_irq_o <= via1_irq;
   -- M4 (2026-10-22, on the board): the ROM never clears VIA2's SCSI flags. Its
   -- SCSISelect takes the DRQ flag as "selected", its data loop as "16 bytes there",
   -- and a flag left over from the last command made the next selection of an empty
   -- ID look successful (then SCSICmd failed and SCSIComplete looped for ever). QEMU's
   -- VIA2 (mac_via.c, via2_irq_request) sets AND clears IFR bits 0 (DRQ) and 3 (IRQ)
   -- with the LEVEL of the lines, so they are not 6522 edge flags here either: the IFR
   -- read shows the lines, bit 7 and the interrupt include them through the IER.
   p_via2_ier : process (clk_i)
   begin
      if rising_edge(clk_i) then
         if via_wen = '1' and sel_via2 = '1' and via_reg = x"E" then
            if data_i(15) = '1' then
               via2_ier <= via2_ier or data_i(14 downto 8);
            else
               via2_ier <= via2_ier and not data_i(14 downto 8);
            end if;
         end if;
         if rst_i = '1' then
            via2_ier <= (others => '0');
         end if;
      end if;
   end process p_via2_ier;
   -- M4 (2026-10-25, on the board): the slot interrupt (the built-in video's VBL, CA1) is a
   -- level too. Twice the pointer froze with everything else alive: VIA2's IER still had
   -- CA1 enabled, IFR never showed it, and the ROM made no video-register access at all -
   -- an edge the VIA's CA1 detector had seen was gone (the slot handler reads ORA, which
   -- clears the flag, before the card is acknowledged; a second VBL in that window leaves
   -- the line asserted with no edge to come). The ROM's handler polls the slot lines until
   -- none is asserted, so a pending level is serviced correctly.
   via2_scsi_irq <= (esp_drq and via2_ier(0)) or (esp_irq and via2_ier(3)) or (asc_irq and via2_ier(4))
                    or (slot_irq_i and via2_ier(1));
   dbg_o <= via2_irq & via2_ier(1) & slot_irq_i & via2_irq_all;
   g_bases : for n in 0 to 3 generate
      djmemc_bases_o(8 * n + 7 downto 8 * n) <= djmemc(1 + n)(7 downto 0);
   end generate g_bases;
   via2_irq_all  <= via2_irq or via2_scsi_irq;
   via2_irq_o    <= via2_irq_all;

   ---------------------------------------------------------------------------
   -- Interrupt glue (QEMU q800-glue.c): classic mode VIA1 -> 1, VIA2 -> 2, SCC -> 4;
   -- A/UX mode (auxmode = 0) VIA1 -> 6, VIA2 -> 2, SCC -> 4. Highest wins.
   ---------------------------------------------------------------------------
   p_ipl : process (clk_i)
   begin
      if rising_edge(clk_i) then
         if via1_irq = '1' and auxmode = '0' then
            ipl <= "110";
         elsif scc_irq = '1' then
            ipl <= "100";
         elsif via2_irq_all = '1' then
            ipl <= "010";
         elsif via1_irq = '1' then
            ipl <= "001";
         else
            ipl <= "000";
         end if;
      end if;
   end process p_ipl;
   ipl_n_o <= not std_logic_vector(ipl);

   ---------------------------------------------------------------------------
   -- The access state machine and the register files
   ---------------------------------------------------------------------------
   ack_o  <= ack;
   data_o <= dout;

   p_bus : process (clk_i)
      variable v_dj   : natural range 0 to 63;
      variable v_io   : natural range 0 to 7;
      variable v_asc  : natural range 0 to 31;
      variable v_ae   : natural range 0 to 62;
      variable v_hi   : std_logic;
      variable v_sn   : natural range 0 to 63;
      variable v_pr   : natural range 0 to 7;
      variable v_cr   : std_logic_vector(15 downto 0);
      variable v_isr  : std_logic_vector(15 downto 0);
      variable v_b    : std_logic_vector(7 downto 0);
   begin
      if rising_edge(clk_i) then
         ack <= '0';
         esp_stb <= '0';
         scc_stb <= '0';
         asc_stb <= '0';
         v_dj  := to_integer(unsigned(addr_i(7 downto 2)));
         v_io  := to_integer(unsigned(addr_i(10 downto 8)));
         v_asc := to_integer(unsigned(addr_i(5 downto 1)));
         v_hi  := not addr_i(1);                                     -- the high word of a long
         v_sn  := to_integer(unsigned(addr_i(7 downto 2)));
         v_pr  := to_integer(unsigned(addr_i(3 downto 1)));

         case state is
            when S_IDLE =>
               if sel_i = '1' then
                  if sel_via1 = '1' or sel_via2 = '1' then
                     state <= S_VIA_WAIT;
                  elsif sel_esp = '1' and addr_i(12 downto 9) = "0000" and esp_wait = '1' then
                     -- a PDMA access the FIFO cannot serve yet: wait states (the real
                     -- Quadra holds the bus until DRQ too)
                     esp_tmo <= (others => '0');
                     state   <= S_ESP_WAIT;
                  elsif sel_asc = '1' then
                     -- the sound chip (mac_asc.vhd): strobed now, answers after its block
                     -- RAM (busy_o), S_ASC_WAIT takes the data. (Placed in the one-clock
                     -- chain below at first, whose common tail acknowledged the access in
                     -- the strobe clock: every register read 0 on the board, the Sound
                     -- Manager took the chip for the old ASC - 2026-10-24.)
                     asc_stb <= '1';
                     state   <= S_ASC_WAIT;
                  else
                     -- everything else: one clock
                     dout <= (others => '0');
                     if sel_djmemc = '1' then
                        if addr_i(12 downto 8) = "00000" then
                           if rw_i = '1' then
                              dout <= word32(djmemc(v_dj), v_hi);
                           elsif v_hi = '1' then
                              djmemc(v_dj)(31 downto 16) <= data_i;
                           else
                              djmemc(v_dj)(15 downto 0) <= data_i;
                           end if;
                        end if;
                     elsif sel_iosb = '1' then
                        if v_io <= 6 then
                           if rw_i = '1' then
                              dout <= word32(iosb(v_io), v_hi);
                           elsif v_hi = '1' then
                              iosb(v_io)(31 downto 16) <= data_i;
                           else
                              iosb(v_io)(15 downto 0) <= data_i;
                           end if;
                        end if;
                     elsif sel_esp = '1' then
                        -- the 53C96: byte registers on the even byte; the access strobes the
                        -- model in the clock it answers (side effects: FIFO, interrupt register)
                        if addr_i(12 downto 9) = "0000" then
                           dout    <= esp_rdata;
                           esp_stb <= '1';
                        end if;
                     elsif sel_scc = '1' then
                        -- the SCC: byte registers on the even byte at $0C020..$0C026 (the
                        -- ROM's sccRBase = sccWBase); the access strobes the model in the
                        -- clock it answers (the register pointer, the commands)
                        dout <= scc_rdata & scc_rdata;
                        if addr_i(12 downto 3) = "0000000100" then
                           scc_stb <= '1';
                        end if;
                     elsif sel_sonic = '1' then
                        if addr_i(13) = '0' then
                           -- $08000: the address PROM, 8 bytes, then zeros
                           if addr_i(12 downto 4) = "000000000" then
                              dout <= C_SONIC_PROM(2 * v_pr) & C_SONIC_PROM(2 * v_pr + 1);
                           end if;
                        elsif rw_i = '1' then
                           dout <= sonic(v_sn);
                        else
                           case v_sn is
                              when 0 =>
                                 -- the command register
                                 v_cr  := sonic(0);
                                 v_isr := sonic(5);
                                 if v_cr(7) = '1' and data_i(7) = '0' then
                                    v_cr(7) := '0';                                  -- leaving reset
                                 end if;
                                 v_cr := v_cr or (data_i and x"03BF");
                                 if data_i(0) = '1' then v_cr(0) := '0'; end if;      -- HTX: done
                                 if data_i(1) = '1' then v_cr(1) := '0'; v_isr(9) := '1'; end if;   -- TXP: "sent"
                                 if data_i(2) = '1' then v_cr(3) := '0'; end if;      -- RXDIS clears RXEN
                                 if data_i(3) = '1' then v_cr(2) := '0'; end if;      -- RXEN clears RXDIS
                                 if data_i(4) = '1' then v_cr(5) := '0'; end if;      -- STP clears ST
                                 if data_i(5) = '1' then v_cr(4) := '0'; end if;      -- ST clears STP
                                 if data_i(7) = '1' then                              -- RST
                                    v_cr := v_cr and not x"0303";                     -- LCAM, RRRA, TXP, HTX
                                    v_cr(7) := '1';
                                    v_cr(2) := '1';
                                 end if;
                                 if data_i(8) = '1' then v_cr(8) := '0'; end if;      -- RRRA: done
                                 if data_i(9) = '1' then v_cr(9) := '0'; v_isr(12) := '1'; end if; -- LCAM: done, LCD
                                 sonic(0) <= v_cr;
                                 sonic(5) <= v_isr;
                              when 5      => sonic(5) <= sonic(5) and not data_i;    -- ISR: write 1 to clear
                              when 40     => null;                                   -- SR: read only
                              when others => sonic(v_sn) <= data_i;
                           end case;
                        end if;
                     else
                        dout <= (others => '0');                           -- ESP, SWIM, unused
                     end if;
                     ack   <= '1';
                     state <= S_ACK;
                  end if;
               end if;

               when S_VIA_WAIT =>
                  -- the 6522 takes the access at the E clock's falling edge
                  if e_falling = '1' then
                     state <= S_VIA_DONE;
                  end if;

               when S_ASC_WAIT =>
                  if asc_busy = '0' and asc_stb = '0' then
                     dout  <= asc_rdata;
                     ack   <= '1';
                     state <= S_ACK;
                  end if;

               when S_ESP_WAIT =>
                  if esp_wait = '0' or esp_tmo(20) = '1' then
                     dout    <= esp_rdata;
                     esp_stb <= '1';
                     ack     <= '1';
                     state   <= S_ACK;
                  else
                     esp_tmo <= esp_tmo + 1;
                  end if;

               when S_VIA_DONE =>
                  if sel_via1 = '1' then
                     dout <= via1_dout_id & via1_dout_id;
                  else
                     v_b := via2_dout;
                     if via_reg = x"D" then                                   -- IFR: the SCSI lines
                        v_b(0) := esp_drq;
                        v_b(1) := via2_dout(1) or slot_irq_i;                -- CA1: the slot line, a level too
                        v_b(3) := esp_irq;
                        v_b(4) := asc_irq;                                   -- CB1: the sound chip, a level too
                        v_b(7) := via2_dout(7) or via2_scsi_irq;
                     end if;
                     dout <= v_b & v_b;
                  end if;
                  ack   <= '1';
                  state <= S_ACK;

               when S_ACK =>
                  -- wait for the select to drop (one access per select)
                  if sel_i = '0' then
                     state <= S_IDLE;
                  end if;
         end case;

         if rst_i = '1' then
            state  <= S_IDLE;
            ack    <= '0';
            djmemc <= f_djmemc_reset;
            iosb   <= (0 => x"00000001", others => (others => '0'));
            sonic  <= C_SONIC_INIT;
         end if;
      end if;
   end process p_bus;

end architecture synthesis;
