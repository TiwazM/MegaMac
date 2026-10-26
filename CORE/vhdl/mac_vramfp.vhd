----------------------------------------------------------------------------------
-- MegaMac: the VRAM through the CPU's fast port (M5, 2026-10-27)
--
-- Every QuickDraw pixel used to be two 16-bit bus cycles through the island's slow
-- path, each waiting for the clock-domain handshake (~12 CPU clocks a longword, the
-- same for a read), while the VRAM side was already posted and write-combining.
-- Now the island sends an aligned access to the 2 MB VRAM window ($F9000000-
-- $F91FFFFF) through its fast port like a RAM access: the island processes every
-- transaction from ONE ordered queue, so a VRAM read behind posted VRAM writes
-- stays behind them; fp_addr(25) marks a VRAM access (ap040_island.v e_mvram).
--
-- This block sits between that port and mac_sdram: a RAM request passes through
-- unchanged and without a clock of delay (the request and the ack are toggles:
-- sd_req = fp_req xor the parity of the VRAM requests, fp_ack = sd_ack xor the parity
-- of the VRAM completions); a VRAM request is served here as one or two 16-bit
-- accesses of the pixel expander / rtg_vram (sel until a one-clock ready, a clock's
-- gap between accesses), and the CPU's own 16-bit VRAM port (main.vhd's fram_* with
-- fram_rtg) shares that path - never at the same time, the queue sees to it.
--
-- Byte order: fp_wdata(31 downto 24) is the byte at the longword's address, fp_be(3)
-- its strobe; the VRAM port carries the even Macintosh byte in bits 7..0 (lane 0, the
-- lds strobe) and the odd one in 15..8 (mac_bus.v swaps the CPU's 16-bit cycles the
-- same way). A read's longword goes back in all four lanes of fp_rdata (the island
-- picks by the address). A write word with both strobes off is skipped.
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mac_vramfp is
   port (
      clk_i          : in  std_logic;
      rst_i          : in  std_logic;

      -- the island's fast port (main.vhd): toggles
      fp_req_i       : in  std_logic;
      fp_we_i        : in  std_logic;
      fp_addr_i      : in  std_logic_vector(25 downto 2);
      fp_be_i        : in  std_logic_vector(3 downto 0);
      fp_wdata_i     : in  std_logic_vector(31 downto 0);
      fp_rdata_o     : out std_logic_vector(127 downto 0);
      fp_ack_o       : out std_logic;

      -- the same port towards mac_sdram, the VRAM requests held back
      sd_req_o       : out std_logic;
      sd_rdata_i     : in  std_logic_vector(127 downto 0);
      sd_ack_i       : in  std_logic;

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

      wr_o           : out std_logic                       -- a VRAM write word went out (mac_dafb counts them)
   );
end entity mac_vramfp;

architecture synthesis of mac_vramfp is

   type t_state is (S_IDLE, S_W0, S_G0, S_W1, S_DONE);
   signal state      : t_state := S_IDLE;
   signal req_seen   : std_logic := '0';                   -- fp_req_i as last taken
   signal vreq_par   : std_logic := '0';                   -- parity of the VRAM requests taken
   signal vdone_par  : std_logic := '0';                   -- ... of the VRAM requests completed
   signal last_vram  : std_logic := '0';                   -- the last completed request was a VRAM one
   signal we_r       : std_logic := '0';
   signal be_r       : std_logic_vector(3 downto 0) := (others => '0');
   signal wd_r       : std_logic_vector(31 downto 0) := (others => '0');
   signal addr_r     : std_logic_vector(21 downto 2) := (others => '0');
   signal rd0, rd1   : std_logic_vector(15 downto 0) := (others => '0');
   signal rd_long    : std_logic_vector(31 downto 0) := (others => '0');
   signal fast       : std_logic;                          -- this block owns the VRAM port
   signal edge       : std_logic;
   signal edge_vram  : std_logic;

begin

   edge      <= fp_req_i xor req_seen;
   edge_vram <= edge and fp_addr_i(25);
   -- a RAM request goes through in this very clock; a VRAM one toggles nothing there
   sd_req_o   <= fp_req_i xor vreq_par xor edge_vram;
   fp_ack_o   <= sd_ack_i xor vdone_par;
   fp_rdata_o <= rd_long & rd_long & rd_long & rd_long when last_vram = '1' else sd_rdata_i;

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
   wr_o      <= v_ready_i and v_we_o and v_sel_o;

   p_fast : process (clk_i)
   begin
      if rising_edge(clk_i) then
         case state is
            when S_IDLE =>
               if edge = '1' then
                  req_seen <= fp_req_i;
                  if fp_addr_i(25) = '1' then
                     vreq_par <= not vreq_par;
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
                  else
                     last_vram <= '0';
                  end if;
               end if;
            when S_W0 =>
               if v_ready_i = '1' then
                  rd0 <= v_data_i;
                  if we_r = '1' and be_r(1 downto 0) = "00" then state <= S_DONE;
                  else state <= S_G0; end if;
               end if;
            when S_G0 =>                                    -- the clock the adapter skips
               state <= S_W1;
            when S_W1 =>
               if v_ready_i = '1' then
                  rd1 <= v_data_i;
                  state <= S_DONE;
               end if;
            when S_DONE =>
               rd_long   <= rd0(7 downto 0) & rd0(15 downto 8) & rd1(7 downto 0) & rd1(15 downto 8);
               vdone_par <= not vdone_par;
               last_vram <= '1';
               state     <= S_IDLE;
         end case;
         if rst_i = '1' then
            state <= S_IDLE; req_seen <= '0'; vreq_par <= '0'; vdone_par <= '0'; last_vram <= '0';
         end if;
      end if;
   end process p_fast;

end architecture synthesis;
