----------------------------------------------------------------------------------
-- MegaMac: the NCR 53C96 SCSI controller (increment M3, 2026-10-22; the initiator
-- side with real targets since M4)
--
-- The Quadra 800's SCSI chip at slice offset $10000, registers at a 16-byte stride
-- (the register number is address bits 7..4), the pseudo-DMA window at $10100. The
-- host-visible model follows QEMU's hw/scsi/esp.c (GPL-2.0-or-later, Fabrice
-- Bellard / Mark Cave-Ayland and others) in the q800 configuration: no DMA engine,
-- the "DMA" commands move their bytes through the pseudo-DMA window, which the
-- CPU reads and writes as words (two FIFO bytes, the first on D15..D8) or bytes.
-- The targets hang on the byte-level SCSI bus of mac_scsi.vhd: a selection with
-- the ID and ATN, the phase the target drives, bytes out (message out, command,
-- data out) as the target takes them, bytes in (data in, status, message in) as the
-- FIFO has room, MESSAGE ACCEPTED and the bus reset.
--
-- Read registers: 0 TCLO, 1 TCMID, 2 FIFO (pops), 3 CMD, 4 STATUS (bits 2..0 the
-- phase, 4 TC = the counter reached 0, 6 GE, 7 INT), 5 INTERRUPT (read clears it,
-- lowers the interrupt and clears the status bits but TC and the phase; bits: 08
-- function complete, 10 bus service, 20 disconnected, 40 illegal command, 80 SCSI
-- reset), 6 SEQ STEP, 7 FIFO FLAGS (the count), 8 CFG1, 9/10 = 0, 11 CFG2, 12 CFG3,
-- 13 RES3, 14 TCHI = 4 (the chip id, until written), 15 RES4.
-- Write registers: 0..1 TC (the start count; clears STATUS.TC), 2 FIFO (pushes),
-- 3 CMD, 4 BUS ID, 5 SEL TIMEOUT, 6 SYNC PERIOD, 7 SYNC OFFSET, 8 CFG1, 9 CLK CONV,
-- 10 TEST, 11 CFG2, 12 CFG3, 13, 14 TCHI, 15.
-- Commands (bit 7 = DMA: the transfer counter is loaded from the start count, 0 =
-- 65536, and counts the bytes through the FIFO):
--   00 NOP, 01 FLUSH FIFO, 02 RESET CHIP, 03 RESET SCSI BUS (interrupt RST unless
--   CFG1 bit 6; the targets drop the bus)
--   41/42/43 SELECT (without ATN / with ATN / with ATN and stop): the target with
--   BUS ID's ID, or STATUS = 0, interrupt DC, seq step 0 for an empty ID; the FIFO
--   bytes (and the ones the PDMA window delivers) go out as the message (with ATN)
--   and the command; when the target leaves the command phase: interrupt BS|FC, seq
--   step 4; "and stop" stops after the message byte: BS|FC, seq step 1.
--   10 TRANSFER INFORMATION: data out from the FIFO / data in into the FIFO (DMA: up
--   to the counter, STATUS.TC when it reaches 0; without DMA one byte); when the
--   target changes the phase, or the counter is 0 and the FIFO drained: interrupt BS.
--   18 TRANSFER PAD: like 10 with zeros out / bytes in discarded.
--   11 INITIATOR COMMAND COMPLETE: the status byte and the message byte into the
--   FIFO (DMA: the counter counts them), interrupt FC.
--   12 MESSAGE ACCEPTED: the bus is free, interrupt DC, seq step 0, FIFO cleared.
--   44 ENABLE SELECTION (interrupt register cleared), 45 DISABLE SELECTION (cleared
--   and the interrupt raised), 1A/1B SET/RESET ATN (nothing).
--   An initiator command (1x) while no target is connected: interrupt ILLEGAL (40).
-- The interrupt line is STATUS bit 7; the Quadra's glue inverts it into VIA2 CB2
-- (negative edge), DRQ into VIA2 CA2. DRQ (DMA commands only): to the target when
-- two FIFO bytes are free, from the target when two are there. A PDMA access that
-- the FIFO cannot serve yet asks for wait states (wait_o; mac_io.vhd holds the bus
-- cycle, with a timeout).
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mac_esp is
   port (
      clk_i          : in  std_logic;
      rst_i          : in  std_logic;

      -- one-clock accesses: stb_i with the register number (address bits 7..4),
      -- pdma_i for the pseudo-DMA window; rdata_o is valid in the same clock. The
      -- address lines are valid before the strobe: wait_o says whether the access
      -- can be served now (PDMA: the FIFO has the bytes / the room).
      stb_i          : in  std_logic;
      pdma_i         : in  std_logic;
      reg_i          : in  std_logic_vector(3 downto 0);
      rw_i           : in  std_logic;                      -- '1' = read
      uds_n_i        : in  std_logic;                      -- data strobes: both = a word
      lds_n_i        : in  std_logic;
      wdata_i        : in  std_logic_vector(15 downto 0);
      rdata_o        : out std_logic_vector(15 downto 0);
      wait_o         : out std_logic;

      irq_o          : out std_logic;                      -- STATUS bit 7
      drq_o          : out std_logic;

      -- the SCSI bus (mac_scsi.vhd)
      sel_stb_o      : out std_logic;
      sel_id_o       : out std_logic_vector(2 downto 0);
      sel_atn_o      : out std_logic;
      sel_ok_i       : in  std_logic;
      bsy_i          : in  std_logic;
      phase_i        : in  std_logic_vector(2 downto 0);
      tx_stb_o       : out std_logic;
      tx_data_o      : out std_logic_vector(7 downto 0);
      tx_rdy_i       : in  std_logic;
      rx_valid_i     : in  std_logic;
      rx_data_i      : in  std_logic_vector(7 downto 0);
      rx_ack_o       : out std_logic;
      msgacc_o       : out std_logic;
      busrst_o       : out std_logic;
      dbg_o          : out std_logic_vector(7 downto 0)   -- pdma-fifo trace (2026-12-16): f_cnt(4..1) & f_rd, for mac_trace's entry of a pseudo-DMA access
   );
end entity mac_esp;

architecture synthesis of mac_esp is

   constant C_STAT_TC   : natural := 4;
   constant C_STAT_INT  : natural := 7;
   constant C_INTR_FC   : natural := 3;
   constant C_INTR_BS   : natural := 4;
   constant C_INTR_DC   : natural := 5;
   constant C_INTR_IL   : natural := 6;
   constant C_INTR_RST  : natural := 7;

   constant PH_DO : std_logic_vector(2 downto 0) := "000";
   constant PH_DI : std_logic_vector(2 downto 0) := "001";
   constant PH_CD : std_logic_vector(2 downto 0) := "010";
   constant PH_ST : std_logic_vector(2 downto 0) := "011";
   constant PH_MO : std_logic_vector(2 downto 0) := "110";
   constant PH_MI : std_logic_vector(2 downto 0) := "111";

   signal stc        : unsigned(23 downto 0) := (others => '0');       -- the start count (written)
   signal tc         : unsigned(23 downto 0) := (others => '0');       -- the counter (read)
   signal tchi_written : std_logic := '0';
   signal cmd        : std_logic_vector(7 downto 0) := (others => '0');
   signal stat       : std_logic_vector(7 downto 0) := (others => '0');
   signal intr       : std_logic_vector(7 downto 0) := (others => '0');
   signal seq        : std_logic_vector(7 downto 0) := (others => '0');
   signal cfg1       : std_logic_vector(7 downto 0) := x"07";
   signal cfg2, cfg3, res3, res4 : std_logic_vector(7 downto 0) := (others => '0');
   signal busid, seltimo, syncp, synco, clkconv, test : std_logic_vector(7 downto 0) := (others => '0');

   -- the FIFO: 16 bytes
   type t_fifo is array (0 to 15) of std_logic_vector(7 downto 0);
   signal fifo       : t_fifo := (others => (others => '0'));
   signal f_rd, f_wr : unsigned(3 downto 0) := (others => '0');
   signal f_cnt      : unsigned(4 downto 0) := (others => '0');

   -- the running command
   type t_act is (A_NONE, A_SEL, A_TI, A_PAD, A_ICCS);
   signal act        : t_act := A_NONE;
   signal dma        : std_logic := '0';
   signal satns      : std_logic := '0';                    -- SELECT with ATN and stop
   signal nodma_byte : std_logic := '0';                    -- TI without DMA: the one byte went
   signal iccs_n     : natural range 0 to 2 := 0;           -- ICCS: bytes taken
   signal bs_grace   : unsigned(5 downto 0) := (others => '0');   -- counter spent: clocks to wait for the target's phase
   -- (esp-tcint, 2026-12-17) a phase change at the END of a DMA transfer in (the counter spent, bytes still in the FIFO)
   -- does not raise the interrupt at once: it is held until the host has drained the FIFO, so the status register shows
   -- TC without INT for the whole drain, as it does for every other chunk. Before, mac_scsi left the data phase in the
   -- clock its last byte entered the FIFO and TC and INT appeared TOGETHER ($01 -> $93 in one clock, 16 bytes still in
   -- the FIFO); the Quadra ROM's blind-read loop ($408D1F7C) tests TC and INT with two separate status reads a turn and
   -- a turn whose TC read saw the old status and whose INT read saw the new one took its early-end path (the salvage
   -- read of the FIFO, an error returned): Apple's disk driver skipped its partition-map block 1, queued no drive and
   -- the Mac showed the flashing '?' - on exactly the core builds whose CPU timing put the flip between those two reads
   -- (M9-rst-R6 and every build with the predictor's not-taken guess, 2026-12-16/17). A real 53C96 shows TC zero before
   -- the target's phase-change interrupt (the target's own status-phase latency); this hold gives the same order.
   signal pc_pend    : std_logic := '0';
   -- (esp-tcint2, 2026-12-18) the hold is released by the FIFO's drain OR the clock after a status-register read has
   -- RETURNED with TC set (the ROM needs one TC-visible read before INT, no more: the first build, M9-esp-R6, held the
   -- interrupt until the drain alone and a transfer whose host never drained the last chunk waited for INT for ever -
   -- the Mac stopped at the happy Mac, status $13 polled at $40899704) OR a bound of 1024 clocks (an interrupt-driven
   -- host that reads nothing until INT).
   signal pc_seen    : std_logic := '0';
   signal pc_tmo     : unsigned(10 downto 0) := (others => '0');
   signal phase_q    : std_logic_vector(2 downto 0) := PH_DO;
   signal bsy_q      : std_logic := '0';

   signal sel_stb, tx_stb, rx_ack, msgacc, busrst : std_logic := '0';
   signal tx_data    : std_logic_vector(7 downto 0) := (others => '0');

   signal b0, b1     : std_logic_vector(7 downto 0);        -- the next two FIFO bytes
   signal wide       : std_logic;

begin

   irq_o     <= stat(C_STAT_INT);
   sel_stb_o <= sel_stb;
   sel_id_o  <= busid(2 downto 0);
   sel_atn_o <= '1' when cmd(6 downto 0) = "1000010" or cmd(6 downto 0) = "1000011" else '0';
   tx_stb_o  <= tx_stb;
   tx_data_o <= tx_data;
   rx_ack_o  <= rx_ack;
   msgacc_o  <= msgacc;
   dbg_o     <= std_logic_vector(f_cnt(4 downto 1)) & std_logic_vector(f_rd);
   busrst_o  <= busrst;

   wide <= not uds_n_i and not lds_n_i;
   b0   <= fifo(to_integer(f_rd));
   b1   <= fifo(to_integer(f_rd + 1));

   -- DRQ: DMA commands, by the phase's direction
   p_drq : process (all)
   begin
      drq_o <= '0';
      if dma = '1' and bsy_i = '1' then
         case phase_i is
            when PH_MO | PH_CD | PH_DO => if f_cnt <= 14 then drq_o <= '1'; end if;
            when PH_DI | PH_ST | PH_MI => if f_cnt >= 2 then drq_o <= '1'; end if;
            when others => null;
         end case;
      end if;
   end process p_drq;

   -- wait states: a PDMA access the FIFO cannot serve yet
   p_wait : process (all)
   begin
      wait_o <= '0';
      if pdma_i = '1' then
         if rw_i = '1' then
            if (wide = '1' and f_cnt < 2) or f_cnt = 0 then wait_o <= '1'; end if;
         else
            if (wide = '1' and f_cnt > 14) or f_cnt = 16 then wait_o <= '1'; end if;
         end if;
      end if;
   end process p_wait;

   -- the read value, from the current state
   p_rd : process (all)
      variable v : std_logic_vector(7 downto 0);
   begin
      if pdma_i = '1' then
         if wide = '1' then rdata_o <= b0 & b1; else rdata_o <= b0 & b0; end if;
      else
         case reg_i is
            when x"0"   => v := std_logic_vector(tc(7 downto 0));
            when x"1"   => v := std_logic_vector(tc(15 downto 8));
            when x"2"   => v := b0;
            when x"3"   => v := cmd;
            when x"4"   => v := stat;
            when x"5"   => v := intr;
            when x"6"   => v := seq;
            when x"7"   => v := "000" & std_logic_vector(f_cnt);
            when x"8"   => v := cfg1;
            when x"B"   => v := cfg2;
            when x"C"   => v := cfg3;
            when x"D"   => v := res3;
            when x"E"   => if tchi_written = '1' then v := std_logic_vector(tc(23 downto 16)); else v := x"04"; end if;
            when x"F"   => v := res4;
            when others => v := (others => '0');
         end case;
         rdata_o <= v & v;
      end if;
   end process p_rd;

   p_esp : process (clk_i)
      variable v_pop, v_push : natural range 0 to 2;         -- FIFO bytes this clock
      variable v_p0, v_p1    : std_logic_vector(7 downto 0);
      variable v_c           : std_logic_vector(6 downto 0);
      variable v_to          : boolean;                      -- the phase moves bytes to the target
      variable v_from        : boolean;
      variable v_send        : boolean;                      -- a byte may go out now
      variable v_take        : boolean;                      -- a byte may come in now
      variable v_cnt         : unsigned(4 downto 0);
      variable v_tcz         : boolean;
      variable v_sent        : boolean;                     -- a byte went out this clock                      -- the counter reached 0 this clock
      variable v_tc          : unsigned(23 downto 0);
      variable v_b           : std_logic_vector(7 downto 0);

      procedure raise_intr(bits : std_logic_vector(7 downto 0)) is
      begin
         intr <= intr or bits;
         stat(C_STAT_INT) <= '1';
      end procedure;
   begin
      if rising_edge(clk_i) then
         v_pop  := 0;
         v_push := 0;
         v_tc   := tc;
         v_tcz  := false;
         v_sent := false;
         sel_stb <= '0';
         tx_stb  <= '0';
         rx_ack  <= '0';
         msgacc  <= '0';
         busrst  <= '0';
         phase_q <= phase_i;
         bsy_q   <= bsy_i;

         -- the phase bits follow the target while one is connected
         if bsy_i = '1' then
            stat(2 downto 0) <= phase_i;
         end if;

         ------------------------------------------------------------------
         -- host accesses
         ------------------------------------------------------------------
         if stb_i = '1' then
            if rw_i = '1' then
               if pdma_i = '1' then
                  if wide = '1' then v_pop := 2; else v_pop := 1; end if;
               elsif reg_i = x"2" then
                  v_pop := 1;
               elsif reg_i = x"4" then
                  -- (esp-tcint2) a status read that returned TC zero while the end-of-transfer interrupt is held
                  if pc_pend = '1' and stat(C_STAT_TC) = '1' then pc_seen <= '1'; end if;
               elsif reg_i = x"5" then
                  -- the interrupt register: cleared, the interrupt lowered, the status
                  -- keeps TC and the phase
                  intr <= (others => '0');
                  stat <= "000" & stat(4) & '0' & stat(2 downto 0);
               end if;
            else
               if pdma_i = '1' then
                  -- (mac_io holds a PDMA write until the FIFO has the room)
                  if wide = '1' then
                     v_push := 2; v_p0 := wdata_i(15 downto 8); v_p1 := wdata_i(7 downto 0);
                  elsif uds_n_i = '0' then
                     v_push := 1; v_p0 := wdata_i(15 downto 8);
                  else
                     v_push := 1; v_p0 := wdata_i(7 downto 0);
                  end if;
                  if dma = '1' and v_tc /= 0 then                      -- the counter counts them
                     v_tc := v_tc - v_push;
                     if v_tc = 0 then v_tcz := true; end if;
                  end if;
               else
                  v_b := wdata_i(15 downto 8);
                  case reg_i is
                     when x"0" => stc(7 downto 0)   <= unsigned(v_b); stat(C_STAT_TC) <= '0';
                     when x"1" => stc(15 downto 8)  <= unsigned(v_b); stat(C_STAT_TC) <= '0';
                     when x"2" => if f_cnt /= 16 then v_push := 1; v_p0 := v_b; end if;   -- (a full FIFO drops the byte, as QEMU does)
                     when x"3" =>
                        cmd <= v_b;
                        dma <= v_b(7);
                        v_c := v_b(6 downto 0);
                        if v_b(7) = '1' then
                           -- a DMA command loads the counter (0 = 65536)
                           if stc = 0 then v_tc := x"010000"; else v_tc := stc; end if;
                           stat(C_STAT_TC) <= '0';
                        end if;
                        case v_c is
                           when "0000000" => null;                                   -- NOP
                           when "0000001" => v_pop := 0; v_push := 0;                 -- FLUSH (below)
                           when "0000010" =>                                         -- RESET CHIP
                              stc <= (others => '0'); v_tc := (others => '0'); tchi_written <= '0';
                              stat <= x"00"; intr <= x"00"; seq <= x"00";
                              cfg1 <= x"07"; cfg2 <= x"00"; cfg3 <= x"00"; res3 <= x"00"; res4 <= x"00";
                              busid <= x"00"; seltimo <= x"00"; syncp <= x"00"; synco <= x"00";
                              clkconv <= x"00"; test <= x"00";
                              act <= A_NONE; dma <= '0';
                           when "0000011" =>                                         -- RESET SCSI BUS
                              busrst <= '1';
                              act    <= A_NONE;
                              if cfg1(6) = '0' then
                                 raise_intr(x"80");
                              end if;
                           when "1000001" | "1000010" | "1000011" =>                 -- SELECT
                              seq     <= x"00";
                              sel_stb <= '1';
                              satns   <= v_b(0) and v_b(1);
                              act     <= A_SEL;
                              if sel_ok_i = '0' then
                                 -- an empty ID: the status cleared, then a disconnect
                                 stat <= x"80";
                                 intr <= x"20";
                                 act  <= A_NONE;
                              end if;
                           when "1000100" => intr <= x"00";                          -- ENABLE SELECTION
                           when "1000101" => intr <= x"00"; stat(C_STAT_INT) <= '1'; -- DISABLE SELECTION
                           when "0010000" | "0011000" =>                             -- TRANSFER INFORMATION / PAD
                              if bsy_i = '1' then
                                 if v_c(3) = '1' then act <= A_PAD; else act <= A_TI; end if;
                                 nodma_byte <= '0';
                              else
                                 raise_intr(x"40");
                              end if;
                           when "0010001" =>                                         -- INITIATOR COMMAND COMPLETE
                              if bsy_i = '1' then
                                 act    <= A_ICCS;
                                 iccs_n <= 0;
                              else
                                 raise_intr(x"40");
                              end if;
                           when "0010010" =>                                         -- MESSAGE ACCEPTED
                              if bsy_i = '1' then
                                 msgacc <= '1';
                                 act    <= A_NONE;
                                 seq    <= x"00";
                                 raise_intr(x"20");
                              else
                                 raise_intr(x"40");
                              end if;
                           when "0011010" | "0011011" => null;                       -- SET / RESET ATN
                           when others =>
                              raise_intr(x"40");                                     -- illegal
                        end case;
                     when x"4" => busid   <= v_b;
                     when x"5" => seltimo <= v_b;
                     when x"6" => syncp   <= v_b;
                     when x"7" => synco   <= v_b;
                     when x"8" => cfg1    <= v_b;
                     when x"9" => clkconv <= v_b;
                     when x"A" => test    <= v_b;
                     when x"B" => cfg2    <= v_b;
                     when x"C" => cfg3    <= v_b;
                     when x"D" => res3    <= v_b;
                     when x"E" => stc(23 downto 16) <= unsigned(v_b); tchi_written <= '1'; stat(C_STAT_TC) <= '0';
                     when others => res4  <= v_b;
                  end case;
               end if;
            end if;
         end if;

         ------------------------------------------------------------------
         -- the bus: bytes between the FIFO and the target
         ------------------------------------------------------------------
         v_to   := phase_i = PH_MO or phase_i = PH_CD or phase_i = PH_DO;
         v_from := phase_i = PH_DI or phase_i = PH_ST or phase_i = PH_MI;
         v_cnt  := f_cnt + v_push - v_pop;

         if bsy_i = '1' then
            -- out: during a selection (message, command), TRANSFER INFORMATION (data out),
            -- PAD (zeros)
            v_send := false;
            case act is
               when A_SEL  => v_send := v_to and (phase_i /= PH_DO);
               when A_TI   => v_send := v_to;
               when A_PAD  => v_send := v_to and (dma = '1') and (v_tc /= 0);
               when others => null;
            end case;
            if v_send and tx_rdy_i = '1' and tx_stb = '0' then
               if act = A_PAD then
                  tx_stb  <= '1';
                  tx_data <= x"00";
                  v_tc    := v_tc - 1;
                  if v_tc = 0 then v_tcz := true; end if;
               elsif f_cnt > v_pop then
                  -- (only bytes that are in the FIFO already: one the host pushes in this
                  -- clock is not in the array yet)
                  tx_stb  <= '1';
                  tx_data <= fifo(to_integer(f_rd + v_pop));
                  v_pop   := v_pop + 1;
                  v_cnt   := v_cnt - 1;
                  v_sent  := true;
                  if act = A_SEL and satns = '1' and phase_i = PH_MO then
                     -- SELECT with ATN and stop: the message byte, then the interrupt
                     seq <= x"01";
                     raise_intr(x"18");
                     act <= A_NONE;
                  end if;
               end if;
            end if;

            -- in: TRANSFER INFORMATION in the data in phase (DMA: up to the counter,
            -- else one byte), ICCS the status and the message byte, PAD discards
            v_take := false;
            case act is
               when A_TI   => v_take := phase_i = PH_DI and ((dma = '1' and v_tc /= 0) or (dma = '0' and nodma_byte = '0'));
               when A_PAD  => v_take := phase_i = PH_DI and dma = '1' and v_tc /= 0;
               when A_ICCS => v_take := (phase_i = PH_ST and iccs_n = 0) or (phase_i = PH_MI and iccs_n = 1);
               when others => null;
            end case;
            if v_take and rx_valid_i = '1' and rx_ack = '0' then
               if act = A_PAD then
                  rx_ack <= '1';
                  v_tc   := v_tc - 1;
                  if v_tc = 0 then v_tcz := true; end if;
               elsif v_cnt < 16 and v_push < 2 then
                  rx_ack <= '1';
                  if v_push = 0 then v_p0 := rx_data_i; else v_p1 := rx_data_i; end if;
                  v_push := v_push + 1;
                  v_cnt  := v_cnt + 1;
                  if dma = '1' and v_tc /= 0 then
                     v_tc := v_tc - 1;
                     if v_tc = 0 then v_tcz := true; end if;
                  end if;
                  if act = A_TI then
                     nodma_byte <= '1';
                     if dma = '0' then
                        raise_intr(x"10");                                 -- one byte: bus service
                     end if;
                  elsif act = A_ICCS then
                     iccs_n <= iccs_n + 1;
                     if iccs_n = 1 then
                        raise_intr(x"08");                                 -- status + message: function complete
                        act <= A_NONE;
                     end if;
                  end if;
               end if;
            end if;

            -- a selection runs out of bytes: the target asks for another command (or
            -- message) byte while the FIFO is empty and the counter spent - the sequence
            -- stops with bus service and step 3 (2 in the message phase), as the real chip
            -- does. The Quadra ROM probes every ID with TC = 1 and one command byte and
            -- waits for exactly this interrupt (2026-10-22: the first dialogue on the board).
            if act = A_SEL and (phase_i = PH_MO or phase_i = PH_CD) and tx_rdy_i = '1' and f_cnt = 0 and
               v_push = 0 and tx_stb = '0' and (dma = '0' or v_tc = 0) and satns = '0' then
               if phase_i = PH_MO then seq <= x"02"; else seq <= x"03"; end if;
               raise_intr(x"10");
               act <= A_NONE;
            -- the target changed the phase: a selection is complete when it leaves the
            -- command phase (BS|FC, step 4); a transfer ends (BS)
            elsif phase_i /= phase_q then
               case act is
                  when A_SEL =>
                     if phase_q = PH_CD then
                        seq <= x"04";
                        raise_intr(x"18");
                        act <= A_NONE;
                     end if;
                  when A_TI | A_PAD =>
                     if dma = '1' and v_tc = 0 and phase_q = PH_DI and v_cnt /= 0 then
                        pc_pend <= '1';                                    -- (esp-tcint) raised when the FIFO is drained,
                        pc_seen <= '0'; pc_tmo <= (others => '0');         -- a status read has shown TC, or the bound
                     else
                        raise_intr(x"10");
                        act <= A_NONE;
                     end if;
                  when others => null;
               end case;
            elsif pc_pend = '1' then
               -- (esp-tcint) the held phase-change interrupt: bus service once the host has the bytes, or has seen
               -- TC in the status register, or after the bound (esp-tcint2)
               if v_cnt = 0 or pc_seen = '1' or pc_tmo(10) = '1' then
                  raise_intr(x"10");
                  act     <= A_NONE;
                  pc_pend <= '0';
                  pc_seen <= '0';
               else
                  pc_tmo <= pc_tmo + 1;
               end if;
            elsif act = A_TI and dma = '0' and phase_i = PH_DO and v_cnt = 0 and tx_stb = '0' and not v_sent and
                  v_push = 0 and tx_rdy_i = '1' then
               -- TRANSFER INFORMATION without DMA, data out: the FIFO's bytes went to the
               -- target and it asks for another one in the same phase - bus service, the
               -- host pushes the next bytes (HD SC Setup writes a block as 32 x 16 bytes
               -- this way - 2026-10-23, the first write of the partition map hung without
               -- it). Only on that request (REQ), as the chip does: when the target took
               -- exactly the bytes it wanted it changes the phase instead, and the branch
               -- above raises the interrupt with the new phase in the status register.
               -- An interrupt on the empty FIFO alone (raised in the clock the last byte
               -- went out: tx_stb is a signal, so "no strobe" saw the old value) came before
               -- that phase change; the disk driver read DATA OUT, took it for a phase
               -- mismatch and set ATN for ever: the Mac hung at "starting up" from the
               -- disk (2026-10-24, Apple's Driver 4.3 after its MODE SELECT).
               raise_intr(x"10");
               act <= A_NONE;
            elsif (act = A_TI or act = A_PAD) and dma = '1' and v_tc = 0 and v_cnt < 2 and
                  (phase_i = PH_DI or phase_i = PH_DO) and not v_tcz then
               -- the counter is spent and the FIFO drained: bus service - after a grace
               -- period for the target, which usually changes the phase right now (so the
               -- status register shows the new phase with the interrupt)
               if bs_grace = 63 then
                  raise_intr(x"10");
                  act <= A_NONE;
               else
                  bs_grace <= bs_grace + 1;
               end if;
            else
               bs_grace <= (others => '0');
            end if;
         elsif bsy_q = '1' then
            -- the target dropped the bus (reset)
            act     <= A_NONE;
            pc_pend <= '0'; pc_seen <= '0';
         end if;

         if v_tcz then
            stat(C_STAT_TC) <= '1';
         end if;
         tc <= v_tc;

         ------------------------------------------------------------------
         -- the FIFO
         ------------------------------------------------------------------
         if stb_i = '1' and rw_i = '0' and pdma_i = '0' and reg_i = x"3" and
            (wdata_i(14 downto 8) = "0000001" or wdata_i(14 downto 8) = "0000010" or wdata_i(14 downto 8) = "0010010") then
            -- FLUSH, RESET CHIP, MESSAGE ACCEPTED: the FIFO is cleared
            f_rd <= (others => '0'); f_wr <= (others => '0'); f_cnt <= (others => '0');
         else
            if v_push >= 1 then fifo(to_integer(f_wr)) <= v_p0; end if;
            if v_push = 2 then fifo(to_integer(f_wr + 1)) <= v_p1; end if;
            f_wr  <= f_wr + v_push;
            f_rd  <= f_rd + v_pop;
            f_cnt <= f_cnt + v_push - v_pop;
         end if;

         if rst_i = '1' then
            stc <= (others => '0'); tc <= (others => '0'); tchi_written <= '0';
            cmd  <= x"00"; stat <= x"00"; intr <= x"00"; seq <= x"00";
            cfg1 <= x"07"; cfg2 <= x"00"; cfg3 <= x"00"; res3 <= x"00"; res4 <= x"00";
            f_rd <= (others => '0'); f_wr <= (others => '0'); f_cnt <= (others => '0');
            act  <= A_NONE; dma <= '0'; pc_pend <= '0'; pc_seen <= '0'; pc_tmo <= (others => '0');
            sel_stb <= '0'; tx_stb <= '0'; rx_ack <= '0'; msgacc <= '0'; busrst <= '0';
         end if;
      end if;
   end process p_esp;

end architecture synthesis;
