-- MegaMac 2026-11-14 (blit-rop): rtg_blitter.vhd's raster operations (register ROP $26: OR,
-- XOR, BIC with the old byte, the plane mask on top) and the CMD register's hold (m_hold_i)
-- against a byte model. The HyperRAM is an Avalon burst slave of 64K words with a
-- waitrequest that comes and goes; every command is followed by a compare of the whole
-- memory with the model. Run: CORE/sim/mac/run.sh (nvc).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_blitter is
end entity tb_blitter;

architecture sim of tb_blitter is
   constant C_WORDS : natural := 65536;                     -- 128 KB of board memory
   type t_mem is array (0 to C_WORDS - 1) of std_logic_vector(15 downto 0);
   -- a pseudo-random memory image, the slave's initial contents and the model's
   function lcg_mem return t_mem is
      variable m    : t_mem;
      variable seed : unsigned(31 downto 0) := x"12345678";
   begin
      for i in 0 to C_WORDS - 1 loop
         seed := resize(seed * 1103515245 + 12345, 32);
         m(i) := std_logic_vector(seed(30 downto 15));
      end loop;
      return m;
   end function;
   signal mem   : t_mem := lcg_mem;                         -- the slave's memory

   signal m_clk, h_clk : std_logic := '0';
   signal h_rst        : std_logic := '1';
   signal m_sel, m_wr  : std_logic := '0';
   signal m_rs         : std_logic_vector(7 downto 1) := (others => '0');
   signal m_din, m_dout : std_logic_vector(15 downto 0) := (others => '0');
   signal m_busy, m_hold : std_logic := '0';
   signal h_quiet      : std_logic := '1';
   signal avm_write, avm_read, avm_rdv, avm_wait : std_logic := '0';
   signal avm_addr     : std_logic_vector(31 downto 0);
   signal avm_wdata, avm_rdata : std_logic_vector(15 downto 0) := (others => '0');
   signal avm_be       : std_logic_vector(1 downto 0);
   signal avm_burst    : std_logic_vector(7 downto 0);

   signal errors       : natural := 0;
   signal done         : boolean := false;

   -- byte access to a memory image: byte A = word A/2, even byte in bits 7:0
   function getb(m : t_mem; a : natural) return std_logic_vector is
   begin
      if a mod 2 = 0 then return m(a / 2)(7 downto 0); else return m(a / 2)(15 downto 8); end if;
   end function;
   procedure setb(variable m : inout t_mem; a : natural; v : std_logic_vector(7 downto 0)) is
   begin
      if a mod 2 = 0 then m(a / 2)(7 downto 0) := v; else m(a / 2)(15 downto 8) := v; end if;
   end procedure;
   function patb(p : std_logic_vector(31 downto 0); k : natural) return std_logic_vector is
   begin
      case k is
         when 0 => return p(31 downto 24);
         when 1 => return p(23 downto 16);
         when 2 => return p(15 downto 8);
         when others => return p(7 downto 0);
      end case;
   end function;
   -- the model of one written byte: the new value through the ROP and the plane mask
   procedure model_put(variable m : inout t_mem; a : natural; nv : std_logic_vector(7 downto 0);
                       rop : natural; mask : std_logic_vector(7 downto 0)) is
      variable o, v : std_logic_vector(7 downto 0);
   begin
      o := getb(m, a);
      case rop is
         when 1 => v := o or nv;
         when 2 => v := o xor nv;
         when 3 => v := o and not nv;
         when others => v := nv;
      end case;
      setb(m, a, (o and not mask) or (v and mask));
   end procedure;
begin

   m_clk <= not m_clk after 17.62 ns;    -- 28.375 MHz
   h_clk <= not h_clk after 5 ns;        -- 100 MHz
   h_rst <= '0' after 100 ns;

   i_dut : entity work.rtg_blitter
      generic map (G_BASE_WORD => 0)
      port map (
         m_clk_i => m_clk, m_sel_i => m_sel, m_wr_i => m_wr, m_rs_i => m_rs, m_data_i => m_din,
         m_data_o => m_dout, m_busy_o => m_busy, m_hold_i => m_hold,
         h_clk_i => h_clk, h_rst_i => h_rst, h_quiet_i => h_quiet, h_flush_o => open, h_busy_o => open,
         avm_write_o => avm_write, avm_read_o => avm_read, avm_address_o => avm_addr,
         avm_writedata_o => avm_wdata, avm_byteenable_o => avm_be, avm_burstcount_o => avm_burst,
         avm_readdata_i => avm_rdata, avm_readdatavalid_i => avm_rdv, avm_waitrequest_i => avm_wait);

   -- the Avalon slave: bursts of words, a read answered one word a clock after a few clocks
   p_slave : process (h_clk)
      variable wleft, rleft : natural := 0;
      variable waddr, raddr : natural := 0;
      variable rlat  : natural := 0;
      variable wcnt  : natural := 0;
   begin
      if rising_edge(h_clk) then
         wcnt := wcnt + 1;
         avm_wait <= '1' when (wcnt mod 7 = 3 or wcnt mod 11 = 5) else '0';
         avm_rdv <= '0';
         if avm_write = '1' and avm_wait = '0' then
            if wleft = 0 then
               waddr := to_integer(unsigned(avm_addr));
               wleft := to_integer(unsigned(avm_burst));
            end if;
            if avm_be(0) = '1' then mem(waddr)(7 downto 0) <= avm_wdata(7 downto 0); end if;
            if avm_be(1) = '1' then mem(waddr)(15 downto 8) <= avm_wdata(15 downto 8); end if;
            waddr := waddr + 1;
            wleft := wleft - 1;
         end if;
         if avm_read = '1' and avm_wait = '0' and rleft = 0 then
            raddr := to_integer(unsigned(avm_addr));
            rleft := to_integer(unsigned(avm_burst));
            rlat  := 3;
         end if;
         if rleft > 0 then
            if rlat > 0 then
               rlat := rlat - 1;
            else
               avm_rdata <= mem(raddr);
               avm_rdv   <= '1';
               raddr := raddr + 1;
               rleft := rleft - 1;
            end if;
         end if;
      end if;
   end process p_slave;

   p_main : process
      variable ref : t_mem := (others => (others => '0'));   -- the model's memory
      procedure reg(rs : natural; v : std_logic_vector(15 downto 0)) is
      begin
         wait until rising_edge(m_clk);
         m_sel <= '1'; m_wr <= '1'; m_rs <= std_logic_vector(to_unsigned(rs, 7)); m_din <= v;
         wait until rising_edge(m_clk);
         m_sel <= '0'; m_wr <= '0';
      end procedure;
      procedure reg(rs : natural; v : natural) is
      begin
         reg(rs, std_logic_vector(to_unsigned(v, 16)));
      end procedure;
      -- a register read: the value the clock after m_sel
      procedure rd(rs : natural; v : out std_logic_vector(15 downto 0)) is
      begin
         wait until rising_edge(m_clk);
         m_sel <= '1'; m_wr <= '0'; m_rs <= std_logic_vector(to_unsigned(rs, 7));
         wait until rising_edge(m_clk);
         m_sel <= '0';
         wait until rising_edge(m_clk);
         v := m_dout;
      end procedure;
      procedure waitdone is
         variable v : std_logic_vector(15 downto 0);
      begin
         loop
            rd(11, v);
            exit when v(0) = '0';
         end loop;
         for i in 1 to 40 loop wait until rising_edge(h_clk); end loop;   -- the slave's last beats
      end procedure;
      procedure compare(what : string) is
         variable n : natural := 0;
      begin
         for i in 0 to C_WORDS - 1 loop
            if mem(i) /= ref(i) then
               if n < 4 then
                  report what & ": word " & integer'image(i) & " = " & to_hstring(mem(i)) & ", the model says " & to_hstring(ref(i)) severity error;
               end if;
               n := n + 1;
            end if;
         end loop;
         if n = 0 then
            report "ok: " & what;
         else
            report "FAIL: " & what & ": " & integer'image(n) & " words differ" severity error;
            errors <= errors + 1;
         end if;
      end procedure;
      -- a fill through the engine and the model
      procedure fill(dst : natural; dstr : integer; w, h : natural; pat : std_logic_vector(31 downto 0);
                     bpp, rop : natural; mask : std_logic_vector(7 downto 0); what : string) is
         variable a : integer;
      begin
         for y in 0 to h - 1 loop
            a := dst + y * dstr;
            for k in 0 to w - 1 loop
               model_put(ref, a + k, patb(pat, k mod bpp), rop, mask);
            end loop;
         end loop;
         reg(2, dst / 65536); reg(3, dst mod 65536);
         reg(5, std_logic_vector(to_signed(dstr, 16)));
         reg(6, w); reg(7, h);
         reg(8, pat(31 downto 16)); reg(9, pat(15 downto 0));
         reg(10, bpp); reg(18, x"00" & mask); reg(19, rop);
         reg(11, 1);
         waitdone;
         compare(what);
      end procedure;
      -- a copy (the model reads the source line first, as the engine's line buffer does)
      procedure copy(src : natural; sstr : integer; dst : natural; dstr : integer; w, h : natural;
                     rop : natural; mask : std_logic_vector(7 downto 0); what : string) is
         type t_line is array (0 to 8191) of std_logic_vector(7 downto 0);
         variable l : t_line;
         variable sa, da : integer;
      begin
         for y in 0 to h - 1 loop
            sa := src + y * sstr; da := dst + y * dstr;
            for k in 0 to w - 1 loop l(k) := getb(ref, sa + k); end loop;
            for k in 0 to w - 1 loop model_put(ref, da + k, l(k), rop, mask); end loop;
         end loop;
         reg(0, src / 65536); reg(1, src mod 65536);
         reg(2, dst / 65536); reg(3, dst mod 65536);
         reg(4, std_logic_vector(to_signed(sstr, 16)));
         reg(5, std_logic_vector(to_signed(dstr, 16)));
         reg(6, w); reg(7, h); reg(18, x"00" & mask); reg(19, rop);
         reg(11, 2);
         waitdone;
         compare(what);
      end procedure;
      -- a template (JAM1, bpp 1): bit (xoff + k) of the source line, MSB first, sets pixel k
      procedure template(src : natural; sstr : integer; tbytes, xoff : natural; dst : natural; dstr : integer;
                         w, h : natural; pat : std_logic_vector(31 downto 0); rop : natural; what : string) is
         variable sa, da, bi : integer;
         variable b : std_logic_vector(7 downto 0);
      begin
         for y in 0 to h - 1 loop
            sa := src + y * sstr; da := dst + y * dstr;
            for k in 0 to w - 1 loop
               bi := xoff + k;
               b  := getb(ref, sa + bi / 8);
               if b(7 - (bi mod 8)) = '1' then
                  model_put(ref, da + k, patb(pat, 0), rop, x"FF");
               end if;
            end loop;
         end loop;
         reg(0, src / 65536); reg(1, src mod 65536);
         reg(2, dst / 65536); reg(3, dst mod 65536);
         reg(4, std_logic_vector(to_signed(sstr, 16)));
         reg(5, std_logic_vector(to_signed(dstr, 16)));
         reg(6, w); reg(7, h);
         reg(8, pat(31 downto 16)); reg(9, pat(15 downto 0));
         reg(10, 1); reg(12, tbytes); reg(13, xoff); reg(18, x"00FF"); reg(19, rop);
         reg(11, 3);
         waitdone;
         compare(what);
      end procedure;
      -- MegaMac 2026-11-15: the nibble template (BPP 0): pixels x0 .. x0 + npix - 1 of each line,
      -- two a byte, the template bit xoff + k for pixel k; JAM1: a set bit paints PAT's high
      -- nibble, JAM2: a clear one BGPAT's; the nibbles outside the span are untouched
      procedure ntemplate(src : natural; sstr : integer; tbytes, xoff : natural; dline : natural; x0 : natural; dstr : integer;
                          npix, h : natural; pat, bg : std_logic_vector(31 downto 0); jam2 : boolean; rop : natural; what : string) is
         variable sa, da, bi, x, b0, b1 : integer;
         variable b : std_logic_vector(7 downto 0);
         variable nm : std_logic_vector(7 downto 0);
         variable tctrl : natural;
      begin
         b0 := x0 / 2; b1 := (x0 + npix - 1) / 2;
         for y in 0 to h - 1 loop
            sa := src + y * sstr; da := dline + y * dstr;
            for k in 0 to npix - 1 loop
               x  := x0 + k;
               bi := xoff + k;
               b  := getb(ref, sa + bi / 8);
               if x mod 2 = 0 then nm := x"F0"; else nm := x"0F"; end if;
               if b(7 - (bi mod 8)) = '1' then
                  model_put(ref, da + x / 2, patb(pat, 0), rop, nm);
               elsif jam2 then
                  model_put(ref, da + x / 2, patb(bg, 0), rop, nm);
               end if;
            end loop;
         end loop;
         tctrl := xoff;
         if jam2 then tctrl := tctrl + 8; end if;
         if x0 mod 2 = 1 then tctrl := tctrl + 32; end if;
         if (x0 + npix) mod 2 = 1 then tctrl := tctrl + 64; end if;
         reg(0, src / 65536); reg(1, src mod 65536);
         reg(2, (dline + b0) / 65536); reg(3, (dline + b0) mod 65536);
         reg(4, std_logic_vector(to_signed(sstr, 16)));
         reg(5, std_logic_vector(to_signed(dstr, 16)));
         reg(6, b1 - b0 + 1); reg(7, h);
         reg(8, pat(31 downto 16)); reg(9, pat(15 downto 0));
         reg(16, bg(31 downto 16)); reg(17, bg(15 downto 0));
         reg(10, 0); reg(12, tbytes); reg(13, tctrl); reg(18, x"00FF"); reg(19, rop);
         reg(11, 3);
         waitdone;
         compare(what);
      end procedure;
      variable v : std_logic_vector(15 downto 0);
   begin
      ref := lcg_mem;
      wait until h_rst = '0';
      wait for 1 us;

      rd(15, v);
      assert v = x"B11B" report "ID" severity error;
      reg(19, 2); rd(19, v);
      if v(2 downto 0) /= "010" then report "FAIL: ROP does not read back" severity error; errors <= errors + 1; else report "ok: ROP reads back"; end if;

      fill(1000, 64, 40, 3, x"5A5A5A5A", 1, 0, x"FF", "plain fill (ROP 0), as before");
      fill(1001, 64, 37, 5, x"0F0F0F0F", 1, 2, x"FF", "XOR fill, odd start, odd width");
      fill(2000, 50, 31, 4, x"80808080", 1, 1, x"FF", "OR fill");
      fill(2003, -50, 33, 4, x"C3C3C3C3", 1, 3, x"FF", "BIC fill, bottom-up");
      fill(3000, 100, 48, 3, x"FFFFFFFF", 1, 2, x"0F", "XOR fill with a plane mask: the low nibble only");
      fill(4001, 64, 30, 2, x"12345678", 2, 2, x"FF", "XOR fill, 2 bytes a pixel, odd start");
      fill(4100, 64, 32, 2, x"12345678", 4, 1, x"FF", "OR fill, 4 bytes a pixel");
      copy(5000, 64, 7000, 64, 45, 3, 2, x"FF", "XOR copy, aligned");
      copy(5001, 64, 7100, 64, 45, 3, 1, x"FF", "OR copy, source odd / destination even");
      copy(5000, 64, 7201, 64, 45, 3, 3, x"FF", "BIC copy, source even / destination odd");
      copy(5000, 64, 7301, 64, 45, 3, 0, x"F0", "plain copy with a plane mask, as before");
      template(9000, 8, 8, 3, 9500, 64, 40, 2, x"FFFFFFFF", 2, "XOR template (JAM1): the set bits invert");
      template(9000, 8, 8, 0, 9600, 64, 40, 2, x"A5A5A5A5", 0, "plain template, as before");
      reg(13, 16#60#); rd(13, v);
      if v(6 downto 0) /= "1100000" then report "FAIL: TCTRL does not read back" severity error; errors <= errors + 1; else report "ok: TCTRL reads back"; end if;
      ntemplate(9000, 8, 8, 0, 10000, 0, 64, 40, 3, x"C0000000", x"30000000", false, 0, "nibble template JAM1: even start, even end");
      ntemplate(9000, 8, 8, 3, 10000, 1, 64, 37, 3, x"C0000000", x"30000000", false, 0, "nibble template JAM1: odd start, even end, bit 3");
      ntemplate(9001, 8, 8, 5, 10100, 2, 64, 41, 3, x"C0000000", x"30000000", false, 0, "nibble template JAM1: odd source, even start, odd end, bit 5");
      ntemplate(9000, 8, 8, 7, 10200, 3, 64, 33, 3, x"C0000000", x"30000000", false, 0, "nibble template JAM1: odd start, odd end, bit 7");
      ntemplate(9000, 8, 8, 1, 10301, 5, 64, 23, 2, x"C0000000", x"30000000", false, 0, "nibble template JAM1: odd line byte, odd start, odd end");
      ntemplate(9000, 8, 8, 0, 10400, 1, 64, 1, 2, x"C0000000", x"30000000", false, 0, "nibble template JAM1: one odd pixel");
      ntemplate(9000, 8, 8, 2, 10500, 1, 64, 30, 3, x"C0000000", x"30000000", true, 0, "nibble template JAM2: odd start, odd end");
      ntemplate(9000, 8, 8, 0, 10600, 0, 64, 32, 2, x"F0000000", x"00000000", false, 2, "nibble template JAM1 with XOR");

      -- the hold: with m_hold_i set CMD reads busy although the engine is idle
      m_hold <= '1';
      rd(11, v);
      if v(0) /= '1' then report "FAIL: CMD does not read busy under m_hold_i" severity error; errors <= errors + 1; else report "ok: CMD reads busy under m_hold_i"; end if;
      m_hold <= '0';
      rd(11, v);
      if v(0) /= '0' then report "FAIL: CMD reads busy without m_hold_i" severity error; errors <= errors + 1; else report "ok: CMD idle without m_hold_i"; end if;

      wait for 100 ns;
      if errors = 0 then report "PASS: tb_blitter"; else report "FAIL: tb_blitter, " & integer'image(errors) & " cases" severity error; end if;
      done <= true;
      wait;
   end process p_main;

end architecture sim;
