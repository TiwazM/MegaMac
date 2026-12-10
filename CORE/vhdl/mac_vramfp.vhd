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
-- The prefetcher (the drawing round, 2026-12-08; tb_vchain measured the chain: a cold line read
-- 36 bus clocks request to ack, 16 of them the clock-domain FIFO draining the 16-word block a
-- word a bus clock, and QuickDraw's vertical loops - one longword RMW a ROW, the stride in a
-- register - missed on every row: 42 clocks a row): the cache is 32 lines of 16 BYTES now (the
-- island's line; the same four LUT RAMs), a fill fetches 8 words (rtg_vram's half fetch,
-- lf_half_o) unless the pattern is sequential, and a STRIDE DETECTOR prefetches: every demand
-- read's line address is compared with the last one's; when the delta repeats (three reads in
-- a row at one stride, horizontal or vertical, up or down), the line at the next delta is
-- fetched into the cache ahead of the read that will want it - the fetch overlaps the loop's
-- own work instead of being waited for. A sequential pattern (delta = one line) fetches the
-- whole 32-byte block when the target is its first line, and goes one line further ahead
-- when the target is already cached. One fill at a time (the demand read's first; a demand
-- miss waits for a running prefetch, and hits if that was its line). Coherence: a fill starts
-- only with the queue drained and the port idle (as the demand fill always did); a write
-- pushed into the line being filled spoils the fill (the line stays invalid: its data would
-- predate the write); a write pushed into another cached line in the clock a fill word takes
-- the cache's one write port drops that line instead of updating it; the blitter's inval_i
-- and the CPU's 16-bit port drop every line and spoil the fill, as before.
-- Round 3 (2026-12-08, midday): MERGE instead of spoil, and the period-2 detector. The fills'
-- and copies' right edge missed on every row: the row's stores land in the right edge's line
-- while the prefetch of that line is in flight, and a spoiled fetch left it invalid. Now a
-- fetch's words go into a 32-byte LINE BUFFER (one per fetch in flight), a write pushed into
-- a line being fetched (presented or in flight) goes into the cache arrays at once and sets
-- its bytes in the fetch's WRITTEN MASK, and when the words are all in, the buffer is copied
-- into the arrays a longword a clock, skipping the written bytes (a pushed write has the one
-- write port whenever it comes; the copy waits that clock). The line is valid when the copy
-- ends; the cache's one write port serves pushed writes and copies only, never a fill word,
-- so a write into another cached line is no longer dropped either. The detector also keeps
-- the delta two reads back: a delta equal to it (a fill's left and right edge a row - the
-- deltas alternate) predicts the read one period on, the same edge in the next row. And a
-- fetch is presented when no QUEUED or streaming write targets its line (not: the queue
-- drained), so a prefetch goes out during a row's store burst.
--
-- Round 2 (2026-12-08, later): TWO fetches in flight - the fetch engine's cycle (~22 bus
-- clocks for 8 words, 8 of them the FIFO's drain) bounded a vertical row at 25, so the
-- adapter issues the next fetch's read while the previous one's words arrive (its lf_take
-- handshake), this block keeps a two-deep queue of fill descriptors (the lines, the tag,
-- the spoil, demand or prefetch), the words go to the head, and the write stream RUNS while
-- fetches are in flight (a fetch is presented only with the queue drained and the stream
-- idle, as before, so what was queued before it is in front of its read; a write pushed
-- after it spoils the fetch of its line, presented or outstanding; the adapter lets a
-- streamed write pass between two fetches' reads, in order in the FIFO).
--
-- Byte order: fp_wdata(31 downto 24) is the byte at the longword's address, fp_be(3)
-- its strobe; the VRAM port carries the even Macintosh byte in bits 7..0 (lane 0, the
-- lds strobe) and the odd one in 15..8 (mac_bus.v swaps the CPU's 16-bit cycles the
-- same way). A write word with both strobes off is skipped; a read reads both.
----------------------------------------------------------------------------------

-- vstress (2026-12-08, evening): the random stress of the whole chain (tb_vstress: fire-and-forget
-- writes of every size, line and longword reads, stride loops, the 16-bit port, the blitter's busy
-- level in bursts, the expander at 1 bit) returned WRONG READ DATA in clusters - another line's
-- bytes, or zeros - that no directed bench had seen: two fetches in flight could share a line
-- INDEX (32 lines, index = address bits 8..4 xor 13..9), a younger fetch re-tagging the index the
-- older one still held; the older pop then validated the index for the younger tag with its own
-- bytes in the arrays (a read hit on them), and the older copy undid the written bytes the younger
-- fetch's mask protected. Now a fetch, demand or prefetch, is presented only while no fetch in
-- flight or presented holds either of its line indexes (idx_used); 40,000 random iterations clean,
-- the directed benches' clocks unchanged.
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
      lf_half_o      : out std_logic;                      -- prefetch (2026-12-08): 8 words of the line lf_addr & lf_a4 instead of the 16 of the block
      lf_a4_o        : out std_logic;
      lf_take_i      : in  std_logic := '0';               -- the presented fetch's read was issued (round 2: two may be outstanding)
      lf_data_i      : in  std_logic_vector(15 downto 0) := (others => '0');
      lf_valid_i     : in  std_logic := '0';
      lf_done_i      : in  std_logic := '0';

      wr_o           : out std_logic;                      -- a VRAM write word went out (mac_dafb counts them)
      wr_idle_o      : out std_logic;                      -- no write queued or streaming (blit-drain, 2026-12-08: the blitter waits for it)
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

   -- the read cache: 32 lines x 16 bytes (prefetch, 2026-12-08: the island's line; 16 x 32 before),
   -- the even and the odd words of a longword apart, each as two byte lanes: four LUT RAMs of
   -- 128 bytes, index = line * 4 + the longword in the line.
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
   type t_tags is array (0 to 31) of std_logic_vector(21 downto 4);
   signal tags       : t_tags := (others => (others => '0'));
   signal valid      : std_logic_vector(31 downto 0) := (others => '0');

   -- the fill engine (round 2): the presented fetch (lf_req, until the adapter takes it) and
   -- a two-deep queue of fetches in flight - d0 the head receiving words, d1 the next
   type t_desc is record
      tag   : std_logic_vector(21 downto 4);               -- the (first) line fetched
      two   : std_logic;                                   -- a 16-word fetch: the block's two lines
      line0 : natural range 0 to 31;
      line1 : natural range 0 to 31;
      spoil : std_logic;                                   -- inval_i / the CPU's port while in flight: the lines stay invalid
      pf    : std_logic;                                   -- a prefetch (0: the demand read's)
      done  : std_logic;                                   -- every word received: waiting for / in its copy
      buf   : std_logic;                                   -- its line buffer (b0 or b1; the fetches alternate)
      mask  : std_logic_vector(31 downto 0);               -- the bytes of the block written while in flight (the copy skips them)
   end record;
   constant C_DESC0  : t_desc := ((others => '0'), '0', 0, 0, '0', '0', '0', '0', (others => '0'));
   signal d0, d1     : t_desc := C_DESC0;                  -- d0 the oldest: receiving, or done and copying
   signal dn         : natural range 0 to 2 := 0;          -- fetches in flight (received ones included until copied)
   signal pres       : t_desc := C_DESC0;                  -- the presented fetch
   signal lf_req     : std_logic := '0';                   -- ... is presented
   signal f_idx      : unsigned(4 downto 0) := (others => '0');   -- words of the receiving fetch received
   type t_lbuf is array (0 to 15) of std_logic_vector(15 downto 0);
   signal b0, b1     : t_lbuf := (others => (others => '0'));   -- the line buffers of d0 and d1 (word k of the block)
   signal c_k        : unsigned(2 downto 0) := (others => '0');   -- the copy's longword of the block
   signal c_act      : std_logic := '0';                   -- d0's copy runs (it trails the words: a longword once both its words are in)
   signal bsel       : std_logic := '0';                   -- the buffer the next presented fetch gets
   signal settle     : std_logic := '0';                   -- the clock after a copy's end: valid settles before the next decision

   -- the demand read
   type t_rstate is (R_IDLE, R_HIT);
   signal rstate     : t_rstate := R_IDLE;
   signal rd_pend    : std_logic := '0';                   -- a read taken, not yet answered
   signal rd_addr    : std_logic_vector(21 downto 2) := (others => '0');
   signal rd_line    : natural range 0 to 31 := 0;
   signal rd_hit     : std_logic;
   signal rd_new     : std_logic := '0';                   -- a read was taken in the last clock: the detector's turn
   signal w_hit      : std_logic;                          -- the write being pushed hits a line
   signal w_line     : natural range 0 to 31;

   -- the prefetcher: the stride detector and its request
   signal last_cur   : unsigned(19 downto 0) := (others => '0');   -- the last demand read's longword address
   signal last_d     : unsigned(19 downto 0) := (others => '0');   -- ... and the delta before it
   signal last_d2    : unsigned(19 downto 0) := (others => '0');   -- ... and the one before that (period-2 patterns: a fill's two edge reads a row)
   signal have_last  : std_logic := '0';
   signal pf_req     : std_logic := '0';
   signal pf_addr    : std_logic_vector(21 downto 4) := (others => '0');
   signal pf_two     : std_logic := '0';

   function line_of(a : std_logic_vector(21 downto 4)) return natural is
   begin
      return to_integer(unsigned(a(8 downto 4) xor a(13 downto 9)));
   end function;

   -- the line index is in use by a fetch in flight or presented (vstress, 2026-12-08: a pop validated
   -- its INDEX although a younger fetch of another tag had re-tagged it meanwhile - a read hit on
   -- the older fetch's bytes; and the younger fetch's written mask was undone by the older copy)
   function idx_used(i : natural; d0, d1, pr : t_desc; dn : natural; lf : std_logic) return boolean is
   begin
      return (dn > 0 and (d0.line0 = i or (d0.two = '1' and d0.line1 = i)))
          or (dn > 1 and (d1.line0 = i or (d1.two = '1' and d1.line1 = i)))
          or (lf = '1' and (pr.line0 = i or (pr.two = '1' and pr.line1 = i)));
   end function;

begin

   fpv_ack_o   <= ack;
   fpv_rdata_o <= rd_long;
   fpv_rline_o <= rd_lineb;
   acc_wr_o    <= acc_wr_r;
   acc_rd_o    <= acc_rd_r;
   lf_req_o    <= lf_req;
   lf_addr_o   <= pres.tag(21 downto 5);
   lf_a4_o     <= pres.tag(4);
   lf_half_o   <= not pres.two;

   fpv_wfull_o <= wfull_r;

   q_empty <= '1' when q_wp = q_rp else '0';
   q_cnt   <= q_wp - q_rp;
   q_full  <= '1' when q_wp(3 downto 0) = q_rp(3 downto 0) and q_wp(4) /= q_rp(4) else '0';
   q_head  <= q_mem(to_integer(q_rp(3 downto 0)));

   rd_line <= line_of(rd_addr(21 downto 4));
   rd_hit  <= '1' when valid(rd_line) = '1' and tags(rd_line) = rd_addr(21 downto 4) else '0';
   w_line  <= line_of(fp_addr_i(21 downto 4));
   w_hit   <= '1' when valid(w_line) = '1' and tags(w_line) = fp_addr_i(21 downto 4) else '0';

   fast <= '1' when state /= S_IDLE or q_empty = '0' or rd_pend = '1' or dn /= 0 or lf_req = '1' else '0';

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
   wr_idle_o <= '1' when state = S_IDLE and q_empty = '1' else '0';
   w_done    <= v_ready_c_i or (v_ready_i and not skip_rdy);

   p_fast : process (clk_i)
      variable v_take : boolean;                           -- start the next queued write now
      variable v_be   : std_logic_vector(3 downto 0);
      variable v_ci   : natural range 0 to 127;            -- the cache index of a write / a fill word
      variable v_cnt  : unsigned(4 downto 0);
      variable v_push_w : boolean;                         -- queue the write on the data lines
      variable v_rehit  : boolean;                         -- (pf-coh) the write pushed this clock hits the line whose hit answer is being assembled
      variable v_cwe  : std_logic_vector(3 downto 0);      -- the cache's one write port: lanes ce_lo/ce_hi/co_lo/co_hi
      variable v_cwa  : natural range 0 to 127;            -- ... its index
      variable v_cwd  : std_logic_vector(31 downto 0);     -- ... its data (a byte a lane)
      variable v_fl   : natural range 0 to 31;             -- the line a fill word goes to
      variable v_pres : boolean;                           -- a fetch is presented this clock
      variable v_new  : t_desc;                            -- ... it
      variable v_pop  : boolean;                           -- d0's copy completes this clock: it leaves the queue
      variable v_push : boolean;                           -- the presented fetch was taken this clock
      variable v_d0, v_d1 : t_desc;                        -- the queue after this clock
      variable v_dn   : natural range 0 to 2;
      variable v_done_pf : std_logic;
      variable v_rx1  : boolean;                           -- the words go to d1 (d0 is done)
      variable v_wi   : natural range 0 to 15;             -- the word's place in the block
      variable v_mb   : natural range 0 to 31;             -- a mask bit
      variable v_cpl  : natural range 0 to 31;             -- the copy's line
      variable v_ce   : std_logic_vector(3 downto 0);      -- the copy's byte lanes (not written meanwhile)
      variable v_cend : boolean;                           -- the copy's last longword
      variable v_cur, v_d, v_ta, v_dd : unsigned(19 downto 0);
      variable v_hit2 : boolean;
      variable v_qdem, v_qpf : boolean;                    -- a queued or streaming write targets the demand's / the prefetch's line
      variable v_qa   : std_logic_vector(21 downto 4);
      variable v_qi   : unsigned(3 downto 0);
      variable v_cl, v_t : unsigned(17 downto 0);
      variable v_seq, v_up, v_have : boolean;
      variable v_two  : std_logic;
      variable v_tl   : natural range 0 to 31;
   begin
      if rising_edge(clk_i) then
         v_cwe    := "0000";
         v_cwa    := 0;
         v_cwd    := (others => '0');
         wr_r     <= '0';
         acc_wr_r <= '0';
         acc_rd_r <= '0';
         rd_new   <= '0';
         skip_rdy <= v_ready_c_i;
         v_take   := false;
         v_push_w := false;
         v_rehit  := false;
         v_push   := false;
         v_pres   := false;
         v_pop    := false;
         v_new    := C_DESC0;
         settle   <= '0';
         if q_cnt >= 14 then wfull_r <= '1'; else wfull_r <= '0'; end if;

         -- the island's request: a fire-and-forget write (the strobe) is queued; a toggled
         -- write is queued and acknowledged at once (unless the queue is full); a queued
         -- write updates the cache line that holds it; a read is noted and acknowledged
         -- with its data
         if fpv_wr_i = '1' then
            assert q_full = '0' report "mac_vramfp: a fire-and-forget write into a full queue" severity failure;
            v_push_w := true;
         elsif fpv_req_i /= req_seen then
            if fp_we_i = '1' then
               if q_full = '0' then
                  v_push_w := true;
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
               rd_new    <= '1';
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

         -- the next queued write (one with no strobes is dropped); the stream runs while
         -- fetches are in flight (the adapter puts it behind their reads, in order)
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

         -- the fill engine (rounds 2/3): the receiving fetch's words into its line buffer; the
         -- pushed write into the queue and the cache (a line being fetched included: its
         -- bytes go into the fetch's written mask); d0's copy from its buffer into the arrays
         -- once it is done, a longword a clock, the written bytes skipped, waiting a clock
         -- when a pushed write has the port; the lines valid when the copy ends
         v_d0 := d0; v_d1 := d1; v_dn := dn;
         v_rx1 := d0.done = '1';
         v_cnt := f_idx;
         if dn > 0 and lf_valid_i = '1' then
            if v_rx1 then
               if d1.two = '0' then v_wi := to_integer(unsigned(std_logic_vector'(d1.tag(4) & std_logic_vector(f_idx(2 downto 0))))); else v_wi := to_integer(f_idx(3 downto 0)); end if;
               if d1.buf = '0' then b0(v_wi) <= lf_data_i; else b1(v_wi) <= lf_data_i; end if;
            else
               if d0.two = '0' then v_wi := to_integer(unsigned(std_logic_vector'(d0.tag(4) & std_logic_vector(f_idx(2 downto 0))))); else v_wi := to_integer(f_idx(3 downto 0)); end if;
               if d0.buf = '0' then b0(v_wi) <= lf_data_i; else b1(v_wi) <= lf_data_i; end if;
            end if;
            v_cnt := f_idx + 1;
         end if;
         f_idx <= v_cnt;
         if dn > 0 and lf_done_i = '1' then                  -- the receiving fetch has its words
            f_idx <= (others => '0');
            if v_rx1 then v_d1.done := '1'; else v_d0.done := '1'; end if;
            if v_cnt /= 8 and not ((v_rx1 and d1.two = '1') or (not v_rx1 and d0.two = '1')) then
               if v_rx1 then v_d1.spoil := '1'; else v_d0.spoil := '1'; end if;   -- a short fill: the lines stay invalid
            elsif v_cnt /= 16 and ((v_rx1 and d1.two = '1') or (not v_rx1 and d0.two = '1')) then
               if v_rx1 then v_d1.spoil := '1'; else v_d0.spoil := '1'; end if;
            end if;
         end if;
         if lf_req = '1' and lf_take_i = '1' then v_push := true; end if;

         -- the write pushed this clock: into the queue, and the cache (it has the port); a
         -- write into a line being fetched - presented or in flight - marks its bytes written
         if v_push_w then
            q_mem(to_integer(q_wp(3 downto 0))) <= fp_addr_i(21 downto 2) & fp_be_i & fp_wdata_i;
            q_wp     <= q_wp + 1;
            acc_wr_r <= '1';
            if w_hit = '1' or ((dn > 0 or lf_req = '1') and tags(w_line) = fp_addr_i(21 downto 4)) then   -- (pf-coh: the presented fetch's line too)
               if rstate = R_HIT and rd_isline = '1' and fp_addr_i(21 downto 4) = rd_addr(21 downto 4) then v_rehit := true; end if;
               v_cwa := w_line * 4 + to_integer(unsigned(fp_addr_i(3 downto 2)));
               v_cwe := fp_be_i;
               v_cwd := fp_wdata_i;
            end if;
            for l in 0 to 3 loop
               if fp_be_i(l) = '1' then
                  v_mb := to_integer(unsigned(fp_addr_i(4 downto 2))) * 4 + l;
                  if dn > 0 and ((d0.two = '0' and fp_addr_i(21 downto 4) = d0.tag) or (d0.two = '1' and fp_addr_i(21 downto 5) = d0.tag(21 downto 5))) then v_d0.mask(v_mb) := '1'; end if;
                  if dn > 1 and ((d1.two = '0' and fp_addr_i(21 downto 4) = d1.tag) or (d1.two = '1' and fp_addr_i(21 downto 5) = d1.tag(21 downto 5))) then v_d1.mask(v_mb) := '1'; end if;
                  if lf_req = '1' and ((pres.two = '0' and fp_addr_i(21 downto 4) = pres.tag) or (pres.two = '1' and fp_addr_i(21 downto 5) = pres.tag(21 downto 5))) then pres.mask(v_mb) <= '1'; end if;
               end if;
            end loop;
         end if;
         if (c_sel_i = '1' and c_we_i = '1' and fast = '0') or inval_i = '1' then
            v_d0.spoil := '1'; v_d1.spoil := '1'; pres.spoil <= '1';
         end if;

         -- d0's copy: from its buffer into the arrays, the written bytes skipped, trailing the
         -- words (a longword once both its words are in: at the fetch's end only the last one
         -- is left); the first longword of the half, or of the block, up to the last; the
         -- write port is free when no write was pushed this clock
         v_done_pf := '1';
         v_cend := false;
         if dn > 0 then
            if c_act = '0' then
               c_act <= '1';
               if d0.two = '1' then c_k <= (others => '0'); else c_k <= unsigned(std_logic_vector'(d0.tag(4) & "00")); end if;
            elsif v_cwe = "0000" then
               -- the words in so far (registered): for d0 receiving, f_idx from the fetch's first word
               if d0.two = '1' then v_wi := to_integer(c_k) * 2 + 1; else v_wi := to_integer(c_k(1 downto 0)) * 2 + 1; end if;
               if d0.done = '1' or to_integer(f_idx) > v_wi then
                  if d0.two = '1' and c_k(2) = '1' then v_cpl := d0.line1; else v_cpl := d0.line0; end if;
                  for l in 0 to 3 loop v_ce(l) := not v_d0.mask(to_integer(c_k) * 4 + l); end loop;
                  v_cwa := v_cpl * 4 + to_integer(c_k(1 downto 0));
                  v_cwe := v_ce;
                  if d0.buf = '0' then
                     v_cwd := b0(to_integer(c_k) * 2)(7 downto 0) & b0(to_integer(c_k) * 2)(15 downto 8) &
                              b0(to_integer(c_k) * 2 + 1)(7 downto 0) & b0(to_integer(c_k) * 2 + 1)(15 downto 8);
                  else
                     v_cwd := b1(to_integer(c_k) * 2)(7 downto 0) & b1(to_integer(c_k) * 2)(15 downto 8) &
                              b1(to_integer(c_k) * 2 + 1)(7 downto 0) & b1(to_integer(c_k) * 2 + 1)(15 downto 8);
                  end if;
                  c_k <= c_k + 1;
                  if (d0.two = '1' and c_k = 7) or (d0.two = '0' and c_k(1 downto 0) = "11") then v_cend := true; end if;
               end if;
            end if;
         end if;
         if v_cend then
            v_pop := true;
            c_act <= '0';
            if v_d0.spoil = '0' then
               valid(d0.line0) <= '1';
               if d0.two = '1' then valid(d0.line1) <= '1'; end if;
            end if;
            v_done_pf := d0.pf;
            settle <= '1';
            v_d0 := v_d1;
            v_dn := dn - 1;
         end if;
         if v_push then
            v_new := pres;
            if v_dn = 0 then v_d0 := v_new; else v_d1 := v_new; end if;
            v_dn := v_dn + 1;
         end if;
         if v_cend then c_act <= '0'; end if;              -- (the start above may have set it in the same clock)

         -- a fetch may be presented when no write that is still queued or streaming targets
         -- its line (round 3: the rule was "the queue drained", which held every prefetch
         -- behind a row's store burst; what is queued to OTHER lines may follow the fetch's
         -- read - it does not touch what the fetch reads)
         v_qdem := false; v_qpf := false;
         for i in 0 to 15 loop
            v_qi := to_unsigned(i, 4) - q_rp(3 downto 0);
            if v_qi < q_cnt then
               v_qa := q_mem(i)(55 downto 38);
               if v_qa = rd_addr(21 downto 4) then v_qdem := true; end if;
               if v_qa = pf_addr or (pf_two = '1' and v_qa(21 downto 5) = pf_addr(21 downto 5)) then v_qpf := true; end if;
            end if;
         end loop;
         if state /= S_IDLE then
            if addr_r(21 downto 4) = rd_addr(21 downto 4) then v_qdem := true; end if;
            if addr_r(21 downto 4) = pf_addr or (pf_two = '1' and addr_r(21 downto 5) = pf_addr(21 downto 5)) then v_qpf := true; end if;
         end if;
         -- pf-coh (2026-12-10, the one-off pixel): the write pushed in THIS clock is in no queue entry yet -
         -- a fetch of its line presented in this clock would read the VRAM ahead of it and validate the line
         -- without its bytes (tb_vchain (f): the ROM's edge read reaches the port right behind the store of the
         -- row's last full longword, the same line - the island's bus unit lets a read pass a posted store to
         -- other bytes); the push also writes the arrays of a PRESENTED fetch's line (above), and a write into
         -- the line whose hit answer is being assembled starts that answer over (R_HIT)
         if v_push_w then
            if fp_addr_i(21 downto 4) = rd_addr(21 downto 4) then v_qdem := true; end if;
            if fp_addr_i(21 downto 4) = pf_addr or (pf_two = '1' and fp_addr_i(21 downto 5) = pf_addr(21 downto 5)) then v_qpf := true; end if;
         end if;

         -- the next fetch to present
         if lf_req = '1' then
            if v_push then lf_req <= '0'; end if;
         elsif settle = '0' then
            if rd_pend = '1' and rstate = R_IDLE and rd_hit = '0' and not v_pop
               and not (v_dn > 0 and ((v_d0.two = '0' and v_d0.tag = rd_addr(21 downto 4)) or (v_d0.two = '1' and v_d0.tag(21 downto 5) = rd_addr(21 downto 5))))
               and not (v_dn > 1 and ((v_d1.two = '0' and v_d1.tag = rd_addr(21 downto 4)) or (v_d1.two = '1' and v_d1.tag(21 downto 5) = rd_addr(21 downto 5)))) then
               -- the demand read's: once no queued write targets its line (the stream keeps running)
               -- and no fetch in flight holds its line index
               if not v_qdem and v_dn < 2 and not idx_used(rd_line, v_d0, v_d1, pres, v_dn, lf_req) then
                  v_pres := true; v_new := C_DESC0; v_new.tag := rd_addr(21 downto 4); v_new.pf := '0';
               end if;
            elsif pf_req = '1' then
               v_tl := line_of(pf_addr);
               if (valid(v_tl) = '1' and tags(v_tl) = pf_addr)
                  or (v_dn > 0 and ((v_d0.two = '0' and v_d0.tag = pf_addr) or (v_d0.two = '1' and v_d0.tag(21 downto 5) = pf_addr(21 downto 5))))
                  or (v_dn > 1 and ((v_d1.two = '0' and v_d1.tag = pf_addr) or (v_d1.two = '1' and v_d1.tag(21 downto 5) = pf_addr(21 downto 5)))) then
                  pf_req <= '0';                         -- fetched meanwhile, or in flight
               elsif not v_qpf and v_dn < 2
                  and not idx_used(line_of(pf_addr(21 downto 5) & (pf_addr(4) and not pf_two)), v_d0, v_d1, pres, v_dn, lf_req)
                  and not (pf_two = '1' and idx_used(line_of(pf_addr(21 downto 5) & '1'), v_d0, v_d1, pres, v_dn, lf_req)) then
                  v_pres := true; v_new := C_DESC0; v_new.tag := pf_addr; v_new.two := pf_two; v_new.pf := '1';
                  pf_req <= '0';
               end if;
            end if;
         end if;
         if v_pres then
            v_new.tag(4) := v_new.tag(4) and not v_new.two;     -- a block fetch starts at its first line
            v_new.line0 := line_of(v_new.tag);
            v_new.line1 := line_of(v_new.tag(21 downto 5) & '1');
            valid(v_new.line0) <= '0';
            tags(v_new.line0)  <= v_new.tag;
            if v_new.two = '1' then
               valid(v_new.line1) <= '0';
               tags(v_new.line1)  <= v_new.tag(21 downto 5) & '1';
            end if;
            v_new.buf := bsel;
            bsel   <= not bsel;
            pres   <= v_new;
            lf_req <= '1';
         end if;
         d0 <= v_d0; d1 <= v_d1; dn <= v_dn;
         if v_pop and v_done_pf = '0' then rstate <= R_HIT; end if;

         -- the demand read: answered from the cache when it hits; a miss is the fill engine's
         -- (it waits for a running prefetch - which may be fetching this very line)
         case rstate is
            when R_IDLE =>
               if rd_pend = '1' and rd_hit = '1' then rstate <= R_HIT; end if;
            when R_HIT =>
               -- a longword, or the four of a 16-byte line one a clock (h_k), the first in the
               -- top bits of fpv_rline_o
               if rd_isline = '1' then
                  v_ci := rd_line * 4 + to_integer(h_k);
               else
                  v_ci := rd_line * 4 + to_integer(unsigned(rd_addr(3 downto 2)));
               end if;
               rd_long <= ce_lo(v_ci) & ce_hi(v_ci) & co_lo(v_ci) & co_hi(v_ci);
               rd_lineb(127 - 32 * to_integer(h_k) downto 96 - 32 * to_integer(h_k)) <= ce_lo(v_ci) & ce_hi(v_ci) & co_lo(v_ci) & co_hi(v_ci);
               h_k     <= h_k + 1;
               if v_rehit then                                   -- (pf-coh) a write into this line landed in the arrays this clock: the
                  h_k <= (others => '0');                        -- answer starts over, so it carries the write whole, never half
               elsif rd_isline = '0' or h_k = 3 then
                  ack     <= req_seen;
                  rd_pend <= '0';
                  rstate  <= R_IDLE;
               end if;
         end case;

         -- the stride detector, the clock after a read was taken: the delta of the LONGWORD
         -- addresses (a 1-bit row of 104 bytes is six and a half lines: the line delta would
         -- alternate); a delta that repeats predicts the next read at that delta; a delta equal
         -- to the one two reads back (round 3: a fill's or copy's left and right edge a row -
         -- the deltas alternate) predicts the read one PERIOD on, the same edge in the next row
         -- (the other edge is the next read's own prediction, and a whole row of stores lies
         -- between a read and its prediction instead of a few); the line is fetched
         if rd_new = '1' then
            v_cur := unsigned(rd_addr(21 downto 2));
            v_d   := v_cur - last_cur;
            last_cur  <= v_cur;
            last_d    <= v_d;
            last_d2   <= last_d;
            have_last <= '1';
            v_hit2 := false;
            if have_last = '1' and v_d /= 0 and v_d = last_d then
               v_hit2 := true; v_dd := v_d;
            elsif have_last = '1' and v_d /= 0 and v_d = last_d2 and last_d /= 0 then
               v_hit2 := true; v_dd := last_d + v_d;
            end if;
            if v_hit2 then
               v_d   := v_dd;
               v_up  := v_d(19) = '0';
               v_ta  := v_cur + v_d;
               v_cl  := v_cur(19 downto 2);
               v_t   := v_ta(19 downto 2);
               -- a stride inside the line is a sequential walk: the next line is the target
               if v_t = v_cl then
                  if v_up then v_t := v_cl + 1; else v_t := v_cl - 1; end if;
               end if;
               v_seq := (v_t = v_cl + 1) or (v_t = v_cl - 1);
               v_tl  := line_of(std_logic_vector(v_t));
               -- a sequential target that is cached, or in the fill running now, is one line too
               -- near: go one further, so the next fetch starts behind the current one
               v_have := (valid(v_tl) = '1' and tags(v_tl) = std_logic_vector(v_t)) or
                         (dn > 0 and ((d0.two = '0' and d0.tag = std_logic_vector(v_t)) or (d0.two = '1' and d0.tag(21 downto 5) = std_logic_vector(v_t(17 downto 1))))) or
                         (dn > 1 and ((d1.two = '0' and d1.tag = std_logic_vector(v_t)) or (d1.two = '1' and d1.tag(21 downto 5) = std_logic_vector(v_t(17 downto 1))))) or
                         (lf_req = '1' and ((pres.two = '0' and pres.tag = std_logic_vector(v_t)) or (pres.two = '1' and pres.tag(21 downto 5) = std_logic_vector(v_t(17 downto 1)))));
               if v_seq and v_have then
                  if v_up then v_t := v_t + 1; else v_t := v_t - 1; end if;   -- one line further ahead
                  v_tl := line_of(std_logic_vector(v_t));
               end if;
               -- a sequential pattern fetches the whole block when the target is the line the
               -- pattern enters it by (the other line is still to come), else the line alone
               v_two := '0';
               if v_seq then
                  if v_up then v_two := not v_t(0); else v_two := v_t(0); end if;
               end if;
               if not (valid(v_tl) = '1' and tags(v_tl) = std_logic_vector(v_t)) and v_tl /= rd_line then
                  pf_req  <= '1';
                  pf_addr <= std_logic_vector(v_t);
                  pf_two  <= v_two;
               end if;
            end if;
         end if;

         -- the cache's one write port (vramfp-lutram)
         if v_cwe(3) = '1' then ce_lo(v_cwa) <= v_cwd(31 downto 24); end if;
         if v_cwe(2) = '1' then ce_hi(v_cwa) <= v_cwd(23 downto 16); end if;
         if v_cwe(1) = '1' then co_lo(v_cwa) <= v_cwd(15 downto 8);  end if;
         if v_cwe(0) = '1' then co_hi(v_cwa) <= v_cwd(7 downto 0);   end if;

         -- another writer: the CPU's 16-bit port, the blitter (the fetches' spoils are set above)
         if (c_sel_i = '1' and c_we_i = '1' and fast = '0') or inval_i = '1' then
            valid   <= (others => '0');
         end if;

         if rst_i = '1' then
            state <= S_IDLE; req_seen <= '0'; ack <= '0';
            q_wp <= (others => '0'); q_rp <= (others => '0'); rd_pend <= '0';
            rstate <= R_IDLE; dn <= 0; lf_req <= '0'; valid <= (others => '0'); wfull_r <= '0'; settle <= '0'; c_act <= '0';
            pf_req <= '0'; have_last <= '0'; rd_new <= '0';
         end if;
      end if;
   end process p_fast;

end architecture synthesis;
