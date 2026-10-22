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
         int_n_o => int_n);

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
      wr(x"A", x"3F");                    -- SR <- Talk register 3 of address 3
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
      check(v = x"FF", "reply byte 1: $FF");
      rd(x"0", v);
      check(v(3) = '0', "reply byte 1: vADBInt low = bus timeout");
      orb_bit(4, '1'); orb_bit(5, '0');   -- EVEN (through IDLE for one write)
      wait_sr(50, n);
      check(n >= 0, "reply byte 2: SR flag");
      rd(x"A", v);
      check(v = x"FF", "reply byte 2: $FF");
      rd(x"0", v);
      check(v(3) = '1', "reply byte 2: vADBInt high (no SRQ)");
      orb_bit(5, '1'); orb_bit(4, '0');   -- ODD
      wait_sr(50, n);
      check(n >= 0, "end of reply: SR flag");
      rd(x"A", v);
      check(v = x"FF", "end of reply: $FF");
      rd(x"0", v);
      check(v(3) = '0', "end of reply: vADBInt low");

      -- IDLE: the autopoll answers (a Talk was seen)
      wr(x"0", x"FF");
      rd(x"A", v);
      wait_sr(1000, n);
      check(n >= 0, "autopoll in IDLE: SR flag within " & integer'image(n) & " us");
      rd(x"A", v);
      check(v = x"3F", "autopoll: the Talk command byte");
      rd(x"0", v);
      check(v(3) = '0', "autopoll: vADBInt low");
      wr(x"0", x"DF");                    -- EVEN: read the reply
      wait_sr(50, n);
      check(n >= 0, "autopoll reply byte 1: SR flag");
      rd(x"A", v);
      check(v = x"FF", "autopoll reply byte 1: $FF");
      wr(x"0", x"FF");                    -- IDLE: no flag until the next poll
      rd(x"A", v);
      wait for 20 us;
      rd(x"D", f);
      check(f(2) = '0', "IDLE: no flag right away");

      if errs = 0 then report "PASS mac_adb"; else report "FAILED mac_adb" severity failure; end if;
      done <= true; wait;
   end process;
end;
