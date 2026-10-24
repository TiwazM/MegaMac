-- MegaMac: the PRAM bridge (mac_pram_bridge.vhd) with the real RTC block behind it:
-- the QNICE protocol (busy, the byte read/written, dirty, the seconds) and the seed
-- from the MEGA65's clock vector against Python-computed Macintosh seconds.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_pram is end;
architecture sim of tb_pram is
   signal clk  : std_logic := '0';                 -- core, 28.375 MHz
   signal qclk : std_logic := '0';                 -- QNICE, 50 MHz
   signal rst  : std_logic := '1';
   signal done : boolean := false;
   constant T  : time := 35 ns;
   constant TQ : time := 20 ns;
   signal rtc  : std_logic_vector(64 downto 0) := (others => '0');
   signal h_req, h_ack, dirty : std_logic;
   signal h_op : std_logic_vector(1 downto 0);
   signal h_addr, h_wdata, h_rdata : std_logic_vector(7 downto 0);
   signal h_secs, secs : std_logic_vector(31 downto 0);
   signal q_addr : std_logic_vector(27 downto 0) := (others => '0');
   signal q_din, q_dout : std_logic_vector(15 downto 0) := (others => '0');
   signal q_ce, q_we : std_logic := '0';
   signal errs : natural := 0;

   -- the clock vector as the framework delivers it (seen on the board): bit 64 valid, 7:0 s,
   -- 15:8 min, 23:16 h, 31:24 day, 39:32 month, 47:40 year, 55:48 weekday, 63:56 $40, all BCD
   function f_vec(valid : std_logic; yy, mo, dd, hh, mi, ss : std_logic_vector(7 downto 0)) return std_logic_vector is
   begin
      return valid & x"40" & x"06" & yy & mo & dd & hh & mi & ss;
   end function;
begin
   clk  <= not clk  after T/2  when not done;
   qclk <= not qclk after TQ/2 when not done;

   i_rtc : entity work.mac_rtc
      generic map (G_SECONDS_1904 => x"12345678")
      port map (clk_i => clk, rst_i => rst, sec_tick_i => '0', enb_n_i => '1', sclk_i => '0',
                data_i => '1', data_host_i => '1', data_o => open,
                h_req_i => h_req, h_op_i => h_op, h_addr_i => h_addr, h_wdata_i => h_wdata,
                h_secs_i => h_secs, h_rdata_o => h_rdata, h_ack_o => h_ack, secs_o => secs, dirty_o => dirty);

   uut : entity work.mac_pram_bridge
      port map (clk_i => clk, rst_i => rst, rtc_i => rtc,
                h_req_o => h_req, h_op_o => h_op, h_addr_o => h_addr, h_wdata_o => h_wdata, h_secs_o => h_secs,
                h_rdata_i => h_rdata, h_ack_i => h_ack, secs_i => secs, dirty_i => dirty,
                qnice_clk_i => qclk, qnice_rst_i => rst, qnice_addr_i => q_addr, qnice_data_i => q_din,
                qnice_ce_i => q_ce, qnice_we_i => q_we, qnice_data_o => q_dout);

   process
      -- QNICE accesses: the bus is set up before the falling edge, like the CPU does it
      procedure q_write(w : natural; d : std_logic_vector(15 downto 0)) is
      begin
         wait until rising_edge(qclk);
         q_addr <= std_logic_vector(to_unsigned(w, 28)); q_din <= d; q_ce <= '1'; q_we <= '1';
         wait until rising_edge(qclk);
         q_ce <= '0'; q_we <= '0';
      end;
      procedure q_read(w : natural; d : out std_logic_vector(15 downto 0)) is
      begin
         wait until rising_edge(qclk);
         q_addr <= std_logic_vector(to_unsigned(w, 28)); q_ce <= '1'; q_we <= '0';
         wait until falling_edge(qclk);
         d := q_dout;
         wait until rising_edge(qclk);
         q_ce <= '0';
      end;
      -- a command: data byte, the command word, wait until not busy
      procedure q_op(op : natural; a : natural; d : std_logic_vector(7 downto 0)) is
         variable v : std_logic_vector(15 downto 0);
         variable n : natural := 0;
      begin
         q_write(1, x"00" & d);
         q_write(0, std_logic_vector(to_unsigned(op * 256 + a, 16)));
         loop
            q_read(0, v);
            exit when v(0) = '0';
            n := n + 1;
            assert n < 2000 report "FAIL busy for ever" severity failure;
         end loop;
      end;
      procedure check(got, want : std_logic_vector; what : string) is
      begin
         if got /= want then
            errs <= errs + 1;
            report "FAIL " & what & " got " & to_hstring(got) & " want " & to_hstring(want) severity error;
         else
            report "ok   " & what & " = " & to_hstring(got);
         end if;
         wait for 0 ns;
      end;
      procedure secs32(d : out std_logic_vector(31 downto 0)) is
         variable lo, hi : std_logic_vector(15 downto 0);
      begin
         q_read(3, lo); q_read(4, hi); d := hi & lo;
      end;
      procedure seed_check(v : std_logic_vector(64 downto 0); want : std_logic_vector(31 downto 0); what : string) is
         variable s : std_logic_vector(31 downto 0);
      begin
         rtc <= v;
         wait for 3 * T;
         q_op(4, 0, x"00");
         secs32(s);
         check(s, want, what);
         check(secs, want, what & " (secs_o)");
      end;
      variable v : std_logic_vector(15 downto 0);
      variable s : std_logic_vector(31 downto 0);
   begin
      wait for 10 * T; rst <= '0'; wait for 10 * T;
      q_read(0, v); check(v, x"0000", "idle: not busy");
      q_read(2, v); check(v, x"0000", "idle: not dirty");
      q_read(5, v); check(v, x"0000", "clock not valid");
      -- a byte in, a byte out
      q_op(1, 16#8A#, x"5A");
      q_op(0, 16#8A#, x"00"); q_read(1, v); check(v, x"005A", "byte $8A written and read");
      q_op(0, 16#10#, x"00"); q_read(1, v); check(v, x"0000", "byte $10 still 0");
      q_op(1, 16#FF#, x"A5");
      q_op(0, 16#FF#, x"00"); q_read(1, v); check(v, x"00A5", "byte $FF");
      q_read(2, v); check(v, x"0000", "host writes do not dirty");
      -- the seconds set and read back
      q_write(3, x"C315"); q_write(4, x"E703");
      q_op(2, 0, x"00");
      secs32(s); check(s, x"E703C315", "seconds set");
      -- the seed: nothing while the clock is not valid
      rtc <= f_vec('0', x"26", x"10", x"25", x"14", x"30", x"45");
      wait for 3 * T;
      q_op(4, 0, x"00");
      secs32(s); check(s, x"E703C315", "no seed from an invalid clock");
      q_read(5, v); check(v, x"0000", "still not valid");
      -- the seed from valid clocks (Python: datetime - 1904-01-01)
      seed_check(f_vec('1', x"26", x"10", x"25", x"14", x"30", x"45"), x"E703C315", "2026-10-25 14:30:45");
      q_read(5, v); check(v, x"0001", "valid");
      q_read(6, v); check(v, x"1430", "hours/minutes");
      q_read(7, v); check(v, x"1025", "month/day");
      q_read(8, v); check(v, x"0626", "weekday/year");
      q_read(9, v); check(v, x"0045", "seconds");
      seed_check(f_vec('1', x"28", x"02", x"29", x"23", x"59", x"59"), x"E98CEA7F", "2028-02-29 23:59:59 (leap day)");
      seed_check(f_vec('1', x"24", x"03", x"01", x"00", x"00", x"00"), x"E206CB00", "2024-03-01 00:00:00 (after a leap day)");
      seed_check(f_vec('1', x"00", x"01", x"01", x"00", x"00", x"00"), x"B492F400", "2000-01-01 00:00:00");
      -- the clear operation and a byte again afterwards
      q_op(3, 0, x"00");
      q_op(0, 16#8A#, x"00"); q_read(1, v); check(v, x"005A", "byte $8A after the seeds");
      if errs = 0 then report "PASS mac_pram_bridge"; else report "FAILED mac_pram_bridge" severity failure; end if;
      done <= true; wait;
   end process;
end;
