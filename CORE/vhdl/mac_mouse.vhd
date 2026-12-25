----------------------------------------------------------------------------------
-- MegaMac: the mouse on the DB9 port (increment M3, 2026-10-22)
--
-- An Amiga mouse (or a USB mouse behind a mouSTer) puts quadrature pulses on the
-- joystick lines: pin 1 (up) and pin 3 (left) are the vertical pair, pin 2 (down) and
-- pin 4 (right) the horizontal one, pin 6 (fire) is the left button. Megamiga's raw
-- joyport path (M2M exception 6) hands the lines over undebounced, as the pulse
-- trains need. This decoder counts the transitions into signed deltas that the ADB
-- mouse device (mac_adb.vhd) takes and clears with take_i at every Talk register 0.
-- 2026-12-11 (from MegaPPC, the remote control): motion and the button from outside (ext_*,
-- mega65.vhd's C_DEV_MAC_RC words 1/2, CORE/tools/macmon.py mouse): a strobe adds its counts
-- (right and up +) to a store of its own, which runs into dx/dy a count a clock as far as the
-- report's range of 63 has room, so a long move goes out over several reports.
-- 2026-12-25 (from z486's pc_mouse.vhd, Steve: Amiga mice AND 1351 mice): a Commodore 1351, or a
-- mouSTer in its C64 mode, puts its position on the paddle lines (POT X on pin 9, POT Y on pin 5;
-- the framework samples them as a SID does and hands them over inverted, an open line 0): bits 6..1
-- of the SID's value are x and y mod 64, the left button pin 6 as before, the right one pin 1 (which
-- the Mac has no use for). Lines that read mid-range (a SID value of 4..251) for G_DETECT_MS make it
-- a 1351, open for five times as long, or a step on pins 2..4 (which a 1351 never moves), an Amiga
-- mouse again; each new reading (settled after the framework's per-bit crossing) moves the mouse by
-- the difference to the last one, -32..31 an axis. With smooth_i (the help menu's "Mouse smoothing")
-- a reading's counts go out one at a time, evenly over the time the reading before took to come
-- (p_smooth; at most ~16 ms, a reading every ~10 ms): the ADB report (every ~11 ms) otherwise takes
-- two readings at once and none the next, and the pointer judders. Without it a reading lands whole.
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mac_mouse is
   generic (
      G_CLK_HZ       : natural := 28_375_000;   -- clk_i (the core clock)
      G_DETECT_MS    : natural := 100           -- driven paddle lines this long: a 1351
   );
   port (
      clk_i          : in  std_logic;
      rst_i          : in  std_logic;
      up_n_i         : in  std_logic;        -- pin 1: V
      down_n_i       : in  std_logic;        -- pin 2: H
      left_n_i       : in  std_logic;        -- pin 3: VQ
      right_n_i      : in  std_logic;        -- pin 4: HQ
      fire_n_i       : in  std_logic;        -- pin 6: the button
      take_i         : in  std_logic;        -- the device took dx/dy: start over
      ext_stb_i      : in  std_logic := '0'; -- from outside: add ext_dx_i/ext_dy_i
      ext_dx_i       : in  std_logic_vector(7 downto 0) := x"00";   -- right +
      ext_dy_i       : in  std_logic_vector(7 downto 0) := x"00";   -- up +
      ext_btn_i      : in  std_logic := '0'; -- the button held from outside
      pot_x_i        : in  std_logic_vector(7 downto 0) := x"00";   -- the paddles as the framework gives them (inverted)
      pot_y_i        : in  std_logic_vector(7 downto 0) := x"00";
      smooth_i       : in  std_logic := '1'; -- a 1351's readings spread out over the time between readings
      speed_i        : in  std_logic_vector(1 downto 0) := "00";   -- every count times 1, 1.5, 2 or 3 (z486's)
      dx_o           : out signed(7 downto 0);
      dy_o           : out signed(7 downto 0);
      btn_o          : out std_logic;        -- '1' = pressed
      c1351_o        : out std_logic         -- a 1351 on the port
   );
end entity mac_mouse;

architecture synthesis of mac_mouse is
   signal s1, s2     : std_logic_vector(4 downto 0) := (others => '1');   -- synchronisers
   signal hq, vq     : std_logic_vector(1 downto 0) := "11";              -- the last states
   signal dx, dy     : signed(7 downto 0) := (others => '0');
   signal ex, ey     : signed(12 downto 0) := (others => '0');            -- from outside, to go
   -- a 1351 (p_1351): the paddle values, synchronised, settled, the last one taken; whether the
   -- lines read driven and for how long; the motion of each new reading
   constant C_MS     : natural := G_CLK_HZ / 1000;
   signal ms_cnt     : natural range 0 to C_MS - 1 := 0;
   signal px1, px2   : std_logic_vector(7 downto 0) := x"00";
   signal py1, py2   : std_logic_vector(7 downto 0) := x"00";
   signal pv_x, pv_y : std_logic_vector(7 downto 0) := x"00";
   signal settle     : natural range 0 to 15 := 0;
   signal driven     : std_logic := '0';
   signal drv_ms     : natural range 0 to G_DETECT_MS := 0;
   signal open_ms    : natural range 0 to 5 * G_DETECT_MS := 0;
   signal c1351      : std_logic := '0';
   signal p_stb      : std_logic := '0';
   signal p_dx, p_dy : signed(5 downto 0) := (others => '0');
   signal amiga_step : std_logic := '0';                                  -- pins 2..4 moved
   -- a 1351's motion spread out (p_smooth): the counts of a reading go out one at a time, evenly
   -- over the ticks (~1 us) the reading before took to come, at most C_SPREAD; counts not out
   -- yet when the next reading comes go out with it
   constant C_TICK   : natural := maximum(1, G_CLK_HZ / 1_000_000);
   constant C_SPREAD : natural := 16383;
   signal tick_cnt   : natural range 0 to C_TICK - 1 := 0;
   signal gap        : unsigned(13 downto 0) := (others => '1');          -- ticks since the last reading
   signal per        : unsigned(13 downto 0) := (others => '1');          -- the last reading's spread
   signal r_x, r_y   : signed(7 downto 0) := (others => '0');             -- counts still to go out
   signal n_x, n_y   : unsigned(6 downto 0) := (others => '0');           -- ...as many at the reading
   signal f_x, f_y   : unsigned(14 downto 0) := (others => '0');          -- the even spread's fraction
   signal sm_x, sm_y : signed(5 downto 0) := (others => '0');             -- a count out this clock
   signal half_x, half_y : std_logic := '0';                             -- speed 1.5: every other count doubled
   function sat63(v : signed(7 downto 0); d : signed(7 downto 0)) return signed is
      variable t : signed(8 downto 0);
   begin
      t := resize(v, 9) + resize(d, 9);
      if t > 63 then return to_signed(63, 8);
      elsif t < -63 then return to_signed(-63, 8);
      else return t(7 downto 0);
      end if;
   end function;
   -- the menu's speed: a count times 1, 1.5 (every other count doubled, h), 2 or 3 (z486's pc_mouse.vhd)
   function faster(d : signed(5 downto 0); s : std_logic_vector(1 downto 0); h : std_logic) return signed is
      variable t, u : signed(7 downto 0);
   begin
      t := resize(d, 8);
      case s is
         when "01"   =>
            u := t;
            if h = '1' then u := u + 1; end if;
            return t + shift_right(u, 1);
         when "10"   => return shift_left(t, 1);
         when "11"   => return shift_left(t, 1) + t;
         when others => return t;
      end case;
   end function faster;

   function sat13(v : signed(12 downto 0); d : std_logic_vector(7 downto 0)) return signed is
      variable t : signed(13 downto 0);
   begin
      t := resize(v, 14) + resize(signed(d), 14);
      if t > 4095 then return to_signed(4095, 13);
      elsif t < -4095 then return to_signed(-4095, 13);
      else return t(12 downto 0);
      end if;
   end function;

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
   btn_o <= not s2(4) or ext_btn_i;
   c1351_o <= c1351;

   p_ms : process (clk_i)
   begin
      if rising_edge(clk_i) then
         if ms_cnt = C_MS - 1 then ms_cnt <= 0; else ms_cnt <= ms_cnt + 1; end if;
      end if;
   end process p_ms;

   -- A 1351: the paddle values settle (the framework crosses them bit by bit), a new one moves
   -- the mouse by the difference of bits 6..1 to the last one; the lines decide the mode
   p_1351 : process (clk_i)
      variable v_sx, v_sy : std_logic_vector(7 downto 0);
   begin
      if rising_edge(clk_i) then
         p_stb <= '0';
         px1 <= pot_x_i;
         px2 <= px1;
         py1 <= pot_y_i;
         py2 <= py1;
         if px1 /= px2 or py1 /= py2 then
            settle <= 0;
         elsif settle /= 15 then
            settle <= settle + 1;
         end if;
         if settle = 8 and (px2 /= pv_x or py2 /= pv_y) then
            pv_x  <= px2;
            pv_y  <= py2;
            v_sx  := not px2;                    -- the SID's values
            v_sy  := not py2;
            p_dx  <= signed(unsigned(v_sx(6 downto 1)) - unsigned(not pv_x(6 downto 1)));
            p_dy  <= signed(unsigned(v_sy(6 downto 1)) - unsigned(not pv_y(6 downto 1)));
            if (unsigned(v_sx) >= 4 and unsigned(v_sx) <= 251) or
               (unsigned(v_sy) >= 4 and unsigned(v_sy) <= 251) then
               driven <= '1';
               p_stb  <= c1351 and driven;       -- (not from or to open lines: no jump)
            else
               driven <= '0';
            end if;
         end if;
         if ms_cnt = C_MS - 1 then
            if driven = '1' then
               open_ms <= 0;
               if drv_ms /= G_DETECT_MS then
                  drv_ms <= drv_ms + 1;
               else
                  c1351 <= '1';
               end if;
            else
               drv_ms <= 0;
               if open_ms /= 5 * G_DETECT_MS then
                  open_ms <= open_ms + 1;
               else
                  c1351 <= '0';
               end if;
            end if;
         end if;
         if amiga_step = '1' then                 -- pins 2..4 moved: an Amiga mouse
            c1351  <= '0';
            drv_ms <= 0;
         end if;
         if rst_i = '1' then
            c1351  <= '0';
            drv_ms <= 0;
         end if;
      end if;
   end process p_1351;

   -- A 1351's motion, spread out: per axis a DDA hands out |r| counts over per ticks (a count
   -- a tick at most: n <= 127 < per); only with smooth_i (p_dec takes a reading whole otherwise)
   p_smooth : process (clk_i)
      variable v_rx, v_ry : signed(7 downto 0);
      variable v_fx, v_fy : unsigned(14 downto 0);
      variable v_sx, v_sy : signed(5 downto 0);
      variable v_ax, v_ay : signed(7 downto 0);
      function add_sat(r : signed(7 downto 0); d : signed(5 downto 0)) return signed is
         variable t : signed(8 downto 0);
      begin
         t := resize(r, 9) + resize(d, 9);
         if t > 127 then return to_signed(127, 8);
         elsif t < -127 then return to_signed(-127, 8);
         else return t(7 downto 0);
         end if;
      end function add_sat;
   begin
      if rising_edge(clk_i) then
         v_rx := r_x;
         v_ry := r_y;
         v_fx := f_x;
         v_fy := f_y;
         v_sx := (others => '0');
         v_sy := (others => '0');
         if tick_cnt = C_TICK - 1 then
            tick_cnt <= 0;
            if gap /= C_SPREAD then
               gap <= gap + 1;
            end if;
            if v_rx /= 0 then
               v_fx := v_fx + n_x;
               if v_fx >= per then
                  v_fx := v_fx - per;
                  if v_rx > 0 then
                     v_sx := to_signed(1, 6);
                     v_rx := v_rx - 1;
                  else
                     v_sx := to_signed(-1, 6);
                     v_rx := v_rx + 1;
                  end if;
               end if;
            end if;
            if v_ry /= 0 then
               v_fy := v_fy + n_y;
               if v_fy >= per then
                  v_fy := v_fy - per;
                  if v_ry > 0 then
                     v_sy := to_signed(1, 6);
                     v_ry := v_ry - 1;
                  else
                     v_sy := to_signed(-1, 6);
                     v_ry := v_ry + 1;
                  end if;
               end if;
            end if;
         else
            tick_cnt <= tick_cnt + 1;
         end if;
         if p_stb = '1' and smooth_i = '1' then  -- a reading: its counts join what is left
            v_rx := add_sat(v_rx, p_dx);
            v_ry := add_sat(v_ry, p_dy);
            v_ax := abs(v_rx);
            v_ay := abs(v_ry);
            n_x  <= unsigned(v_ax(6 downto 0));
            n_y  <= unsigned(v_ay(6 downto 0));
            v_fx := (others => '0');
            v_fy := (others => '0');
            if gap < 256 then
               per <= to_unsigned(256, 14);
            else
               per <= gap;
            end if;
            gap  <= (others => '0');
         elsif p_stb = '1' then
            gap  <= (others => '0');
         end if;
         r_x  <= v_rx;
         r_y  <= v_ry;
         f_x  <= v_fx;
         f_y  <= v_fy;
         sm_x <= v_sx;
         sm_y <= v_sy;
         if c1351 = '0' or smooth_i = '0' or rst_i = '1' then
            r_x  <= (others => '0');
            r_y  <= (others => '0');
            sm_x <= (others => '0');
            sm_y <= (others => '0');
         end if;
      end if;
   end process p_smooth;

   p_dec : process (clk_i)
      variable v_h, v_v : std_logic_vector(1 downto 0);
      variable v_dx, v_dy : signed(7 downto 0);
      variable v_ex, v_ey : signed(12 downto 0);
      variable d_x, d_y   : signed(5 downto 0);     -- this clock's counts of the mouse on the port (right +, down +)
   begin
      if rising_edge(clk_i) then
         s1 <= fire_n_i & right_n_i & left_n_i & down_n_i & up_n_i;
         s2 <= s1;
         amiga_step <= '0';
         if s2(3 downto 1) /= s1(3 downto 1) then    -- pins 4, 3, 2 moved: an Amiga mouse
            amiga_step <= '1';
         end if;
         v_h := s2(1) & s2(3);                -- H, HQ
         v_v := s2(0) & s2(2);                -- V, VQ
         v_dx := dx; v_dy := dy;
         if take_i = '1' then
            v_dx := (others => '0'); v_dy := (others => '0');
         end if;
         -- the port's counts this clock, then times the menu's speed, clamped at +/- 63 (the ADB
         -- report's range); both axes were backwards on the board with a mouSTer in Amiga mode (2026-10-22)
         d_x := (others => '0'); d_y := (others => '0');
         if c1351 = '0' then                  -- an Amiga mouse: the quadrature pairs
            if step(hq, v_h) = 1 then d_x := to_signed(-1, 6); elsif step(hq, v_h) = -1 then d_x := to_signed(1, 6); end if;
            if step(vq, v_v) = 1 then d_y := to_signed(-1, 6); elsif step(vq, v_v) = -1 then d_y := to_signed(1, 6); end if;
         elsif smooth_i = '1' then            -- a 1351: a count a tick from p_smooth (y up +, ADB down +)
            d_x := sm_x; d_y := -sm_y;
         elsif p_stb = '1' then               -- a 1351: the reading whole
            d_x := p_dx; d_y := -p_dy;
         end if;
         v_dx := sat63(v_dx, faster(d_x, speed_i, half_x));
         v_dy := sat63(v_dy, faster(d_y, speed_i, half_y));
         if d_x /= 0 then half_x <= not half_x; end if;
         if d_y /= 0 then half_y <= not half_y; end if;
         -- from outside: dx counts to the right, dy down (ADB's way), ext_dy_i up
         v_ex := ex; v_ey := ey;
         if ext_stb_i = '1' then
            v_ex := sat13(v_ex, ext_dx_i);
            v_ey := sat13(v_ey, ext_dy_i);
         end if;
         if v_ex > 0 and v_dx < 63 then v_dx := v_dx + 1; v_ex := v_ex - 1;
         elsif v_ex < 0 and v_dx > -63 then v_dx := v_dx - 1; v_ex := v_ex + 1; end if;
         if v_ey > 0 and v_dy > -63 then v_dy := v_dy - 1; v_ey := v_ey - 1;
         elsif v_ey < 0 and v_dy < 63 then v_dy := v_dy + 1; v_ey := v_ey + 1; end if;
         ex <= v_ex; ey <= v_ey;
         hq <= v_h; vq <= v_v;
         dx <= v_dx; dy <= v_dy;
         if rst_i = '1' then
            dx <= (others => '0'); dy <= (others => '0');
            ex <= (others => '0'); ey <= (others => '0');
         end if;
      end if;
   end process p_dec;
end architecture synthesis;
