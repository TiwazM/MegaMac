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

   -- (ram-copy, 2026-11-16) the Macintosh RAM: 4096 lines of 16 bytes (64 KB) at address 0, a
   -- second pseudo-random image; the SDRAM DMA port and the island's coherency handshake modelled
   -- with waits that come and go; mac_ramblit between the register bus and the blitter
   constant C_LINES : natural := 4096;
   type t_ram is array (0 to C_LINES - 1) of std_logic_vector(127 downto 0);
   function lcg_ram return t_ram is
      variable m    : t_ram;
      variable seed : unsigned(31 downto 0) := x"BEEF1234";
   begin
      for i in 0 to C_LINES - 1 loop
         for k in 0 to 3 loop
            seed := resize(seed * 1103515245 + 12345, 32);
            m(i)(127 - 32 * k downto 96 - 32 * k) := std_logic_vector(seed);
         end loop;
      end loop;
      return m;
   end function;
   constant ram : t_ram := lcg_ram;
   function ramb(a : natural) return std_logic_vector is     -- byte a of the RAM
      variable o : natural;
   begin
      o := a mod 16;
      return ram(a / 16)(127 - 8 * o downto 120 - 8 * o);
   end function;
   signal rb_dm_req, rb_dm_ack, rb_dc_req, rb_dc_ack : std_logic := '0';
   signal rb_dm_addr   : std_logic_vector(25 downto 2);
   signal rb_dc_addr   : std_logic_vector(31 downto 0);
   signal rb_rdata     : std_logic_vector(127 downto 0) := (others => '0');
   signal rl_data      : std_logic_vector(127 downto 0);
   signal rl_req, rl_ack : std_logic;
   signal m_rst        : std_logic := '1';
   signal dc_count     : natural := 0;                      -- handshakes seen (every line once)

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
         rl_data_i => rl_data, rl_req_i => rl_req, rl_ack_o => rl_ack,
         h_clk_i => h_clk, h_rst_i => h_rst, h_quiet_i => h_quiet, h_flush_o => open, h_busy_o => open,
         avm_write_o => avm_write, avm_read_o => avm_read, avm_address_o => avm_addr,
         avm_writedata_o => avm_wdata, avm_byteenable_o => avm_be, avm_burstcount_o => avm_burst,
         avm_readdata_i => avm_rdata, avm_readdatavalid_i => avm_rdv, avm_waitrequest_i => avm_wait);

   m_rst <= '0' after 200 ns;
   i_ramblit : entity work.mac_ramblit
      port map (
         clk_i => m_clk, rst_i => m_rst, blt_sel_i => m_sel, blt_wr_i => m_wr, blt_rs_i => m_rs, blt_din_i => m_din,
         djmemc_bases_i => (others => '0'),                 -- a 32 MB bank at address 0, SDRAM unit 0
         dm_req_o => rb_dm_req, dm_addr_o => rb_dm_addr, dm_rdata_i => rb_rdata, dm_ack_i => rb_dm_ack,
         dc_req_o => rb_dc_req, dc_addr_o => rb_dc_addr, dc_ack_i => rb_dc_ack,
         rl_data_o => rl_data, rl_req_o => rl_req, rl_ack_i => rl_ack, busy_o => open);

   -- the SDRAM's DMA port: a line after 2..9 clocks (the SONIC's address arithmetic: unit 0 at
   -- longword 16#040000#); the island: the answer after 1..5 clocks, every line counted
   p_ram : process (m_clk)
      variable lat, dlat, cnt : natural := 0;
      variable a : natural;
   begin
      if rising_edge(m_clk) then
         cnt := cnt + 1;
         if rb_dm_req /= rb_dm_ack then
            if lat = 0 then
               lat := 2 + (cnt mod 8);
            elsif lat = 1 then
               a := (to_integer(unsigned(rb_dm_addr)) - 16#040000#) * 4;   -- the byte address
               assert a mod 16 = 0 report "a line read not line-aligned" severity error;
               rb_rdata  <= ram(a / 16);
               rb_dm_ack <= rb_dm_req;
               lat := 0;
            else
               lat := lat - 1;
            end if;
         end if;
         if rb_dc_req /= rb_dc_ack then
            if dlat = 0 then
               dlat := 1 + (cnt mod 5);
            elsif dlat = 1 then
               assert to_integer(unsigned(rb_dc_addr)) mod 16 = 0 report "a coherency request not line-aligned" severity error;
               dc_count  <= dc_count + 1;
               rb_dc_ack <= rb_dc_req;
               dlat := 0;
            else
               dlat := dlat - 1;
            end if;
         end if;
      end if;
   end process p_ram;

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
      -- (dst2, 2026-11-16) dst2 >= 0: the shadow pass too - a byte a pixel (the nibble's value) at
      -- dst2, dstr2 apart a line, TCTRL bit 7
      procedure ntemplate(src : natural; sstr : integer; tbytes, xoff : natural; dline : natural; x0 : natural; dstr : integer;
                          npix, h : natural; pat, bg : std_logic_vector(31 downto 0); jam2 : boolean; rop : natural; what : string;
                          dst2 : integer := -1; dstr2 : integer := 0) is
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
                  if dst2 >= 0 then model_put(ref, dst2 + y * dstr2 + k, "0000" & pat(31 downto 28), rop, x"FF"); end if;
               elsif jam2 then
                  model_put(ref, da + x / 2, patb(bg, 0), rop, nm);
                  if dst2 >= 0 then model_put(ref, dst2 + y * dstr2 + k, "0000" & bg(31 downto 28), rop, x"FF"); end if;
               end if;
            end loop;
         end loop;
         tctrl := xoff;
         if jam2 then tctrl := tctrl + 8; end if;
         if dst2 >= 0 then
            tctrl := tctrl + 128;
            reg(23, dst2 / 65536); reg(24, dst2 mod 65536);
            reg(25, std_logic_vector(to_signed(dstr2, 16)));
         end if;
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
      -- (ram-copy) w bytes of h lines from the RAM at rsrc (sstr apart) to the board memory at dst
      procedure ramcopy(rsrc : natural; sstr : integer; dst : natural; dstr : integer; w, h : natural;
                        rop : natural; what : string; pushed : boolean := false) is
         variable sa, da : integer;
         variable lines0 : natural;
      begin
         for y in 0 to h - 1 loop
            sa := rsrc + y * sstr; da := dst + y * dstr;
            for k in 0 to w - 1 loop
               model_put(ref, da + k, ramb(sa + k), rop, x"FF");
            end loop;
         end loop;
         lines0 := dc_count;
         reg(20, rsrc / 65536); reg(21, rsrc mod 65536);
         reg(2, dst / 65536); reg(3, dst mod 65536);
         reg(4, std_logic_vector(to_signed(sstr, 16)));
         reg(5, std_logic_vector(to_signed(dstr, 16)));
         reg(6, w); reg(7, h);
         reg(10, 1); reg(18, x"00FF"); reg(19, rop);
         if pushed then reg(22, 1); else reg(22, 0); end if;
         reg(11, 4);
         waitdone;
         compare(what);
         -- every line of every row got its handshake: sum over the rows of the lines spanned
         -- (pushed: the first line only, when there is one)
         sa := 0;
         for y in 0 to h - 1 loop
            sa := sa + ((rsrc + y * sstr + w - 1) / 16 - (rsrc + y * sstr) / 16 + 1);
         end loop;
         if pushed and sa > 0 then sa := 1; end if;
         if dc_count - lines0 /= sa then
            report "FAIL: " & what & ": " & integer'image(dc_count - lines0) & " coherency handshakes, " & integer'image(sa) & " lines" severity error;
            errors <= errors + 1;
         end if;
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
      -- (dst2) the shadow pass: TCTRL bit 7 reads back; the packed line and the shadow's bytes
      reg(13, 16#80#); rd(13, v);
      if v(7) /= '1' then report "FAIL: TCTRL bit 7 (the shadow pass) does not read back" severity error; errors <= errors + 1; else report "ok: TCTRL bit 7 reads back"; end if;
      ntemplate(9000, 8, 8, 0, 11000, 0, 64, 40, 3, x"C0000000", x"30000000", false, 0, "shadow pass JAM1: even start, even end", 20000, 128);
      ntemplate(9000, 8, 8, 3, 11000, 1, 64, 37, 3, x"C0000000", x"30000000", false, 0, "shadow pass JAM1: odd start, even end, bit 3, odd shadow byte", 20401, 128);
      ntemplate(9001, 8, 8, 5, 11100, 2, 64, 41, 3, x"C0000000", x"30000000", false, 0, "shadow pass JAM1: odd source, even start, odd end, bit 5", 20800, 128);
      ntemplate(9000, 8, 8, 7, 11200, 3, 64, 33, 3, x"C0000000", x"30000000", false, 0, "shadow pass JAM1: odd start, odd end, bit 7", 21200, 128);
      ntemplate(9000, 8, 8, 1, 11301, 5, 64, 23, 2, x"C0000000", x"30000000", false, 0, "shadow pass JAM1: odd line byte, odd start, odd end", 21601, 128);
      ntemplate(9000, 8, 8, 0, 11400, 1, 64, 1, 2, x"C0000000", x"30000000", false, 0, "shadow pass JAM1: one odd pixel", 21900, 128);
      ntemplate(9000, 8, 8, 2, 11500, 1, 64, 30, 3, x"C0000000", x"30000000", true, 0, "shadow pass JAM2: odd start, odd end", 22200, 128);
      ntemplate(9000, 8, 8, 0, 11600, 0, 64, 32, 2, x"F0000000", x"00000000", false, 2, "shadow pass JAM1 with XOR", 22600, 128);
      ntemplate(9000, 8, 8, 4, 11700, 0, 64, 20, 2, x"A0000000", x"50000000", true, 0, "shadow pass JAM2, a negative shadow stride", 23100, -128);
      ntemplate(9000, 8, 8, 0, 11800, 0, 64, 40, 1, x"C0000000", x"30000000", false, 0, "nibble template without the pass after one with it");

      -- (ram-copy) the copy from RAM: RSRC's high word reads back; aligned and unaligned starts,
      -- rows inside one line, across lines, odd widths, a negative stride, a raster operation
      reg(20, 16#1234#); rd(20, v);
      if v /= x"1234" then report "FAIL: RSRC does not read back" severity error; errors <= errors + 1; else report "ok: RSRC reads back"; end if;
      ramcopy(16#1000#, 64, 12000, 64, 48, 3, 0, "copy from RAM, aligned, 3 lines a row");
      ramcopy(16#1005#, 64, 12100, 64, 7, 2, 0, "copy from RAM, odd source, even destination, inside one line");
      ramcopy(16#100A#, 64, 12201, 64, 37, 4, 0, "copy from RAM, even source, odd destination, across lines");
      ramcopy(16#200F#, 100, 12301, 100, 1, 3, 0, "copy from RAM, one byte at a line's end");
      ramcopy(16#2010#, 100, 12400, 100, 16, 2, 0, "copy from RAM, exactly one line a row");
      ramcopy(16#3003#, 640, 13000, 640, 123, 5, 0, "copy from RAM, a 640-byte stride, odd width");
      ramcopy(16#4100#, -64, 14000, 64, 40, 3, 0, "copy from RAM, the source bottom-up");
      ramcopy(16#5001#, 64, 15001, 64, 45, 3, 2, "copy from RAM with XOR, odd both");
      ramcopy(16#6000#, 32, 16000, 32, 0, 3, 0, "copy from RAM, width 0 (nothing)");
      ramcopy(16#6000#, 32, 16000, 32, 10, 0, 0, "copy from RAM, height 0 (nothing)");
      reg(22, 1); rd(22, v);
      if v(0) /= '1' then report "FAIL: RCTRL does not read back" severity error; errors <= errors + 1; else report "ok: RCTRL reads back"; end if;
      ramcopy(16#3003#, 640, 17000, 640, 123, 5, 0, "copy from RAM, pushed: one handshake", true);
      ramcopy(16#5001#, 64, 18001, 64, 45, 3, 2, "copy from RAM, pushed, XOR, odd both", true);
      ramcopy(16#1000#, 64, 19000, 64, 48, 3, 0, "copy from RAM after a pushed one: handshakes again");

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
