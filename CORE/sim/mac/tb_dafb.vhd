-- MegaMac: the DAFB register model - sense lines, the mode, the palette, the VBL
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_dafb is end;
architecture sim of tb_dafb is
   constant T : time := 35.24 ns;
   signal clk  : std_logic := '0';
   signal rst  : std_logic := '1';
   signal done : boolean := false;
   signal aen, rd, wr : std_logic := '0';
   signal uds_n, lds_n : std_logic := '1';
   signal rs   : std_logic_vector(11 downto 1) := (others => '0');
   signal din, dout : std_logic_vector(15 downto 0) := x"0000";
   signal ready, irq, ena, pal_wr : std_logic;
   signal hsize, vsize : std_logic_vector(11 downto 0);
   signal format : std_logic_vector(4 downto 0);
   signal base : std_logic_vector(31 downto 0);
   signal stride : std_logic_vector(13 downto 0);
   signal pal_a : std_logic_vector(7 downto 0);
   signal pal_dw : std_logic_vector(23 downto 0);
   signal last_pal_a : std_logic_vector(7 downto 0) := x"FF";
   signal last_pal_dw : std_logic_vector(23 downto 0) := (others => '0');
   signal pal_count : natural := 0;
begin
   clk <= not clk after T/2 when not done;
   uut : entity work.mac_dafb
      generic map (G_VBL_PERIOD => 2000, G_WR_GATE => false)
      port map (clk_i => clk, rst_i => rst, aen_i => aen, rd_i => rd, wr_i => wr, uds_n_i => uds_n, lds_n_i => lds_n,
                rs_i => rs, din_i => din, dout_o => dout, ready_o => ready, irq_o => irq,
                ena_o => ena, hsize_o => hsize, vsize_o => vsize, format_o => format, base_o => base,
                stride_o => stride, pal_a_o => pal_a, pal_dw_o => pal_dw, pal_wr_o => pal_wr);
   process (clk)
   begin
      if rising_edge(clk) then
         if pal_wr = '1' then last_pal_a <= pal_a; last_pal_dw <= pal_dw; pal_count <= pal_count + 1; end if;
      end if;
   end process;
   process
      variable errs : integer := 0;
      variable v : std_logic_vector(15 downto 0);
      -- a 16-bit access like mac_bus: aen until ready
      procedure acc(a : natural; isrd : boolean; d : std_logic_vector(15 downto 0); u, l : std_logic; res : out std_logic_vector(15 downto 0)) is
      begin
         rs <= std_logic_vector(to_unsigned(a, 12)(11 downto 1)); din <= d;
         uds_n <= u; lds_n <= l;
         if isrd then rd <= '1'; wr <= '0'; else rd <= '0'; wr <= '1'; end if;
         aen <= '1';
         wait until rising_edge(clk) and ready = '1';
         res := dout;
         wait for T/4;
         aen <= '0'; rd <= '0'; wr <= '0';
         wait for 2*T;
      end;
      procedure wl(a : natural; d : std_logic_vector(31 downto 0)) is   -- a long write: two words
         variable r : std_logic_vector(15 downto 0);
      begin
         acc(a, false, d(31 downto 16), '0', '0', r);
         acc(a + 2, false, d(15 downto 0), '0', '0', r);
      end;
      procedure wb(a : natural; d : std_logic_vector(7 downto 0)) is     -- a byte write (odd address: low byte)
         variable r : std_logic_vector(15 downto 0);
      begin
         if a mod 2 = 1 then acc(a - 1, false, x"00" & d, '1', '0', r);
         else acc(a, false, d & x"00", '0', '1', r); end if;
      end;
      procedure rw(a : natural; d : out std_logic_vector(15 downto 0)) is
      begin
         acc(a, true, x"0000", '0', '0', d);
      end;
      procedure check(cond : boolean; what : string) is
      begin
         if cond then report "ok   " & what;
         else report "FAIL " & what severity error; errs := errs + 1; end if;
      end;
   begin
      wait for 3*T; rst <= '0'; wait for 3*T;
      -- a stored register: the timing register $126 (word)
      wl(16#124#, x"0000012A"); rw(16#126#, v); check(v = x"012A", "timing register reads back");
      -- the sense lines of a VGA monitor (QEMU: sense 7, ext 5): drive 0 -> read 7
      wl(16#1C#, x"00000000"); rw(16#1E#, v); check(v(2 downto 0) = "111", "sense: all lines low -> 7");
      wl(16#1C#, x"00000006"); rw(16#1E#, v); check(v(2 downto 0) = "000", "sense: 6 driven -> 0 (pins 10-7 not pulled)");
      wl(16#1C#, x"00000001"); rw(16#1E#, v); check(v(2 downto 0) = "110", "sense: 1 driven -> 6");
      wl(16#1C#, x"00000003"); rw(16#1E#, v); check(v(2 downto 0) = "110", "sense: 3 driven -> 6");
      -- the mode: CTRL1 $100 + CTRL2 $702 = 640x480 at 8 bit
      check(ena = '0', "no picture before a mode");
      wl(16#0C#, x"00000702");
      wl(16#08#, x"00000100");
      check(ena = '1' and unsigned(hsize) = 640 and unsigned(vsize) = 480, "640x480 8 bit: picture on");
      check(unsigned(stride) = 16#400# and base = x"00401000", "stride $400, base VRAM + $1000");
      wl(16#08#, x"000000D0"); wl(16#0C#, x"00000700");
      check(ena = '1' and unsigned(hsize) = 800 and unsigned(stride) = 16#340# and base = x"00400E00", "800x600 8 bit");
      wl(16#0C#, x"0000071E"); wl(16#08#, x"00000100");
      check(ena = '1' and unsigned(hsize) = 640 and base = x"00600000", "640x480 1 bit: the shadow screen as the picture");
      -- the palette: entry 1 = 12 34 56 through $200 / $213
      acc(16#200#, false, x"0001", '0', '0', v);              -- the ROM: a word at $200
      wb(16#213#, x"12"); wb(16#213#, x"34");
      check(pal_count = 0, "no palette write before the triplet is complete");
      wb(16#213#, x"56");
      wait for 2*T;
      check(pal_count = 1 and last_pal_a = x"01" and last_pal_dw = x"123456", "palette entry 1 = 123456");
      wb(16#213#, x"AA"); wb(16#213#, x"BB"); wb(16#213#, x"CC");
      wait for 2*T;
      check(pal_count = 2 and last_pal_a = x"02" and last_pal_dw = x"AABBCC", "the index advanced: entry 2");
      wb(16#203#, x"01"); rw(16#212#, v); check(v(7 downto 0) = x"12", "LUT read back: entry 1 red");
      rw(16#212#, v); check(v(7 downto 0) = x"34", "and green");
      -- the VBL: no interrupt without the mask; the ROM reads the status as a word at $108
      wait for 2500*T;
      rw(16#108#, v); check(v(2) = '1', "VBL status bit set (word at $108)");
      rw(16#10A#, v); check(v(2) = '1', "and the same at $10A");
      check(irq = '0', "no interrupt while masked");
      wl(16#104#, x"00000004");
      check(irq = '1', "interrupt with the mask");
      wl(16#10C#, x"00000000");
      rw(16#10A#, v); check(v(2) = '0' and irq = '0', "cleared by any write to $10C (the ROM writes 0)");
      -- $303: the ROM's CLUT test, ignored
      wb(16#303#, x"55"); rw(16#302#, v); check(v = x"0000", "$300.. reads 0");
      if errs = 0 then report "PASS mac_dafb"; else report "FAILED mac_dafb" severity failure; end if;
      done <= true; wait;
   end process;
end;
