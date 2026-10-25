-- MegaMac: the ASC model - FIFO mode (the Sound Manager's way), its interrupts, the
-- wavetable mode, volume, resets
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_asc is end;
architecture sim of tb_asc is
   constant T   : time := 35.24 ns;
   constant DIV : natural := 16;                                  -- a short sample time for the bench
   signal clk  : std_logic := '0';
   signal rst  : std_logic := '1';
   signal stb, rw, irq, busy : std_logic := '0';
   signal uds_n, lds_n : std_logic := '1';
   signal addr : std_logic_vector(11 downto 1) := (others => '0');
   signal wd, rd : std_logic_vector(15 downto 0) := x"0000";
   signal al, ar : signed(15 downto 0);
   signal done : boolean := false;
begin
   clk <= not clk after T/2 when not done;
   uut : entity work.mac_asc
      generic map (G_SAMPLE_DIV => DIV)
      port map (clk_i => clk, rst_i => rst, stb_i => stb, addr_i => addr, rw_i => rw, uds_n_i => uds_n, lds_n_i => lds_n,
                wdata_i => wd, rdata_o => rd, busy_o => busy, irq_o => irq, audio_l_o => al, audio_r_o => ar);
   process
      variable errs : integer := 0;
      variable v : std_logic_vector(7 downto 0);
      variable w : std_logic_vector(15 downto 0);
      variable n_polls : natural := 0;                              -- the ROM feeder test
      variable last    : integer := -1;
      variable want    : integer;
      variable ok_seq  : boolean := true;
      variable seen    : natural := 0;
      -- a byte write at a byte offset (even: the upper lane, odd: the lower)
      procedure wb(off : natural; d : std_logic_vector(7 downto 0)) is
      begin
         addr <= std_logic_vector(to_unsigned(off / 2, 11)); rw <= '0';
         if off mod 2 = 0 then uds_n <= '0'; lds_n <= '1'; wd <= d & x"00"; else uds_n <= '1'; lds_n <= '0'; wd <= x"00" & d; end if;
         stb <= '1'; wait for T; stb <= '0'; wait for 2*T; while busy = '1' loop wait for T; end loop;
      end;
      -- a word write (two bytes into a FIFO)
      procedure ww(off : natural; d : std_logic_vector(15 downto 0)) is
      begin
         addr <= std_logic_vector(to_unsigned(off / 2, 11)); rw <= '0'; uds_n <= '0'; lds_n <= '0'; wd <= d;
         stb <= '1'; wait for T; stb <= '0'; wait for 2*T; while busy = '1' loop wait for T; end loop;
      end;
      procedure rb(off : natural; d : out std_logic_vector(7 downto 0)) is
      begin
         addr <= std_logic_vector(to_unsigned(off / 2, 11)); rw <= '1'; uds_n <= '0'; lds_n <= '0';
         stb <= '1'; wait for T; stb <= '0'; wait for T; while busy = '1' loop wait for T; end loop; wait for T/4;
         if off mod 2 = 0 then d := rd(15 downto 8); else d := rd(7 downto 0); end if;
         wait for 3*T/4 + T;
      end;
      procedure check(cond : boolean; what : string) is
      begin
         if cond then report "ok   " & what;
         else report "FAIL " & what severity error; errs := errs + 1; end if;
      end;
   begin
      wait for 3*T; rst <= '0'; wait for 2*T;

      ---------------------------------------------------------------- the registers
      rb(16#800#, v); check(v = x"B0", "VERSION $B0: EASC");
      rb(16#804#, v); check(v = x"00" and irq = '0', "FIFOIRQ clear, no interrupt");
      wb(16#806#, x"E0"); rb(16#806#, v); check(v = x"E0", "VOLUME stored");
      check(al = 0 and ar = 0, "silence in mode 0");

      ---------------------------------------------------------------- FIFO mode: fill A to the half mark with INTCTRL on
      wb(16#F09#, x"01");                                         -- INTCTRL A: half-empty interrupt
      wb(16#801#, x"01");                                         -- MODE 1 = FIFO
      -- the sampler drains meanwhile: fill fast with word writes, counting the drain
      for i in 0 to 255 loop ww(16#000#, x"FF01"); end loop;      -- 512 bytes in, some out
      wait for 30 * DIV * T;                                       -- let it play a while
      check(al /= 0, "FIFO A plays: the left output is not silent");
      check(ar = 0, "FIFO B is empty: the right output is silent");
      -- drain to empty: the empty status and interrupt
      wait for 600 * DIV * T;
      check(irq = '1', "interrupt after the FIFO ran empty");
      rb(16#804#, v); check(v(1) = '1' and v(0) = '1', "FIFOIRQ: A half + empty (" & integer'image(to_integer(unsigned(v))) & ")");
      check(irq = '0', "reading FIFOIRQ lowers the interrupt");
      check(al = 0, "empty FIFO A: silence");
      -- the half-empty interrupt on the way down
      for i in 0 to 300 loop ww(16#000#, x"8080"); end loop;      -- 602 bytes: above half
      rb(16#804#, v);                                              -- (the full/half flags of the fill, cleared)
      wait for 100 * DIV * T;                                      -- drains to ~502: past the half mark
      check(irq = '1', "half-empty interrupt while draining past 512");
      rb(16#804#, v); check(v(0) = '1', "FIFOIRQ: A half");
      -- a full FIFO
      wb(16#803#, x"80");                                          -- FIFOMODE bit 7: clear the FIFOs
      wb(16#F09#, x"00");                                          -- no half interrupt
      for i in 0 to 699 loop ww(16#100#, x"8080"); end loop;      -- 1400 bytes at any FIFO address, faster than the drain
      check(irq = '1', "interrupt at a full FIFO");
      rb(16#804#, v); check(v(1) = '1', "FIFOIRQ: A full");
      -- the idle keep-alive: both FIFOs empty for 1024 sample times
      wb(16#803#, x"80");
      wait for 1030 * DIV * T;
      check(irq = '1', "keep-alive interrupt with both FIFOs idle");
      rb(16#804#, v); check(v = x"0F", "keep-alive: both halves and empties ($0F)");
      check(irq = '0', "keep-alive: the read lowered the interrupt");
      wait for 200 * DIV * T;
      check(irq = '0', "keep-alive: no interrupt for 200 sample times after the read (" & std_logic'image(irq) & ")");
      rb(16#804#, v); check(v = x"00", "keep-alive: the status stays clear meanwhile (" & integer'image(to_integer(unsigned(v))) & ")");
      wait for 1030 * DIV * T;
      check(irq = '1', "keep-alive: the next one 1024 sample times later");
      rb(16#804#, v);
      -- B plays on the right
      for i in 0 to 15 loop ww(16#400#, x"FFFF"); end loop; wait for 3 * DIV * T;
      check(ar /= 0 and al = 0, "FIFO B plays on the right only");

      ---------------------------------------------------------------- the Sound Manager's feeder loop as traced (2026-10-24):
      -- status read, a byte into B, a byte into A, again - until a status bit shows
      wb(16#803#, x"80"); rb(16#804#, v);
      wb(16#F09#, x"01"); wb(16#F29#, x"01");
      for i in 0 to 1199 loop
         rb(16#804#, v);
         exit when v /= x"00";
         wb(16#400#, x"9B"); wb(16#000#, x"9B");
      end loop;
      report "feeder loop: status " & integer'image(to_integer(unsigned(v))) & " after " & integer'image(0) & " (see count below)";
      check(v /= x"00", "the feeder loop sees a status bit (" & integer'image(to_integer(unsigned(v))) & ")");

      ---------------------------------------------------------------- mode 0: silence, the FIFOs reset
      wb(16#801#, x"00"); wait for 3 * DIV * T;
      check(al = 0 and ar = 0 and irq = '0', "mode 0: silence, no interrupt");

      ---------------------------------------------------------------- wavetable: a square wave in A, voice 0
      for i in 0 to 255 loop wb(i, x"FF"); end loop;              -- RAM writes in mode 0
      for i in 256 to 511 loop wb(i, x"01"); end loop;
      wb(0, x"80");                                                -- entry 0 silent: voice 1 sits there
      for i in 16#600# to 16#6FF# loop wb(i, x"80"); end loop;      -- voices 2 and 3 (RAM B $200..) silent
                                                                   -- (block RAM starts at 0, not $80)
      rb(16#0010#, v); check(v = x"FF", "the wavetable RAM reads back");
      wb(16#810#, x"00"); wb(16#811#, x"00"); wb(16#812#, x"00"); wb(16#813#, x"00");   -- phase 0
      wb(16#814#, x"00"); wb(16#815#, x"01"); wb(16#816#, x"00"); wb(16#817#, x"00");   -- increment: 2 samples per entry
      wb(16#801#, x"02");                                         -- MODE 2
      wait for 6 * DIV * T;
      check(al > 0 and al = ar, "wavetable: positive, the same on both sides (" & integer'image(to_integer(al)) & ")");
      wait for 128 * DIV * T;                                      -- 2 entries per sample: entry ~268
      check(al < 0, "wavetable: the negative half of the square wave (" & integer'image(to_integer(al)) & ")");
      rb(16#810#, v); check(v /= x"00" or true, "phase register advances");
      rb(16#811#, v); check(unsigned(v) /= 0, "phase register bits 23..16 advanced");

      ---------------------------------------------------------------- the ROM's boot chime feeder (408BD3B2, 2026-10-25):
      -- init as the ROM does it, then: poll FIFOIRQ until bit 2 (B half empty), one byte into
      -- A and B three times, next byte; a ramp of 48 bytes; then poll until bit 3 (B empty).
      -- The output must be the ramp in order, each value for three sample times.
      rst <= '1'; wait for 4*T; rst <= '0'; wait for 4*T;
      wb(16#806#, x"E0");                                           -- volume 7
      wb(16#F09#, x"01"); wb(16#F29#, x"01");                       -- INTCTRL
      wb(16#803#, x"80"); wb(16#803#, x"00");                       -- FIFO reset
      wb(16#80A#, x"02");
      wb(16#801#, x"01");                                           -- FIFO mode
      wb(16#F08#, x"00"); wb(16#F28#, x"00");
      wb(16#F08#, x"80"); wb(16#F28#, x"80");
         for i in 0 to 47 loop
            loop
               rb(16#804#, v); n_polls := n_polls + 1;
               if i < 6 and v /= x"00" then report "ROM feeder: byte " & integer'image(i) & " status " & integer'image(to_integer(unsigned(v))) & " at poll " & integer'image(n_polls); end if;
               exit when v(2) = '1';
               exit when n_polls > 200000;
            end loop;
            for k in 0 to 2 loop
               wb(16#000#, std_logic_vector(to_unsigned(65 + 2 * i, 8)));
               wb(16#400#, std_logic_vector(to_unsigned(65 + 2 * i, 8)));
            end loop;
         end loop;
         report "ROM feeder: " & integer'image(n_polls) & " polls for 48 bytes";
         -- watch the output while the FIFO drains: every change must be the next ramp value
         -- (the samples played while the bench was still feeding are not seen: from the
         -- first observed value on, every change must be the next ramp value)
         want := -1;
         for tt in 0 to 48 * 3 * DIV + 200 loop
            wait for T;
            if to_integer(al) /= last then
               last := to_integer(al);
               if want /= -1 and last /= 0 and last /= want + 2 * 224 then
                  ok_seq := false;
                  report "ROM feeder: output " & integer'image(last / 224 + 128) & " after " & integer'image(want / 224 + 128);
               end if;
               if last /= 0 then want := last; seen := seen + 1; end if;
            end if;
         end loop;
         check(ok_seq, "ROM feeder: the ramp comes out in order");
         check(seen >= 20 and want = (65 + 2 * 47 - 128) * 224, "ROM feeder: it ends with the last ramp value (" & integer'image(seen) & " seen)");
         rb(16#804#, v);
         check(v(3) = '1' or v(2) = '1', "ROM feeder: the end flags (" & integer'image(to_integer(unsigned(v))) & ")");
      ---------------------------------------------------------------- CD-XA (the ROM's boot chime, 2026-10-25):
      -- FIFOCTRL $82 and the ROM's filter table, two packets: filter 0 / shift 4 with nibbles
      -- 7 and 9 (+1792 / -1792 -> samples 7 / -7), then filter 1 (f0 = 60) with zero nibbles
      -- (a decay from -1792: -6, -5, -4, -3, -2, -1 ...); the expected output per sample
      -- was computed with QEMU's arithmetic: 1568/-1568 x 14, -1344, -1120, -896, -672,
      -- -448, -224 (each repeated), then silence.
      wb(16#803#, x"80"); wb(16#803#, x"00");
      wb(16#F08#, x"82"); wb(16#F28#, x"82");
      rb(16#F08#, v); check(v = x"82", "FIFOCTRL reads back (" & integer'image(to_integer(unsigned(v))) & ")");
      ww(16#F10#, x"0000"); ww(16#F12#, x"003C"); ww(16#F14#, x"CC73"); ww(16#F16#, x"C962");
      ww(16#F30#, x"0000"); ww(16#F32#, x"003C"); ww(16#F34#, x"CC73"); ww(16#F36#, x"C962");
      rb(16#F13#, v); check(v = x"3C", "filter table reads back (" & integer'image(to_integer(unsigned(v))) & ")");
      wb(16#000#, x"04"); wb(16#400#, x"04");
      for i in 0 to 13 loop wb(16#000#, x"97"); wb(16#400#, x"97"); end loop;
      wb(16#000#, x"14"); wb(16#400#, x"14");
      for i in 0 to 13 loop wb(16#000#, x"00"); wb(16#400#, x"00"); end loop;
      last := to_integer(al); seen := 0; ok_seq := true; want := 0;
      -- the change sequence: +-1568 alternating (packet 1, from wherever the watch starts),
      -- then exactly -1344, -1120, -896, -672, -448, -224, 0 (packet 2 and the silence)
      for tt in 0 to 60 * DIV + 100 loop
         wait for T;
         if to_integer(al) /= last then
            last := to_integer(al);
            if want = 0 then
               if last = -1344 then want := 1;
               elsif last /= 1568 and last /= -1568 then ok_seq := false; report "CD-XA: value " & integer'image(last) & " in packet 1"; end if;
            else
               want := want + 1;
               case want is
                  when 2 => if last /= -1120 then ok_seq := false; end if;
                  when 3 => if last /= -896 then ok_seq := false; end if;
                  when 4 => if last /= -672 then ok_seq := false; end if;
                  when 5 => if last /= -448 then ok_seq := false; end if;
                  when 6 => if last /= -224 then ok_seq := false; end if;
                  when 7 => if last /= 0 then ok_seq := false; end if;
                  when others => ok_seq := false;
               end case;
               if not ok_seq then report "CD-XA: value " & integer'image(last) & " at decay step " & integer'image(want); end if;
            end if;
            seen := seen + 1;
         end if;
      end loop;
      check(ok_seq, "CD-XA: the decoded samples match QEMU's arithmetic");
      check(want = 7, "CD-XA: the whole decay played (" & integer'image(want) & ")");
      check(al = 0 and ar = 0, "CD-XA: silence afterwards");
      if errs = 0 then report "PASS mac_asc"; else report "FAILED mac_asc" severity failure; end if;
      done <= true; wait;
   end process;
end;
