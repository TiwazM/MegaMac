-- MegaMac 2026-12-25: mac_mouse.vhd with a 1351 on the paddle lines (from z486's pc_mouse.vhd).
-- A bench clock of 1 MHz (G_CLK_HZ: a tick = a clock, a ms = 1000 clocks) and G_DETECT_MS 5:
-- open paddles = an Amiga mouse (four quadrature steps on the H pair give dx 4); paddles driven
-- mid-range for 6 ms make it a 1351 (c1351_o); a reading of +3 on x and -3 on y lands whole with
-- smooth_i low (dx 3, dy 3: ADB's down +); a step on the H pair makes it an Amiga mouse again; with
-- smooth_i the reading's counts go out spread over the time since the reading before (at most
-- ~16 ms): not all of them in the first 100 us, all after 20 ms; pin 6 is the button in
-- both modes; the speed radio's 1.5x / 2x / 3x on the Amiga steps (6, 8, 12 for four).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_mouse_1351 is
end entity;

architecture sim of tb_mouse_1351 is
   signal clk  : std_logic := '0';
   signal rst  : std_logic := '1';
   signal up_n, down_n, left_n, right_n, fire_n : std_logic := '1';
   signal take, smooth, btn, c1351 : std_logic := '0';
   signal speed : std_logic_vector(1 downto 0) := "00";
   signal pot_x, pot_y : std_logic_vector(7 downto 0) := x"00";
   signal dx, dy : signed(7 downto 0);
   signal done : boolean := false;
begin
   clk <= not clk after 500 ns when not done;

   dut : entity work.mac_mouse
      generic map (G_CLK_HZ => 1_000_000, G_DETECT_MS => 5)
      port map (clk_i => clk, rst_i => rst, up_n_i => up_n, down_n_i => down_n, left_n_i => left_n,
                right_n_i => right_n, fire_n_i => fire_n, take_i => take,
                pot_x_i => pot_x, pot_y_i => pot_y, smooth_i => smooth, speed_i => speed,
                dx_o => dx, dy_o => dy, btn_o => btn, c1351_o => c1351);

   process
      procedure clocks(n : natural) is
      begin
         for i in 1 to n loop wait until rising_edge(clk); end loop;
      end procedure;
      procedure tk is
      begin
         take <= '1'; wait until rising_edge(clk); take <= '0'; clocks(4);
      end procedure;
      -- four steps of the H pair (pins 2 and 4): 11 -> 01 -> 00 -> 10 -> 11 = dx +4
      procedure hsteps is
      begin
         down_n <= '0'; right_n <= '1'; clocks(20);   -- H=0,HQ=1 ... the pair as mac_mouse reads it
         down_n <= '0'; right_n <= '0'; clocks(20);
         down_n <= '1'; right_n <= '0'; clocks(20);
         down_n <= '1'; right_n <= '1'; clocks(20);
      end procedure;
      procedure check(x, y : integer; what : string) is
      begin
         assert dx = x and dy = y
            report "FAIL " & what & ": dx " & integer'image(to_integer(dx)) & " dy " &
                   integer'image(to_integer(dy)) severity failure;
         report "ok " & what;
      end procedure;
      variable d0 : integer;
   begin
      clocks(8); rst <= '0'; clocks(20);
      check(0, 0, "idle");
      -- an Amiga mouse on open paddles
      hsteps; clocks(10);
      assert c1351 = '0' report "FAIL c1351 set with open paddles" severity failure;
      assert dx = 4 report "FAIL Amiga steps: dx " & integer'image(to_integer(dx)) severity failure;
      report "ok Amiga mouse: four steps";
      tk; check(0, 0, "taken");
      -- the speed (z486's): 1.5x doubles every other count, 2x and 3x every one
      speed <= "01"; hsteps; clocks(10); check(6, 0, "speed 1.5x: four steps give 6"); tk;
      speed <= "10"; hsteps; clocks(10); check(8, 0, "speed 2x: 8"); tk;
      speed <= "11"; hsteps; clocks(10); check(12, 0, "speed 3x: 12"); tk;
      speed <= "00";
      -- the paddles driven mid-range: a 1351 after G_DETECT_MS
      pot_x <= x"80"; pot_y <= x"80"; clocks(3000);
      assert c1351 = '0' report "FAIL 1351 detected after 3 ms" severity failure;
      clocks(4000);
      assert c1351 = '1' report "FAIL no 1351 after 7 ms" severity failure;
      report "ok 1351 detected";
      check(0, 0, "no motion from the first reading");
      -- a reading, whole: x +3 (SID bits 6..1 0x3F -> 0x42), y -3 (0x3F -> 0x3C) = down 3
      smooth <= '0';
      pot_x <= x"7A"; pot_y <= x"86"; clocks(40);
      check(3, 3, "a reading whole: right 3, down 3");
      tk; check(0, 0, "taken");
      -- the quadrature pair moving: an Amiga mouse again
      hsteps; clocks(10);
      assert c1351 = '0' report "FAIL still a 1351 after H steps" severity failure;
      assert dx = 3 or dx = 4 report "FAIL Amiga steps after the switch: dx " & integer'image(to_integer(dx)) severity failure;   -- (the first step may fall in the switch's clock)
      report "ok back to the Amiga mouse";
      tk;
      -- a 1351 again, smoothed: the counts spread over the time since the last reading
      clocks(7000);
      assert c1351 = '1' report "FAIL no 1351 the second time" severity failure;
      smooth <= '1'; tk;
      pot_x <= x"74"; pot_y <= x"80"; clocks(100);       -- x +3 more, y back up 3
      assert dx < 3 report "FAIL smoothing: all counts out within 100 us" severity failure;
      d0 := to_integer(dx);
      clocks(20000);
      check(3, -3, "smoothed: the counts out after 20 ms (right 3, up 3)");
      report "ok smoothing (after 100 us: " & integer'image(d0) & ")";
      tk;
      -- the button
      assert btn = '0' report "FAIL button up" severity failure;
      fire_n <= '0'; clocks(5);
      assert btn = '1' report "FAIL button down" severity failure;
      report "ok the button";
      report "PASS";
      done <= true;
      wait;
   end process;
end architecture;
