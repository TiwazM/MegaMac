-- MegaMac 2026-12-11 (MegaPPC's bench): mac_mouse.vhd's motion and button from outside (ext_*): +10/-5 give
-- dx 10 and dy 5 (down +), a move of 200 goes out as 63, 63, 63, 11 over four takes, the
-- button follows ext_btn_i, the port's lines idle.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_mac_mouse_ext is
end entity;

architecture sim of tb_mac_mouse_ext is
   signal clk  : std_logic := '0';
   signal rst  : std_logic := '1';
   signal take, stb, ebtn, btn : std_logic := '0';
   signal edx, edy : std_logic_vector(7 downto 0) := x"00";
   signal dx, dy : signed(7 downto 0);
   signal done : boolean := false;
begin
   clk <= not clk after 5 ns when not done;

   dut : entity work.mac_mouse
      port map (clk_i => clk, rst_i => rst, up_n_i => '1', down_n_i => '1', left_n_i => '1',
                right_n_i => '1', fire_n_i => '1', take_i => take, ext_stb_i => stb,
                ext_dx_i => edx, ext_dy_i => edy, ext_btn_i => ebtn,
                dx_o => dx, dy_o => dy, btn_o => btn);

   process
      procedure move(x, y : integer) is
      begin
         edx <= std_logic_vector(to_signed(x, 8)); edy <= std_logic_vector(to_signed(y, 8));
         stb <= '1'; wait until rising_edge(clk); stb <= '0';
      end procedure;
      procedure tk is
      begin
         take <= '1'; wait until rising_edge(clk); take <= '0';
      end procedure;
      procedure settle is
      begin
         for i in 1 to 300 loop wait until rising_edge(clk); end loop;
      end procedure;
      procedure check(x, y : integer; what : string) is
      begin
         assert dx = x and dy = y
            report "FAIL " & what & ": dx " & integer'image(to_integer(dx)) & " dy " &
                   integer'image(to_integer(dy)) severity failure;
         report "ok " & what;
      end procedure;
   begin
      for i in 1 to 8 loop wait until rising_edge(clk); end loop;
      rst <= '0'; settle;
      check(0, 0, "idle");
      move(10, -5); settle;
      check(10, 5, "+10 right, 5 down");
      tk; settle;
      check(0, 0, "taken");
      move(100, 0); move(100, 0); settle;
      check(63, 0, "200: the first 63");
      tk; settle; check(63, 0, "the second 63");
      tk; settle; check(63, 0, "the third 63");
      tk; settle; check(11, 0, "the last 11");
      tk; settle; check(0, 0, "all out");
      move(-128, 127); settle;
      check(-63, -63, "-128 left, 127 up: the first");
      tk; settle; check(-63, -63, "the second");
      tk; settle; check(-2, -1, "the rest");
      tk; settle;
      assert btn = '0' report "FAIL button up" severity failure;
      ebtn <= '1'; settle;
      assert btn = '1' report "FAIL button down" severity failure;
      report "ok the button";
      report "PASS";
      done <= true;
      wait;
   end process;
end architecture;
