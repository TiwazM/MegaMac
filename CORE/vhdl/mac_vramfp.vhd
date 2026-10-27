----------------------------------------------------------------------------------
-- MegaMac: the VRAM through the CPU's fast port (M5, 2026-10-27)
--
-- Every QuickDraw pixel used to be two 16-bit bus cycles through the island's slow
-- path, each waiting for the clock-domain handshake (~12 CPU clocks a longword, the
-- same for a read), while the VRAM side was already posted and write-combining.
-- Now the island sends an aligned access to the 2 MB VRAM window ($F9000000-
-- $F91FFFFF) through its fast port like a RAM access: the island processes every
-- transaction from ONE ordered queue, so a VRAM read behind posted VRAM writes
-- stays behind them. Such an access uses the port's data lines (fp_we/addr/be/
-- wdata, fp_addr(25) set: ap040_island.v e_mvram) with its OWN request and ack
-- toggles (fpv_req/fpv_ack) and a 32-bit answer (fpv_rdata), so mac_sdram's request
-- register is never touched: a first version derived the SDRAM's request from the
-- island's with combinational logic, which the SDRAM controller samples from its
-- 113 MHz clock - a glitch there was a phantom request, a corrupted RAM test and the
-- chimes of death (2026-10-27, 01:00).
--
-- A VRAM request is served as one or two 16-bit accesses of the pixel expander /
-- rtg_vram (sel until a one-clock ready, a clock's gap between accesses; through
-- the expander so the 1/2/4-bit shadow screens stay right), and the CPU's own 16-bit
-- VRAM port (main.vhd's fram_* with fram_rtg) shares that path - never at the same
-- time, the queue sees to it.
--
-- Byte order: fp_wdata(31 downto 24) is the byte at the longword's address, fp_be(3)
-- its strobe; the VRAM port carries the even Macintosh byte in bits 7..0 (lane 0, the
-- lds strobe) and the odd one in 15..8 (mac_bus.v swaps the CPU's 16-bit cycles the
-- same way). A write word with both strobes off is skipped; a read reads both.
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mac_vramfp is
   port (
      clk_i          : in  std_logic;
      rst_i          : in  std_logic;

      -- the island's fast port (main.vhd): the VRAM toggle and the shared data lines
      fpv_req_i      : in  std_logic;
      fp_we_i        : in  std_logic;
      fp_addr_i      : in  std_logic_vector(25 downto 2);
      fp_be_i        : in  std_logic_vector(3 downto 0);
      fp_wdata_i     : in  std_logic_vector(31 downto 0);
      fpv_rdata_o    : out std_logic_vector(31 downto 0);
      fpv_ack_o      : out std_logic;

      -- the CPU's 16-bit VRAM access (main.vhd's fram_* when fram_rtg)
      c_sel_i        : in  std_logic;
      c_we_i         : in  std_logic;
      c_addr_i       : in  std_logic_vector(21 downto 1);
      c_lds_n_i      : in  std_logic;
      c_uds_n_i      : in  std_logic;
      c_data_i       : in  std_logic_vector(15 downto 0);
      c_data_o       : out std_logic_vector(15 downto 0);
      c_ready_o      : out std_logic;

      -- the pixel expander (mac_vexp.vhd), rtg_vram's handshake
      v_sel_o        : out std_logic;
      v_we_o         : out std_logic;
      v_addr_o       : out std_logic_vector(21 downto 1);
      v_lds_n_o      : out std_logic;
      v_uds_n_o      : out std_logic;
      v_data_o       : out std_logic_vector(15 downto 0);
      v_data_i       : in  std_logic_vector(15 downto 0);
      v_ready_i      : in  std_logic;
      v_strm_o       : out std_logic;                      -- this block streams (rtg_vram strm_i through the expander)
      v_ready_c_i    : in  std_logic := '0';               -- a write taken this clock

      wr_o           : out std_logic                       -- a VRAM write word went out (mac_dafb counts them)
   );
end entity mac_vramfp;

architecture synthesis of mac_vramfp is

   type t_state is (S_IDLE, S_W0, S_G0, S_W1, S_DONE);
   signal state      : t_state := S_IDLE;
   signal req_seen   : std_logic := '0';                   -- fpv_req_i as last taken
   signal ack        : std_logic := '0';
   signal we_r       : std_logic := '0';
   signal be_r       : std_logic_vector(3 downto 0) := (others => '0');
   signal wd_r       : std_logic_vector(31 downto 0) := (others => '0');
   signal addr_r     : std_logic_vector(21 downto 2) := (others => '0');
   signal rd0, rd1   : std_logic_vector(15 downto 0) := (others => '0');
   signal rd_long    : std_logic_vector(31 downto 0) := (others => '0');
   signal fast       : std_logic;                          -- this block owns the VRAM port
   signal skip_rdy   : std_logic := '0';                   -- a streamed accept's registered ready follows a clock later: not an answer
   signal wr_r       : std_logic := '0';
   signal w_done     : std_logic;                          -- the word presented was taken: streamed, or by the expander's/adapter's ready

begin

   fpv_ack_o   <= ack;
   fpv_rdata_o <= rd_long;

   fast <= '1' when state /= S_IDLE else '0';

   -- the VRAM port: this block's access while one runs, else the CPU's
   v_sel_o   <= c_sel_i when fast = '0' else '1' when state = S_W0 or state = S_W1 else '0';
   v_we_o    <= c_we_i  when fast = '0' else we_r;
   v_addr_o  <= c_addr_i when fast = '0' else addr_r & '0' when state = S_W0 or state = S_G0 else addr_r & '1';
   v_lds_n_o <= c_lds_n_i when fast = '0' else not be_r(3) when state = S_W0 or state = S_G0 else not be_r(1);
   v_uds_n_o <= c_uds_n_i when fast = '0' else not be_r(2) when state = S_W0 or state = S_G0 else not be_r(0);
   v_data_o  <= c_data_i when fast = '0' else wd_r(23 downto 16) & wd_r(31 downto 24) when state = S_W0 or state = S_G0 else
                                              wd_r(7 downto 0) & wd_r(15 downto 8);
   c_data_o  <= v_data_i;
   c_ready_o <= v_ready_i and not fast;
   v_strm_o  <= fast;
   wr_o      <= wr_r;
   w_done    <= v_ready_c_i or (v_ready_i and not skip_rdy);

   p_fast : process (clk_i)
   begin
      if rising_edge(clk_i) then
         wr_r     <= '0';
         skip_rdy <= v_ready_c_i;
         case state is
            when S_IDLE =>
               if fpv_req_i /= req_seen then
                  req_seen <= fpv_req_i;
                  we_r     <= fp_we_i;
                  be_r     <= fp_be_i;
                  wd_r     <= fp_wdata_i;
                  addr_r   <= fp_addr_i(21 downto 2);
                  if fp_we_i = '1' and fp_be_i(3 downto 2) = "00" then
                     if fp_be_i(1 downto 0) = "00" then state <= S_DONE;
                     else state <= S_W1; end if;
                  else
                     state <= S_W0;
                  end if;
               end if;
            when S_W0 =>
               -- a write streams (taken this clock: the next word in the next one); one the
               -- expander mirrors, or a read, completes with the registered ready and the
               -- adapter's / expander's gap clock (S_G0) follows
               if we_r = '1' and v_ready_c_i = '1' then
                  wr_r <= '1';
                  if be_r(1 downto 0) = "00" then state <= S_DONE;
                  else state <= S_W1; end if;
               elsif v_ready_i = '1' and skip_rdy = '0' then
                  rd0  <= v_data_i;
                  wr_r <= we_r;
                  if we_r = '1' and be_r(1 downto 0) = "00" then state <= S_DONE;
                  else state <= S_G0; end if;
               end if;
            when S_G0 =>
               state <= S_W1;
            when S_W1 =>
               if we_r = '1' and v_ready_c_i = '1' then
                  wr_r  <= '1';
                  state <= S_DONE;
               elsif v_ready_i = '1' and skip_rdy = '0' then
                  rd1   <= v_data_i;
                  wr_r  <= we_r;
                  state <= S_DONE;
               end if;
            when S_DONE =>                                  -- (also the adapter's skipped clock)
               rd_long <= rd0(7 downto 0) & rd0(15 downto 8) & rd1(7 downto 0) & rd1(15 downto 8);
               ack     <= req_seen;
               state   <= S_IDLE;
         end case;
         if rst_i = '1' then
            state <= S_IDLE; req_seen <= '0'; ack <= '0';
         end if;
      end if;
   end process p_fast;

end architecture synthesis;
