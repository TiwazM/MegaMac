-- MegaMac 2026-12-07: mac_keyboard.vhd's keys by their labels - the Mac's Shift synthesised around
-- a key whose label needs it the other way than the shift keys are held. Scans the 80-key matrix
-- at the framework's pace, presses and releases keys, and checks the ADB key transitions.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_keyboard is
end entity tb_keyboard;

architecture sim of tb_keyboard is
   signal clk       : std_logic := '0';
   signal rst       : std_logic := '1';
   signal key_num   : integer range 0 to 79 := 0;
   signal key_n     : std_logic := '1';
   signal ev_valid, ev_up, ev_pop : std_logic;
   signal ev_code   : std_logic_vector(6 downto 0);
   signal ev2_valid, ev2_up : std_logic;
   signal ev2_code  : std_logic_vector(6 downto 0);
   signal mods      : std_logic_vector(5 downto 0);
   signal matrix    : std_logic_vector(79 downto 0) := (others => '0');   -- '1' = pressed
   signal errors    : integer := 0;
   signal done      : boolean := false;
   type t_ev is record up : std_logic; code : integer; end record;
   type t_evs is array (natural range <>) of t_ev;
begin
   clk <= not clk after 10 ns when not done;

   dut : entity work.mac_keyboard
      port map (clk_i => clk, rst_i => rst, key_num_i => key_num, key_pressed_n_i => key_n,
                ev_valid_o => ev_valid, ev_up_o => ev_up, ev_code_o => ev_code,
                ev2_valid_o => ev2_valid, ev2_up_o => ev2_up, ev2_code_o => ev2_code,
                ev_pop_i => ev_pop, ev_pop2_i => '0', mods_o => mods);

   -- the framework's scan: key 0..79, one a clock here (1 kHz on the board)
   p_scan : process (clk)
   begin
      if rising_edge(clk) then
         -- the number and its pressed line change together (the framework's convention)
         if key_num = 79 then key_num <= 0; key_n <= not matrix(0);
         else key_num <= key_num + 1; key_n <= not matrix(key_num + 1); end if;
      end if;
   end process;

   p_test : process
      -- drain the FIFO through the DUT's own pop (as the ADB device does) and compare
      procedure expect(what : string; evs : t_evs) is
         variable got : t_ev;
      begin
         for i in evs'range loop
            wait until rising_edge(clk);
            for w in 0 to 400 loop exit when ev_valid = '1'; wait until rising_edge(clk); end loop;
            if ev_valid /= '1' then
               report "FAIL: " & what & ": event " & integer'image(i) & " never came" severity note; errors <= errors + 1; return;
            end if;
            got := (ev_up, to_integer(unsigned(ev_code)));
            if got.up /= evs(i).up or got.code /= evs(i).code then
               report "FAIL: " & what & ": event " & integer'image(i) & " = up " & std_logic'image(got.up) & " code " & integer'image(got.code) &
                      ", expected up " & std_logic'image(evs(i).up) & " code " & integer'image(evs(i).code) severity note;
               errors <= errors + 1;
            end if;
            -- pop it (as the ADB device does)
            ev_pop <= '1'; wait until rising_edge(clk); ev_pop <= '0'; wait until rising_edge(clk);
         end loop;
         -- nothing more
         for w in 0 to 200 loop wait until rising_edge(clk); end loop;
         if ev_valid = '1' then
            report "FAIL: " & what & ": an extra event, up " & std_logic'image(ev_up) & " code " & integer'image(to_integer(unsigned(ev_code))) severity note;
            errors <= errors + 1;
         end if;
      end procedure;
      procedure press(n : integer) is begin matrix(n) <= '1'; for w in 0 to 170 loop wait until rising_edge(clk); end loop; end procedure;
      procedure rel(n : integer)   is begin matrix(n) <= '0'; for w in 0 to 170 loop wait until rising_edge(clk); end loop; end procedure;
   begin
      for w in 0 to 20 loop wait until rising_edge(clk); end loop;
      rst <= '0';
      for w in 0 to 200 loop wait until rising_edge(clk); end loop;
      -- a letter: as before
      press(10); expect("A press", (0 => ('0', 16#00#)));
      rel(10);   expect("A release", (0 => ('1', 16#00#)));
      -- ":" = Shift + ";" : Shift down, ; down, ; up, Shift up
      press(45); expect(": press", (('0', 16#38#), ('0', 16#29#)));
      rel(45);   expect(": release", (('1', 16#29#), ('1', 16#38#)));
      if mods(2) /= '0' then report "FAIL: Shift still in the modifier register" severity note; errors <= errors + 1; end if;
      -- ";" plain
      press(50); expect("; press", (0 => ('0', 16#29#)));
      rel(50);   expect("; release", (0 => ('1', 16#29#)));
      -- "@" = Shift + 2
      press(46); expect("@ press", (('0', 16#38#), ('0', 16#13#)));
      rel(46);   expect("@ release", (('1', 16#13#), ('1', 16#38#)));
      -- Shift held, then ":" = "[": the Mac's Shift goes up for the key, down again after
      press(15); expect("Shift press", (0 => ('0', 16#38#)));
      if mods(2) /= '1' then report "FAIL: Shift not in the modifier register" severity note; errors <= errors + 1; end if;
      press(45); expect("Shift+: press", (('1', 16#38#), ('0', 16#21#)));
      if mods(2) /= '0' then report "FAIL: the modifier register's Shift while [ is down" severity note; errors <= errors + 1; end if;
      rel(45);   expect("Shift+: release", (('1', 16#21#), ('0', 16#38#)));
      -- Shift held, a letter: as the Mac's own
      press(10); expect("Shift+A press", (0 => ('0', 16#00#)));
      rel(10);   expect("Shift+A release", (0 => ('1', 16#00#)));
      -- Shift held, "2" = the double quote = Shift + '
      press(59); expect("Shift+2 press", (0 => ('0', 16#27#)));
      rel(59);   expect("Shift+2 release", (0 => ('1', 16#27#)));
      rel(15);   expect("Shift release", (0 => ('1', 16#38#)));
      -- the shift key released while ":" is down: the Mac keeps its Shift until ";" goes up
      press(15); expect("Shift press 2", (0 => ('0', 16#38#)));
      press(45); expect("Shift+: press 2", (('1', 16#38#), ('0', 16#21#)));
      rel(15);   expect("Shift release while [ held: nothing", (1 to 0 => ('0', 0)));
      rel(45);   expect("[ release after the shift key: the Mac's Shift already matches", (0 => ('1', 16#21#)));
      if mods(2) /= '0' then report "FAIL: Shift left in the modifier register" severity note; errors <= errors + 1; end if;
      -- Shift pressed while ":" (Shift+;) is down: swallowed; at the release the Mac's Shift stays down (the shift key is held)
      press(45); expect(": press 3", (('0', 16#38#), ('0', 16#29#)));
      press(15); expect("Shift press while : held: nothing", (1 to 0 => ('0', 0)));
      rel(45);   expect(": release with the shift key held: no Shift change", (0 => ('1', 16#29#)));
      rel(15);   expect("Shift release 3", (0 => ('1', 16#38#)));
      done <= true;
      wait;
   end process;

   p_end : process
   begin
      wait until done;
      if errors = 0 then report "PASS: tb_keyboard" severity note; else report "FAILED: tb_keyboard, " & integer'image(errors) & " errors" severity note; end if;
      wait;
   end process;
end architecture sim;
