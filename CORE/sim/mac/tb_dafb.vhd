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
   signal format : std_logic_vector(5 downto 0);
   signal mon : std_logic_vector(2 downto 0) := "000";
   signal exp_depth : std_logic_vector(1 downto 0);
   signal exp_size : std_logic_vector(21 downto 0);
   signal exp_pitch : std_logic_vector(13 downto 0);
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
                mon_i => mon, exp_size_o => exp_size, exp_pitch_o => exp_pitch, exp_depth_o => exp_depth, ena_o => ena, hsize_o => hsize, vsize_o => vsize, format_o => format, base_o => base,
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
      -- the mode, as the ROM's driver programs it: VADDR1 = base >> 9, VADDR2 = (base >> 5) & $F,
      -- CTRL1 = row bytes / 4, the depth from the RAMDAC command byte ($200 = 0, then $222)
      check(ena = '0', "no picture before a mode");
      wl(16#00#, x"00000008"); wl(16#04#, x"00000000");         -- base $1000
      wl(16#0C#, x"00000702");
      wl(16#08#, x"00000100");                                  -- 1024 bytes per row
      -- the RAMDAC probe: index 0 = 6 reads back 6, index 1 reads 0
      wl(16#200#, x"00000000"); wl(16#220#, x"00000006");
      wl(16#200#, x"00000001"); wl(16#220#, x"00000000"); rw(16#222#, v); check(v(7 downto 0) = x"00", "RAMDAC index 1 reads 0");
      wl(16#200#, x"00000000"); rw(16#222#, v); check(v(7 downto 0) = x"06", "RAMDAC index 0 reads back 6 (the 16-bit set)");
      wl(16#220#, x"00000098");                                 -- 8 bit
      wait for 2*T;
      check(ena = '1' and unsigned(hsize) = 640 and unsigned(vsize) = 480, "640x480 8 bit: picture on");
      check(unsigned(stride) = 16#400# and base = x"00401000" and format = "000011", "stride $400, base VRAM + $1000, 8 bpp palette");
      check(exp_depth = "00", "8 bit: no expander");
      wl(16#220#, x"00000080"); wait for 2*T;                   -- 1 bit
      check(base = x"00600000" and exp_depth = "01" and unsigned(exp_size) = 480 * 1024, "640x480 1 bit: the shadow screen as the picture, the expander on");
      check(unsigned(stride) = 1024 and unsigned(exp_pitch) = 1024, "1 bit: the scaler reads the shadow at its pitch, 1024");
      wl(16#220#, x"00000090"); wait for 2*T;
      check(exp_depth = "11", "4 bit: the expander at 4");
      wl(16#08#, x"00000200"); wl(16#220#, x"0000009E"); wait for 2*T;   -- 16 bit: 2048 bytes per row
      check(unsigned(stride) = 16#800# and base = x"00401000" and format = "101100" and exp_depth = "00", "640x480 16 bit: 1:5:5:5 big-endian, stride $800");
      wl(16#08#, x"00000400"); wl(16#220#, x"0000009C"); wait for 2*T;   -- 32 bit
      check(unsigned(stride) = 16#1000# and format = "100110", "640x480 32 bit: xRGB big-endian, stride $1000");
      -- the 16-inch monitor: 832x624, its base $E00 (2 MB), the sense ext 3
      mon <= "001"; wait for 2*T;
      wl(16#1C#, x"00000000"); rw(16#1E#, v);                     -- (2026-12-27) the ROM senses the monitor first
      wl(16#00#, x"00000007"); wl(16#04#, x"00000000"); wl(16#08#, x"000000D0"); wl(16#220#, x"000000B8"); wait for 2*T;
      check(unsigned(hsize) = 832 and unsigned(vsize) = 624 and unsigned(stride) = 16#340# and base = x"00400E00" and format = "000011", "16-inch 832x624 8 bit, base VRAM + $E00");
      wl(16#1C#, x"00000003"); rw(16#1E#, v); check(v(2 downto 0) = "101", "16-inch sense: 3 driven -> 5");
      wl(16#1C#, x"00000005"); rw(16#1E#, v); check(v(2 downto 0) = "000", "16-inch sense: 5 driven -> 0");
      wl(16#1C#, x"00000006"); rw(16#1E#, v); check(v(2 downto 0) = "101", "16-inch sense: 6 driven -> 5");
      mon <= "011"; wait for 2*T;
      wl(16#1C#, x"00000007"); rw(16#1E#, v); check(v(2 downto 0) = "111", "21-inch sense: released -> code 0 (all low)");
      check(unsigned(hsize) = 832, "the size stays until the ROM sets a mode");
      wl(16#08#, x"00000120"); wait for 2*T;
      check(unsigned(hsize) = 1152 and unsigned(vsize) = 870, "21-inch 1152x870 once the ROM set a mode");
      wl(16#08#, x"00000090"); wl(16#220#, x"000000C0"); wait for 2*T;                -- 1 bit: the rows packed at 576 bytes
      check(unsigned(exp_size) = 870 * 576 and unsigned(exp_pitch) = 2048 and unsigned(stride) = 2048, "1152x870 1 bit: stride 576 packed, the shadow at 2048");
      wl(16#08#, x"00000120"); wl(16#220#, x"000000D8"); wait for 2*T;                -- 8 bit again
      check(unsigned(stride) = 1152, "1152x870 8 bit: the scaler at the packed stride");
      mon <= "000"; wait for 2*T;
      wl(16#1C#, x"00000000"); rw(16#1E#, v);                     -- (2026-12-27) the ROM senses the VGA monitor
      -- the VGA monitor's second timing, 800x600 (2026-11-15): the ROM programs 832-byte rows
      -- ($D0 longwords; $1A0 at 16 bit, $340 at 32 bit), 640x480 has $100/$200/$400
      wl(16#08#, x"000000D0"); wl(16#220#, x"00000098"); wait for 2*T;
      check(unsigned(hsize) = 800 and unsigned(vsize) = 600 and unsigned(stride) = 16#340#, "VGA 800x600 8 bit: told from the 832-byte rows");
      wl(16#08#, x"000001A0"); wl(16#220#, x"0000009E"); wait for 2*T;
      check(unsigned(hsize) = 800 and unsigned(vsize) = 600, "VGA 800x600 16 bit ($1A0)");
      wl(16#08#, x"00000340"); wl(16#220#, x"0000009C"); wait for 2*T;
      check(unsigned(hsize) = 800 and unsigned(vsize) = 600, "VGA 800x600 32 bit ($340)");
      wl(16#08#, x"00000100"); wl(16#220#, x"00000098"); wait for 2*T;
      check(unsigned(hsize) = 640 and unsigned(vsize) = 480, "VGA back to 640x480 ($100)");
      -- (2026-12-27) the menu moves to 1024x768 while the ROM's driver still runs its VGA mode: the
      -- geometry stays the SENSED type's until the ROM senses again (the restart)
      mon <= "010"; wait for 2*T;
      wl(16#08#, x"000001A0"); wl(16#220#, x"0000009E"); wait for 2*T;
      check(unsigned(hsize) = 800 and unsigned(vsize) = 600, "menu at 1024x768 after the sense: the VGA 800x600 mode keeps its geometry");
      wl(16#1C#, x"00000000"); rw(16#1E#, v); check(v(2 downto 0) = "111", "19-inch sense after the menu change: lines low -> 7");
      wl(16#08#, x"00000200"); wl(16#220#, x"0000009E"); wait for 2*T;
      check(unsigned(hsize) = 1024 and unsigned(vsize) = 768, "after the new sense: 1024x768");
      mon <= "000"; wait for 2*T;
      wl(16#1C#, x"00000000"); rw(16#1E#, v);
      wl(16#08#, x"00000200"); wl(16#220#, x"0000009E"); wait for 2*T;
      check(unsigned(hsize) = 640 and unsigned(vsize) = 480, "VGA 640x480 16 bit ($200)");
      wl(16#08#, x"00000100"); wl(16#220#, x"00000098"); wl(16#00#, x"00000008"); wait for 2*T;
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
      -- $400 SCAN: the doubled scan-out (2026-12-08) at 640x480 8 bit, base $1000, stride $400
      rw(16#400#, v); check(v = x"4D00", "SCAN reads $4D00: the register exists, off");
      wb(16#401#, x"01"); wait for 2*T;
      check(unsigned(hsize) = 320 and unsigned(vsize) = 240 and unsigned(stride) = 16#400# and base = x"00401000",
            "SCAN 1: 320x240 handed to the scaler, the stride and the base the mode's");
      rw(16#400#, v); check(v = x"4D01", "SCAN reads back 1");
      wb(16#401#, x"03"); wait for 2*T;
      check(unsigned(hsize) = 320 and unsigned(stride) = 16#200#, "SCAN 3: packed rows, the stride halved");
      wl(16#200#, x"00000000"); wl(16#220#, x"00000080"); wait for 2*T;   -- 1 bit (RAMDAC index 0 again: the LUT test left it at 1): ignored
      check(unsigned(hsize) = 640 and unsigned(vsize) = 480 and unsigned(stride) = 1024, "SCAN ignored at 1 bit");
      wl(16#220#, x"00000098"); wait for 2*T;
      check(unsigned(hsize) = 320 and unsigned(stride) = 16#200#, "and back at 8 bit");
      wb(16#401#, x"00"); wait for 2*T;
      check(unsigned(hsize) = 640 and unsigned(vsize) = 480 and unsigned(stride) = 16#400#, "SCAN 0: the mode again");
      rst <= '1'; wait for 2*T; rst <= '0'; wait for 2*T;
      wb(16#401#, x"01"); rst <= '1'; wait for 2*T; rst <= '0'; wait for 2*T;
      rw(16#400#, v); check(v = x"4D00", "a reset clears SCAN");
      if errs = 0 then report "PASS mac_dafb"; else report "FAILED mac_dafb" severity failure; end if;
      done <= true; wait;
   end process;
end;
