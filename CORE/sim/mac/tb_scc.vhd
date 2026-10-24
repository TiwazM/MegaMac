-- MegaMac: the Z8530 model - the LocalTalk driver's init and transmit sequences ('ltlk' 0
-- of System 7.5.3, read with capstone), the interrupt machinery, the resets
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_scc is end;
architecture sim of tb_scc is
   constant T   : time := 35.24 ns;
   constant TXC : natural := 40;                                 -- a short byte time for the bench
   signal clk  : std_logic := '0';
   signal rst  : std_logic := '1';
   signal stb, rw, irq : std_logic := '0';
   signal addr : std_logic_vector(2 downto 1) := "00";
   signal wd, rd : std_logic_vector(7 downto 0) := x"00";
   signal done : boolean := false;
   constant B_CTL : std_logic_vector(2 downto 1) := "00";
   constant A_CTL : std_logic_vector(2 downto 1) := "01";
   constant B_DAT : std_logic_vector(2 downto 1) := "10";
   constant A_DAT : std_logic_vector(2 downto 1) := "11";
begin
   clk <= not clk after T/2 when not done;
   uut : entity work.mac_scc
      generic map (G_TX_CLOCKS => TXC)
      port map (clk_i => clk, rst_i => rst, stb_i => stb, addr_i => addr, rw_i => rw,
                wdata_i => wd, rdata_o => rd, irq_o => irq);
   process
      variable errs : integer := 0;
      variable v : std_logic_vector(7 downto 0);
      procedure wr(a : std_logic_vector(2 downto 1); d : std_logic_vector(7 downto 0)) is
      begin
         addr <= a; wd <= d; rw <= '0'; stb <= '1'; wait for T; stb <= '0'; wait for 2*T;
      end;
      procedure rdr(a : std_logic_vector(2 downto 1); d : out std_logic_vector(7 downto 0)) is
      begin
         addr <= a; rw <= '1'; stb <= '1'; wait for T/4; d := rd; wait for 3*T/4; stb <= '0'; wait for 2*T;
      end;
      -- WRn <- d / RRn -> d through the control port of a channel
      procedure wreg(a : std_logic_vector(2 downto 1); n : natural; d : std_logic_vector(7 downto 0)) is
      begin
         if n >= 8 then wr(a, std_logic_vector(to_unsigned(n - 8, 8) or x"08")); else wr(a, std_logic_vector(to_unsigned(n, 8))); end if;
         wr(a, d);
      end;
      procedure rreg(a : std_logic_vector(2 downto 1); n : natural; d : out std_logic_vector(7 downto 0)) is
      begin
         if n >= 8 then wr(a, std_logic_vector(to_unsigned(n - 8, 8) or x"08")); else wr(a, std_logic_vector(to_unsigned(n, 8))); end if;
         rdr(a, d);
      end;
      procedure check(cond : boolean; what : string) is
      begin
         if cond then report "ok   " & what;
         else report "FAIL " & what severity error; errs := errs + 1; end if;
      end;
   begin
      wait for 3*T; rst <= '0'; wait for 2*T;

      ---------------------------------------------------------------- after reset
      rdr(B_CTL, v); check(v = x"7C", "RR0 B after reset: TBE, DCD, SYNC/HUNT, CTS, EOM (" & integer'image(to_integer(unsigned(v))) & ")");
      rreg(B_CTL, 1, v); check(v(0) = '1', "RR1 B: all sent");
      check(irq = '0', "no interrupt");

      ---------------------------------------------------------------- the LocalTalk driver's init on channel B (the trace of 2026-10-24)
      wr(B_CTL, x"0F"); wr(B_CTL, x"88");                       -- WR15 <- $88
      wr(B_CTL, x"0F"); wr(B_CTL, x"08");                       -- WR15 <- $08
      wr(B_CTL, x"01"); rdr(B_CTL, v); check(v(0) = '1' and v(5) = '0', "RR1: all sent, no CRC error");
      wr(B_CTL, x"03"); wr(B_CTL, x"DD");                       -- WR3 <- $DD: Rx 8 bits, hunt, Rx enable
      for i in 1 to 3 loop rdr(B_DAT, v); wr(B_CTL, x"30"); end loop;   -- drain, error reset
      wr(B_CTL, x"30"); wr(B_CTL, x"20");
      rdr(B_CTL, v); check(v(4) = '1', "RR0 bit 4 SYNC/HUNT = 1: the line is idle (the driver's gate)");
      check(v(0) = '0' and v(2) = '1' and v(5) = '1', "RR0: nothing received, TBE, CTS");
      rreg(B_CTL, 15, v); check(v = x"08", "RR15 reads WR15");
      wr(B_CTL, x"0A"); rdr(B_CTL, v); check(v(7) = '0', "RR10: no clock missing");

      ---------------------------------------------------------------- a frame out on B: TBE, all sent, the EOM latch
      wr(B_CTL, x"05"); wr(B_CTL, x"62");                       -- WR5: Tx 8 bits, RTS
      wr(B_CTL, x"05"); wr(B_CTL, x"6A");                       -- WR5: + Tx enable
      wr(B_DAT, x"FF");                                          -- the first byte
      wr(B_CTL, x"C0");                                          -- reset Tx underrun/EOM latch
      rdr(B_CTL, v); check(v(2) = '1' and v(6) = '0', "after the first byte: TBE, EOM latch reset");
      rreg(B_CTL, 1, v); check(v(0) = '0', "RR1: not all sent while the byte goes out");
      wr(B_DAT, x"81"); wr(B_DAT, x"01");
      wait for (TXC + 4) * T;
      rdr(B_CTL, v); check(v(6) = '1', "EOM: the transmitter ran dry after the last byte");
      rreg(B_CTL, 1, v); check(v(0) = '1', "RR1: all sent");
      check(irq = '0', "no interrupt: none enabled");

      ---------------------------------------------------------------- the interrupts: Tx on B, the vector, RR3, the reset commands
      wreg(A_CTL, 2, x"80");                                     -- the vector through channel A (bits 6..1 clear: the status replaces them)
      wreg(A_CTL, 9, x"08");                                     -- MIE
      wreg(B_CTL, 1, x"02");                                     -- Tx int enable on B
      rreg(B_CTL, 2, v); check(v = x"86", "RR2 B: nothing pending = $86 (V3..V1 = 011)");
      wr(B_DAT, x"55");
      check(irq = '0', "no interrupt yet: the byte is going out");
      wait for (TXC + 4) * T;
      check(irq = '1', "Tx interrupt when the byte is out");
      rreg(A_CTL, 3, v); check(v = x"02", "RR3 A: Tx B pending");
      rreg(B_CTL, 2, v); check(v = x"80", "RR2 B: Tx B = 000");
      rreg(A_CTL, 2, v); check(v = x"80", "RR2 A: the plain vector");
      wr(B_CTL, x"28");                                          -- reset Tx interrupt pending
      check(irq = '0', "Reset Tx Int Pending lowers the interrupt");
      wr(B_DAT, x"AA"); wait for (TXC + 4) * T; check(irq = '1', "Tx interrupt again");
      wr(B_DAT, x"AB"); check(irq = '0', "a data write clears the pending Tx interrupt");
      wait for (TXC + 4) * T; wr(B_CTL, x"28");
      -- external/status: the EOM latch, WR15 bit 6 + WR1 bit 0
      wreg(B_CTL, 1, x"01"); wreg(B_CTL, 15, x"40");
      wr(B_DAT, x"01"); wr(B_CTL, x"C0");
      wait for (TXC + 4) * T;
      check(irq = '1', "ext/status interrupt on EOM");
      rreg(A_CTL, 3, v); check(v = x"01", "RR3 A: ext B pending");
      rreg(B_CTL, 2, v); check(v = x"82", "RR2 B: ext B = 001");
      wr(B_CTL, x"10"); check(irq = '0', "Reset Ext/Status lowers it");
      -- status high, channel A Tx
      wreg(A_CTL, 9, x"18");                                     -- MIE + status high
      wreg(A_CTL, 1, x"02");
      wr(A_DAT, x"33"); wait for (TXC + 4) * T;
      check(irq = '1', "Tx A interrupt");
      rreg(A_CTL, 3, v); check(v = x"10", "RR3 A: Tx A pending");
      rreg(B_CTL, 2, v); check(v = x"90", "RR2 B status high: Tx A = 100 reversed into V6..V4");
      wreg(A_CTL, 9, x"08"); rreg(B_CTL, 2, v); check(v = x"88", "RR2 B status low: Tx A = 100 in V3..V1");
      wr(A_CTL, x"28"); check(irq = '0', "Tx A reset");
      -- MIE off masks everything
      wreg(B_CTL, 1, x"02"); wr(B_DAT, x"01"); wait for (TXC + 4) * T; check(irq = '1', "Tx B pending");
      wreg(A_CTL, 9, x"00"); check(irq = '0', "MIE off: no interrupt line");
      rreg(A_CTL, 3, v); check(v = x"02", "RR3 still shows it");

      ---------------------------------------------------------------- hardware reset through WR9
      wreg(A_CTL, 9, x"C0");
      check(irq = '0', "hardware reset: no interrupt");
      rreg(A_CTL, 3, v); check(v = x"00", "hardware reset: nothing pending");
      rreg(B_CTL, 15, v); check(v = x"00", "hardware reset: WR15 cleared");
      rdr(B_CTL, v); check(v = x"7C", "hardware reset: RR0 as after reset");

      if errs = 0 then report "PASS mac_scc"; else report "FAILED mac_scc" severity failure; end if;
      done <= true; wait;
   end process;
end;
