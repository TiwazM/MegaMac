-- MegaMac: the ADB transceiver against the real 6522 model, driven like the ROM's
-- ADB code: the init handshake ($40814CC8..), then a command/reply transaction
-- the way the interrupt handler does it, then the autopoll in IDLE.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_adb is end;
architecture sim of tb_adb is
   constant T : time := 35.24 ns;                    -- 28.375 MHz
   signal clk  : std_logic := '0';
   signal rst  : std_logic := '1';
   signal done : boolean := false;

   signal e_cnt    : natural := 0;
   signal e_rising, e_falling : std_logic := '0';

   signal addr     : std_logic_vector(3 downto 0) := x"0";
   signal wen, ren : std_logic := '0';
   signal din, dout : std_logic_vector(7 downto 0) := x"00";
   signal pa_o, pa_t, pb_o, pb_t : std_logic_vector(7 downto 0);
   signal pb_i     : std_logic_vector(7 downto 0);
   signal cb2_t    : std_logic;
   signal irq      : std_logic;
   signal pb_eff   : std_logic_vector(7 downto 0);

   signal via_sr   : std_logic_vector(7 downto 0);
   signal sr_load, sr_done : std_logic;
   signal sr_data  : std_logic_vector(7 downto 0);
   signal sr_acc   : std_logic;
   signal int_n    : std_logic;
   signal kbd_valid, kbd_up, kbd_pop : std_logic := '0';
   signal kbd_code : std_logic_vector(6 downto 0) := (others => '0');
   signal mouse_dx, mouse_dy : signed(7 downto 0) := (others => '0');
   signal mouse_btn, mouse_take : std_logic := '0';
   -- the stimulus (one driver each: the clocked process below owns the device signals)
   signal kbd_load, mouse_load : std_logic := '0';
   signal kbd_up_s : std_logic := '0';
   signal kbd_code_s : std_logic_vector(6 downto 0) := (others => '0');
   signal mouse_dx_s, mouse_dy_s : signed(7 downto 0) := (others => '0');
   signal mouse_btn_s : std_logic := '0';
begin
   clk <= not clk after T/2 when not done;

   p_e : process (clk)
   begin
      if rising_edge(clk) then
         e_rising <= '0'; e_falling <= '0';
         if e_cnt = 35 then e_cnt <= 0; e_rising <= '1';
         else e_cnt <= e_cnt + 1; end if;
         if e_cnt = 17 then e_falling <= '1'; end if;
      end if;
   end process;

   i_via : entity work.via6522
      port map (
         clock => clk, rising => e_rising, falling => e_falling, reset => rst,
         addr => addr, wen => wen, ren => ren, data_in => din, data_out => dout,
         phi2_ref => open,
         port_a_o => pa_o, port_a_t => pa_t, port_a_i => x"92",
         port_b_o => pb_o, port_b_t => pb_t, port_b_i => pb_i,
         ca1_i => '1', ca2_o => open, ca2_i => '1', ca2_t => open,
         cb1_o => open, cb1_i => '1', cb1_t => open,
         cb2_o => open, cb2_i => '1', cb2_t => cb2_t,
         irq => irq,
         sr_o => via_sr, sr_load_i => sr_load, sr_load_data_i => sr_data, sr_done_i => sr_done);

   pb_eff <= (pb_o and pb_t) or (not pb_t);
   pb_i   <= "1111" & int_n & "111";
   sr_acc <= '1' when (wen = '1' or ren = '1') and addr = x"A" and e_falling = '1' else '0';

   i_adb : entity work.mac_adb
      generic map (G_POLL_PERIOD => 5675)   -- autopoll every 200 us here
      port map (
         clk_i => clk, rst_i => rst,
         state_i => pb_eff(5 downto 4),
         sr_wr_i => sr_acc and wen, sr_wdata_i => din,
         via_shift_out_i => cb2_t,
         sr_i => via_sr, sr_load_o => sr_load, sr_data_o => sr_data, sr_done_o => sr_done,
         int_n_o => int_n,
         kbd_valid_i => kbd_valid, kbd_up_i => kbd_up, kbd_code_i => kbd_code, kbd_pop_o => kbd_pop,
         mouse_dx_i => mouse_dx, mouse_dy_i => mouse_dy, mouse_btn_i => mouse_btn, mouse_take_o => mouse_take);

   -- the keyboard FIFO and the mouse counters as the real modules behave
   process (clk)
   begin
      if rising_edge(clk) then
         if kbd_load = '1' then kbd_valid <= '1'; kbd_up <= kbd_up_s; kbd_code <= kbd_code_s;
         elsif kbd_pop = '1' then kbd_valid <= '0'; end if;
         if mouse_load = '1' then mouse_dx <= mouse_dx_s; mouse_dy <= mouse_dy_s; mouse_btn <= mouse_btn_s;
         elsif mouse_take = '1' then mouse_dx <= (others => '0'); mouse_dy <= (others => '0'); end if;
      end if;
   end process;

   p_host : process
      variable errs : integer := 0;
      variable v    : std_logic_vector(7 downto 0);
      variable n    : integer;
      procedure wr(a : std_logic_vector(3 downto 0); d : std_logic_vector(7 downto 0)) is
      begin
         addr <= a; din <= d; wen <= '1'; ren <= '0';
         wait until e_falling = '1'; wait for 2*T;
         wen <= '0'; wait for 4*T;
      end;
      procedure rd(a : std_logic_vector(3 downto 0); d : out std_logic_vector(7 downto 0)) is
      begin
         addr <= a; ren <= '1'; wen <= '0';
         wait until e_falling = '1'; wait for 2*T;
         d := dout;
         ren <= '0'; wait for 4*T;
      end;
      procedure orb_bit(b : natural; val : std_logic) is    -- bset/bclr on ORB
         variable o : std_logic_vector(7 downto 0);
      begin
         rd(x"0", o); o(b) := val; wr(x"0", o);
      end;
      procedure acr_bit(b : natural; val : std_logic) is    -- bset/bclr on ACR
         variable o : std_logic_vector(7 downto 0);
      begin
         rd(x"B", o); o(b) := val; wr(x"B", o);
      end;
      procedure delay is begin wait for 135 us; end;        -- the ROM's $68 x tst.b (a1)
      -- wait for IFR bit 2 (SR), up to lim microseconds; -1 = never
      procedure wait_sr(lim : natural; got : out integer) is
         variable f : std_logic_vector(7 downto 0);
      begin
         for i in 0 to lim loop
            rd(x"D", f);
            if f(2) = '1' then got := i; return; end if;
            wait for 1 us;
         end loop;
         got := -1;
      end;
      procedure check(cond : boolean; what : string) is
      begin
         if cond then report "ok   " & what;
         else report "FAIL " & what severity error; errs := errs + 1; end if;
      end;
      variable f : std_logic_vector(7 downto 0);
   begin
      wait for 20*T; rst <= '0'; wait for 20*T;
      wr(x"2", x"F7");                    -- DDRB: PB3 input
      wr(x"0", x"FF");                    -- ORB: state IDLE
      wr(x"B", x"0C");                    -- ACR: shift in under external clock
      wr(x"E", x"84");                    -- IER: SR interrupt on
      wait for 10 us;
      check(int_n = '1', "vADBInt idle high");

      -- the ROM's init handshake ($40814CC8): state 00, then 10 (ODD), ACR out, SR <- 1, 11
      orb_bit(5, '0'); orb_bit(4, '0');   -- NEW
      delay; delay;
      rd(x"0", v);
      check(v(3) = '1', "handshake: vADBInt high before the first command");
      orb_bit(5, '1');                    -- ODD: QEMU adb_via_receive(ODD) -> data_ready
      acr_bit(4, '1');                    -- shift out
      rd(x"0", v);
      wr(x"A", x"01");                    -- SR <- 1
      orb_bit(4, '1');                    -- IDLE
      wait_sr(300, n);
      check(n >= 0, "handshake: SR flag seen (" & integer'image(n) & " us)");
      rd(x"A", v);                        -- tst.b SR
      orb_bit(4, '0');                    -- ODD
      delay;
      rd(x"0", v);
      check(v(3) = '1', "handshake: vADBInt high after the sync byte");

      -- a command the way the manager does it ($408148D8): NEW, SR <- Talk 3 reg 3, bset #4
      acr_bit(4, '0');                    -- ACR in while idle
      wr(x"0", x"FF");                    -- IDLE
      delay;
      acr_bit(4, '1');                    -- shift out
      wr(x"0", x"CF");                    -- NEW (from IDLE: a state change with the old SR = a stale command)
      wait_sr(50, n);
      check(n >= 0, "stale command in NEW: SR flag (QEMU does the same)");
      rd(x"A", v);
      wr(x"0", x"FF");                    -- IDLE: no flag
      rd(x"D", f);
      check(f(2) = '0', "send in IDLE: no flag");
      wr(x"A", x"5F");                    -- SR <- Talk register 3 of address 5 (nobody there)
      wr(x"0", x"CF");                    -- NEW: the command
      wait_sr(50, n);
      check(n >= 0, "command byte: SR flag");
      rd(x"A", v);
      rd(x"0", v);
      check(v(3) = '1', "command byte: vADBInt high");

      -- the reply: ACR in, state ODD/EVEN alternating, reading SR each time
      acr_bit(4, '0');
      rd(x"A", v);
      orb_bit(5, '1'); orb_bit(4, '0');   -- ODD
      wait_sr(50, n);
      check(n >= 0, "reply byte 1: SR flag");
      rd(x"A", v);
      check(v = x"FF", "reply byte 1: $FF (got " & to_hstring(v) & ")");
      rd(x"0", v);
      check(v(3) = '0', "reply byte 1: vADBInt low = bus timeout");
      orb_bit(4, '1'); orb_bit(5, '0');   -- EVEN (through IDLE for one write)
      wait_sr(50, n);
      check(n >= 0, "reply byte 2: SR flag");
      rd(x"A", v);
      check(v = x"FF", "reply byte 2: $FF (got " & to_hstring(v) & ")");
      rd(x"0", v);
      check(v(3) = '1', "reply byte 2: vADBInt high (no SRQ)");
      orb_bit(5, '1'); orb_bit(4, '0');   -- ODD
      wait_sr(50, n);
      check(n >= 0, "end of reply: SR flag");
      rd(x"A", v);
      check(v = x"FF", "end of reply: $FF (got " & to_hstring(v) & ")");
      rd(x"0", v);
      check(v(3) = '0', "end of reply: vADBInt low");

      -- IDLE: the autopoll answers (a Talk was seen)
      wr(x"0", x"FF");
      rd(x"A", v);
      wait_sr(1000, n);
      check(n >= 0, "autopoll in IDLE: SR flag within " & integer'image(n) & " us");
      rd(x"A", v);
      check(v = x"5F", "autopoll: the Talk command byte (got " & to_hstring(v) & ")");
      rd(x"0", v);
      check(v(3) = '0', "autopoll: vADBInt low");
      wr(x"0", x"DF");                    -- EVEN: read the reply
      wait_sr(50, n);
      check(n >= 0, "autopoll reply byte 1: SR flag");
      rd(x"A", v);
      check(v = x"FF", "autopoll reply byte 1: $FF (got " & to_hstring(v) & ")");
      wr(x"0", x"FF");                    -- IDLE: no flag until the next poll
      rd(x"A", v);
      wait for 20 us;
      rd(x"D", f);
      check(f(2) = '0', "IDLE: no flag right away");

      -- a transaction as the manager does it: Talk, then the reply bytes
      -- (a procedure in a process cannot see the signals' latest values in time: inline)
      -- keyboard Talk 3: handler 2 at address 2
      acr_bit(4, '1'); wr(x"0", x"FF"); rd(x"A", v); wr(x"A", x"2F"); wr(x"0", x"CF");   -- Talk 2,3 in NEW
      wait_sr(50, n); rd(x"A", v);
      acr_bit(4, '0'); rd(x"A", v); orb_bit(5, '1'); orb_bit(4, '0');                   -- ODD: byte 1
      wait_sr(50, n); rd(x"A", v); check(v = x"62", "keyboard Talk 3: $62 (address 2) (got " & to_hstring(v) & ")");
      rd(x"0", f); check(f(3) = '1', "keyboard Talk 3: no timeout");
      orb_bit(4, '1'); orb_bit(5, '0');                                                  -- EVEN: byte 2
      wait_sr(50, n); rd(x"A", v); check(v = x"02", "keyboard Talk 3: handler 2 (got " & to_hstring(v) & ")");
      orb_bit(5, '1'); orb_bit(4, '0');                                                  -- ODD: the end
      wait_sr(50, n); rd(x"A", v); check(v = x"00", "keyboard Talk 3: end marker 0 (no timeout) (got " & to_hstring(v) & ")");
      -- a key: Talk 0 of the keyboard delivers it
      kbd_up_s <= '0'; kbd_code_s <= "0000001"; kbd_load <= '1'; wait for 2*T; kbd_load <= '0';   -- S pressed
      acr_bit(4, '1'); wr(x"0", x"FF"); rd(x"A", v); wr(x"A", x"2C"); wr(x"0", x"CF");   -- Talk 2,0
      wait_sr(50, n); rd(x"A", v);
      acr_bit(4, '0'); rd(x"A", v); orb_bit(5, '1'); orb_bit(4, '0');
      wait_sr(50, n); rd(x"A", v); check(v = x"01", "key: S down = $01 (got " & to_hstring(v) & ")");
      check(kbd_valid = '0', "the event was popped");
      orb_bit(4, '1'); orb_bit(5, '0');
      wait_sr(50, n); rd(x"A", v); check(v = x"FF", "key: second byte $FF (got " & to_hstring(v) & ")");
      orb_bit(5, '1'); orb_bit(4, '0'); wait_sr(50, n); rd(x"A", v);
      -- the mouse: Talk 0 at address 3 with a movement
      mouse_dx_s <= to_signed(5, 8); mouse_dy_s <= to_signed(-3, 8); mouse_btn_s <= '1';
      mouse_load <= '1'; wait for 2*T; mouse_load <= '0';
      acr_bit(4, '1'); wr(x"0", x"FF"); rd(x"A", v); wr(x"A", x"3C"); wr(x"0", x"CF");   -- Talk 3,0
      wait_sr(50, n); rd(x"A", v);
      acr_bit(4, '0'); rd(x"A", v); orb_bit(5, '1'); orb_bit(4, '0');
      wait_sr(50, n); rd(x"A", v); check(v = x"7D", "mouse: button down, dy -3 = $7D (got " & to_hstring(v) & ")");
      check(mouse_dx = 0 and mouse_dy = 0, "the deltas were taken");
      orb_bit(4, '1'); orb_bit(5, '0');
      wait_sr(50, n); rd(x"A", v); check(v = x"85", "mouse: dx +5 = $85 (got " & to_hstring(v) & ")");
      orb_bit(5, '1'); orb_bit(4, '0'); wait_sr(50, n); rd(x"A", v);
      -- the mouse again with nothing new: a timeout
      acr_bit(4, '1'); wr(x"0", x"FF"); rd(x"A", v); wr(x"A", x"3C"); wr(x"0", x"CF");
      wait_sr(50, n); rd(x"A", v);
      acr_bit(4, '0'); rd(x"A", v); orb_bit(5, '1'); orb_bit(4, '0');
      wait_sr(50, n); rd(x"A", v); rd(x"0", f); check(f(3) = '0', "mouse quiet: bus timeout");
      orb_bit(4, '1'); orb_bit(5, '0'); wait_sr(50, n); rd(x"A", v);
      orb_bit(5, '1'); orb_bit(4, '0'); wait_sr(50, n); rd(x"A", v);
      -- a service request: the keyboard has a key while the mouse is polled
      kbd_up_s <= '1'; kbd_code_s <= "0000001"; kbd_load <= '1'; wait for 2*T; kbd_load <= '0';
      acr_bit(4, '1'); wr(x"0", x"FF"); rd(x"A", v); wr(x"A", x"3C"); wr(x"0", x"CF");
      wait_sr(50, n); rd(x"A", v);
      acr_bit(4, '0'); rd(x"A", v); orb_bit(5, '1'); orb_bit(4, '0'); wait_sr(50, n); rd(x"A", v);
      orb_bit(4, '1'); orb_bit(5, '0'); wait_sr(50, n); rd(x"A", v);
      rd(x"0", f); check(f(3) = '0', "SRQ: vADBInt low on the second byte");
      orb_bit(5, '1'); orb_bit(4, '0'); wait_sr(50, n); rd(x"A", v);
      -- Listen 3: the manager moves the keyboard to address 8 (handler $FE = change if free)
      acr_bit(4, '1'); wr(x"0", x"FF"); rd(x"A", v); wr(x"A", x"2B"); wr(x"0", x"CF");   -- Listen 2,3
      wait_sr(50, n); rd(x"A", v);
      wr(x"A", x"68"); orb_bit(4, '1');                                                  -- EVEN: address 8
      wait_sr(50, n); rd(x"A", v);
      wr(x"A", x"FE"); orb_bit(5, '1'); orb_bit(4, '0');                                 -- ODD: $FE
      wait_sr(50, n); rd(x"A", v);
      wr(x"0", x"FF");
      acr_bit(4, '1'); rd(x"A", v); wr(x"A", x"8F"); wr(x"0", x"CF");                    -- Talk 8,3
      wait_sr(50, n); rd(x"A", v);
      acr_bit(4, '0'); rd(x"A", v); orb_bit(5, '1'); orb_bit(4, '0');
      wait_sr(50, n); rd(x"A", v); check(v = x"68", "keyboard moved to address 8 (got " & to_hstring(v) & ")");
      orb_bit(4, '1'); orb_bit(5, '0'); wait_sr(50, n); rd(x"A", v);
      orb_bit(5, '1'); orb_bit(4, '0'); wait_sr(50, n); rd(x"A", v);
      if errs = 0 then report "PASS mac_adb"; else report "FAILED mac_adb" severity failure; end if;
      done <= true; wait;
   end process;
end;
