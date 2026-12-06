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
-- A VRAM write is served as one or two 16-bit accesses of the pixel expander /
-- rtg_vram (through the expander so the 1/2/4-bit shadow screens stay right), and
-- the CPU's own 16-bit VRAM port (main.vhd's fram_* with fram_rtg) shares that path -
-- never at the same time, the queue sees to it.
--
-- The write queue (2026-10-27 evening; Speedometer at 8 bit, with no expander in the
-- way, reached only 0.57 of a Quadra 605): the island's bus side runs ONE fast-port
-- transaction at a time and waited the whole write - the toggle, the two words, the
-- ack - about seven bus clocks a longword. Now a write is taken into a 16-entry queue
-- and acknowledged in the clock it arrives, so the island pops its next entry two
-- clocks later; the queue drains into the expander / adapter as one continuous
-- stream, a word every two clocks, with no idle clocks between entries. The queue
-- holds at most 16 writes; a full queue holds the island's request until a slot
-- frees. The CPU's 16-bit port waits for an empty queue.
--
-- The read cache (the same evening; the queue alone lifted 8 bit to 0.62: the trace's
-- new counters showed 0.5-0.75 M reads a second next to 0.9-1.1 M writes, QuickDraw
-- reading every destination longword before it writes it, and a read cost ~20 bus
-- clocks even when the adapter's read-ahead hit - the queue drained first, then the
-- expander, the adapter's two words with their gaps, the ack): 16 lines of 32 bytes,
-- direct-mapped (line = addr(8:5) xor addr(12:9), so the same column of neighbouring
-- rows lands in different lines), tags of the full block address. A queued write
-- updates the line that holds its bytes as it is pushed, so the cache is as new as
-- the queue; a read that hits is answered from the cache in the clock after it is
-- taken, without the port and without waiting for the queue. A read that misses
-- waits for the queue to drain and the port to go idle, then fetches its block as
-- one HyperRAM burst through the adapter's line port (lf_*), and is answered from
-- the line. A write by the CPU's 16-bit port or inval_i (the blitter) drops every
-- line.
--
-- Fire-and-forget writes (2026-10-28, vramff; the PC profile of Speedometer's 8-bit test
-- found the System's MOVE16 copy loop, four posted stores a line, and each store cost the
-- island's bus side its toggle, the ack and the pop: three bus clocks): the island now
-- pops a VRAM write with a one-clock strobe (fpv_wr_i, the data lines valid in that
-- clock) and nothing to wait for, so it pops the next entry in the next clock; the
-- strobe pushes the write here without an acknowledgement. The backpressure is
-- fpv_wfull_o, registered from the queue's count: the island holds a VRAM write while
-- it is set, and may still send the two strobes that are in flight when it rises
-- (one popped in the clock the flag was computed, one in the clock it reaches the
-- island), so it rises at 14 of the 16 entries. Reads keep the toggles. The toggle
-- path for writes stays (the island no longer uses it); a strobe has priority over a
-- toggle in the same clock, the toggle is taken in the next one (a read's lines hold).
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
      fp_line_i      : in  std_logic := '0';               -- a line fill: 16 bytes at fp_addr(21:4), answered on fpv_rline_o (vramwt)
      fp_addr_i      : in  std_logic_vector(25 downto 2);
      fp_be_i        : in  std_logic_vector(3 downto 0);
      fp_wdata_i     : in  std_logic_vector(31 downto 0);
      fpv_rdata_o    : out std_logic_vector(31 downto 0);
      fpv_rline_o    : out std_logic_vector(127 downto 0); -- the line, its first byte in bits 127..120 (the island's fp_rdata order)
      fpv_ack_o      : out std_logic;
      fpv_wr_i       : in  std_logic := '0';               -- a fire-and-forget write (vramff): pushed, never acknowledged
      fpv_wfull_o    : out std_logic;                      -- 14 or more of the 16 entries used: the island holds its VRAM writes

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

      -- the read cache's line fetch (rtg_vram lf_*), the blitter's invalidation
      inval_i        : in  std_logic := '0';
      lf_req_o       : out std_logic;
      lf_addr_o      : out std_logic_vector(21 downto 5);
      lf_data_i      : in  std_logic_vector(15 downto 0) := (others => '0');
      lf_valid_i     : in  std_logic := '0';
      lf_done_i      : in  std_logic := '0';

      wr_o           : out std_logic;                      -- a VRAM write word went out (mac_dafb counts them)
      acc_wr_o       : out std_logic;                      -- a fast-port write request taken (the trace's counters)
      acc_rd_o       : out std_logic                       -- a fast-port read request taken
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
   signal rd_long    : std_logic_vector(31 downto 0) := (others => '0');
   signal rd_lineb   : std_logic_vector(127 downto 0) := (others => '0');
   signal rd_isline  : std_logic := '0';                   -- the open read is a line fill
   signal h_k        : unsigned(1 downto 0) := (others => '0');   -- the line's longword being read
   signal fast       : std_logic;                          -- this block owns the VRAM port
   signal skip_rdy   : std_logic := '0';                   -- a streamed accept's registered ready follows a clock later: not an answer
   signal wr_r       : std_logic := '0';
   signal w_done     : std_logic;                          -- the word presented was taken: streamed, or by the expander's/adapter's ready

   -- the write queue: address, byte strobes, data
   constant C_QW     : natural := 20 + 4 + 32;
   type t_queue is array (0 to 15) of std_logic_vector(C_QW - 1 downto 0);
   signal q_mem      : t_queue := (others => (others => '0'));
   attribute ram_style : string;
   attribute ram_style of q_mem : signal is "distributed";
   signal q_wp, q_rp : unsigned(4 downto 0) := (others => '0');   -- one bit more than the index: full / empty
   signal q_empty    : std_logic;
   signal q_full     : std_logic;
   signal q_cnt      : unsigned(4 downto 0);
   signal wfull_r    : std_logic := '0';
   signal q_head     : std_logic_vector(C_QW - 1 downto 0);
   signal acc_wr_r   : std_logic := '0';
   signal acc_rd_r   : std_logic := '0';

   -- the read cache: 16 lines x 16 words, the even and the odd words of a line apart (a
   -- longword touches one of each), each as two byte lanes: four LUT RAMs of 128 bytes.
   -- vramfp-lutram (2026-12-06): each array is written from ONE place in the process
   -- (v_cwe/v_cwa/v_cwd below, set by the queued write's cache update or by a fill word,
   -- never both in one clock), or Vivado dissolves it into registers - the first version
   -- wrote the arrays from both sites and synthesis made 4,096 flip-flops and ~14,000 LUTs
   -- of them (Synth 8-4767 "multiple writes via different ports in same process"), a tenth
   -- of the FPGA, in place of ~100 LUT RAMs.
   type t_bytes is array (0 to 127) of std_logic_vector(7 downto 0);
   signal ce_lo, ce_hi, co_lo, co_hi : t_bytes := (others => (others => '0'));
   attribute ram_style of ce_lo : signal is "distributed";
   attribute ram_style of ce_hi : signal is "distributed";
   attribute ram_style of co_lo : signal is "distributed";
   attribute ram_style of co_hi : signal is "distributed";
   type t_tags is array (0 to 15) of std_logic_vector(21 downto 5);
   signal tags       : t_tags := (others => (others => '0'));
   signal valid      : std_logic_vector(15 downto 0) := (others => '0');
   type t_rstate is (R_IDLE, R_WAIT, R_FILL, R_HIT);
   signal rstate     : t_rstate := R_IDLE;
   signal rd_pend    : std_logic := '0';                   -- a read taken, not yet answered
   signal rd_addr    : std_logic_vector(21 downto 2) := (others => '0');
   signal rd_line    : natural range 0 to 15 := 0;
   signal rd_hit     : std_logic;
   signal f_idx      : unsigned(4 downto 0) := (others => '0');   -- words of the fill received
   signal f_spoil    : std_logic := '0';
   signal lf_req     : std_logic := '0';
   signal w_hit      : std_logic;                          -- the write being pushed hits a line
   signal w_line     : natural range 0 to 15;

   function line_of(a : std_logic_vector(21 downto 2)) return natural is
   begin
      return to_integer(unsigned(a(8 downto 5) xor a(12 downto 9)));
   end function;

begin

   fpv_ack_o   <= ack;
   fpv_rdata_o <= rd_long;
   fpv_rline_o <= rd_lineb;
   acc_wr_o    <= acc_wr_r;
   acc_rd_o    <= acc_rd_r;
   lf_req_o    <= lf_req;
   lf_addr_o   <= rd_addr(21 downto 5);

   fpv_wfull_o <= wfull_r;

   q_empty <= '1' when q_wp = q_rp else '0';
   q_cnt   <= q_wp - q_rp;
   q_full  <= '1' when q_wp(3 downto 0) = q_rp(3 downto 0) and q_wp(4) /= q_rp(4) else '0';
   q_head  <= q_mem(to_integer(q_rp(3 downto 0)));

   rd_line <= line_of(rd_addr);
   rd_hit  <= '1' when valid(rd_line) = '1' and tags(rd_line) = rd_addr(21 downto 5) else '0';
   w_line  <= line_of(fp_addr_i(21 downto 2));
   w_hit   <= '1' when valid(w_line) = '1' and tags(w_line) = fp_addr_i(21 downto 5) else '0';

   fast <= '1' when state /= S_IDLE or q_empty = '0' or rd_pend = '1' else '0';

   -- the VRAM port: this block's write while one runs, else the CPU's access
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
      variable v_take : boolean;                           -- start the next queued write now
      variable v_be   : std_logic_vector(3 downto 0);
      variable v_ci   : natural range 0 to 127;            -- the cache index of a write / a fill word
      variable v_cnt  : unsigned(4 downto 0);
      variable v_push : boolean;                           -- queue the write on the data lines
      variable v_cwe  : std_logic_vector(3 downto 0);      -- the cache's one write port: lanes ce_lo/ce_hi/co_lo/co_hi
      variable v_cwa  : natural range 0 to 127;            -- ... its index
      variable v_cwd  : std_logic_vector(31 downto 0);     -- ... its data (a byte a lane)
   begin
      if rising_edge(clk_i) then
         v_cwe    := "0000";
         v_cwa    := 0;
         v_cwd    := (others => '0');
         wr_r     <= '0';
         acc_wr_r <= '0';
         acc_rd_r <= '0';
         skip_rdy <= v_ready_c_i;
         v_take   := false;
         v_push   := false;
         if q_cnt >= 14 then wfull_r <= '1'; else wfull_r <= '0'; end if;

         -- the island's request: a fire-and-forget write (the strobe) is queued; a toggled
         -- write is queued and acknowledged at once (unless the queue is full); a queued
         -- write updates the cache line that holds it; a read is noted and acknowledged
         -- with its data
         if fpv_wr_i = '1' then
            assert q_full = '0' report "mac_vramfp: a fire-and-forget write into a full queue" severity failure;
            v_push := true;
         elsif fpv_req_i /= req_seen then
            if fp_we_i = '1' then
               if q_full = '0' then
                  v_push   := true;
                  req_seen <= fpv_req_i;
                  ack      <= fpv_req_i;
               end if;
            elsif rd_pend = '0' then
               rd_pend   <= '1';
               rd_addr   <= fp_addr_i(21 downto 2);
               rd_isline <= fp_line_i;
               h_k       <= (others => '0');
               req_seen  <= fpv_req_i;
               acc_rd_r  <= '1';
            end if;
         end if;
         if v_push then
            q_mem(to_integer(q_wp(3 downto 0))) <= fp_addr_i(21 downto 2) & fp_be_i & fp_wdata_i;
            q_wp     <= q_wp + 1;
            acc_wr_r <= '1';
            if w_hit = '1' then
               v_cwa := w_line * 8 + to_integer(unsigned(fp_addr_i(4 downto 2)));
               v_cwe := fp_be_i;
               v_cwd := fp_wdata_i;
            end if;
         end if;

         -- the write stream
         case state is
            when S_IDLE =>
               v_take := true;
            when S_W0 =>
               -- a write streams (taken this clock: the next word in the next one); one the
               -- expander mirrors completes with the registered ready and the adapter's /
               -- expander's gap clock (S_G0) follows
               if v_ready_c_i = '1' then
                  wr_r <= '1';
                  if be_r(1 downto 0) = "00" then v_take := true;
                  else state <= S_W1; end if;
               elsif v_ready_i = '1' and skip_rdy = '0' then
                  wr_r <= '1';
                  if be_r(1 downto 0) = "00" then state <= S_DONE;
                  else state <= S_G0; end if;
               end if;
            when S_G0 =>
               state <= S_W1;
            when S_W1 =>
               if v_ready_c_i = '1' then
                  wr_r   <= '1';
                  v_take := true;
               elsif v_ready_i = '1' and skip_rdy = '0' then
                  wr_r  <= '1';
                  state <= S_DONE;
               end if;
            when S_DONE =>                                  -- the adapter's / expander's gap clock
               state <= S_IDLE;
         end case;

         -- the next queued write (one with no strobes is dropped)
         if v_take then
            state <= S_IDLE;
            if q_empty = '0' then
               v_be   := q_head(35 downto 32);
               we_r   <= '1';
               addr_r <= q_head(55 downto 36);
               be_r   <= v_be;
               wd_r   <= q_head(31 downto 0);
               q_rp   <= q_rp + 1;
               if v_be(3 downto 2) /= "00" then state <= S_W0;
               elsif v_be(1 downto 0) /= "00" then state <= S_W1; end if;
            end if;
         end if;

         -- the read: from the cache when it hits, else a line fetch once the queue has
         -- drained and the port is idle (no write of this block can be anywhere else then:
         -- the island issues nothing while a read is open, the CPU's port waits)
         case rstate is
            when R_IDLE =>
               if rd_pend = '1' then
                  if rd_hit = '1' then rstate <= R_HIT;
                  else rstate <= R_WAIT; end if;
               end if;
            when R_WAIT =>
               if q_empty = '1' and state = S_IDLE then
                  lf_req        <= '1';
                  valid(rd_line) <= '0';
                  tags(rd_line)  <= rd_addr(21 downto 5);
                  f_idx         <= (others => '0');
                  f_spoil       <= '0';
                  rstate        <= R_FILL;
               end if;
            when R_FILL =>
               v_cnt := f_idx;
               if lf_valid_i = '1' then
                  -- (no queued write can hit while a read is open: the island issues nothing
                  -- then and the CPU's port waits, so the port is free for the fill word)
                  assert v_cwe = "0000" report "mac_vramfp: a cache write and a fill word in one clock" severity failure;
                  v_cwa := rd_line * 8 + to_integer(f_idx(3 downto 1));
                  if f_idx(0) = '0' then v_cwe := "1100"; else v_cwe := "0011"; end if;
                  v_cwd := lf_data_i(7 downto 0) & lf_data_i(15 downto 8) & lf_data_i(7 downto 0) & lf_data_i(15 downto 8);
                  v_cnt := f_idx + 1;
               end if;
               f_idx <= v_cnt;
               if lf_done_i = '1' then                      -- (with the last word, or the watchdog)
                  lf_req <= '0';
                  if v_cnt = 16 and f_spoil = '0' then valid(rd_line) <= '1'; end if;
                  rstate <= R_HIT;                          -- (a short fill answers from what came: invalid afterwards)
               end if;
            when R_HIT =>
               -- a longword, or the four of a 16-byte line one a clock (h_k), the first in the
               -- top bits of fpv_rline_o
               if rd_isline = '1' then
                  v_ci := rd_line * 8 + to_integer(unsigned(rd_addr(4) & std_logic_vector(h_k)));
               else
                  v_ci := rd_line * 8 + to_integer(unsigned(rd_addr(4 downto 2)));
               end if;
               rd_long <= ce_lo(v_ci) & ce_hi(v_ci) & co_lo(v_ci) & co_hi(v_ci);
               rd_lineb(127 - 32 * to_integer(h_k) downto 96 - 32 * to_integer(h_k)) <= ce_lo(v_ci) & ce_hi(v_ci) & co_lo(v_ci) & co_hi(v_ci);
               h_k     <= h_k + 1;
               if rd_isline = '0' or h_k = 3 then
                  ack     <= req_seen;
                  rd_pend <= '0';
                  rstate  <= R_IDLE;
               end if;
         end case;

         -- the cache's one write port (vramfp-lutram)
         if v_cwe(3) = '1' then ce_lo(v_cwa) <= v_cwd(31 downto 24); end if;
         if v_cwe(2) = '1' then ce_hi(v_cwa) <= v_cwd(23 downto 16); end if;
         if v_cwe(1) = '1' then co_lo(v_cwa) <= v_cwd(15 downto 8);  end if;
         if v_cwe(0) = '1' then co_hi(v_cwa) <= v_cwd(7 downto 0);   end if;

         -- another writer: the CPU's 16-bit port, the blitter
         if (c_sel_i = '1' and c_we_i = '1' and fast = '0') or inval_i = '1' then
            valid   <= (others => '0');
            f_spoil <= '1';
         end if;

         if rst_i = '1' then
            state <= S_IDLE; req_seen <= '0'; ack <= '0';
            q_wp <= (others => '0'); q_rp <= (others => '0'); rd_pend <= '0';
            rstate <= R_IDLE; lf_req <= '0'; valid <= (others => '0'); wfull_r <= '0';
         end if;
      end if;
   end process p_fast;

end architecture synthesis;
