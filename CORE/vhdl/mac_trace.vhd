----------------------------------------------------------------------------------
-- MegaMac: the CPU access trace (increment M2, 2026-10-21)
--
-- A ring of the last 1024 accesses the CPU made on the 16-bit side of the bus
-- (I/O, misaligned memory), 4 words each, in block RAM, plus counters, readable by
-- the QNICE firmware as a device (C_DEV_MAC_TRACE): window 0 = the ring, entry n at
-- word 4n: [0] address 31..16, [1] address 15..0, [2] data (read: what the CPU got,
-- write: what it wrote), [3] flags: bit 15 read, 14 UDS, 13 LDS, bit 12 = an fp SAMPLE
-- (every 65536th aligned RAM/ROM access of the island: [0..1] its SDRAM byte address,
-- [2] the fp counter 31..16, so the sweep of a RAM test or the place of a loop shows),
-- 7..0 the low byte of a MILLISECOND counter at that moment (trace-ms, 2026-11-19; before:
-- the fp access counter's low byte, which jumps at random between entries microseconds
-- apart - the EtherTalk open's two endings, a rejected echo and a 66 ms timeout, could not be
-- told apart). trace-pair (2026-11-19): a 16-bit cycle that completes while the previous
-- entry is still being written (4 clocks) waits in a one-entry slot instead of being lost -
-- the island splits a longword into two 16-bit cycles and the I/O slice answers the second
-- within those clocks, so the ring held only the first half of every longword register
-- access (the SONIC's, always 0) and never the value. Window 1 = status, words:
-- [0] write pointer (next entry), [1..2] fp counter lo/hi, [3..4] last fp address
-- (SDRAM long address, lo/hi), [5] flags: bit 0 ROM overlay, bit 1 CPU RESET
-- instruction active, bit 2 frozen, bit 3 DMA entries on, [6] bus timeouts, [7] write: bit 0 = freeze,
-- [8..9] the PC of the last retired instruction hi/lo, [10] bit 0 = the core is
-- halted (double fault), [11] write: the address filter value (address bits 31..16),
-- [12] write: its mask - a bus cycle is recorded only where (address and mask) = (value
-- and mask); [13]/[14] (M4, 2026-10-22) value / mask of address bits 15..0 (0 = the old
-- 16-bit filter); [15..18] an EXCLUDE filter in the same layout (value hi, mask hi, value
-- lo, mask lo): a cycle whose address matches it is not recorded while its mask is not
-- 0 (the ROM's status polls flood a ring otherwise); [20..23] (frz-trig, 2026-12-23) a FREEZE
-- TRIGGER in the same layout: the first bus cycle whose address matches it (mask not 0) freezes
-- the trace in that clock - the ring, the PC ring and the retired-PC ring all stop with the
-- access as their newest entry (the firmware's watches scan the ring from QNICE and freeze a
-- millisecond late, which a tight loop fills); [5] bit 4 = that trigger fired; a write of 0 to
-- word 7 (unfreeze) clears it. Include mask 0 = everything, and
-- only then are the fp samples and the low-memory writes recorded too (they would flood
-- a filtered ring: the VBL handler writes low memory six times a frame). Window 2 = the PC ring: entry n at word 2n: [0] PC 31..16,
-- [1] PC 15..0 - the retired PC at (or just before) the moment the entry was written.
-- Window 3 (ret-ring, 2026-12-23) = the RETIRED-PC ring: 2048 entries, one per retired
-- instruction, written at the CPU clock from the island's retire pulse (ret_i/ret_pc_i), stopped
-- while the trace is frozen; entry n at word 2n: [0] PC 31..16, [1] PC 15..0; status word [39] =
-- its write pointer at the freeze = the oldest entry. The firmware's 'q' prints it oldest first.
-- [19] write (sonic-dmatrace, 2026-11-23): bit 0 = record the SONIC's DMA accesses too
-- (dma_i from mac_sonic): two entries an access like the low-memory writes - the
-- Macintosh address and the high half (flag bit 9), the address + 2 and the low half
-- (bits 9 and 8); bit 15 = a read, bits 14/13 = the half's byte enables, as UDS/LDS.
-- The include filter does not apply to them (they are what the chip read from RAM -
-- the frame of a failed self-test - next to the register ring). Default off.
--
-- The PC comes from the island's debug view (the WB stage, clk_cpu domain, 2026-10-22):
-- a toggle handshake fetches it over and over (hold in the CPU domain, taken in the
-- core domain after the acknowledge, the clock pair's set_max_delay covers the data);
-- every entry gets the newest value when it starts and the next fetched one after.
-- With the code running from the caches the bus shows only I/O: the PC says where.
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mac_trace is
   port (
      clk_i          : in  std_logic;                     -- core clock
      rst_i          : in  std_logic;
      stb_i          : in  std_logic;                     -- a 16-bit bus cycle completed
      addr_i         : in  std_logic_vector(31 downto 0);
      data_i         : in  std_logic_vector(15 downto 0);
      rd_i           : in  std_logic;
      uds_n_i        : in  std_logic;
      lds_n_i        : in  std_logic;
      aux_i          : in  std_logic_vector(7 downto 0) := (others => '0');   -- pdma-fifo trace (2026-12-16): replaces the ms byte of a CPU entry while auxv_i
      auxv_i         : in  std_logic := '0';
      fp_stb_i       : in  std_logic;                     -- an fp request (toggle of fp_req)
      fp_walk_i      : in  std_logic := '0';              -- MegaMac 2026-10-26: the counters by kind
      fp_line_i      : in  std_logic := '0';
      l2_hits_i      : in  std_logic_vector(31 downto 0) := (others => '0');
      vw_i           : in  std_logic := '0';              -- MegaMac 2026-10-27: a VRAM fast-port write / read taken (mac_vramfp)
      vr_i           : in  std_logic := '0';
      eth_i          : in  std_logic_vector(63 downto 0) := (others => '0');   -- MegaMac 2026-10-28: the SONIC - status words 12 (frames
                                                                                -- sent & received), 13 (ISR), 14 (CR), 15 (the PHY's link)
      fp_addr_i      : in  std_logic_vector(25 downto 2);
      fp_we_i        : in  std_logic;
      fp_wdata_i     : in  std_logic_vector(31 downto 0);
      overlay_i      : in  std_logic;
      resetout_n_i   : in  std_logic;
      berr_i         : in  std_logic;
      cpu_clk_i      : in  std_logic;                     -- the island's clock
      pc_i           : in  std_logic_vector(31 downto 0); -- clk_cpu domain
      halted_i       : in  std_logic;                     -- clk_cpu domain
      sr_i           : in  std_logic_vector(15 downto 0) := (others => '0');  -- (irq-dbg, 2026-12-22) clk_cpu domain: the SR (word 37) and
      irq_i          : in  std_logic_vector(15 downto 0) := (others => '0');  -- the interrupt-entry terms (word 38), fetched with the PC
      ret_i          : in  std_logic := '0';                                  -- (ret-ring, 2026-12-23) clk_cpu domain: an instruction retired
      ret_pc_i       : in  std_logic_vector(31 downto 0) := (others => '0');  -- this clock, its PC: window 3 = the ring of the last 2048 retired PCs
      perf_i         : in  std_logic_vector(15 downto 0) := (others => '0');  -- (perf, 2026-12-27) clk_cpu domain: the performance counters' events,
                                                                              -- one 48-bit counter a bit (ap040_pipe_core.v / compat dbg_perf); window 4
      hlt_i          : in  std_logic_vector(15 downto 0) := (others => '0');  -- (hlt-dbg, 2026-12-26) clk_cpu domain, static once the core halted:
      hlt_a_i        : in  std_logic_vector(31 downto 0) := (others => '0');  -- why (word 40), the faulting address (41 hi, 42 lo), the frame's SP
      hlt_sp_i       : in  std_logic_vector(31 downto 0) := (others => '0');  -- (43 hi, 44 lo); fetched with the PC
      hlt_fa_i       : in  std_logic_vector(31 downto 0) := (others => '0');  -- (hlt-dbg2) the exception in progress: its address (45, 46),
      hlt_ss_i       : in  std_logic_vector(31 downto 0) := (others => '0');  -- its SSW word (47, 48)
      mmu_i          : in  std_logic_vector(159 downto 0) := (others => '0'); -- (hlt-dbg2) URP & SRP & TC & DTT0 & DTT1 (49..58, hi/lo each)
      dbg_i          : in  std_logic_vector(15 downto 0) := (others => '0');  -- status word 11: the interrupt state
      eth2_i         : in  std_logic_vector(79 downto 0) := (others => '0');  -- sonic-dmalat (2026-11-17): the SONIC's DMA counters, words 32..36
      dma_i          : in  std_logic_vector(69 downto 0) := (others => '0');  -- sonic-dmatrace (2026-11-23): the SONIC's DMA accesses (mac_sonic
                                                                             -- dma_o): two entries each while status word 19 bit 0 is set

      qnice_clk_i    : in  std_logic;
      qnice_rst_i    : in  std_logic;
      qnice_addr_i   : in  std_logic_vector(27 downto 0);
      qnice_data_i   : in  std_logic_vector(15 downto 0);
      qnice_ce_i     : in  std_logic;
      qnice_we_i     : in  std_logic;
      qnice_data_o   : out std_logic_vector(15 downto 0)
   );
end entity mac_trace;

architecture synthesis of mac_trace is
   signal wp         : unsigned(9 downto 0) := (others => '0');
   signal fp_cnt     : unsigned(31 downto 0) := (others => '0');
   signal fp_req_d   : std_logic := '0';
   signal fp_last    : std_logic_vector(25 downto 2) := (others => '0');
   signal fp_sample  : std_logic := '0';                  -- the 65536th fp access: write a sample entry
   signal lm_pend    : std_logic := '0';                  -- a low-memory write to record (2 entries)
   signal lm_half    : std_logic := '0';                  -- which half is next
   signal lm_addr    : std_logic_vector(25 downto 2);
   signal lm_data    : std_logic_vector(31 downto 0);
   signal berr_cnt   : unsigned(15 downto 0) := (others => '0');
   signal berr_d     : std_logic := '0';
   signal ms_pre     : unsigned(14 downto 0) := (others => '0');  -- trace-ms: 28375 core clocks = 1 ms
   signal ms_cnt     : unsigned(15 downto 0) := (others => '0');
   signal e_lo       : std_logic_vector(7 downto 0);        -- a CPU entry's low flag byte: aux_i for a pseudo-DMA access (pdma-fifo trace), else the ms count
   signal p_valid    : std_logic := '0';                  -- trace-pair: the cycle that came while an entry was written
   signal p_addr     : std_logic_vector(31 downto 0) := (others => '0');
   signal p_data     : std_logic_vector(15 downto 0) := (others => '0');
   signal p_flags    : std_logic_vector(15 downto 0) := (others => '0');
   signal dma_on_q   : std_logic := '0';                  -- sonic-dmatrace: record the SONIC's DMA (QNICE clock)
   signal dma_on     : std_logic;                         -- core clock
   signal dma_pend   : std_logic := '0';                  -- a DMA access to record (2 entries)
   signal dma_half   : std_logic := '0';
   signal dma_we     : std_logic := '0';
   signal dma_be     : std_logic_vector(3 downto 0) := (others => '0');
   signal dma_addr   : std_logic_vector(31 downto 0) := (others => '0');
   signal dma_data   : std_logic_vector(31 downto 0) := (others => '0');
   signal frozen_q   : std_logic := '0';                  -- QNICE clock
   signal frozen_sw  : std_logic;                         -- core clock: the firmware's freeze
   signal frozen     : std_logic;                         -- core clock: the firmware's or the trigger's
   signal frz_hw     : std_logic := '0';                  -- (frz-trig) the trigger fired, until an unfreeze
   signal unfrz_t_q  : std_logic := '0';                  -- toggles on every unfreeze write (QNICE clock)
   signal unfrz_s    : std_logic;                         -- core clock
   signal unfrz_d    : std_logic := '0';
   -- the filters (QNICE clock -> core clock): include value/mask, exclude value/mask,
   -- (frz-trig) the freeze trigger's value/mask
   signal filt_q     : std_logic_vector(191 downto 0) := (others => '0');
   signal filt       : std_logic_vector(191 downto 0);
   signal inc_val, inc_mask, exc_val, exc_mask, trg_val, trg_mask : std_logic_vector(31 downto 0);
   signal rec_ok     : std_logic;                                          -- the filters let this address through
   signal status_q   : std_logic_vector(59 * 16 - 1 downto 0);   -- (sonic-dmalat: 37 words; irq-dbg: 39; ret-ring: 40; hlt-dbg: 45; hlt-dbg2: 59)
   -- MegaMac 2026-10-26: the traffic by kind, snapshotted when the trace freezes (so the
   -- words cross stably): line fills, writes, table walks, other fast-port reads, 16-bit
   -- bus RAM reads (uncached, misaligned), L2 hits - status words 16..27; the VRAM fast-port
   -- writes and reads (mac_vramfp, 2026-10-27) - words 28..31
   signal c_fill, c_wr, c_walk, c_fpo, c_busrd, c_vw, c_vr : unsigned(31 downto 0) := (others => '0');
   signal s_fp, s_fill, s_wr, s_walk, s_fpo, s_busrd, s_l2, s_vw, s_vr : unsigned(31 downto 0) := (others => '0');
   signal frozen_d   : std_logic := '0';
   signal s_pc       : std_logic_vector(31 downto 0) := (others => '0');   -- the PC at the freeze (MegaMac 2026-10-27: the profiler's sample; pc_last itself never settles for cdc_stable)
   signal dbg_q      : std_logic_vector(15 downto 0) := (others => '0');
   -- (perf) sixteen 48-bit event counters at the CPU clock, free-running; a QNICE write into window 4
   -- snapshots them (perf_t toggle -> cpu clock), the snapshot crosses to the QNICE clock, words 0..47
   -- of window 4 = counter n at words 3n (bits 47..32), 3n+1, 3n+2
   type perf_arr_t is array (0 to 15) of unsigned(47 downto 0);
   signal perf_cnt   : perf_arr_t := (others => (others => '0'));
   signal perf_r     : std_logic_vector(15 downto 0) := (others => '0');   -- the events registered once more (the routing distance)
   signal perf_snap  : std_logic_vector(16 * 48 - 1 downto 0) := (others => '0');
   type perf_words_t is array (0 to 63) of std_logic_vector(15 downto 0);
   signal perf_words : perf_words_t;                        -- the snapshot as window words (48..63 = 0)
   signal perf_w     : std_logic_vector(15 downto 0) := (others => '0');   -- registered on the QNICE clock, as q_win
   signal perf_t_q   : std_logic := '0';                   -- QNICE clock: the snapshot request toggle
   signal perf_t_s   : std_logic_vector(1 downto 0) := "00";   -- synchronised into the CPU clock
   signal perf_t_d   : std_logic := '0';
   signal status_c   : std_logic_vector(59 * 16 - 1 downto 0);   -- (sonic-dmalat: 37 words; irq-dbg: 39; ret-ring: 40; hlt-dbg: 45; hlt-dbg2: 59)
   attribute async_reg : string;
   -- (ret-ring, 2026-12-23) the retired-PC ring, written in the CPU clock domain: one entry per retired
   -- instruction (ret_i/ret_pc_i), 2048 entries, stopped while the trace is frozen (frozen synchronised
   -- into the CPU clock); the write pointer at the freeze = status word 39 (static then, crosses as is).
   -- Window 3: entry n at word 2n: [0] PC 31..16, [1] PC 15..0; the oldest entry is the one at wp.
   signal frz_s      : std_logic_vector(1 downto 0) := (others => '0');   -- frozen, CPU clock
   signal frz_d      : std_logic := '0';
   signal rp_wp      : unsigned(10 downto 0) := (others => '0');
   signal rp_we      : std_logic := '0';
   signal rp_wa      : std_logic_vector(10 downto 0) := (others => '0');
   signal rp_wd      : std_logic_vector(31 downto 0) := (others => '0');
   signal rp_q       : std_logic_vector(31 downto 0);
   signal s_rwp      : std_logic_vector(10 downto 0) := (others => '0');   -- the write pointer at the freeze (CPU clock)
   attribute async_reg of frz_s : signal is "true";
   -- the PC fetch: core side
   signal req_t      : std_logic := '0';
   signal cap_busy   : std_logic := '0';
   signal ack_s      : std_logic_vector(2 downto 0) := (others => '0');
   signal pc_last    : std_logic_vector(31 downto 0) := (others => '0');
   signal halt_last  : std_logic := '0';
   -- CPU side
   signal req_s      : std_logic_vector(2 downto 0) := (others => '0');
   signal ack_t      : std_logic := '0';
   signal pc_hold    : std_logic_vector(31 downto 0) := (others => '0');
   signal halt_hold  : std_logic := '0';
   signal sr_hold, irq_hold   : std_logic_vector(15 downto 0) := (others => '0');   -- (irq-dbg) with the PC
   signal sr_last, irq_last   : std_logic_vector(15 downto 0) := (others => '0');
   signal s_sr, s_irq         : std_logic_vector(15 downto 0) := (others => '0');   -- at the freeze
   signal hlt_hold, hlt_last  : std_logic_vector(303 downto 0) := (others => '0');  -- (hlt-dbg) with the PC: {why, address, SP, fa, ss, mmu}
   attribute async_reg of ack_s : signal is "true";
   attribute async_reg of req_s : signal is "true";
   signal pcram_we   : std_logic;
   signal pcram_wa   : std_logic_vector(9 downto 0);
   signal pcram_wd   : std_logic_vector(31 downto 0);
   signal pcram_q    : std_logic_vector(31 downto 0);
   -- the entry being written: 4 words, one per clock
   signal w_idx      : unsigned(1 downto 0) := (others => '0');
   signal w_busy     : std_logic := '0';
   signal w_addr     : std_logic_vector(31 downto 0);
   signal w_data     : std_logic_vector(15 downto 0);
   signal w_flags    : std_logic_vector(15 downto 0);
   signal ram_we     : std_logic;
   signal ram_wa     : std_logic_vector(11 downto 0);
   signal ram_wd     : std_logic_vector(15 downto 0);
   signal ram_q      : std_logic_vector(15 downto 0);
   signal q_win      : std_logic_vector(15 downto 0);
begin

   i_cdc_freeze : entity work.cdc_stable
      generic map (G_DATA_SIZE => 1, G_REGISTER_SRC => true)
      port map (src_clk_i => qnice_clk_i, src_data_i(0) => frozen_q, dst_clk_i => clk_i, dst_data_o(0) => frozen_sw);

   i_cdc_unfreeze : entity work.cdc_stable
      generic map (G_DATA_SIZE => 1, G_REGISTER_SRC => true)
      port map (src_clk_i => qnice_clk_i, src_data_i(0) => unfrz_t_q, dst_clk_i => clk_i, dst_data_o(0) => unfrz_s);

   frozen <= frozen_sw or frz_hw;

   i_cdc_dmaon : entity work.cdc_stable
      generic map (G_DATA_SIZE => 1)
      port map (src_clk_i => qnice_clk_i, src_data_i(0) => dma_on_q, dst_clk_i => clk_i, dst_data_o(0) => dma_on);

   i_cdc_filter : entity work.cdc_stable
      generic map (G_DATA_SIZE => 192, G_REGISTER_SRC => true)
      port map (src_clk_i => qnice_clk_i, src_data_i => filt_q, dst_clk_i => clk_i, dst_data_o => filt);
   e_lo     <= aux_i when auxv_i = '1' else std_logic_vector(ms_cnt(7 downto 0));
   inc_val  <= filt(31 downto 0);
   inc_mask <= filt(63 downto 32);
   exc_val  <= filt(95 downto 64);
   exc_mask <= filt(127 downto 96);
   trg_val  <= filt(159 downto 128);
   trg_mask <= filt(191 downto 160);
   rec_ok   <= '1' when (addr_i and inc_mask) = (inc_val and inc_mask) and
                        not (exc_mask /= x"00000000" and (addr_i and exc_mask) = (exc_val and exc_mask)) else '0';

   -- CPU side of the PC fetch: on every request, hold the PC and the halted flag, acknowledge
   p_cpu : process (cpu_clk_i)
   begin
      if rising_edge(cpu_clk_i) then
         req_s <= req_s(1 downto 0) & req_t;
         if req_s(2) /= req_s(1) then
            pc_hold   <= pc_i;
            halt_hold <= halted_i;
            sr_hold   <= sr_i;
            irq_hold  <= irq_i;
            hlt_hold  <= hlt_i & hlt_a_i & hlt_sp_i & hlt_fa_i & hlt_ss_i & mmu_i;   -- (hlt-dbg2)
            ack_t     <= not ack_t;
         end if;
      end if;
   end process p_cpu;

   p_trace : process (clk_i)
   begin
      if rising_edge(clk_i) then
         ram_we <= '0';
         pcram_we <= '0';

         -- the PC fetch, free running: request whenever idle, take the held value after the ack
         ack_s <= ack_s(1 downto 0) & ack_t;
         if cap_busy = '0' then
            req_t    <= not req_t;
            cap_busy <= '1';
         elsif ack_s(2) /= ack_s(1) then
            pc_last   <= pc_hold;
            halt_last <= halt_hold;
            sr_last   <= sr_hold;
            irq_last  <= irq_hold;
            hlt_last  <= hlt_hold;
            cap_busy  <= '0';
            pcram_we  <= '1';                                -- the entry being written / the next one
            pcram_wa  <= std_logic_vector(wp);
            pcram_wd  <= pc_hold;
         end if;
         fp_req_d <= fp_stb_i;
         fp_sample <= '0';
         if fp_stb_i /= fp_req_d then
            fp_cnt  <= fp_cnt + 1;
            fp_last <= fp_addr_i;
            if fp_line_i = '1' then c_fill <= c_fill + 1;
            elsif fp_we_i = '1' then c_wr <= c_wr + 1;
            elsif fp_walk_i = '1' then c_walk <= c_walk + 1;
            else c_fpo <= c_fpo + 1; end if;
            if fp_cnt(15 downto 0) = x"FFFF" then
               fp_sample <= '1';
            end if;
            -- a write into the Macintosh low memory $0000-$0FFF (SDRAM $100000-$100FFF): the
            -- vectors and the system globals (MemTop $10C, TheZone $118, SysZone $2A6, the
            -- mouse's MTemp $828 / RawMouse $82C / Mouse $830, CrsrNew $8CE ...; $0400-$0FFF
            -- since 2026-10-24, for the frozen cursor of M4)
            if fp_we_i = '1' and fp_addr_i(25 downto 12) = "00000100000000" and inc_mask = x"00000000" then
               lm_pend <= '1';
               lm_half <= '0';
               lm_addr <= fp_addr_i;
               lm_data <= fp_wdata_i;
            end if;
         end if;
         -- sonic-dmatrace: a completed DMA access of the SONIC (the next one comes tens of
         -- clocks later at the earliest: the coherency handshake and the SDRAM slot)
         if dma_i(69) = '1' and dma_on = '1' and frozen = '0' then
            dma_pend <= '1';
            dma_half <= '0';
            dma_we   <= dma_i(68);
            dma_be   <= dma_i(67 downto 64);
            dma_addr <= dma_i(63 downto 32);
            dma_data <= dma_i(31 downto 0);
         end if;
         if ms_pre = 28374 then                              -- trace-ms: a free-running millisecond count
            ms_pre <= (others => '0');
            ms_cnt <= ms_cnt + 1;
         else
            ms_pre <= ms_pre + 1;
         end if;
         berr_d <= berr_i;
         if berr_i = '1' and berr_d = '0' then
            berr_cnt <= berr_cnt + 1;
         end if;

         if w_busy = '1' then
            ram_we <= '1';
            ram_wa <= std_logic_vector(wp) & std_logic_vector(w_idx);
            if w_idx = "00" then
               pcram_we <= '1';                              -- the newest PC known at the start
               pcram_wa <= std_logic_vector(wp);
               pcram_wd <= pc_last;
            end if;
            case w_idx is
               when "00"   => ram_wd <= w_addr(31 downto 16);
               when "01"   => ram_wd <= w_addr(15 downto 0);
               when "10"   => ram_wd <= w_data;
               when others => ram_wd <= w_flags;
            end case;
            if w_idx = "11" then
               w_busy <= '0';
               wp     <= wp + 1;
            end if;
            w_idx <= w_idx + 1;
            if stb_i = '1' and frozen = '0' and rec_ok = '1' then   -- trace-pair: the second half of a longword
               p_valid <= '1';
               p_addr  <= addr_i;
               p_data  <= data_i;
               p_flags <= rd_i & uds_n_i & lds_n_i & "00000" & e_lo;
            end if;
         elsif p_valid = '1' then                            -- the waiting cycle first (it is the older one)
            w_busy  <= '1';
            w_idx   <= (others => '0');
            w_addr  <= p_addr;
            w_data  <= p_data;
            w_flags <= p_flags;
            if stb_i = '1' and frozen = '0' and rec_ok = '1' then
               p_addr  <= addr_i;
               p_data  <= data_i;
               p_flags <= rd_i & uds_n_i & lds_n_i & "00000" & e_lo;
            else
               p_valid <= '0';
            end if;
         elsif stb_i = '1' and frozen = '0' and rec_ok = '1' then
            w_busy  <= '1';
            w_idx   <= (others => '0');
            w_addr  <= addr_i;
            w_data  <= data_i;
            w_flags <= rd_i & uds_n_i & lds_n_i & "00000" & e_lo;
         elsif dma_pend = '1' and frozen = '0' then
            -- sonic-dmatrace: two entries, flag bit 9 = a DMA access (bit 15 read, 14/13 the
            -- half's byte enables as UDS/LDS), bit 8 = the low half; the include filter does not apply
            w_busy  <= '1';
            w_idx   <= (others => '0');
            if dma_half = '0' then
               w_addr  <= dma_addr(31 downto 2) & "00";
               w_data  <= dma_data(31 downto 16);
               w_flags <= (not dma_we) & (not dma_be(3)) & (not dma_be(2)) & "000" & "10" & std_logic_vector(ms_cnt(7 downto 0));
               dma_half <= '1';
            else
               w_addr  <= dma_addr(31 downto 2) & "10";
               w_data  <= dma_data(15 downto 0);
               w_flags <= (not dma_we) & (not dma_be(1)) & (not dma_be(0)) & "000" & "11" & std_logic_vector(ms_cnt(7 downto 0));
               dma_pend <= '0';
            end if;
         elsif fp_sample = '1' and frozen = '0' and inc_mask = x"00000000" then
            w_busy  <= '1';
            w_idx   <= (others => '0');
            w_addr  <= "000000" & fp_last & "00";
            w_data  <= std_logic_vector(fp_cnt(31 downto 16));
            w_flags <= "0001" & "0000" & std_logic_vector(ms_cnt(7 downto 0));
         elsif lm_pend = '1' and frozen = '0' and inc_mask = x"00000000" then
            -- two entries: the high half (flag bit 11) and the low half (bits 11 and 10)
            w_busy  <= '1';
            w_idx   <= (others => '0');
            if lm_half = '0' then
               w_addr  <= "000000" & lm_addr & "00";
               w_data  <= lm_data(31 downto 16);
               w_flags <= "00001" & "000" & std_logic_vector(ms_cnt(7 downto 0));
               lm_half <= '1';
            else
               w_addr  <= "000000" & lm_addr & "10";
               w_data  <= lm_data(15 downto 0);
               w_flags <= "000011" & "00" & std_logic_vector(ms_cnt(7 downto 0));
               lm_pend <= '0';
            end if;
         end if;

         if stb_i = '1' and rd_i = '1' and addr_i(31 downto 26) = "000000" then
            c_busrd <= c_busrd + 1;                          -- a RAM read on the 16-bit bus
         end if;
         if vw_i = '1' then c_vw <= c_vw + 1; end if;
         if vr_i = '1' then c_vr <= c_vr + 1; end if;
         -- (frz-trig) the freeze trigger: the matching cycle is still recorded (frozen is 0 in
         -- its clock), everything after it is not; an unfreeze write re-arms it
         unfrz_d <= unfrz_s;
         if stb_i = '1' and trg_mask /= x"00000000" and (addr_i and trg_mask) = (trg_val and trg_mask) then
            frz_hw <= '1';
         end if;
         if unfrz_s /= unfrz_d or rst_i = '1' then
            frz_hw <= '0';
         end if;
         frozen_d <= frozen;
         if frozen = '1' and frozen_d = '0' then              -- the snapshot at the freeze
            s_fp <= fp_cnt; s_fill <= c_fill; s_wr <= c_wr; s_walk <= c_walk;
            s_fpo <= c_fpo; s_busrd <= c_busrd; s_l2 <= unsigned(l2_hits_i);
            s_vw <= c_vw; s_vr <= c_vr;
            s_pc <= pc_last; s_sr <= sr_last; s_irq <= irq_last;
         end if;
         if rst_i = '1' then
            wp       <= (others => '0');
            w_busy   <= '0';
            fp_cnt   <= (others => '0');
            berr_cnt <= (others => '0');
            c_fill <= (others => '0'); c_wr <= (others => '0'); c_walk <= (others => '0');
            c_fpo <= (others => '0'); c_busrd <= (others => '0');
            c_vw <= (others => '0'); c_vr <= (others => '0');
         end if;
      end if;
   end process p_trace;

   status_c <= hlt_last(15 downto 0) & hlt_last(31 downto 16) &                                      -- 58, 57: DTT1 lo/hi (hlt-dbg2, 2026-12-26)
               hlt_last(47 downto 32) & hlt_last(63 downto 48) &                                     -- 56, 55: DTT0
               hlt_last(79 downto 64) & hlt_last(95 downto 80) &                                     -- 54, 53: TC
               hlt_last(111 downto 96) & hlt_last(127 downto 112) &                                  -- 52, 51: SRP
               hlt_last(143 downto 128) & hlt_last(159 downto 144) &                                 -- 50, 49: URP
               hlt_last(175 downto 160) & hlt_last(191 downto 176) &                                 -- 48, 47: the exception in progress: its SSW word lo/hi
               hlt_last(207 downto 192) & hlt_last(223 downto 208) &                                 -- 46, 45: its address lo/hi
               hlt_last(239 downto 224) & hlt_last(255 downto 240) &                                 -- 44, 43: the frame's SP lo/hi at the halt (hlt-dbg, 2026-12-26)
               hlt_last(271 downto 256) & hlt_last(287 downto 272) &                                 -- 42, 41: the faulting address lo/hi
               hlt_last(303 downto 288) &                                                            -- 40: why the core halted (ap040_ea_fetch dbg_hlt)
               "00000" & s_rwp &                                                                     -- 39: the retired-PC ring's write pointer at the freeze (ret-ring)
               s_irq & s_sr &                                                                         -- 38, 37: the island's interrupt-entry terms and SR at the freeze (irq-dbg)
               eth2_i &                                                                              -- 36..32: the SONIC's DMA counters (sonic-dmalat)
               std_logic_vector(s_vr(31 downto 16)) & std_logic_vector(s_vr(15 downto 0)) &        -- 31, 30
               std_logic_vector(s_vw(31 downto 16)) & std_logic_vector(s_vw(15 downto 0)) &        -- 29, 28
               std_logic_vector(s_l2(31 downto 16)) & std_logic_vector(s_l2(15 downto 0)) &        -- 27, 26
               std_logic_vector(s_busrd(31 downto 16)) & std_logic_vector(s_busrd(15 downto 0)) &  -- 25, 24
               std_logic_vector(s_fpo(31 downto 16)) & std_logic_vector(s_fpo(15 downto 0)) &      -- 23, 22
               std_logic_vector(s_walk(31 downto 16)) & std_logic_vector(s_walk(15 downto 0)) &    -- 21, 20
               std_logic_vector(s_wr(31 downto 16)) & std_logic_vector(s_wr(15 downto 0)) &        -- 19, 18
               std_logic_vector(s_fill(31 downto 16)) & std_logic_vector(s_fill(15 downto 0)) &    -- 17, 16
               eth_i(63 downto 48) & eth_i(47 downto 32) & eth_i(31 downto 16) & eth_i(15 downto 0) & -- 15..12: the SONIC (sonic)
               x"0000" &                                                                            -- 11 (unused)
               "000000000000000" & halt_last &
               s_pc(15 downto 0) & s_pc(31 downto 16) &                                              -- 9, 8: the PC at the freeze
               x"0000" &
               std_logic_vector(berr_cnt) &
               "00000000000" & frz_hw & dma_on & frozen & (not resetout_n_i) & overlay_i &                  -- 5: flags (bit 3 = DMA entries on, bit 4 = the freeze trigger fired)
               "000000" & fp_last(25 downto 16) & fp_last(15 downto 2) & "00" &
               std_logic_vector(fp_cnt(31 downto 16)) & std_logic_vector(fp_cnt(15 downto 0)) &
               "000000" & std_logic_vector(wp);

   i_cdc_status : entity work.cdc_stable
      generic map (G_DATA_SIZE => 59 * 16, G_REGISTER_SRC => true)   -- (hlt-dbg2: 59 words)
      port map (src_clk_i => clk_i, src_data_i => status_c, dst_clk_i => qnice_clk_i, dst_data_o => status_q);

   -- (ret-ring) the retired-PC ring: CPU clock
   p_ret : process (cpu_clk_i)
   begin
      if rising_edge(cpu_clk_i) then
         frz_s <= frz_s(0) & frozen;
         frz_d <= frz_s(1);
         rp_we <= '0';
         if ret_i = '1' and frz_s(1) = '0' then
            rp_we <= '1';
            rp_wa <= std_logic_vector(rp_wp);
            rp_wd <= ret_pc_i;
            rp_wp <= rp_wp + 1;
         end if;
         if frz_s(1) = '1' and frz_d = '0' then
            s_rwp <= std_logic_vector(rp_wp);
         end if;
         -- (perf) the counters and their snapshot (the events arrive registered at their sources; one
         -- more stage here pays for the distance from the island before the 48-bit increments)
         perf_r <= perf_i;
         for i in 0 to 15 loop
            if perf_r(i) = '1' then
               perf_cnt(i) <= perf_cnt(i) + 1;
            end if;
         end loop;
         perf_t_s <= perf_t_s(0) & perf_t_q;
         perf_t_d <= perf_t_s(1);
         if perf_t_s(1) /= perf_t_d then
            for i in 0 to 15 loop
               perf_snap((15 - i) * 48 + 47 downto (15 - i) * 48) <= std_logic_vector(perf_cnt(i));   -- counter 0 at the top = word 0
            end loop;
         end if;
      end if;
   end process p_ret;

   -- (the snapshot register is read by the QNICE side directly: it changes only at the request, which
   -- the firmware sends ~10 us before its reads, and CORE.xdc bounds the cpu_clk -> qnice_clk paths
   -- (set_max_delay 20 ns) - the pattern of the island's channels, data registered long before it is
   -- looked at; a cdc_stable of 768 bits was three register copies more, 2.3k flops, for nothing)

   i_retring : entity work.dualport_2clk_ram
      generic map (
         ADDR_WIDTH       => 11,
         DATA_WIDTH       => 32,
         RAM_STYLE_SELECT => "block",
         FALLING_B        => true
      )
      port map (
         clock_a   => cpu_clk_i,
         address_a => rp_wa,
         data_a    => rp_wd,
         wren_a    => rp_we,
         q_a       => open,
         clock_b   => qnice_clk_i,
         address_b => qnice_addr_i(11 downto 1),
         q_b       => rp_q
      ); -- i_retring

   i_ring : entity work.dualport_2clk_ram
      generic map (
         ADDR_WIDTH       => 12,
         DATA_WIDTH       => 16,
         RAM_STYLE_SELECT => "block",
         FALLING_B        => true
      )
      port map (
         clock_a   => clk_i,
         address_a => ram_wa,
         data_a    => ram_wd,
         wren_a    => ram_we,
         q_a       => open,
         clock_b   => qnice_clk_i,
         address_b => qnice_addr_i(11 downto 0),
         q_b       => ram_q
      ); -- i_ring

   i_pcring : entity work.dualport_2clk_ram
      generic map (
         ADDR_WIDTH       => 10,
         DATA_WIDTH       => 32,
         RAM_STYLE_SELECT => "block",
         FALLING_B        => true
      )
      port map (
         clock_a   => clk_i,
         address_a => pcram_wa,
         data_a    => pcram_wd,
         wren_a    => pcram_we,
         q_a       => open,
         clock_b   => qnice_clk_i,
         address_b => qnice_addr_i(10 downto 1),
         q_b       => pcram_q
      ); -- i_pcring

   -- QNICE side: window 0 the ring, window 1 the status words (read), word 7 (write) freeze,
   -- window 2 the PC ring
   p_qnice : process (qnice_clk_i)
      variable v_w : natural range 0 to 63;
   begin
      if falling_edge(qnice_clk_i) then
         v_w := to_integer(unsigned(qnice_addr_i(5 downto 0)));
         if qnice_addr_i(27 downto 12) = x"0001" then
            dbg_q <= dbg_i;                                   -- (a snapshot, not synchronised)
            if v_w <= 10 or (v_w >= 12 and v_w <= 58) then   -- (12..15: the SONIC's words since 2026-10-28; 32..36 its DMA counters; 37, 38 irq-dbg; 39 ret-ring; 40..44 hlt-dbg; 45..58 hlt-dbg2)
               q_win <= status_q(v_w * 16 + 15 downto v_w * 16);
            elsif v_w = 11 then
               q_win <= dbg_q;
            else
               q_win <= (others => '0');
            end if;
            if qnice_ce_i = '1' and qnice_we_i = '1' then
               case v_w is
                  when 7      => frozen_q <= qnice_data_i(0);
                                 if qnice_data_i(0) = '0' then unfrz_t_q <= not unfrz_t_q; end if;   -- (frz-trig) clears the trigger's freeze
                  when 11     => filt_q(31 downto 16)   <= qnice_data_i;   -- include: value hi
                  when 12     => filt_q(63 downto 48)   <= qnice_data_i;   -- include: mask hi
                  when 13     => filt_q(15 downto 0)    <= qnice_data_i;   -- include: value lo
                  when 14     => filt_q(47 downto 32)   <= qnice_data_i;   -- include: mask lo
                  when 15     => filt_q(95 downto 80)   <= qnice_data_i;   -- exclude: value hi
                  when 16     => filt_q(127 downto 112) <= qnice_data_i;   -- exclude: mask hi
                  when 17     => filt_q(79 downto 64)   <= qnice_data_i;   -- exclude: value lo
                  when 18     => filt_q(111 downto 96)  <= qnice_data_i;   -- exclude: mask lo
                  when 19     => dma_on_q <= qnice_data_i(0);             -- sonic-dmatrace: the SONIC's DMA into the ring
                  when 20     => filt_q(159 downto 144) <= qnice_data_i;   -- (frz-trig) trigger: value hi
                  when 21     => filt_q(191 downto 176) <= qnice_data_i;   -- trigger: mask hi
                  when 22     => filt_q(143 downto 128) <= qnice_data_i;   -- trigger: value lo
                  when 23     => filt_q(175 downto 160) <= qnice_data_i;   -- trigger: mask lo
                  when others => null;
               end case;
            end if;
         end if;
         perf_w <= perf_words(to_integer(unsigned(qnice_addr_i(5 downto 0))));   -- (perf) window 4's word
         if qnice_addr_i(27 downto 12) = x"0004" and qnice_ce_i = '1' and qnice_we_i = '1' then
            perf_t_q <= not perf_t_q;                          -- (perf) any write into window 4: snapshot the counters
         end if;
         if qnice_rst_i = '1' then
            frozen_q <= '0';
            filt_q   <= (others => '0');
            dma_on_q <= '0';
         end if;
      end if;
   end process p_qnice;

   -- (perf) window 4, words 0..47: the snapshot, counter n's bits 47..32 at word 3n (the QNICE side
   -- reads a stable copy: the snapshot changes only at its request, ~10 us before the read). The word
   -- is picked from an ARRAY of 64 words and registered on the falling edge like q_win: a variable
   -- part-select of the 768-bit vector straight into QNICE's falling-edge read was a 6-level shifter
   -- in a half-period budget - the first build placed at -5.56 ns on it (hard rule 4)
   g_perf_words : for i in 0 to 63 generate
      g_perf_word : if i < 48 generate
         perf_words(i) <= perf_snap(16 * 48 - 1 - i * 16 downto 16 * 48 - 16 - i * 16);
      else generate
         perf_words(i) <= (others => '0');
      end generate g_perf_word;
   end generate g_perf_words;

   qnice_data_o <= ram_q when qnice_addr_i(27 downto 12) = x"0000" else
                   pcram_q(31 downto 16) when qnice_addr_i(27 downto 12) = x"0002" and qnice_addr_i(0) = '0' else
                   pcram_q(15 downto 0)  when qnice_addr_i(27 downto 12) = x"0002" else
                   rp_q(31 downto 16)    when qnice_addr_i(27 downto 12) = x"0003" and qnice_addr_i(0) = '0' else   -- (ret-ring)
                   rp_q(15 downto 0)     when qnice_addr_i(27 downto 12) = x"0003" else
                   perf_w                when qnice_addr_i(27 downto 12) = x"0004" else   -- (perf)
                   q_win;

end architecture synthesis;
