----------------------------------------------------------------------------------
-- MegaMac: the SONIC Ethernet controller (DP83932) of the Quadra 800 (M5, 2026-10-28)
--
-- The Quadra 800 ROM carries Apple's own Ethernet driver for the SONIC at $50F0A000
-- (its address PROM at $50F08000), so a working model of the chip gives the Mac a
-- network with nothing to install. This block is the chip: the 64 registers (16 bit,
-- the low word of a 32-bit slot, 4 bytes apart - the driver reads "base + 2 + 4 *
-- reg"), the CAM, the PROM, the DMA engine that walks the driver's descriptor lists in
-- the Macintosh RAM through the SDRAM's second DMA port (mac_sdram dm_*), and the frame
-- buffers towards the RMII MAC (eth_mac.vhd on its 50 MHz clock: mac_eth.vhd in
-- mega65.vhd drives the MEGA65's PHY). The behaviour follows QEMU's hw/net/dp8393x.c,
-- which boots Mac OS's ROM driver on QEMU's q800: the register side effects, the
-- receive / transmit / load-CAM / read-RRA sequences and the interrupt bits are its.
--
-- Memory format: the driver sets DCR.DW (32-bit mode) on a Quadra; every 16-bit field
-- of a descriptor then sits in the low half of a big-endian longword (4 bytes apart);
-- with DW off the fields are 2 bytes apart. Packet buffers hold the bytes as received
-- (destination first), followed by the 4-byte FCS the MAC delivered, padded to the
-- field width with $FF. The driver's addresses are Macintosh RAM addresses: the
-- djMEMC bank map (mac_rammap.v, copied here as a function) turns them into SDRAM
-- units, plus the ROM's first MB; an address outside the RAM reads as zero and is not
-- written. Every DMA write is announced on snoop_stb_o/snoop_addr_o: the island drops
-- the line from the 68040's data cache and from the L2 (the ROM keeps DMA buffers on
-- uncacheable pages, so the L1 should never hold them; the L2 is ours and would).
--
-- Interrupt: irq_o = (ISR and IMR) /= 0; mac_io.vhd routes it as the NuBus slot 9 line
-- (VIA2 port A bit 0 + CA1) in classic mode and as level 3 in A/UX mode, as QEMU's glue.
--
-- Clocks: the registers, the DMA engine and the ring's read side run on the core clock
-- (clk_i); the MAC's byte streams on clk50_i. The RX ring (8 slots of 2 KB, dual-clock
-- block RAM) is written on clk50 and read here; its head crosses as a Gray code. The TX
-- RAM (2 KB) is written here and read by the MAC; a start toggle and an ack toggle cross.
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mac_sonic is
   port (
      clk_i          : in  std_logic;                     -- the core clock (28.375 MHz)
      rst_i          : in  std_logic;                     -- the Macintosh's reset

      -- the registers: the I/O slice offset $08000-$0BFFF (mac_io.vhd strobes reg_wr_i
      -- in the clock it takes a write; reads are answered from reg_data_o in the same clock)
      reg_addr_i     : in  std_logic_vector(13 downto 1);
      reg_wr_i       : in  std_logic;
      reg_data_i     : in  std_logic_vector(15 downto 0);
      reg_data_o     : out std_logic_vector(15 downto 0);
      irq_o          : out std_logic;

      mac_i          : in  std_logic_vector(47 downto 0); -- the station address (the PROM)
      djmemc_bases_i : in  std_logic_vector(31 downto 0); -- the RAM banks' bases (mac_io.vhd)

      -- the SDRAM's DMA port (mac_sdram dm_*): toggle handshake, SDRAM longword addresses
      dm_req_o       : out std_logic;
      dm_we_o        : out std_logic;
      dm_addr_o      : out std_logic_vector(25 downto 2);
      dm_be_o        : out std_logic_vector(3 downto 0);
      dm_data_o      : out std_logic_vector(31 downto 0);
      dm_rdata_i     : in  std_logic_vector(127 downto 0);
      dm_ack_i       : in  std_logic;
      snoop_stb_o    : out std_logic;                     -- (sonic-coh: no longer pulsed - the dc_* handshake invalidates; kept for a future agent)
      snoop_addr_o   : out std_logic_vector(31 downto 0);
      -- sonic-coh (2026-10-28): before every DMA access the island is asked to make the line
      -- coherent (ap040_island.v dc_*): dc_req_o toggles with the address and the direction
      -- held, dc_ack_i toggles back when the CPU's cache has pushed the line (and, for a
      -- write, dropped it); only then the SDRAM access goes out
      dc_req_o       : out std_logic;
      dc_we_o        : out std_logic;
      dc_addr_o      : out std_logic_vector(31 downto 0);
      dc_ack_i       : in  std_logic := '0';

      -- the MAC (eth_mac.vhd), on its clock
      clk50_i        : in  std_logic;
      rst50_i        : in  std_logic;
      rx_start_i     : in  std_logic;
      rx_valid_i     : in  std_logic;
      rx_byte_i      : in  std_logic_vector(7 downto 0);
      rx_end_i       : in  std_logic;
      rx_ok_i        : in  std_logic;
      tx_start_o     : out std_logic;
      tx_len_o       : out unsigned(10 downto 0);
      tx_addr_i      : in  unsigned(10 downto 0);
      tx_data_o      : out std_logic_vector(7 downto 0);
      tx_busy_i      : in  std_logic;

      dbg_o          : out std_logic_vector(47 downto 0); -- the trace's status words: CR, ISR, frames sent & received
      -- sonic-dmalat (2026-11-17): the DMA path since the reset, for the trace's words 32..36:
      -- accesses, the longest coherency wait and the longest SDRAM wait (clocks, saturating),
      -- the last load-CAM's duration (clocks / 16) and its entry count (CDC)
      dbg2_o         : out std_logic_vector(79 downto 0);
      -- sonic-dmatrace (2026-11-23): every DMA access as it completes, for the trace ring:
      -- [69] strobe (one clock), [68] write, [67..64] byte enables, [63..32] the Macintosh
      -- byte address, [31..0] the longword written / read
      dma_o          : out std_logic_vector(69 downto 0)
   );
end entity mac_sonic;

architecture synthesis of mac_sonic is

   -- the registers
   constant R_CR    : natural := 16#00#;
   constant R_DCR   : natural := 16#01#;
   constant R_RCR   : natural := 16#02#;
   constant R_TCR   : natural := 16#03#;
   constant R_IMR   : natural := 16#04#;
   constant R_ISR   : natural := 16#05#;
   constant R_UTDA  : natural := 16#06#;
   constant R_CTDA  : natural := 16#07#;
   constant R_TPS   : natural := 16#08#;
   constant R_TFC   : natural := 16#09#;
   constant R_TSA0  : natural := 16#0A#;
   constant R_TSA1  : natural := 16#0B#;
   constant R_TFS   : natural := 16#0C#;
   constant R_URDA  : natural := 16#0D#;
   constant R_CRDA  : natural := 16#0E#;
   constant R_CRBA0 : natural := 16#0F#;
   constant R_CRBA1 : natural := 16#10#;
   constant R_RBWC0 : natural := 16#11#;
   constant R_RBWC1 : natural := 16#12#;
   constant R_EOBC  : natural := 16#13#;
   constant R_URRA  : natural := 16#14#;
   constant R_RSA   : natural := 16#15#;
   constant R_REA   : natural := 16#16#;
   constant R_RRP   : natural := 16#17#;
   constant R_RWP   : natural := 16#18#;
   constant R_TRBA0 : natural := 16#19#;
   constant R_TRBA1 : natural := 16#1A#;
   constant R_LLFA  : natural := 16#1F#;
   constant R_TTDA  : natural := 16#20#;
   constant R_CEP   : natural := 16#21#;
   constant R_CAP2  : natural := 16#22#;
   constant R_CAP1  : natural := 16#23#;
   constant R_CAP0  : natural := 16#24#;
   constant R_CE    : natural := 16#25#;
   constant R_CDP   : natural := 16#26#;
   constant R_CDC   : natural := 16#27#;
   constant R_SR    : natural := 16#28#;
   constant R_WT0   : natural := 16#29#;
   constant R_WT1   : natural := 16#2A#;
   constant R_RSC   : natural := 16#2B#;
   constant R_MDT   : natural := 16#2F#;
   constant R_DCR2  : natural := 16#3F#;

   -- CR bits
   constant B_HTX   : natural := 0;
   constant B_TXP   : natural := 1;
   constant B_RXDIS : natural := 2;
   constant B_RXEN  : natural := 3;
   constant B_STP   : natural := 4;
   constant B_ST    : natural := 5;
   constant B_RST   : natural := 7;
   constant B_RRRA  : natural := 8;
   constant B_LCAM  : natural := 9;
   -- ISR bits
   constant I_RBAE  : natural := 4;
   constant I_RBE   : natural := 5;
   constant I_RDE   : natural := 6;
   constant I_TC    : natural := 7;
   constant I_TXDN  : natural := 9;
   constant I_PKTRX : natural := 10;
   constant I_PINT  : natural := 11;
   constant I_LCD   : natural := 12;
   -- RCR bits
   constant C_PRX   : natural := 0;
   constant C_LBK   : natural := 1;
   constant C_FAER  : natural := 2;
   constant C_CRCR  : natural := 3;
   constant C_LPKT  : natural := 6;
   constant C_BC    : natural := 7;
   constant C_MC    : natural := 8;
   constant C_AMC   : natural := 11;
   constant C_PRO   : natural := 12;
   constant C_BRD   : natural := 13;
   -- TCR bits
   constant T_PTX   : natural := 0;
   constant T_CRSL  : natural := 7;
   constant T_CRCI  : natural := 13;
   constant T_PINT  : natural := 15;

   type t_regs is array (0 to 63) of std_logic_vector(15 downto 0);
   constant C_INIT  : t_regs := (R_CR => x"0094", R_TCR => x"0101", R_RCR => x"0020", R_EOBC => x"02F8",
                                 R_SR => x"0004", others => (others => '0'));
   signal r         : t_regs := C_INIT;
   type t_cam is array (0 to 15) of std_logic_vector(47 downto 0);   -- bytes 0..5 of the address, byte 0 in bits 7..0
   signal cam       : t_cam := (others => (others => '0'));
   signal irq       : std_logic := '0';

   -- the jobs
   signal j_tx, j_rra, j_lcam : std_logic := '0';
   signal j_txr     : std_logic := '0';                   -- TXP written again while a transmission runs (the host appended)
   signal rba_full  : std_logic := '0';                   -- QEMU's last_rba_is_full: the last buffer is used up, no RRA entry left

   -- the DMA access (one longword; p_dma)
   signal d_go      : std_logic := '0';
   signal d_we      : std_logic := '0';
   signal d_addr    : std_logic_vector(31 downto 0) := (others => '0');
   signal d_be      : std_logic_vector(3 downto 0) := (others => '0');
   signal d_wdata   : std_logic_vector(31 downto 0) := (others => '0');
   signal d_busy    : std_logic := '0';
   signal d_rdata   : std_logic_vector(31 downto 0) := (others => '0');
   signal dq_stb    : std_logic := '0';                            -- sonic-dmatrace: the completed access
   signal dq_we     : std_logic := '0';
   signal dq_be     : std_logic_vector(3 downto 0) := (others => '0');
   signal dq_addr   : std_logic_vector(31 downto 0) := (others => '0');
   signal dq_wdata  : std_logic_vector(31 downto 0) := (others => '0');
   signal dm_req    : std_logic := '0';
   signal dl_cnt    : unsigned(15 downto 0) := (others => '0');   -- sonic-dmalat: the counters
   signal dl_dc     : unsigned(15 downto 0) := (others => '0');
   signal dl_dm     : unsigned(15 downto 0) := (others => '0');
   signal dl_dcmax  : unsigned(15 downto 0) := (others => '0');
   signal dl_dmmax  : unsigned(15 downto 0) := (others => '0');
   signal dl_lc     : unsigned(19 downto 0) := (others => '0');
   signal dl_lcdur  : unsigned(15 downto 0) := (others => '0');
   signal dl_lccdc  : std_logic_vector(15 downto 0) := (others => '0');
   signal dm_we     : std_logic := '0';
   signal dm_addr   : std_logic_vector(25 downto 2) := (others => '0');
   signal dm_be     : std_logic_vector(3 downto 0) := (others => '0');
   signal dm_data   : std_logic_vector(31 downto 0) := (others => '0');
   signal snoop_stb : std_logic := '0';
   signal snoop_addr : std_logic_vector(31 downto 0) := (others => '0');
   signal dc_req    : std_logic := '0';
   signal d_coh     : std_logic := '0';                   -- the coherency handshake is open

   -- the engine
   type t_es is (ES_IDLE, ES_DWAIT,
                 ES_LC_F0, ES_LC_F1, ES_LC_F2, ES_LC_F3, ES_LC_NEXT, ES_LC_CE, ES_LC_DONE,
                 ES_RR_F0, ES_RR_F1, ES_RR_F2, ES_RR_F3, ES_RR_DONE,
                 ES_TX_START, ES_TX_F0, ES_TX_F1, ES_TX_F2, ES_TX_F3, ES_TX_F4, ES_TX_F5, ES_TX_F6, ES_TX_FRAG, ES_TX_BYTE,
                 ES_TX_NEXTF0, ES_TX_NEXTF1, ES_TX_NEXTF2, ES_TX_SEND, ES_TX_SEND2, ES_TX_SENT, ES_TX_STAT, ES_TX_LINK, ES_TX_LINKRD, ES_TX_DONE,
                 ES_RX_HDR, ES_RX_HDR2, ES_RX_FILTER, ES_RX_EOL, ES_RX_EOL2, ES_RX_INUSE0, ES_RX_COPY, ES_RX_COPY2, ES_RX_COPY3,
                 ES_RX_FLUSH, ES_RX_D0, ES_RX_D1, ES_RX_D2, ES_RX_D3, ES_RX_D4, ES_RX_LINK, ES_RX_LINK2,
                 ES_RX_INUSE, ES_RX_END, ES_RX_DROP);
   signal es        : t_es := ES_IDLE;
   signal es_ret    : t_es := ES_IDLE;
   signal dw        : std_logic;                          -- DCR.DW: 32-bit mode
   signal f_base    : unsigned(31 downto 0) := (others => '0');   -- the descriptor in work
   signal f_n       : unsigned(7 downto 0) := (others => '0');    -- its field
   signal f_val     : std_logic_vector(15 downto 0) := (others => '0');   -- the value read
   signal n_cnt     : unsigned(4 downto 0) := (others => '0');    -- CAM entries / fragments
   signal lc_idx    : natural range 0 to 15 := 0;                 -- the CAM entry being loaded
   signal b_addr    : unsigned(31 downto 0) := (others => '0');   -- the byte copy: the RAM address
   signal b_left    : unsigned(11 downto 0) := (others => '0');   -- bytes to go
   signal b_acc     : std_logic_vector(31 downto 0) := (others => '0');   -- the longword being assembled
   signal b_be      : std_logic_vector(3 downto 0) := (others => '0');
   signal tx_cnt    : unsigned(11 downto 0) := (others => '0');   -- bytes gathered into the TX RAM
   signal rx_len    : unsigned(11 downto 0) := (others => '0');   -- the frame with its FCS
   signal rx_pad    : unsigned(11 downto 0) := (others => '0');   -- ... padded to the field width
   signal rx_dst    : std_logic_vector(47 downto 0) := (others => '0');
   signal rx_type   : std_logic_vector(15 downto 0) := (others => '0');   -- the BC/MC status bits
   signal rx_stat   : std_logic_vector(15 downto 0) := (others => '0');
   signal n_rx, n_tx : unsigned(7 downto 0) := (others => '0');

   -- the watchdog: 5 MHz from 28.375 MHz
   signal wt_acc    : unsigned(7 downto 0) := (others => '0');

   -- the RX ring: 8 slots of 2 KB; byte 0/1 of a slot = the length (with the FCS), the frame from byte 2
   type t_ring is array (0 to 16383) of std_logic_vector(7 downto 0);
   signal ring      : t_ring;
   attribute ram_style : string;
   attribute ram_style of ring : signal is "block";
   signal w_we      : std_logic := '0';
   signal w_addr    : unsigned(13 downto 0) := (others => '0');
   signal w_data    : std_logic_vector(7 downto 0) := (others => '0');
   signal rxen_m1, rxen_m : std_logic := '0';                   -- sonic-stale: RXEN on the MAC's clock
   signal rst_m1, rst_m   : std_logic := '1';                   -- sonic-stale2: the Macintosh's reset on the MAC's clock
   signal lb_m1, lb_m     : std_logic := '0';                   -- sonic-lbwire: a loopback mode (RCR LB1/LB0) on the MAC's clock
   signal w_head    : unsigned(2 downto 0) := (others => '0');   -- clk50: the slot being written
   signal w_head_g  : std_logic_vector(2 downto 0) := (others => '0');
   type t_ws is (W_IDLE, W_FRAME, W_LEN0, W_LEN1, W_COMMIT);
   signal ws        : t_ws := W_IDLE;
   signal w_n       : unsigned(11 downto 0) := (others => '0');
   signal w_long    : std_logic := '0';
   signal w_tail1, w_tail2 : std_logic_vector(2 downto 0) := (others => '0');
   signal r_tail    : unsigned(2 downto 0) := (others => '0');   -- clk: the slot being read
   signal r_tail_g  : std_logic_vector(2 downto 0) := (others => '0');
   signal r_head1, r_head2 : std_logic_vector(2 downto 0) := (others => '0');
   signal r_addr    : unsigned(13 downto 0) := (others => '0');
   signal r_q       : std_logic_vector(7 downto 0) := (others => '0');
   signal r_q_v     : std_logic := '0';                   -- an address was presented last clock (the byte is being read)
   signal r_v1      : std_logic := '0';                   -- r_q holds that byte now

   -- the TX RAM: 2 KB, written by the engine, read by the MAC
   type t_txram is array (0 to 2047) of std_logic_vector(7 downto 0);
   signal txram     : t_txram;
   attribute ram_style of txram : signal is "block";
   signal t_we      : std_logic := '0';
   signal t_addr    : unsigned(10 downto 0) := (others => '0');
   signal t_data    : std_logic_vector(7 downto 0) := (others => '0');
   signal t_len     : unsigned(10 downto 0) := (others => '0');
   signal t_req     : std_logic := '0';                   -- toggles: send
   signal t_loop    : std_logic := '0';                   -- ... into the ring instead of the wire (RCR LB0/LB1)
   signal lbk_pend  : std_logic := '0';                   -- a looped frame is in the ring: its status gets LBK
   signal t_ack     : std_logic := '0';                   -- clk50: toggles when sent
   signal t_ack1, t_ack2 : std_logic := '0';
   signal e_req1, e_req2, e_req3 : std_logic := '0';
   signal e_len1, e_len : unsigned(10 downto 0) := (others => '0');
   signal e_loop1, e_loop : std_logic := '0';
   signal e_run     : std_logic := '0';
   signal m_tx_start : std_logic := '0';
   type t_ls is (L_IDLE, L_COPY, L_FCS, L_LEN0, L_LEN1, L_COMMIT);   -- the loopback copy (clk50)
   signal ls        : t_ls := L_IDLE;
   signal l_n       : unsigned(11 downto 0) := (others => '0');
   signal l_raddr   : unsigned(10 downto 0) := (others => '0');
   signal l_q       : std_logic_vector(7 downto 0);
   signal t_raddr   : unsigned(10 downto 0);

   attribute ASYNC_REG : string;
   attribute ASYNC_REG of w_tail1, w_tail2, r_head1, r_head2, t_ack1, t_ack2, e_req1, e_req2, e_len1, e_len, e_loop1, e_loop, rxen_m1, rxen_m, rst_m1, rst_m, lb_m1, lb_m : signal is "TRUE";

   function to_gray(b : unsigned(2 downto 0)) return std_logic_vector is
   begin
      return std_logic_vector(b xor ('0' & b(2 downto 1)));
   end function;
   function from_gray(g : std_logic_vector(2 downto 0)) return unsigned is
      variable b : unsigned(2 downto 0);
   begin
      b(2) := g(2); b(1) := b(2) xor g(1); b(0) := b(1) xor g(0);
      return b;
   end function;
   function bitrev(b : std_logic_vector(7 downto 0)) return std_logic_vector is
      variable v : std_logic_vector(7 downto 0);
   begin
      for i in 0 to 7 loop v(i) := b(7 - i); end loop;
      return v;
   end function;

   -- the Macintosh RAM map (mac_rammap.v): bank n's base in 4 MB units; banks of 32/16/8/4 MB
   -- at the SDRAM units 0.., 8.., 12.., 14; returns hit & unit
   function f_map(a : std_logic_vector(31 downto 22); bases : std_logic_vector(31 downto 0)) return std_logic_vector is
      variable p : std_logic_vector(7 downto 0);
   begin
      p := a(29 downto 22);
      if a(31 downto 30) /= "00" then return "00000"; end if;
      if p(7 downto 3) = bases(7 downto 3)   then return '1' & '0' & p(2 downto 0); end if;
      if p(7 downto 2) = bases(15 downto 10) then return '1' & "10" & p(1 downto 0); end if;
      if p(7 downto 1) = bases(23 downto 17) then return '1' & "110" & p(0); end if;
      if p = bases(31 downto 24)             then return '1' & "1110"; end if;
      return "00000";
   end function;

   -- a descriptor field's byte address: 4 or 2 bytes apart
   function f_faddr(base : unsigned(31 downto 0); n : unsigned(7 downto 0); dw : std_logic) return std_logic_vector is
   begin
      if dw = '1' then return std_logic_vector(base + (n & "00"));
      else return std_logic_vector(base + (n & "0")); end if;
   end function;
   -- the field in the longword read: the low half (DW), or the half its address bit 1 picks
   function f_field(long : std_logic_vector(31 downto 0); a1 : std_logic; dw : std_logic) return std_logic_vector is
   begin
      if dw = '1' or a1 = '1' then return long(15 downto 0); else return long(31 downto 16); end if;
   end function;

   signal prom      : std_logic_vector(63 downto 0);
   signal rd_sel    : std_logic_vector(15 downto 0);

begin

   -- the registers and the PROM read: the register in the low word of its slot (the high word
   -- reads 0, as QEMU's 32-bit read of a 16-bit register), the PROM bytes 0..7 at $08000
   -- (bytes 0..5 the station address bit-reversed - IEEE 802.5 order, as Apple's PROMs -
   -- byte 7 = $FF - the XOR of bytes 0..5, byte 6 = 0: QEMU q800's layout, which the ROM takes)
   prom(63 downto 56) <= bitrev(mac_i(47 downto 40));
   prom(55 downto 48) <= bitrev(mac_i(39 downto 32));
   prom(47 downto 40) <= bitrev(mac_i(31 downto 24));
   prom(39 downto 32) <= bitrev(mac_i(23 downto 16));
   prom(31 downto 24) <= bitrev(mac_i(15 downto 8));
   prom(23 downto 16) <= bitrev(mac_i(7 downto 0));
   prom(15 downto 8)  <= x"00";
   prom(7 downto 0)   <= std_logic_vector(x"FF" - unsigned(prom(63 downto 56) xor prom(55 downto 48) xor prom(47 downto 40) xor
                                                   prom(39 downto 32) xor prom(31 downto 24) xor prom(23 downto 16)));

   p_read : process (all)
      variable v_r  : natural range 0 to 63;
      variable v_pr : natural range 0 to 3;
      variable v_ce : natural range 0 to 15;
   begin
      v_r  := to_integer(unsigned(reg_addr_i(7 downto 2)));
      v_pr := to_integer(unsigned(reg_addr_i(2 downto 1)));
      v_ce := to_integer(unsigned(r(R_CEP)(3 downto 0)));
      if reg_addr_i(13) = '0' then
         if reg_addr_i(12 downto 3) = "0000000000" then
            rd_sel <= prom(63 - 16 * v_pr downto 48 - 16 * v_pr);
         else
            rd_sel <= (others => '0');
         end if;
      elsif reg_addr_i(1) = '0' then
         rd_sel <= (others => '0');
      else
         case v_r is
            when R_CAP0 => rd_sel <= cam(v_ce)(15 downto 0);
            when R_CAP1 => rd_sel <= cam(v_ce)(31 downto 16);
            when R_CAP2 => rd_sel <= cam(v_ce)(47 downto 32);
            when others => rd_sel <= r(v_r);
         end case;
      end if;
   end process p_read;
   reg_data_o <= rd_sel;
   irq_o      <= irq;
   dw         <= r(R_DCR)(5);
   dbg_o      <= r(R_CR) & r(R_ISR) & std_logic_vector(n_tx) & std_logic_vector(n_rx);
   dma_o      <= dq_stb & dq_we & dq_be & dq_addr & dq_wdata when dq_we = '1' else   -- sonic-dmatrace
                 dq_stb & dq_we & dq_be & dq_addr & d_rdata;
   dbg2_o     <= dl_lccdc & std_logic_vector(dl_lcdur) & std_logic_vector(dl_dmmax) & std_logic_vector(dl_dcmax) & std_logic_vector(dl_cnt);

   dm_req_o     <= dm_req;
   dm_we_o      <= dm_we;
   dm_addr_o    <= dm_addr;
   dm_be_o      <= dm_be;
   dm_data_o    <= dm_data;
   snoop_stb_o  <= snoop_stb;
   dc_req_o     <= dc_req;
   dc_we_o      <= d_we;
   dc_addr_o    <= d_addr(31 downto 2) & "00";
   snoop_addr_o <= snoop_addr;

   ---------------------------------------------------------------------------
   -- one DMA longword: the Macintosh address through the bank map, the handshake,
   -- the answer in d_rdata (the longword at the address, out of the 8-byte slot
   -- the controller returns), the snoop strobe for a write
   ---------------------------------------------------------------------------
   p_dma : process (clk_i)
      variable v_map : std_logic_vector(4 downto 0);
      variable v_k   : natural range 0 to 3;
   begin
      if rising_edge(clk_i) then
         snoop_stb <= '0';
         dq_stb    <= '0';
         -- sonic-dmalat: the waits of the access in flight, their maxima since the reset
         if d_busy = '1' and d_coh = '1' and dl_dc /= x"FFFF" then dl_dc <= dl_dc + 1; end if;
         if d_busy = '1' and d_coh = '0' and dl_dm /= x"FFFF" then dl_dm <= dl_dm + 1; end if;
         if d_go = '1' and d_busy = '0' then
            v_map := f_map(d_addr(31 downto 22), djmemc_bases_i);
            if v_map(4) = '1' then
               d_busy  <= '1';
               d_coh   <= '1';                             -- sonic-coh: the island first
               dc_req  <= not dc_req;
               dl_dc   <= (others => '0');
               dl_dm   <= (others => '0');
               if dl_cnt /= x"FFFF" then dl_cnt <= dl_cnt + 1; end if;
               dm_we   <= d_we;
               dm_addr <= std_logic_vector(unsigned(std_logic_vector'(v_map(3 downto 0) & d_addr(21 downto 2))) + to_unsigned(16#040000#, 24));
               dm_be   <= d_be;
               dm_data <= d_wdata;
            else
               d_rdata <= (others => '0');                 -- not RAM: nothing written, zeros read
            end if;
         elsif d_busy = '1' and d_coh = '1' then
            if dc_ack_i = dc_req then                      -- the line is in memory (and dropped by the cache for a write)
               d_coh  <= '0';
               dm_req <= not dm_req;
               if dl_dc > dl_dcmax then dl_dcmax <= dl_dc; end if;
            end if;
         elsif d_busy = '1' and dm_ack_i = dm_req then
            d_busy <= '0';
            if dl_dm > dl_dmmax then dl_dmmax <= dl_dm; end if;
            dq_stb   <= '1';                              -- sonic-dmatrace: the access, for the ring
            dq_we    <= d_we;
            dq_be    <= d_be;
            dq_addr  <= d_addr;
            dq_wdata <= d_wdata;
            v_k := to_integer(unsigned(d_addr(3 downto 2)));
            d_rdata <= dm_rdata_i(127 - 32 * v_k downto 96 - 32 * v_k);
         end if;
         if rst_i = '1' then
            d_busy <= '0';
            d_coh  <= '0';
            dl_cnt <= (others => '0'); dl_dcmax <= (others => '0'); dl_dmmax <= (others => '0');
         end if;
      end if;
   end process p_dma;

   ---------------------------------------------------------------------------
   -- the registers, the jobs and the engine
   ---------------------------------------------------------------------------
   p_main : process (clk_i)
      variable v_r    : natural range 0 to 63;
      variable v_cr   : std_logic_vector(15 downto 0);
      variable v_isr  : std_logic_vector(15 downto 0);
      variable v_rp   : std_logic_vector(15 downto 0);
      variable v_wt   : unsigned(31 downto 0);
      variable v_ok   : boolean;
      variable v_mc   : boolean;
      variable v_k    : natural range 0 to 3;
      variable v_rbwc : unsigned(31 downto 0);
      variable v_ac   : std_logic_vector(31 downto 0);
      variable v_fi   : unsigned(7 downto 0);                -- a fragment's first field
      variable v_st   : std_logic_vector(15 downto 0);        -- the receive status

      -- start a field read / write of descriptor f_base, field n; the engine continues in ret
      procedure field_rd(n : natural; ret : t_es) is
         variable a : std_logic_vector(31 downto 0);
      begin
         a := f_faddr(f_base, to_unsigned(n, 8), dw);
         d_go <= '1'; d_we <= '0'; d_addr <= a; f_n <= to_unsigned(n, 8);
         es <= ES_DWAIT; es_ret <= ret;
      end procedure;
      procedure field_rdn(n : unsigned(7 downto 0); ret : t_es) is
         variable a : std_logic_vector(31 downto 0);
      begin
         a := f_faddr(f_base, n, dw);
         d_go <= '1'; d_we <= '0'; d_addr <= a; f_n <= n;
         es <= ES_DWAIT; es_ret <= ret;
      end procedure;
      procedure field_wr(n : natural; val : std_logic_vector(15 downto 0); ret : t_es) is
         variable a : std_logic_vector(31 downto 0);
      begin
         a := f_faddr(f_base, to_unsigned(n, 8), dw);
         d_go <= '1'; d_we <= '1'; d_addr <= a(31 downto 2) & "00";
         if dw = '1' then
            d_be <= "1111"; d_wdata <= x"0000" & val;
         elsif a(1) = '0' then
            d_be <= "1100"; d_wdata <= val & val;
         else
            d_be <= "0011"; d_wdata <= val & val;
         end if;
         es <= ES_DWAIT; es_ret <= ret;
      end procedure;
   begin
      if rising_edge(clk_i) then
         d_go  <= '0';
         t_we  <= '0';
         r_q_v <= '0';
         r_v1  <= r_q_v;
         r_head1 <= w_head_g; r_head2 <= r_head1;
         t_ack1  <= t_ack;    t_ack2  <= t_ack1;
         v_isr := r(R_ISR);
         v_cr  := r(R_CR);
         if dl_lc /= x"FFFFF" then dl_lc <= dl_lc + 1; end if;   -- sonic-dmalat: free-running, saturating; a load's start
                                                                  -- zeroes it below (the later assignment wins)

         -- the ring's read port (the engine presents r_addr; the byte comes a clock later)
         r_q <= ring(to_integer(r_addr));

         -- the watchdog: WT1:WT0 counts down at 5 MHz while ST, TC at zero
         if v_cr(B_ST) = '1' then
            if wt_acc + 40 >= 227 then
               wt_acc <= wt_acc + 40 - 227;
               v_wt := unsigned(std_logic_vector'(r(R_WT1) & r(R_WT0))) - 1;
               r(R_WT0) <= std_logic_vector(v_wt(15 downto 0));
               r(R_WT1) <= std_logic_vector(v_wt(31 downto 16));
               if v_wt = x"FFFFFFFF" then v_isr(I_TC) := '1'; end if;
            else
               wt_acc <= wt_acc + 40;
            end if;
         end if;

         -- a register write (QEMU dp8393x_write / do_command)
         if reg_wr_i = '1' and reg_addr_i(13) = '1' and reg_addr_i(1) = '1' then
            v_r := to_integer(unsigned(reg_addr_i(7 downto 2)));
            case v_r is
               when R_CR =>
                  if v_cr(B_RST) = '1' and reg_data_i(B_RST) = '0' then
                     v_cr(B_RST) := '0';                                  -- leaving reset: nothing else
                  else
                     v_cr := v_cr or (reg_data_i and x"03BF");
                     -- HTX stays set in the CR (QEMU, MAME: until the next TXP command or a
                     -- reset; the datasheet samples it after a transmission) - Mac OS's ROM
                     -- driver writes RXDIS, then HTX, and polls the CR until it reads HTX back
                     -- (sonic-coh, 2026-10-28: the EtherTalk switch hung in that poll while
                     -- the bit was cleared at once here)
                     -- TXP: the host may append descriptors to a list in transmission and re-send
                     -- TXP (datasheet 3.5.4: "if the SONIC is currently transmitting the Transmit
                     -- command has no effect"; the appended packet is reached through the link the
                     -- host cleared EOL on, or by the next TXP from CTDA = that link). The real
                     -- chip's gap between its final link read and the TXP reset is a few clocks;
                     -- here the link read is a DMA through the island's coherency handshake, tens
                     -- of bus clocks, so a TXP in that gap re-reads the link once at the end
                     -- (j_txr) - the datasheet's "assures that the SONIC will transmit all the
                     -- packets" kept (2026-10-29: Mac OS's ping replies queued for seconds)
                     if reg_data_i(B_TXP)   = '1' then
                        if j_tx = '1' then j_txr <= '1'; else j_tx <= '1'; end if;
                        v_cr(B_HTX) := '0';
                     end if;
                     if reg_data_i(B_RXDIS) = '1' then v_cr(B_RXEN) := '0'; end if;
                     if reg_data_i(B_RXEN)  = '1' then v_cr(B_RXDIS) := '0'; end if;
                     if reg_data_i(B_STP)   = '1' then v_cr(B_ST) := '0'; end if;
                     if reg_data_i(B_ST)    = '1' then v_cr(B_STP) := '0'; end if;
                     if reg_data_i(B_RST)   = '1' then
                        v_cr := v_cr and not x"0303";                     -- LCAM, RRRA, TXP, HTX
                        v_cr(B_RST) := '1'; v_cr(B_RXDIS) := '1';
                        j_tx <= '0'; j_rra <= '0'; j_lcam <= '0';
                        r_tail <= from_gray(r_head2);                     -- sonic-stale: the ring is emptied (the real chip holds no frame across a reset)
                     end if;
                     if reg_data_i(B_RRRA)  = '1' then j_rra <= '1'; end if;
                     if reg_data_i(B_LCAM)  = '1' then j_lcam <= '1'; end if;
                  end if;
               when R_DCR  => if v_cr(B_RST) = '1' then r(R_DCR) <= reg_data_i and x"BFFF"; end if;
               when R_DCR2 => if v_cr(B_RST) = '1' then r(R_DCR2) <= reg_data_i and x"F017"; end if;
               when R_TCR  => r(R_TCR) <= reg_data_i and x"F000";
               when R_RCR  => r(R_RCR) <= reg_data_i and x"FFE0";
               when R_IMR  => r(R_IMR) <= reg_data_i and x"7FFF";
               when R_ISR  =>
                  -- write 1 to clear; clearing a set RBE re-reads the RRA (the host added buffers)
                  if reg_data_i(I_RBE) = '1' and v_isr(I_RBE) = '1' then j_rra <= '1'; end if;
                  v_isr := v_isr and not reg_data_i;
               when R_RSA | R_REA | R_RRP | R_RWP =>
                  if dw = '1' then r(v_r) <= reg_data_i and x"FFFC"; else r(v_r) <= reg_data_i and x"FFFE"; end if;
               when R_CAP0 | R_CAP1 | R_CAP2 | R_SR | R_MDT => null;
               when others => r(v_r) <= reg_data_i;
            end case;
         end if;

         -- the engine
         case es is
            when ES_IDLE =>
               if v_cr(B_RST) = '1' then
                  null;
               elsif j_lcam = '1' then
                  f_base <= unsigned(std_logic_vector'(r(R_URRA) & r(R_CDP)));
                  n_cnt  <= unsigned(r(R_CDC)(4 downto 0));
                  dl_lc  <= (others => '0');                   -- sonic-dmalat: the load's clock and its count
                  dl_lccdc <= r(R_CDC);
                  es     <= ES_LC_F0;
               elsif j_rra = '1' then
                  f_base <= unsigned(std_logic_vector'(r(R_URRA) & r(R_RRP)));
                  es     <= ES_RR_F0;
               elsif j_tx = '1' then
                  es     <= ES_TX_START;
               elsif v_cr(B_RXEN) = '1' and from_gray(r_head2) /= r_tail then
                  if rba_full = '1' then
                     es <= ES_RX_DROP;
                  else
                     r_addr <= r_tail & "00000000000";
                     f_n    <= (others => '0');
                     es     <= ES_RX_HDR;
                  end if;
               end if;

            when ES_DWAIT =>
               if d_go = '0' and d_busy = '0' then
                  f_val <= f_field(d_rdata, d_addr(1), dw);
                  es    <= es_ret;
               end if;

            -- load CAM: CDC entries at CDP (word 0 the index, 1..3 the address), then CE
            when ES_LC_F0 =>
               if n_cnt = 0 then field_rd(0, ES_LC_CE);
               else field_rd(0, ES_LC_F1); end if;
            when ES_LC_F1 => lc_idx <= to_integer(unsigned(f_val(3 downto 0))); field_rd(1, ES_LC_F2);
            when ES_LC_F2 => cam(lc_idx)(15 downto 0)  <= f_val; field_rd(2, ES_LC_F3);
            when ES_LC_F3 => cam(lc_idx)(31 downto 16) <= f_val; field_rd(3, ES_LC_NEXT);
            when ES_LC_NEXT =>
               cam(lc_idx)(47 downto 32) <= f_val;
               n_cnt  <= n_cnt - 1;
               if dw = '1' then f_base <= f_base + 16; else f_base <= f_base + 8; end if;
               es <= ES_LC_F0;
            when ES_LC_CE =>
               r(R_CE)  <= f_val;
               r(R_CDP) <= std_logic_vector(f_base(15 downto 0));
               r(R_CDC) <= (others => '0');
               es <= ES_LC_DONE;
            when ES_LC_DONE =>
               v_cr(B_LCAM) := '0';
               v_isr(I_LCD) := '1';
               j_lcam <= '0';
               dl_lcdur <= dl_lc(19 downto 4);                 -- sonic-dmalat: clocks / 16
               es <= ES_IDLE;

            -- read RRA: the next buffer's address and word count at RRP
            when ES_RR_F0 => field_rd(0, ES_RR_F1);
            when ES_RR_F1 => r(R_CRBA0) <= f_val; field_rd(1, ES_RR_F2);
            when ES_RR_F2 => r(R_CRBA1) <= f_val; field_rd(2, ES_RR_F3);
            when ES_RR_F3 => r(R_RBWC0) <= f_val; field_rd(3, ES_RR_DONE);
            when ES_RR_DONE =>
               r(R_RBWC1) <= f_val;
               if dw = '1' then v_rp := std_logic_vector(unsigned(r(R_RRP)) + 16);
               else v_rp := std_logic_vector(unsigned(r(R_RRP)) + 8); end if;
               if v_rp = r(R_REA) then v_rp := r(R_RSA); end if;
               r(R_RRP) <= v_rp;
               if v_rp = r(R_RWP) then v_isr(I_RBE) := '1'; end if;
               rba_full <= '0';
               v_cr(B_RRRA) := '0';
               j_rra <= '0';
               es <= ES_IDLE;

            -- transmit: the descriptor list from CTDA
            when ES_TX_START =>
               r(R_TTDA) <= r(R_CTDA);
               f_base <= unsigned(std_logic_vector'(r(R_UTDA) & r(R_CTDA)));
               tx_cnt <= (others => '0');
               if t_req = t_ack2 then                          -- the MAC is free: the TX RAM may be filled
                  es <= ES_TX_F0;
               end if;
            when ES_TX_F0 =>
               -- sonic-txcfg (2026-11-24): the config word's read a clock AFTER f_base is set. It
               -- used to be issued in ES_TX_START itself and so took the PREVIOUS descriptor's base
               -- (a signal assigned in the same clock): after the driver's LCAM that is the CAM
               -- descriptor + 16, whose "field 1" is the next word in its block - the RRA's first
               -- buffer pointer - and its bit 13 landed in TCR as CRCI: the loopback echo lost its
               -- last 4 data bytes, the ROM driver's self-test at open compared 83 bytes and failed,
               -- on every boot where that buffer's address had bit 13 set (sonicloop6/dma_fail1.txt:
               -- the read at $197334 = $7424, the echo "1990-" then zeros).
               field_rd(1, ES_TX_F1);
            when ES_TX_F1 =>
               r(R_TCR) <= (r(R_TCR) and x"0FFF") or (f_val and x"F000");
               v_isr(I_PINT) := f_val(T_PINT);
               field_rd(2, ES_TX_F2);
            when ES_TX_F2 => r(R_TPS) <= f_val; field_rd(3, ES_TX_F3);
            when ES_TX_F3 => r(R_TFC) <= f_val; n_cnt <= unsigned(f_val(4 downto 0)); field_rd(4, ES_TX_F4);
            when ES_TX_F4 => r(R_TSA0) <= f_val; field_rd(5, ES_TX_F5);
            when ES_TX_F5 => r(R_TSA1) <= f_val; field_rd(6, ES_TX_F6);
            when ES_TX_F6 =>
               r(R_TFS) <= f_val;
               b_addr <= unsigned(std_logic_vector'(r(R_TSA1) & r(R_TSA0)));
               b_left <= unsigned(f_val(11 downto 0));
               es <= ES_TX_FRAG;
            when ES_TX_FRAG =>
               -- a fragment: a longword of it at a time, its bytes into the TX RAM
               if b_left = 0 or tx_cnt >= 2047 then
                  if n_cnt <= 1 then es <= ES_TX_SEND;
                  else
                     -- the next fragment i = TFC - n_cnt + 1: its fields start at 4 + 3i
                     v_fi  := resize(unsigned(r(R_TFC)(4 downto 0)), 8) - resize(n_cnt, 8) + 1;
                     f_n   <= to_unsigned(4, 8) + (v_fi(6 downto 0) & '0') + v_fi;
                     n_cnt <= n_cnt - 1;
                     es    <= ES_TX_NEXTF0;
                  end if;
               else
                  d_go <= '1'; d_we <= '0'; d_addr <= std_logic_vector(b_addr(31 downto 2)) & "00";
                  es <= ES_DWAIT; es_ret <= ES_TX_BYTE;
                  v_k := 0;
               end if;
            when ES_TX_BYTE =>
               -- the bytes of the longword from the address on, one a clock
               v_k := to_integer(b_addr(1 downto 0));
               t_we   <= '1';
               t_addr <= tx_cnt(10 downto 0);
               t_data <= d_rdata(31 - 8 * v_k downto 24 - 8 * v_k);
               tx_cnt <= tx_cnt + 1;
               b_addr <= b_addr + 1;
               b_left <= b_left - 1;
               if v_k = 3 or b_left = 1 or tx_cnt = 2046 then es <= ES_TX_FRAG; end if;
            when ES_TX_NEXTF0 => field_rdn(f_n, ES_TX_NEXTF1);                 -- TSA0 of the next fragment
            when ES_TX_NEXTF1 => r(R_TSA0) <= f_val; field_rdn(f_n + 1, ES_TX_NEXTF2);
            when ES_TX_NEXTF2 => r(R_TSA1) <= f_val; field_rdn(f_n + 1, ES_TX_F6);
            when ES_TX_SEND =>
               if r(R_TCR)(T_CRCI) = '1' and tx_cnt >= 4 then
                  t_len <= tx_cnt(10 downto 0) - 4;             -- the data carries its own FCS: the MAC makes a fresh one
               else
                  t_len <= tx_cnt(10 downto 0);
               end if;
               if tx_cnt = 0 then
                  es <= ES_TX_STAT;                              -- nothing to send
               else
                  -- loopback (RCR LB0/LB1): the frame goes into the ring instead of the wire,
                  -- the status says the carrier was lost (QEMU), the received copy gets LBK
                  if r(R_RCR)(10 downto 9) /= "00" then
                     t_loop   <= '1';
                     lbk_pend <= '1';
                     r(R_TCR)(T_CRSL) <= '1';
                  else
                     t_loop <= '0';
                  end if;
                  es <= ES_TX_SEND2;
               end if;
            when ES_TX_SEND2 =>
               -- sonic-cdc (2026-11-07): the request toggle one core clock AFTER the length and the
               -- loopback flag. They used to change in one clock, and p_mac takes the toggle through
               -- three stages but the data through two: whenever the 50 MHz edge fell between the
               -- paths' delays, the MAC side acted on the PREVIOUS frame's length and flag - the
               -- Sonic driver's loopback self-test at open (a frame to itself, 50 ms) then failed on
               -- some boots (the frame went to the wire, or came back with the wrong length) and
               -- AppleTalk fell back to LocalTalk; a wire frame could go out with the previous
               -- frame's length. Now the data is stable for a full core clock before the toggle.
               t_req <= not t_req;
               es <= ES_TX_SENT;
            when ES_TX_SENT =>
               if t_ack2 = t_req then
                  n_tx <= n_tx + 1;
                  es <= ES_TX_STAT;
               end if;
            when ES_TX_STAT =>
               r(R_TCR)(T_PTX) <= '1';
               field_wr(0, (r(R_TCR) and x"0FFF") or x"0001", ES_TX_LINK);
            when ES_TX_LINK =>
               -- the link behind the last fragment: field 4 + 3 * TFC
               v_fi := resize(unsigned(r(R_TFC)(4 downto 0)), 8);
               f_n  <= to_unsigned(4, 8) + (v_fi(6 downto 0) & '0') + v_fi;
               es   <= ES_TX_LINKRD;
            when ES_TX_LINKRD => field_rdn(f_n, ES_TX_DONE);
            when ES_TX_DONE =>
               if f_val(0) = '1' and j_txr = '1' and v_cr(B_HTX) = '0' then
                  j_txr <= '0';                                    -- TXP came again: the host may have
                  es    <= ES_TX_LINKRD;                           -- cleared EOL behind our read - look again
               elsif f_val(0) = '1' or v_cr(B_HTX) = '1' then    -- EOL (or halted): the list is done
                  v_cr(B_TXP)   := '0';
                  v_isr(I_TXDN) := '1';
                  j_tx  <= '0';
                  j_txr <= '0';
                  -- "CTDA <- TXpktlink, loaded after all fragments have been read and successfully
                  -- transmitted; if the halt transmit command is issued the CTDA register is not
                  -- loaded" (3.5.3.1): the next TXP starts at the link's target - the slot the host
                  -- appends to (3.5.4)
                  if v_cr(B_HTX) = '0' then r(R_CTDA) <= f_val and x"FFFE"; end if;
                  es    <= ES_IDLE;
               else
                  r(R_CTDA) <= f_val and x"FFFE";
                  es <= ES_TX_START;
               end if;

            -- receive: a frame in the ring
            when ES_RX_HDR =>
               -- bytes 0..7 of the slot: the length, the destination (presented, read, taken: 3 clocks a byte)
               if r_q_v = '0' and r_v1 = '0' then
                  r_q_v <= '1';
               elsif r_v1 = '1' then
                  r_addr <= r_addr + 1;
                  f_n    <= f_n + 1;
                  case to_integer(f_n) is
                     when 0 => rx_len(11 downto 8) <= unsigned(r_q(3 downto 0));
                     when 1 => rx_len(7 downto 0) <= unsigned(r_q);
                     when 2 => rx_dst(7 downto 0) <= r_q;
                     when 3 => rx_dst(15 downto 8) <= r_q;
                     when 4 => rx_dst(23 downto 16) <= r_q;
                     when 5 => rx_dst(31 downto 24) <= r_q;
                     when 6 => rx_dst(39 downto 32) <= r_q;
                     when 7 => rx_dst(47 downto 40) <= r_q; es <= ES_RX_HDR2;
                     when others => null;
                  end case;
               end if;
            when ES_RX_HDR2 =>
               -- QEMU dp8393x_receive: clear the status bits, the padded length, too big?
               rx_stat <= r(R_RCR) and not x"01CF";              -- PRX, LBK, FAER, CRCR, LPKT, BC, MC
               if dw = '1' then rx_pad <= (rx_len + 3) and x"FFC"; else rx_pad <= (rx_len + 1) and x"FFE"; end if;
               es <= ES_RX_FILTER;
            when ES_RX_FILTER =>
               v_mc := rx_dst(0) = '1';
               v_ok := false;
               rx_type <= (others => '0');
               if r(R_RCR)(C_PRO) = '1' and not v_mc then
                  v_ok := true;
               elsif r(R_RCR)(C_AMC) = '1' and v_mc then
                  v_ok := true; rx_type(C_MC) <= '1';
               elsif r(R_RCR)(C_BRD) = '1' and rx_dst = x"FFFFFFFFFFFF" then
                  v_ok := true; rx_type(C_BC) <= '1';
               else
                  for i in 0 to 15 loop
                     if r(R_CE)(i) = '1' and cam(i) = rx_dst then v_ok := true; end if;
                  end loop;
               end if;
               v_rbwc := unsigned(std_logic_vector'(r(R_RBWC1) & r(R_RBWC0)));
               if not v_ok then
                  es <= ES_RX_DROP;
               elsif resize(rx_pad, 32) > (v_rbwc(30 downto 0) & '0') then
                  v_isr(I_RBAE) := '1';
                  rx_stat(C_LPKT) <= '1';
                  es <= ES_RX_END;                                -- (dropped: the RRA step still runs)
               else
                  f_base <= unsigned(std_logic_vector'(r(R_URDA) & (r(R_CRDA) and x"FFFE")));
                  if r(R_LLFA)(0) = '1' then es <= ES_RX_EOL;      -- still out of descriptors?
                  else es <= ES_RX_COPY; end if;
               end if;
            when ES_RX_EOL => field_rd(5, ES_RX_EOL2);
            when ES_RX_EOL2 =>
               r(R_LLFA) <= f_val;
               if f_val(0) = '1' then
                  es <= ES_RX_DROP;                               -- no descriptor: the frame is lost
               else
                  field_wr(6, x"0000", ES_RX_INUSE0);             -- the host linked more: in_use, move on
               end if;
            when ES_RX_INUSE0 =>
               r(R_CRDA) <= r(R_LLFA);
               f_base    <= unsigned(std_logic_vector'(r(R_URDA) & (r(R_LLFA) and x"FFFE")));
               es <= ES_RX_COPY;
            when ES_RX_COPY =>
               -- the frame from the slot (byte 2 on) into the buffer at CRBA: longwords with byte
               -- enables (the buffer may start at any even address; the padding bytes are not
               -- written - only the padded length counts)
               r(R_TRBA0) <= r(R_CRBA0);
               r(R_TRBA1) <= r(R_CRBA1);
               b_addr <= unsigned(std_logic_vector'(r(R_CRBA1) & r(R_CRBA0)));
               b_left <= rx_len;
               r_addr <= (r_tail & "00000000000") + 2;
               b_be   <= (others => '0');
               b_acc  <= (others => '1');
               es <= ES_RX_COPY2;
            when ES_RX_COPY2 =>
               -- the next byte: presented, read, then placed in its lane (ES_RX_COPY3)
               if b_left = 0 then
                  if b_be /= "0000" then es <= ES_RX_FLUSH; else es <= ES_RX_D0; end if;
               else
                  r_q_v <= '1';
                  es    <= ES_RX_COPY3;
               end if;
            when ES_RX_COPY3 =>
               if r_v1 = '1' then
                  v_k  := to_integer(b_addr(1 downto 0));
                  v_ac := b_acc;
                  v_ac(31 - 8 * v_k downto 24 - 8 * v_k) := r_q;
                  b_acc  <= v_ac;
                  b_be(3 - v_k) <= '1';
                  b_addr <= b_addr + 1;
                  b_left <= b_left - 1;
                  r_addr <= r_addr + 1;
                  es <= ES_RX_COPY2;
                  if v_k = 3 then                                  -- the longword is complete: write it
                     d_go <= '1'; d_we <= '1'; d_addr <= std_logic_vector(b_addr(31 downto 2)) & "00";
                     d_be <= b_be or "0001"; d_wdata <= v_ac;
                     b_be  <= (others => '0');
                     b_acc <= (others => '1');
                     es <= ES_DWAIT; es_ret <= ES_RX_COPY2;
                  end if;
               end if;
            when ES_RX_FLUSH =>
               d_go <= '1'; d_we <= '1'; d_addr <= std_logic_vector(b_addr(31 downto 2)) & "00";
               d_be <= b_be; d_wdata <= b_acc;
               b_be <= (others => '0');
               es <= ES_DWAIT; es_ret <= ES_RX_D0;
            when ES_RX_D0 =>
               -- the buffer pointer and count, the last-packet test, the status
               v_ac := std_logic_vector(unsigned(std_logic_vector'(r(R_CRBA1) & r(R_CRBA0))) + rx_pad);
               r(R_CRBA0) <= v_ac(15 downto 0);
               r(R_CRBA1) <= v_ac(31 downto 16);
               v_rbwc := unsigned(std_logic_vector'(r(R_RBWC1) & r(R_RBWC0))) - resize(rx_pad(11 downto 1), 32);
               r(R_RBWC0) <= std_logic_vector(v_rbwc(15 downto 0));
               r(R_RBWC1) <= std_logic_vector(v_rbwc(31 downto 16));
               v_st := rx_stat or rx_type;
               v_st(C_PRX) := '1';
               if lbk_pend = '1' then v_st(C_LBK) := '1'; lbk_pend <= '0'; end if;
               if v_rbwc < resize(unsigned(r(R_EOBC)), 32) then v_st(C_LPKT) := '1'; end if;
               rx_stat <= v_st;
               r(R_RCR) <= v_st;
               f_base <= unsigned(std_logic_vector'(r(R_URDA) & (r(R_CRDA) and x"FFFE")));
               field_wr(0, v_st, ES_RX_D1);
            when ES_RX_D1 => field_wr(1, std_logic_vector(resize(rx_len, 16)), ES_RX_D2);
            when ES_RX_D2 => field_wr(2, r(R_TRBA0), ES_RX_D3);
            when ES_RX_D3 => field_wr(3, r(R_TRBA1), ES_RX_D4);
            when ES_RX_D4 => field_wr(4, r(R_RSC), ES_RX_LINK);
            when ES_RX_LINK => field_rd(5, ES_RX_LINK2);
            when ES_RX_LINK2 =>
               r(R_LLFA) <= f_val;
               if f_val(0) = '1' then
                  v_isr(I_RDE) := '1';
                  es <= ES_RX_END;
               else
                  field_wr(6, x"0000", ES_RX_INUSE);
               end if;
            when ES_RX_INUSE =>
               r(R_CRDA) <= r(R_LLFA);
               es <= ES_RX_END;
            when ES_RX_END =>
               -- the packet is in the host's hands (PKTRX with every packet, as the datasheet says;
               -- QEMU raises it only when it moves on to the next descriptor)
               r(R_RSC) <= r(R_RSC)(15 downto 8) & std_logic_vector(unsigned(r(R_RSC)(7 downto 0)) + 1);
               v_isr(I_PKTRX) := '1';
               n_rx <= n_rx + 1;
               if rx_stat(C_LPKT) = '1' then
                  if r(R_RRP) = r(R_RWP) then rba_full <= '1';
                  else j_rra <= '1'; end if;
               end if;
               es <= ES_RX_DROP;
            when ES_RX_DROP =>
               r_tail <= r_tail + 1;                              -- the slot is free
               es <= ES_IDLE;
         end case;

         r(R_CR)  <= v_cr;
         r(R_ISR) <= v_isr;
         if (v_isr and r(R_IMR)) /= x"0000" then irq <= '1'; else irq <= '0'; end if;
         r_tail_g <= to_gray(r_tail);

         -- the TX RAM's write port
         if t_we = '1' then
            txram(to_integer(t_addr)) <= t_data;
         end if;

         if rst_i = '1' then
            dl_lcdur <= (others => '0'); dl_lccdc <= (others => '0');
            r <= C_INIT;
            es <= ES_IDLE; es_ret <= ES_IDLE;
            j_tx <= '0'; j_rra <= '0'; j_lcam <= '0';
            rba_full <= '0';
            irq <= '0';
            r_tail <= (others => '0');
            wt_acc <= (others => '0');
            lbk_pend <= '0';
            t_req  <= '0';                                       -- sonic-stale2: with t_ack on the MAC's side
         end if;
      end if;
   end process p_main;

   ---------------------------------------------------------------------------
   -- the MAC side (clk50): frames into the ring, the TX RAM out
   ---------------------------------------------------------------------------
   -- the TX RAM's read port: the MAC's address, or the loopback copy's
   t_raddr <= tx_addr_i when ls = L_IDLE else l_raddr;
   p_txram : process (clk50_i)
   begin
      if rising_edge(clk50_i) then
         l_q <= txram(to_integer(t_raddr));
      end if;
   end process p_txram;
   tx_data_o <= l_q;
   tx_start_o <= m_tx_start;
   tx_len_o   <= e_len;

   p_mac : process (clk50_i)
      variable v_tail : unsigned(2 downto 0);
   begin
      if rising_edge(clk50_i) then
         w_tail1 <= r_tail_g; w_tail2 <= w_tail1;
         rxen_m1 <= r(R_CR)(B_RXEN); rxen_m <= rxen_m1;
         rst_m1  <= rst_i;           rst_m  <= rst_m1;
         lb_m1   <= r(R_RCR)(10) or r(R_RCR)(9); lb_m <= lb_m1;
         e_req1  <= t_req;    e_req2  <= e_req1;    e_req3 <= e_req2;
         e_len1  <= t_len;    e_len   <= e_len1;
         e_loop1 <= t_loop;   e_loop  <= e_loop1;
         v_tail  := from_gray(w_tail2);
         w_head_g <= to_gray(w_head);
         w_we    <= '0';

         -- TX: the request toggle starts the MAC; the end of the frame (and its gap) toggles the
         -- ack. In loopback the frame is copied into the ring instead (no size limits: a test
         -- frame may be short), with four bytes in place of the FCS
         m_tx_start <= '0';
         if e_req3 /= e_req2 then
            if e_loop = '1' then
               ls       <= L_COPY;
               l_n      <= (others => '0');
               l_raddr  <= (others => '0');
            else
               m_tx_start <= '1';
               e_run      <= '1';
            end if;
         elsif e_run = '1' and m_tx_start = '0' and tx_busy_i = '0' then
            e_run <= '0';
            t_ack <= not t_ack;
         end if;
         case ls is
            when L_IDLE => null;
            when L_COPY =>
               -- l_q holds the byte of l_raddr - 1 from the second clock on
               l_raddr <= l_raddr + 1;
               if l_raddr /= 0 then
                  w_we   <= '1';
                  w_addr <= (w_head & "00000000000") + resize(l_n, 14) + 2;
                  w_data <= l_q;
                  l_n    <= l_n + 1;
                  if l_n + 1 = resize(e_len, 12) then ls <= L_FCS; end if;
               end if;
            when L_FCS =>
               w_we   <= '1';
               w_addr <= (w_head & "00000000000") + resize(l_n, 14) + 2;
               w_data <= x"00";
               l_n    <= l_n + 1;
               if l_n + 1 = resize(e_len, 12) + 4 then ls <= L_LEN0; end if;
            when L_LEN0 =>
               w_we   <= '1';
               w_addr <= w_head & "00000000000";
               w_data <= "0000" & std_logic_vector(l_n(11 downto 8));
               ls     <= L_LEN1;
            when L_LEN1 =>
               w_we   <= '1';
               w_addr <= (w_head & "00000000000") + 1;
               w_data <= std_logic_vector(l_n(7 downto 0));
               ls     <= L_COMMIT;
            when L_COMMIT =>
               if w_head + 1 /= v_tail then w_head <= w_head + 1; end if;   -- (no room: the frame is lost)
               t_ack  <= not t_ack;
               ls     <= L_IDLE;
         end case;

         -- RX: every byte of a frame into the slot at the head (from byte 2), the length first
         case ws is
            when W_IDLE =>
               if rx_start_i = '1' then
                  ws     <= W_FRAME;
                  w_n    <= (others => '0');
                  w_long <= '0';
               end if;
            when W_FRAME =>
               if rx_valid_i = '1' then
                  if w_n = 1518 then
                     w_long <= '1';
                  else
                     w_n    <= w_n + 1;
                     w_we   <= '1';
                     w_addr <= (w_head & "00000000000") + resize(w_n, 14) + 2;
                     w_data <= rx_byte_i;
                  end if;
               end if;
               if rx_end_i = '1' then
                  -- sonic-stale (2026-11-17): a frame that ends while the receiver is disabled is
                  -- dropped, as the real chip receives nothing then. Before, the ring kept every
                  -- frame from the wire through a reset and a boot (a minute of the LAN's
                  -- broadcasts, up to 7), and at the driver's RXEN the engine delivered them
                  -- first: the load-CAM waited behind one (139 polls on the trace of a failed
                  -- EtherTalk start, 2026-11-16) and the self-test's loopback copy found no free
                  -- slot while the backlog drained - lost, no echo, "LocalTalk will be used"
                  -- sonic-lbwire (2026-11-17): in a loopback mode the real chip hears only its own
                  -- transmitter; the model kept receiving the wire. The ROM driver's self-test at
                  -- open (three loopback frames to itself, 50 ms each, broadcasts accepted) took a
                  -- LAN broadcast for its echo - a 558-byte one on the test app's board run - and
                  -- failed: "LocalTalk will be used" on every other boot of a busy LAN (the
                  -- November 7 mode, back since). Wire frames are dropped while LB1/LB0 is set.
                  if rx_ok_i = '0' or w_long = '1' or w_n < 64 or w_head + 1 = v_tail or rxen_m = '0' or lb_m = '1' then
                     ws <= W_IDLE;                                   -- bad FCS, runt, giant, no room, the receiver off, or loopback
                  else
                     ws <= W_LEN0;
                  end if;
               end if;
            when W_LEN0 =>
               w_we   <= '1';
               w_addr <= w_head & "00000000000";
               w_data <= "0000" & std_logic_vector(w_n(11 downto 8));
               ws     <= W_LEN1;
            when W_LEN1 =>
               w_we   <= '1';
               w_addr <= (w_head & "00000000000") + 1;
               w_data <= std_logic_vector(w_n(7 downto 0));
               ws     <= W_COMMIT;
            when W_COMMIT =>
               w_head <= w_head + 1;
               ws     <= W_IDLE;
         end case;

         if w_we = '1' then
            ring(to_integer(w_addr)) <= w_data;
         end if;

         -- sonic-stale2 (2026-11-17): the Macintosh's reset resets this side too (rst_m), not
         -- only the Ethernet clock's. Before, the engine's side came back with t_req = 0 and
         -- r_tail = 0 while t_ack and w_head kept the previous session's values: after a
         -- session that had sent an odd number of frames the engine waited forever for "the
         -- MAC is free" (t_req = t_ack2) at its first transmit - the self-test's frame never
         -- went out, no echo, "LocalTalk will be used" on every other boot (tb_sonic's case)
         if rst50_i = '1' or rst_m = '1' then
            ws     <= W_IDLE;
            ls     <= L_IDLE;
            w_head <= (others => '0');
            e_run  <= '0';
            t_ack  <= '0';
         end if;
      end if;
   end process p_mac;

end architecture synthesis;
