---------------------------------------------------------------------------------------------------------
-- MegaMac: the Macintosh memory in the board SDRAM (MEGA65 R4/R5/R6)
--
-- Derived from Megamiga's amiga_sdram.vhd (Johan Smolinski, 2026, GPL v3): the same Minimig
-- sdram_ctrl.v at 113.5 MHz, 16 states per 7 MHz slot (re-synchronised to c7m_i), the same
-- 16-bit CPU port (misaligned accesses), fp port (the AP68040 island: aligned longs and line
-- fills) and dm port (IDE DMA). Gone: the Amiga chipset port, scrub, cartridges, floppy port.
--
-- SDRAM layout (bytes): 0 .. 1 MB the Macintosh ROM (the island and mac_bus alias it to
-- $40800000.. and, after reset, to 0), 1 MB .. 64 MB the Macintosh RAM ($00000000..), so the
-- CPU address + 1 MB is the SDRAM address and the island's fp_addr already carries it.
--
-- ROM loader (maintenance writer): the QNICE Shell streams the ROM file byte by byte into this
-- device (C_DEV_MAC_ROM, byte address = file offset, the even byte is the high byte). Pairs of
-- bytes cross to the core clock through a FIFO and are written through the controller's
-- chipset port, every word presented for 8 core clocks (2 slots) then 8 idle clocks (refresh).
-- 1 MB = 524288 words; a shorter ROM leaves the rest as it was.
---------------------------------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library xpm;
use xpm.vcomponents.all;

entity mac_sdram is
   port (
      clk_i          : in    std_logic;                      -- core clock (28.375 MHz)
      clk4x_i        : in    std_logic;                      -- 113.5 MHz, from the same MMCM
      rst_i          : in    std_logic;                      -- clock-generator reset only
      c7m_i          : in    std_logic;                      -- amiga_clk c1 (7 MHz phase)

      -- 16-bit CPU port (mac_bus: the misaligned accesses), core clock
      fram_sel_i     : in    std_logic;
      fram_state_i   : in    std_logic_vector(1 downto 0);   -- busstate (3 = write)
      fram_addr_i    : in    std_logic_vector(25 downto 1);   -- SDRAM word address (bank 24:23, 25 = column bit 9)
      fram_uds_n_i   : in    std_logic;
      fram_lds_n_i   : in    std_logic;
      fram_data_i    : in    std_logic_vector(15 downto 0);
      fram_data_o    : out   std_logic_vector(15 downto 0);
      fram_ready_o   : out   std_logic;
      cpu_reset_n_i  : in    std_logic;                      -- clears the controller's CPU read cache
      cpu_cacr_i     : in    std_logic_vector(3 downto 0);

      -- fp port (the island: aligned longs, line fills), toggle handshake
      fp_req_i       : in    std_logic := '0';
      fp_we_i        : in    std_logic := '0';
      fp_line_i      : in    std_logic := '0';
      fp_addr_i      : in    std_logic_vector(25 downto 2) := (others => '0');
      fp_be_i        : in    std_logic_vector(3 downto 0) := (others => '0');
      fp_data_i      : in    std_logic_vector(31 downto 0) := (others => '0');
      fp_wline_i     : in    std_logic_vector(95 downto 0) := (others => '0');   -- (lat3) a line write's longwords 1..3
      fp_data_o      : out   std_logic_vector(127 downto 0);
      fp_ack_o       : out   std_logic;

      -- dm port (ide_board DMA), the same protocol
      dm_req_i       : in    std_logic := '0';
      dm_we_i        : in    std_logic := '0';
      dm_line_i      : in    std_logic := '0';
      dm_addr_i      : in    std_logic_vector(25 downto 2) := (others => '0');
      dm_be_i        : in    std_logic_vector(3 downto 0) := (others => '0');
      dm_data_i      : in    std_logic_vector(31 downto 0) := (others => '0');
      dm_ack_o       : out   std_logic;
      dm_data_o      : out   std_logic_vector(127 downto 0);   -- (ram-copy) the DMA port's own copy of the line read

      -- ROM loader: QNICE device (QNICE clock)
      qnice_clk_i    : in    std_logic;
      qnice_rst_i    : in    std_logic;
      qnice_addr_i   : in    std_logic_vector(27 downto 0);  -- byte address = file offset
      qnice_data_i   : in    std_logic_vector(15 downto 0);
      qnice_ce_i     : in    std_logic;
      qnice_we_i     : in    std_logic;
      qnice_wait_o   : out   std_logic;
      rom_busy_o     : out   std_logic;                      -- core clock: words still in flight
      -- 2026-12-11: the hardware ROM loader's words (mac_romload.vhd, core clock): a word with
      -- its ROM word address, taken into the writer when ld_rdy_o (one at a time)
      ld_we_i        : in    std_logic := '0';
      ld_addr_i      : in    std_logic_vector(18 downto 0) := (others => '0');
      ld_data_i      : in    std_logic_vector(15 downto 0) := (others => '0');
      ld_rdy_o       : out   std_logic;
      -- MegaMac 2026-10-27 (ramrd): the firmware reads the SDRAM a word at a time through
      -- the chipset port - window 0xFFFE of the ROM device: word 0 = the SDRAM byte address
      -- bits 15..0 (a Macintosh address + 1 MB; bit 0 ignored), word 1 = bits 24..16, a
      -- write to word 2 starts the read; read word 2 = 1 when done, word 3 = the word
      qnice_rd_ce_i  : in    std_logic := '0';
      qnice_rd_data_o : out  std_logic_vector(15 downto 0);

      -- SDRAM pins
      sdram_clk_o    : out   std_logic;
      sdram_cke_o    : out   std_logic;
      sdram_ras_n_o  : out   std_logic;
      sdram_cas_n_o  : out   std_logic;
      sdram_we_n_o   : out   std_logic;
      sdram_cs_n_o   : out   std_logic;
      sdram_ba_o     : out   std_logic_vector(1 downto 0);
      sdram_a_o      : out   std_logic_vector(12 downto 0);
      sdram_dqml_o   : out   std_logic;
      sdram_dqmh_o   : out   std_logic;
      sdram_dq_io    : inout std_logic_vector(15 downto 0)
   );
end entity mac_sdram;

architecture synthesis of mac_sdram is

   component sdram_ctrl is
      port (
         sysclk         : in    std_logic;
         c_7m           : in    std_logic;
         reset_n        : in    std_logic;
         cache_rst      : in    std_logic;
         cache_inhibit  : in    std_logic;
         cpu_cache_ctrl : in    std_logic_vector(3 downto 0);
         sd_addr        : out   std_logic_vector(12 downto 0);
         sd_ba          : out   std_logic_vector(1 downto 0);
         sd_cs          : out   std_logic;
         sd_we          : out   std_logic;
         sd_ras         : out   std_logic;
         sd_cas         : out   std_logic;
         sd_dqm         : out   std_logic_vector(1 downto 0);
         sd_data        : inout std_logic_vector(15 downto 0);
         sd_clk         : out   std_logic;
         sd_cke         : out   std_logic;
         chipAddr       : in    std_logic_vector(25 downto 1);
         chipL          : in    std_logic;
         chipU          : in    std_logic;
         chipRW         : in    std_logic;
         chipDMA        : in    std_logic;
         chipWR         : in    std_logic_vector(15 downto 0);
         chipRD         : out   std_logic_vector(15 downto 0);
         chip48         : out   std_logic_vector(47 downto 0);
         cpuAddr        : in    std_logic_vector(25 downto 1);
         cpuCS          : in    std_logic;
         cpustate       : in    std_logic_vector(1 downto 0);
         cpuL           : in    std_logic;
         cpuU           : in    std_logic;
         cpuWR          : in    std_logic_vector(15 downto 0);
         cpuRD          : out   std_logic_vector(15 downto 0);
         ramready       : out   std_logic;
         flpReq         : in    std_logic;
         flpAddr        : in    std_logic_vector(22 downto 1);
         flpWE          : in    std_logic;
         flpL           : in    std_logic;
         flpU           : in    std_logic;
         flpWR          : in    std_logic_vector(15 downto 0);
         flpRD          : out   std_logic_vector(15 downto 0);
         flpAck         : out   std_logic;
         fpReq          : in    std_logic;
         fpWE           : in    std_logic;
         fpLine         : in    std_logic;
         fpAddr         : in    std_logic_vector(25 downto 2);
         fpBE           : in    std_logic_vector(3 downto 0);
         fpWR           : in    std_logic_vector(31 downto 0);
         fpWL           : in    std_logic_vector(95 downto 0);
         fpRD           : out   std_logic_vector(127 downto 0);
         fpAck          : out   std_logic;
         dmReq          : in    std_logic;
         dmWE           : in    std_logic;
         dmLine         : in    std_logic;
         dmAddr         : in    std_logic_vector(25 downto 2);
         dmBE           : in    std_logic_vector(3 downto 0);
         dmWR           : in    std_logic_vector(31 downto 0);
         dmAck          : out   std_logic;
         dmRD           : out   std_logic_vector(127 downto 0)
      );
   end component sdram_ctrl;

   constant C_HOLD      : natural := 8;                              -- core clocks per writer phase

   -- chipset port of the controller: only the maintenance writer uses it
   signal c_addr    : std_logic_vector(25 downto 1);   -- (2026-11-06: 25 bits, the read window reaches all 64 MB)
   signal c_data    : std_logic_vector(15 downto 0);
   signal c_u, c_l  : std_logic;
   signal c_rw      : std_logic;
   signal c_dma     : std_logic;

   -- maintenance writer (core clock)
   type t_mstate is (M_IDLE, M_WRITE, M_GAP, M_READ, M_RDWAIT);
   signal m_state   : t_mstate := M_IDLE;
   signal m_cnt     : natural range 0 to C_HOLD - 1 := 0;
   signal m_active  : std_logic := '0';
   signal m_addr    : std_logic_vector(18 downto 0) := (others => '0');   -- ROM word address
   signal m_data    : std_logic_vector(15 downto 0) := (others => '0');

   -- ROM loader FIFO: {word address 18:0, data 15:0}
   signal q_hi      : std_logic_vector(7 downto 0) := (others => '0');
   signal q_wr_en   : std_logic := '0';
   signal q_din     : std_logic_vector(34 downto 0) := (others => '0');
   signal q_full    : std_logic;
   signal q_wr_rst_busy : std_logic;
   signal f_rd_en   : std_logic;
   signal f_dout    : std_logic_vector(34 downto 0);
   signal f_empty   : std_logic;
   signal f_rd_rst_busy : std_logic;
   signal ld_v      : std_logic := '0';                                   -- the loader's word waits
   signal ld_addr   : std_logic_vector(18 downto 0) := (others => '0');
   signal ld_data   : std_logic_vector(15 downto 0) := (others => '0');

   signal reset_n    : std_logic;
   signal fram_ready : std_logic;
   signal ram_cs     : std_logic := '0';
   signal cyc        : std_logic := '0';
   signal div        : unsigned(3 downto 0) := (others => '0');
   signal c7m_d      : std_logic := '0';
   signal chip48_unused : std_logic_vector(47 downto 0);
   signal chiprd    : std_logic_vector(15 downto 0);
   -- the read window (ramrd): QNICE side, the go toggle crossing to the core clock and the
   -- done toggle back; the data is read only once done, so it holds still
   signal rq_addr   : std_logic_vector(25 downto 1) := (others => '0');
   signal rq_go     : std_logic := '0';                                   -- QNICE clock
   signal rq_go_s   : std_logic_vector(2 downto 0) := (others => '0');    -- core clock
   signal rd_done   : std_logic := '0';                                   -- core clock
   signal rd_done_s : std_logic_vector(2 downto 0) := (others => '0');    -- QNICE clock
   signal rd_data   : std_logic_vector(15 downto 0) := (others => '0');
   signal rd_seen   : std_logic := '0';                                   -- core clock: rq_go as last served
   signal rd_hold   : natural range 0 to 2 * C_HOLD := 0;
   attribute async_reg : string;
   attribute async_reg of rq_go_s : signal is "true";
   attribute async_reg of rd_done_s : signal is "true";
   signal rd_addr_c : std_logic_vector(25 downto 1) := (others => '0');   -- core clock copy (read after the go crossed)
   signal flprd_unused  : std_logic_vector(15 downto 0);
   signal flpack_unused : std_logic;

begin

   reset_n      <= not rst_i;
   qnice_wait_o <= q_full or q_wr_rst_busy;
   -- MegaMac 2026-10-30: the WRITER's states only. The read window (ramrd) also runs on
   -- m_state, and rom_busy holds the Macintosh in RESET (mega65.vhd main_rom_hold ->
   -- main.vhd mac_rst): every 'R' word read by the firmware reset the running Mac for a
   -- microsecond - the "restarts by itself" of the flood runs and the ROM-init hangs
   -- after them (the reset pulses hit the ROM's startup, which then polls a device that
   -- was reset under it). A read needs no hold: it only takes chipset slots.
   rom_busy_o   <= '1' when f_empty = '0' or ld_v = '1' or m_state = M_WRITE or m_state = M_GAP else '0';
   ld_rdy_o     <= not ld_v;

   -- ROM loader, QNICE side: pair the bytes, push the words. The QNICE writes a byte every
   -- few of its clocks; the FIFO (drained at one word per 16 core clocks) never fills,
   -- qnice_wait_o covers it anyway. Offsets beyond 1 MB wrap (the Shell never sends them).
   p_qnice_bytes : process (qnice_clk_i)
   begin
      if falling_edge(qnice_clk_i) then
         q_wr_en <= '0';
         if qnice_ce_i = '1' and qnice_we_i = '1' and q_full = '0' and q_wr_rst_busy = '0' then
            if qnice_addr_i(0) = '0' then
               q_hi <= qnice_data_i(7 downto 0);                       -- even byte: high byte
            else
               q_din   <= qnice_addr_i(19 downto 1) & q_hi & qnice_data_i(7 downto 0);
               q_wr_en <= '1';
            end if;
         end if;
      end if;
   end process p_qnice_bytes;

   i_rom_fifo : xpm_fifo_async
      generic map (
         FIFO_MEMORY_TYPE    => "distributed",
         FIFO_WRITE_DEPTH    => 16,
         WRITE_DATA_WIDTH    => 35,
         READ_DATA_WIDTH     => 35,
         READ_MODE           => "fwft",
         FIFO_READ_LATENCY   => 0,
         CDC_SYNC_STAGES     => 2,
         RELATED_CLOCKS      => 0,
         USE_ADV_FEATURES    => "0000",
         WAKEUP_TIME         => 0
      )
      port map (
         sleep         => '0',
         rst           => qnice_rst_i,
         wr_clk        => qnice_clk_i,
         wr_en         => q_wr_en,
         din           => q_din,
         full          => q_full,
         wr_rst_busy   => q_wr_rst_busy,
         rd_clk        => clk_i,
         rd_en         => f_rd_en,
         dout          => f_dout,
         empty         => f_empty,
         rd_rst_busy   => f_rd_rst_busy,
         injectsbiterr => '0',
         injectdbiterr => '0'
      ); -- i_rom_fifo

   f_rd_en <= '1' when m_state = M_IDLE and f_empty = '0' and f_rd_rst_busy = '0' else '0';

   -- Maintenance writer (core clock): one ROM word per 16 clocks through the chipset port
   p_maint : process (clk_i)
   begin
      if rising_edge(clk_i) then
         case m_state is
            when M_IDLE =>
               m_active <= '0';
               if f_rd_en = '1' then
                  m_addr   <= f_dout(34 downto 16);
                  m_data   <= f_dout(15 downto 0);
                  m_active <= '1';
                  m_cnt    <= C_HOLD - 1;
                  m_state  <= M_WRITE;
               elsif ld_v = '1' then                                   -- the hardware loader's word (2026-12-11)
                  m_addr   <= ld_addr;
                  m_data   <= ld_data;
                  ld_v     <= '0';
                  m_active <= '1';
                  m_cnt    <= C_HOLD - 1;
                  m_state  <= M_WRITE;
               elsif rq_go_s(2) /= rd_seen and f_empty = '1' then      -- ramrd: a read
                  rd_seen   <= rq_go_s(2);
                  rd_addr_c <= rq_addr;
                  rd_hold   <= 2 * C_HOLD;
                  m_state   <= M_READ;
               end if;
            when M_READ =>                                           -- the address on the port for two slots
               if rd_hold = 0 then
                  rd_hold <= 2 * C_HOLD;
                  m_state <= M_RDWAIT;
               else
                  rd_hold <= rd_hold - 1;
               end if;
            when M_RDWAIT =>                                         -- chipRD settled: take it, answer
               if rd_hold = 0 then
                  rd_data <= chiprd;
                  rd_done <= not rd_done;
                  m_state <= M_IDLE;
               else
                  rd_hold <= rd_hold - 1;
               end if;
            when M_WRITE =>
               if m_cnt = 0 then
                  m_active <= '0';
                  m_cnt    <= C_HOLD - 1;
                  m_state  <= M_GAP;
               else
                  m_cnt <= m_cnt - 1;
               end if;
            when M_GAP =>                                            -- idle slots: refresh
               if m_cnt = 0 then
                  m_state <= M_IDLE;
               else
                  m_cnt <= m_cnt - 1;
               end if;
         end case;
         rq_go_s <= rq_go_s(1 downto 0) & rq_go;
         if ld_we_i = '1' and ld_v = '0' then                          -- (ld_v is cleared only in M_IDLE above)
            ld_v    <= '1';
            ld_addr <= ld_addr_i;
            ld_data <= ld_data_i;
         end if;
         if rst_i = '1' then
            m_state  <= M_IDLE;
            m_active <= '0';
            ld_v     <= '0';
            rd_seen  <= rq_go_s(2);
         end if;
      end if;
   end process p_maint;

   -- the chipset port: the writer's word (bank 0, the first MB), the read window's address
   -- (a read: strobes on, the port's write enable off) or idle
   c_addr <= rd_addr_c when m_state = M_READ or m_state = M_RDWAIT else "000000" & m_addr;
   c_data <= m_data;
   c_u    <= '0' when m_active = '1' or m_state = M_READ or m_state = M_RDWAIT else '1';
   c_l    <= '0' when m_active = '1' or m_state = M_READ or m_state = M_RDWAIT else '1';
   c_rw   <= '0' when m_active = '1' else '1';
   c_dma  <= '0' when m_state = M_READ or m_state = M_RDWAIT else '1';   -- (the controller runs a chipset slot on ~chipDMA | ~chipRW: a read needs DMA low)

   -- the read window, QNICE side (ramrd)
   p_qnice_rd : process (qnice_clk_i)
   begin
      if falling_edge(qnice_clk_i) then
         rd_done_s <= rd_done_s(1 downto 0) & rd_done;
         if qnice_rd_ce_i = '1' and qnice_we_i = '1' then
            case qnice_addr_i(3 downto 0) is
               when x"0"   => rq_addr(15 downto 1)  <= qnice_data_i(15 downto 1);   -- an SDRAM BYTE address, bit 0 ignored
               when x"1"   => rq_addr(25 downto 16) <= qnice_data_i(9 downto 0);   -- (2026-11-06: bit 25 = the upper 32 MB; the Macintosh's RAM ends at SDRAM byte 61 MB)
               when x"2"   => rq_go <= not rq_go;
               when others => null;
            end case;
         end if;
         if qnice_rst_i = '1' then
            rq_go <= '0';
         end if;
      end if;
   end process p_qnice_rd;
   qnice_rd_data_o <= x"000" & "000" & (rd_done_s(2) xnor rq_go) when qnice_addr_i(3 downto 0) = x"2" else   -- done: the toggles agree
                      rd_data when qnice_addr_i(3 downto 0) = x"3" else
                      x"0000";

   -- the 16-bit CPU port's chip select, as for the TG68K/AP68040 in amiga_sdram: it drops for
   -- one fast clock after ready so the controller does not restart the access
   fram_ready_o <= fram_ready;
   p_ram_cs : process (clk4x_i)
   begin
      if rising_edge(clk4x_i) then
         div   <= div + 1;
         c7m_d <= c7m_i;
         if c7m_d = '0' and c7m_i = '1' then
            div <= to_unsigned(3, 4);
         end if;
         if div(1 downto 0) = "00" then
            cyc <= '1';
         else
            cyc <= '0';
         end if;
         ram_cs <= not (fram_ready and cyc) and fram_sel_i;
      end if;
   end process p_ram_cs;

   i_sdram_ctrl : sdram_ctrl
      port map (
         sysclk         => clk4x_i,
         c_7m           => c7m_i,
         reset_n        => reset_n,
         cache_rst      => cpu_reset_n_i,
         cache_inhibit  => '0',
         cpu_cache_ctrl => cpu_cacr_i,
         sd_addr        => sdram_a_o,
         sd_ba          => sdram_ba_o,
         sd_cs          => sdram_cs_n_o,
         sd_we          => sdram_we_n_o,
         sd_ras         => sdram_ras_n_o,
         sd_cas         => sdram_cas_n_o,
         sd_dqm(1)      => sdram_dqmh_o,
         sd_dqm(0)      => sdram_dqml_o,
         sd_data        => sdram_dq_io,
         sd_clk         => sdram_clk_o,
         sd_cke         => sdram_cke_o,
         chipAddr       => c_addr,
         chipL          => c_l,
         chipU          => c_u,
         chipRW         => c_rw,
         chipDMA        => c_dma,
         chipWR         => c_data,
         chipRD         => chiprd,
         chip48         => chip48_unused,
         cpuAddr        => fram_addr_i,
         cpuCS          => ram_cs,
         cpustate       => fram_state_i,
         cpuL           => fram_lds_n_i,
         cpuU           => fram_uds_n_i,
         cpuWR          => fram_data_i,
         cpuRD          => fram_data_o,
         ramready       => fram_ready,
         flpReq         => '0',
         flpAddr        => (others => '0'),
         flpWE          => '0',
         flpL           => '1',
         flpU           => '1',
         flpWR          => (others => '0'),
         flpRD          => flprd_unused,
         flpAck         => flpack_unused,
         fpReq          => fp_req_i,
         fpWE           => fp_we_i,
         fpLine         => fp_line_i,
         fpAddr         => fp_addr_i,
         fpBE           => fp_be_i,
         fpWR           => fp_data_i,
         fpWL           => fp_wline_i,
         fpRD           => fp_data_o,
         fpAck          => fp_ack_o,
         dmReq          => dm_req_i,
         dmWE           => dm_we_i,
         dmLine         => dm_line_i,
         dmAddr         => dm_addr_i,
         dmBE           => dm_be_i,
         dmWR           => dm_data_i,
         dmAck          => dm_ack_o,
         dmRD           => dm_data_o
      ); -- i_sdram_ctrl

end architecture synthesis;
