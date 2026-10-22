----------------------------------------------------------------------------------
-- MegaMac: the mouse on the DB9 port (increment M3, 2026-10-22)
--
-- An Amiga mouse (or a USB mouse behind a mouSTer) puts quadrature pulses on the
-- joystick lines: pin 1 (up) and pin 3 (left) are the vertical pair, pin 2 (down) and
-- pin 4 (right) the horizontal one, pin 6 (fire) is the left button. Megamiga's raw
-- joyport path (M2M exception 6) hands the lines over undebounced, as the pulse
-- trains need. This decoder counts the transitions into signed deltas that the ADB
-- mouse device (mac_adb.vhd) takes and clears with take_i at every Talk register 0.
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mac_mouse is
   port (
      clk_i          : in  std_logic;
      rst_i          : in  std_logic;
      up_n_i         : in  std_logic;        -- pin 1: V
      down_n_i       : in  std_logic;        -- pin 2: H
      left_n_i       : in  std_logic;        -- pin 3: VQ
      right_n_i      : in  std_logic;        -- pin 4: HQ
      fire_n_i       : in  std_logic;        -- pin 6: the button
      take_i         : in  std_logic;        -- the device took dx/dy: start over
      dx_o           : out signed(7 downto 0);
      dy_o           : out signed(7 downto 0);
      btn_o          : out std_logic         -- '1' = pressed
   );
end entity mac_mouse;

architecture synthesis of mac_mouse is
   signal s1, s2     : std_logic_vector(4 downto 0) := (others => '1');   -- synchronisers
   signal hq, vq     : std_logic_vector(1 downto 0) := "11";              -- the last states
   signal dx, dy     : signed(7 downto 0) := (others => '0');

   -- +1 / -1 / 0 for a Gray-code step from p to n (00 -> 01 -> 11 -> 10 -> 00 counts up)
   function step(p, n : std_logic_vector(1 downto 0)) return integer is
   begin
      if p = n then return 0; end if;
      case p & n is
         when "0001" | "0111" | "1110" | "1000" => return 1;
         when "0100" | "1101" | "1011" | "0010" => return -1;
         when others => return 0;                           -- both lines changed: lost a step
      end case;
   end function;

begin
   dx_o  <= dx;
   dy_o  <= dy;
   btn_o <= not s2(4);

   p_dec : process (clk_i)
      variable v_h, v_v : std_logic_vector(1 downto 0);
      variable v_dx, v_dy : signed(7 downto 0);
   begin
      if rising_edge(clk_i) then
         s1 <= fire_n_i & right_n_i & left_n_i & down_n_i & up_n_i;
         s2 <= s1;
         v_h := s2(1) & s2(3);                -- H, HQ
         v_v := s2(0) & s2(2);                -- V, VQ
         v_dx := dx; v_dy := dy;
         if take_i = '1' then
            v_dx := (others => '0'); v_dy := (others => '0');
         end if;
         -- clamp at +/- 63, the ADB report's range
         -- (both axes were backwards on the board with a mouSTer in Amiga mode, 2026-10-22)
         if step(hq, v_h) = 1 and v_dx > -63 then v_dx := v_dx - 1;
         elsif step(hq, v_h) = -1 and v_dx < 63 then v_dx := v_dx + 1; end if;
         if step(vq, v_v) = 1 and v_dy > -63 then v_dy := v_dy - 1;
         elsif step(vq, v_v) = -1 and v_dy < 63 then v_dy := v_dy + 1; end if;
         hq <= v_h; vq <= v_v;
         dx <= v_dx; dy <= v_dy;
         if rst_i = '1' then
            dx <= (others => '0'); dy <= (others => '0');
         end if;
      end if;
   end process p_dec;
end architecture synthesis;
