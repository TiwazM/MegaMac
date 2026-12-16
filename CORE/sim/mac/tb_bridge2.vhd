-- tb_bridge2.vhd (2026-12-17): the ROM's blind-read poll RACE at the last chunk of a transfer, against the real
-- mac_io + mac_esp + mac_scsi. The ROM's chunk loop ($408D1F66..) polls the 53C96 status with THREE separate reads a
-- turn: `btst #4` (TC zero -> the pseudo-DMA path), `btst #7` (INT without TC -> the early-end salvage path, which
-- returns an error), the phase/TC-low test (keep polling). At the LAST chunk mac_esp set TC and raised the phase-change
-- interrupt in the SAME clock (mac_scsi leaves the data phase as its last byte enters the FIFO), so a turn whose TC read
-- saw the old status and whose INT read saw the new one took the error path: the disk's driver skipped its block 1 and
-- queued no drive (M9-rst-R6 with the predictor's not-taken guess on; the guess moved the ROM's reads by a clock or two).
-- Here the turn runs with the island's gaps and the delay between the `$90` and the first read is swept over a whole
-- turn, so the flip lands on every read of it: the bench FAILS when a turn's INT read fires without its TC read having
-- fired (red on the mac_esp before the fix, green after: the interrupt waits for the FIFO to drain, as for every other
-- chunk). The data is checked as in tb_bridge.
-- (derived from tb_bridge.vhd; the setup and the access procedures are its) mac_io (with its mac_esp and
-- mac_scsi) + tb_scsi's ATA model, driven from the CPU side exactly as mac_bus.v + the island's bus16 adapter do it: a
-- level select until the acknowledge, the data sampled at the acknowledge edge, one idle clock between the two 16-bit
-- sub-cycles of a longword, and a programmable idle gap between accesses. The stimulus is the ROM's block-0 blind read
-- as the end_k8 ring shows it (M9-bpF-R6): the selection the ROM's way (TC 1, DMA SELECT WITH ATN $C1, the IDENTIFY
-- byte through the pseudo-DMA port, then the CDB with a DMA transfer), then 32 chunks of 16 bytes: STC <- $10, $90,
-- status polls until $11, the VIA2 IFR (DRQ, a longword read), the FIFO flags, four longword reads of the pseudo-DMA
-- port ($50F50100 = slice offset $10100: bit 18 is not decoded), polls until $91, INTSTAT. Every pseudo-DMA word is
-- checked against the ATA model's pattern (block 0 of unit 0: word w = w). Swept: the gap between the flags read and
-- the first pseudo-DMA sub-cycle (G_FIRST, the clocks the old core's mispredict flush put there and the predictor
-- removes), the gap between the longwords (G_LW); the sub-cycle gap is the adapter's one clock.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_bridge2 is
end entity;

architecture sim of tb_bridge2 is
   constant T      : time := 35240 ps;                  -- 28.375 MHz
   signal clk      : std_logic := '0';
   signal rst      : std_logic := '1';
   signal done     : boolean := false;
   signal sel      : std_logic := '0';
   signal rw       : std_logic := '1';
   signal addr     : std_logic_vector(17 downto 1) := (others => '0');
   signal uds_n, lds_n : std_logic := '1';
   signal wd, rd   : std_logic_vector(15 downto 0) := (others => '0');
   signal ack      : std_logic;
   signal a_sel, a_rw, a_uds_n, a_lds_n, a_ready : std_logic;
   signal a_addr   : std_logic_vector(18 downto 1);
   signal a_din, a_dout : std_logic_vector(15 downto 0);
   signal wr_lba   : unsigned(27 downto 0);
   signal wr_w0, wr_w255 : std_logic_vector(15 downto 0);
   signal wr_cnt   : natural;
   signal cmds     : natural;
   signal cfg      : std_logic_vector(202 downto 0) := (others => '0');
   signal ipl_n    : std_logic_vector(2 downto 0);
   signal via2_irq, via1_irq, scsi_act, sn_wr, auxmode, kbd_pop, kbd_pop2, mouse_take : std_logic;
   signal dbg      : std_logic_vector(3 downto 0);
   signal bases    : std_logic_vector(31 downto 0);
   signal aud_l, aud_r : signed(15 downto 0);
   signal pram_rdata : std_logic_vector(7 downto 0);
   signal pram_ack, pram_dirty : std_logic;
   signal pram_secs : std_logic_vector(31 downto 0);
   signal scsi_state : std_logic_vector(5 downto 0);
   signal scsi_log : std_logic_vector(69 downto 0);
   signal errs     : natural := 0;
   type t_bytes is array (natural range <>) of std_logic_vector(7 downto 0);
begin
   clk <= not clk after T/2 when not done;
   cfg(31 downto 0) <= std_logic_vector(to_unsigned(65536, 32));   -- unit 0: 65536 blocks
   cfg(32) <= '1';

   uut : entity work.mac_io
      port map (clk_i => clk, rst_i => rst, sel_i => sel, rw_i => rw, addr_i => addr, uds_n_i => uds_n, lds_n_i => lds_n,
                data_i => wd, data_o => rd, ack_o => ack, ipl_n_o => ipl_n,
                sn_wr_o => sn_wr, kbd_pop_o => kbd_pop, kbd_pop2_o => kbd_pop2, mouse_take_o => mouse_take, auxmode_o => auxmode,
                via1_irq_o => via1_irq, via2_irq_o => via2_irq, dbg_o => dbg, djmemc_bases_o => bases,
                audio_l_o => aud_l, audio_r_o => aud_r,
                pram_rdata_o => pram_rdata, pram_ack_o => pram_ack, pram_secs_o => pram_secs, pram_dirty_o => pram_dirty,
                scsi_cfg_i => cfg,
                ata_sel_o => a_sel, ata_rw_o => a_rw, ata_addr_o => a_addr, ata_uds_n_o => a_uds_n, ata_lds_n_o => a_lds_n,
                ata_data_o => a_din, ata_data_i => a_dout, ata_ready_i => a_ready,
                scsi_act_o => scsi_act, scsi_state_o => scsi_state, scsi_log_o => scsi_log);

   ata : entity work.tb_ata_model
      port map (clk_i => clk, sel_i => a_sel, rw_i => a_rw, addr_i => a_addr, data_i => a_din, data_o => a_dout,
                ready_o => a_ready, wr_lba_o => wr_lba, wr_w0_o => wr_w0, wr_w255_o => wr_w255, wr_cnt_o => wr_cnt, cmds_o => cmds);

   p_cpu : process
      variable v    : std_logic_vector(15 downto 0);
      variable b    : std_logic_vector(7 downto 0);
      variable k    : natural;
      variable fails_here : natural;
      -- one slice access as mac_bus.v + the adapter do it: sel is a level until the ack, the data is taken in the ack's
      -- clock, then the bus is idle for `gap` clocks (the adapter: one between the sub-cycles of a longword)
      procedure acc(a : natural; is_rd : boolean; u, l : std_logic; d : std_logic_vector(15 downto 0);
                    gap : natural; rdat : out std_logic_vector(15 downto 0); what : string) is
         variable n : natural := 0;
      begin
         -- the lines change right after a clock edge, as the adapter's registered outputs do; the acknowledge and the
         -- data are those set at the previous edge, as the adapter samples them (bus_done at its clkena edge)
         addr <= std_logic_vector(to_unsigned(a / 2, 17));
         if is_rd then rw <= '1'; else rw <= '0'; end if;
         uds_n <= u; lds_n <= l; wd <= d; sel <= '1';
         loop
            wait until rising_edge(clk);
            if ack = '1' then rdat := rd; exit; end if;
            n := n + 1;
            if n = 3_000_000 then report "FAIL " & what & ": no acknowledge" severity error; errs <= errs + 1; rdat := x"DEAD"; exit; end if;
         end loop;
         sel <= '0';
         for i in 1 to gap loop wait until rising_edge(clk); end loop;
      end;
      procedure wreg(r : natural; d : std_logic_vector(7 downto 0)) is
         variable x : std_logic_vector(15 downto 0);
      begin acc(16#10000# + r * 16, false, '0', '1', d & x"00", 2, x, "write reg"); end;
      procedure rreg(r : natural; d : out std_logic_vector(7 downto 0)) is
         variable x : std_logic_vector(15 downto 0);
      begin acc(16#10000# + r * 16, true, '0', '1', x"0000", 2, x, "read reg"); d := x(15 downto 8); end;
      -- a pseudo-DMA byte write (the odd last byte on the upper lane) / word write
      procedure pdw8(d : std_logic_vector(7 downto 0)) is
         variable x : std_logic_vector(15 downto 0);
      begin acc(16#10100#, false, '0', '1', d & x"00", 2, x, "pdma write byte"); end;
      procedure pdw16(d : std_logic_vector(15 downto 0)) is
         variable x : std_logic_vector(15 downto 0);
      begin acc(16#10100#, false, '0', '0', d, 2, x, "pdma write word"); end;
      -- the ROM's longword read of the port as the adapter does it: two word sub-cycles, one idle clock between
      procedure pdr32(gap_after : natural; w0, w1 : out std_logic_vector(15 downto 0)) is
      begin
         acc(16#10100#, true, '0', '0', x"0000", 1, w0, "pdma read hi");
         acc(16#10102#, true, '0', '0', x"0000", gap_after, w1, "pdma read lo");
      end;
      procedure poll_status(want : std_logic_vector(7 downto 0); what : string) is
         variable x : std_logic_vector(15 downto 0);
         variable n : natural := 0;
      begin
         loop
            acc(16#10040#, true, '0', '1', x"0000", 2, x, "status");
            exit when x(15 downto 8) = want;
            n := n + 1;
            if n = 200000 then report "FAIL " & what & ": status stays " & to_hstring(x(15 downto 8)) severity error; errs <= errs + 1; exit; end if;
         end loop;
      end;
      procedure wait_irq(what : string) is
         variable x : std_logic_vector(15 downto 0);
         variable n : natural := 0;
      begin
         loop
            acc(16#10040#, true, '0', '1', x"0000", 2, x, "status");
            exit when x(15) = '1';
            n := n + 1;
            if n = 200000 then report "FAIL " & what & ": no interrupt" severity error; errs <= errs + 1; exit; end if;
         end loop;
      end;
      variable g_first, g_lw : natural;
      variable w0, w1, x : std_logic_vector(15 downto 0);
      variable exp : natural;
      variable chunk_fail : natural;
   begin
      wait for 3*T; rst <= '0'; wait for 20*T; wait until rising_edge(clk);

      -- the sweep: the delay between the last chunk's $90 and the first poll read, 0..47 clocks (the ROM's turn is
      -- three reads ~12 clocks apart on the island)
      for dl in 0 to 47 loop
         fails_here := 0;
         -- ---- the selection the ROM's way (as tb_bridge)
         wreg(3, x"01");
         wreg(1, x"00"); wreg(0, x"01");
         wreg(4, x"00");
         wreg(3, x"C1");
         pdw16(x"0800"); pdw16(x"0000"); pdw16(x"0100");    -- READ(6) block 0, 1 block
         wait_irq("selection");
         rreg(4, b); if b(2 downto 0) /= "001" then report "FAIL after selection: status " & integer'image(to_integer(unsigned(b))) & " (phase 1 expected)" severity error; errs <= errs + 1; end if;
         rreg(6, b);
         rreg(5, b);
         -- ---- 32 chunks of 16 bytes, the ROM's turn at every chunk
         for c in 0 to 31 loop
            if c = 0 then
               wreg(3, x"01"); wreg(3, x"01");
               rreg(4, b);
               wreg(3, x"01");
               wreg(1, x"00"); wreg(0, x"10");            -- STC = 16
            end if;
            rreg(4, b);
            wreg(3, x"90");                               -- DMA TRANSFER INFORMATION
            if c = 31 then for i in 1 to dl loop wait until rising_edge(clk); end loop; end if;
            -- the ROM's poll turn: TC test, INT test, phase test, TC-low test (each a separate status read)
            k := 0;
            loop
               acc(16#10040#, true, '0', '1', x"0000", 9, x, "status TC test");        -- btst #4,$40(a3)
               exit when x(12) = '1';                                                  -- TC zero -> pDMA path
               acc(16#10040#, true, '0', '1', x"0000", 9, x, "status INT test");       -- btst #7,$40(a3)
               if x(15) = '1' then
                  report "FAIL dl " & integer'image(dl) & " chunk " & integer'image(c) & ": INT seen before TC (status $" &
                         to_hstring(x(15 downto 8)) & ") - the ROM takes the early-end path" severity error;
                  errs <= errs + 1; fails_here := fails_here + 1;
                  exit;
               end if;
               acc(16#10040#, true, '0', '1', x"0000", 9, x, "status phase test");     -- and.b $40(a3) / cmpi #1
               if x(10 downto 8) /= "001" then
                  acc(16#10000#, true, '0', '1', x"0000", 9, x, "TC low");             -- tst.b (a3)
                  if x(15 downto 8) /= x"00" then
                     report "FAIL dl " & integer'image(dl) & " chunk " & integer'image(c) & ": phase left with TC low nonzero" severity error;
                     errs <= errs + 1; fails_here := fails_here + 1; exit;
                  end if;
               end if;
               k := k + 1;
               if k = 200000 then report "FAIL: the poll never ends" severity error; errs <= errs + 1; exit; end if;
            end loop;
            if fails_here /= 0 then exit; end if;
            -- the pDMA path: IFR DRQ, the flags, four longwords, wait INT, INTSTAT
            acc(16#03A00#, true, '0', '0', x"0000", 1, x, "IFR hi");
            acc(16#03A02#, true, '0', '0', x"0000", 2, x, "IFR lo");
            if x(0) /= '1' then report "FAIL chunk " & integer'image(c) & ": no DRQ in the IFR" severity error; errs <= errs + 1; end if;
            acc(16#10070#, true, '0', '1', x"0000", 12, x, "flags");
            if x(12) /= '1' then report "FAIL chunk " & integer'image(c) & ": flags " & to_hstring(x(15 downto 8)) severity error; errs <= errs + 1; end if;
            for q in 0 to 3 loop
               pdr32(2, w0, w1);
               exp := c * 8 + q * 2;
               if to_integer(unsigned(w0)) /= exp or to_integer(unsigned(w1)) /= exp + 1 then
                  report "FAIL dl " & integer'image(dl) & " chunk " & integer'image(c) & " longword " & integer'image(q) & ": " &
                         integer'image(to_integer(unsigned(w0))) & " " & integer'image(to_integer(unsigned(w1))) & " expected " & integer'image(exp) severity error;
                  errs <= errs + 1; fails_here := fails_here + 1;
               end if;
            end loop;
            wait_irq("chunk " & integer'image(c));
            rreg(5, b);
         end loop;
         if fails_here = 0 then
            -- ---- status + message, message accepted
            wreg(3, x"11"); wait_irq("ICCS"); rreg(5, b);
            rreg(2, b); if b /= x"00" then report "FAIL: status " & integer'image(to_integer(unsigned(b))) severity error; errs <= errs + 1; end if;
            rreg(2, b);
            wreg(3, x"12"); wait_irq("MSGACC"); rreg(5, b);
         else
            -- the ROM's error exit flushes the FIFO; the target is dropped by a SCSI bus reset ($03), its interrupt
            -- taken, then the chip reset ($02) for the next round
            wreg(3, x"01"); wreg(3, x"03"); wait for 600*T; rreg(5, b); wreg(3, x"02"); wait for 200*T; rreg(5, b); wait for 100*T;
         end if;
         report "dl " & integer'image(dl) & ": " & integer'image(fails_here) & " failures";
      end loop;
      -- ---- (esp-tcint2) the NO-DRAIN shape: at the last chunk the host polls TC and then waits for INT WITHOUT reading
      -- the data (M9-esp-R6 held the interrupt until the drain and such a host waited for ever: the happy Mac hang); the
      -- interrupt must come (after the TC-visible status read), the data is drained afterwards and must still be right
      fails_here := 0;
      wreg(3, x"01"); wreg(1, x"00"); wreg(0, x"01"); wreg(4, x"00"); wreg(3, x"C1");
      pdw16(x"0800"); pdw16(x"0000"); pdw16(x"0100");
      wait_irq("selection (no-drain)"); rreg(4, b); rreg(6, b); rreg(5, b);
      for c in 0 to 31 loop
         if c = 0 then wreg(3, x"01"); wreg(3, x"01"); rreg(4, b); wreg(3, x"01"); wreg(1, x"00"); wreg(0, x"10"); end if;
         rreg(4, b);
         wreg(3, x"90");
         k := 0;
         loop
            acc(16#10040#, true, '0', '1', x"0000", 9, x, "status TC test");
            exit when x(12) = '1';
            k := k + 1; if k = 200000 then report "FAIL no-drain: TC never set" severity error; errs <= errs + 1; exit; end if;
         end loop;
         if c = 31 then
            -- the host waits for the interrupt first, with the 16 bytes still in the FIFO
            k := 0;
            loop
               acc(16#10040#, true, '0', '1', x"0000", 9, x, "status INT wait");
               exit when x(15) = '1';
               k := k + 1;
               if k = 2000 then report "FAIL no-drain: no interrupt with the FIFO undrained (status $" & to_hstring(x(15 downto 8)) & ")" severity error; errs <= errs + 1; fails_here := fails_here + 1; exit; end if;
            end loop;
            report "no-drain: the interrupt came after " & integer'image(k) & " status polls";
         end if;
         acc(16#10070#, true, '0', '1', x"0000", 12, x, "flags");
         if x(12) /= '1' then report "FAIL no-drain chunk " & integer'image(c) & ": flags " & to_hstring(x(15 downto 8)) severity error; errs <= errs + 1; end if;
         for q in 0 to 3 loop
            pdr32(2, w0, w1);
            exp := c * 8 + q * 2;
            if to_integer(unsigned(w0)) /= exp or to_integer(unsigned(w1)) /= exp + 1 then
               report "FAIL no-drain chunk " & integer'image(c) & " longword " & integer'image(q) severity error; errs <= errs + 1; fails_here := fails_here + 1;
            end if;
         end loop;
         wait_irq("no-drain chunk " & integer'image(c));
         rreg(5, b);
      end loop;
      wreg(3, x"11"); wait_irq("ICCS (no-drain)"); rreg(5, b);
      rreg(2, b); if b /= x"00" then report "FAIL no-drain: status " & integer'image(to_integer(unsigned(b))) severity error; errs <= errs + 1; end if;
      rreg(2, b);
      wreg(3, x"12"); wait_irq("MSGACC (no-drain)"); rreg(5, b);
      report "no-drain: " & integer'image(fails_here) & " failures";
      if fails_here /= 0 then
         -- a failed no-drain round leaves the bus connected: SCSI bus reset, its interrupt taken, the chip reset
         wreg(3, x"01"); wreg(3, x"03"); wait for 600*T; rreg(5, b); wreg(3, x"02"); wait for 200*T; rreg(5, b); wait for 100*T;
      end if;
      -- ---- (esp-tcint2) the ROM's STREAMED blind read (the board's hang on M9-esp-R6, end_esp_hang3): ONE DMA transfer
      -- for the whole block (STC 512, one $90), then 128 back-to-back longword reads of the pseudo-DMA port paced only by
      -- mac_io's wait states ($408D22FC..233C: 33 unrolled `move.l $50F50100,(a2)+`), no status poll in between; the
      -- target's last bytes arrive under the host's last pops; then the ROM reads the status and waits for INT
      fails_here := 0;
      wreg(3, x"01"); wreg(1, x"00"); wreg(0, x"01"); wreg(4, x"00"); wreg(3, x"C1");
      pdw16(x"0800"); pdw16(x"0000"); pdw16(x"0100");
      wait_irq("selection (streamed)"); rreg(4, b); rreg(6, b); rreg(5, b);
      wreg(3, x"01");
      wreg(1, x"02"); wreg(0, x"00");                                    -- STC = 512
      wreg(3, x"90");
      -- the ROM pops 127 longwords, then waits for the end-of-transfer interrupt with the LAST longword still in the
      -- FIFO, then takes it (end_esp_hang3: 254 sub-cycles = 508 bytes before the first status read; the 53C96 idiom)
      for q in 0 to 126 loop
         pdr32(2, w0, w1);                                              -- (the adapter: the select low for one edge between accesses)
         exp := q * 2;
         if to_integer(unsigned(w0)) /= exp or to_integer(unsigned(w1)) /= exp + 1 then
            if fails_here < 4 then report "FAIL streamed longword " & integer'image(q) & ": " & integer'image(to_integer(unsigned(w0))) & " " & integer'image(to_integer(unsigned(w1))) & " expected " & integer'image(exp) severity error; end if;
            errs <= errs + 1; fails_here := fails_here + 1;
         end if;
      end loop;
      k := 0;
      loop
         acc(16#10040#, true, '0', '1', x"0000", 9, x, "status after 127 longwords");
         exit when x(15) = '1';
         k := k + 1;
         if k = 2000 then report "FAIL streamed: no interrupt with the last longword in the FIFO (status $" & to_hstring(x(15 downto 8)) & ") - the board's hang on M9-esp-R6" severity error; errs <= errs + 1; fails_here := fails_here + 1; exit; end if;
      end loop;
      report "streamed: the interrupt came after " & integer'image(k) & " status polls, status $" & to_hstring(x(15 downto 8));
      rreg(5, b);
      pdr32(2, w0, w1);                                                 -- the last longword after the interrupt
      if to_integer(unsigned(w0)) /= 254 or to_integer(unsigned(w1)) /= 255 then
         report "FAIL streamed last longword: " & integer'image(to_integer(unsigned(w0))) & " " & integer'image(to_integer(unsigned(w1))) & " expected 254 255" severity error; errs <= errs + 1; fails_here := fails_here + 1;
      end if;
      wreg(3, x"01");                                                   -- the ROM flushes before ICCS
      if fails_here = 0 then
         wreg(3, x"11"); wait_irq("ICCS (streamed)"); rreg(5, b);
         rreg(2, b); if b /= x"00" then report "FAIL streamed: status " & integer'image(to_integer(unsigned(b))) severity error; errs <= errs + 1; end if;
         rreg(2, b);
         wreg(3, x"12"); wait_irq("MSGACC (streamed)"); rreg(5, b);
      end if;
      report "streamed: " & integer'image(fails_here) & " failures";
      if errs = 0 then report "PASS: tb_bridge2 - the TC test won the ROM's poll turn at every offset, every word right"; else report "FAIL: tb_bridge2, " & integer'image(errs) & " errors" severity error; end if;
      done <= true; wait;
   end process;
end architecture;
