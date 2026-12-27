-- MegaMac (perf, 2026-12-27): mac_trace's performance counters - sixteen 48-bit event counters
-- at the CPU clock, snapshotted by a QNICE write into window 4 and read back as 48 words
-- (counter n's bits 47..32 at word 3n, then 31..16, then 15..0). The bench drives known event
-- patterns for a known number of CPU clocks (bit 0 every clock, bit 1 every second, bit 15
-- every sixteenth, bit 7 once), snapshots, reads the words and checks the values and the word
-- order; then a second round checks the snapshot moves on (the counters free-run).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_perf is
end entity tb_perf;

architecture sim of tb_perf is
   signal clk        : std_logic := '0';   -- the core clock, 28.375 MHz
   signal cpu_clk    : std_logic := '0';   -- 45.4 MHz
   signal qclk       : std_logic := '0';   -- QNICE, 50 MHz
   signal rst        : std_logic := '1';
   signal perf       : std_logic_vector(15 downto 0) := (others => '0');
   signal q_addr     : std_logic_vector(27 downto 0) := (others => '0');
   signal q_din      : std_logic_vector(15 downto 0) := (others => '0');
   signal q_ce, q_we : std_logic := '0';
   signal q_dout     : std_logic_vector(15 downto 0);
   signal ev_on      : boolean := false;
   signal ev_n       : natural := 0;       -- CPU clocks with the events on
   signal done       : boolean := false;
begin
   clk     <= not clk     after 17.62 ns when not done;
   cpu_clk <= not cpu_clk after 11.01 ns when not done;
   qclk    <= not qclk    after 10 ns    when not done;

   uut : entity work.mac_trace
      port map (
         clk_i => clk, rst_i => rst, stb_i => '0', addr_i => (others => '0'), data_i => (others => '0'),
         rd_i => '0', uds_n_i => '1', lds_n_i => '1',
         fp_stb_i => '0', fp_addr_i => (others => '0'), fp_we_i => '0', fp_wdata_i => (others => '0'),
         overlay_i => '0', resetout_n_i => '1', berr_i => '0',
         cpu_clk_i => cpu_clk, pc_i => (others => '0'), halted_i => '0',
         perf_i => perf,
         qnice_clk_i => qclk, qnice_rst_i => rst, qnice_addr_i => q_addr, qnice_data_i => q_din,
         qnice_ce_i => q_ce, qnice_we_i => q_we, qnice_data_o => q_dout);

   -- the events: while ev_on, bit 0 every clock, bit 1 every second, bit 15 every 16th, bit 7 in
   -- the first clock only
   p_ev : process (cpu_clk)
      variable n : natural := 0;
   begin
      if rising_edge(cpu_clk) then
         perf <= (others => '0');
         if ev_on then
            perf(0) <= '1';
            if n mod 2 = 1 then perf(1) <= '1'; end if;
            if n mod 16 = 15 then perf(15) <= '1'; end if;
            if n = 0 then perf(7) <= '1'; end if;
            n := n + 1;
            ev_n <= n;
         end if;
      end if;
   end process p_ev;

   p_main : process
      variable w     : std_logic_vector(16 * 48 - 1 downto 0);
      variable v     : unsigned(47 downto 0);
      variable fails : natural := 0;
      variable n0    : natural;

      procedure snapshot_and_read is
      begin
         -- any write into window 4 snapshots the counters
         wait until rising_edge(qclk);
         q_addr <= x"0004" & x"000"; q_din <= x"0000"; q_ce <= '1'; q_we <= '1';
         wait until rising_edge(qclk);
         q_ce <= '0'; q_we <= '0';
         wait for 2 us;                                      -- it crosses (~10 us on the board's loop)
         for i in 0 to 47 loop
            q_addr <= x"0004" & std_logic_vector(to_unsigned(i, 12));
            wait for 60 ns;
            w(16 * 48 - 1 - i * 16 downto 16 * 48 - 16 - i * 16) := q_dout;
         end loop;
      end procedure;

      procedure check(name : string; idx : natural; exp : natural) is
      begin
         v := unsigned(w((15 - idx) * 48 + 47 downto (15 - idx) * 48));
         if to_integer(v) /= exp then
            report "FAIL " & name & ": counter " & integer'image(idx) & " = " & integer'image(to_integer(v)) &
                   ", expected " & integer'image(exp) severity error;
            fails := fails + 1;
         end if;
      end procedure;
   begin
      wait for 200 ns;
      rst <= '0';
      wait for 500 ns;
      -- round 1: 70000 CPU clocks of events (past 65536: word 1 of the counter carries a bit)
      ev_on <= true;
      wait until ev_n = 70000;
      ev_on <= false;
      wait for 200 ns;
      snapshot_and_read;
      check("r1", 0, 70000); check("r1", 1, 35000); check("r1", 15, 4375); check("r1", 7, 1);
      for i in 2 to 14 loop
         if i /= 7 then check("r1 zero", i, 0); end if;
      end loop;
      -- the word order: counter 0 = 70000 = 0x011170 -> word 0 = 0000, word 1 = 0001, word 2 = 1170
      if w(16 * 48 - 1 downto 16 * 48 - 48) /= x"000000011170" then
         report "FAIL word order: counter 0's words = " & to_hstring(w(16 * 48 - 1 downto 16 * 48 - 48)) severity error;
         fails := fails + 1;
      end if;
      -- round 2: the counters free-run; a second snapshot shows the sum
      n0 := ev_n;
      ev_on <= true;
      wait until ev_n = n0 + 1000;
      ev_on <= false;
      wait for 200 ns;
      snapshot_and_read;
      check("r2", 0, 71000); check("r2", 1, 35500); check("r2", 7, 1);
      if fails = 0 then
         report "PASS: tb_perf (two snapshots, 16 counters, the word order)";
      else
         report "FAILED: tb_perf, " & integer'image(fails) & " checks" severity error;
      end if;
      done <= true;
      wait;
   end process p_main;
end architecture sim;
