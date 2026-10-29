-- MegaMac: the SONIC under a broadcast flood (2026-10-29): the ROM driver's setup with small
-- buffers, a burst of frames with no host service, then the host re-arming while frames keep
-- coming. Every DMA write is checked against the buffers and descriptors the host handed out
-- (a write anywhere else is the memory corruption seen on the board). PASS/FAILED.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_sonicflood is
end entity;

architecture sim of tb_sonicflood is
   signal clk, clk50 : std_logic := '0';
   signal rst        : std_logic := '1';
   signal reg_addr   : std_logic_vector(13 downto 1) := (others => '0');
   signal reg_wr     : std_logic := '0';
   signal reg_din, reg_dout : std_logic_vector(15 downto 0) := (others => '0');
   signal irq        : std_logic;
   signal dm_req, dm_we, dm_ack : std_logic := '0';
   signal dm_addr    : std_logic_vector(25 downto 2);
   signal dm_be      : std_logic_vector(3 downto 0);
   signal dm_data    : std_logic_vector(31 downto 0);
   signal dm_rdata   : std_logic_vector(127 downto 0) := (others => '0');
   signal snoop_stb  : std_logic;
   signal snoop_addr : std_logic_vector(31 downto 0);
   signal dc_req, dc_we, dc_ack : std_logic := '0';       -- sonic-coh: the island's coherency handshake
   signal dc_addr    : std_logic_vector(31 downto 0);
   signal dc_wr      : natural := 0;                      -- coherency requests for writes
   signal dc_cnt     : natural := 0;                      -- the model's wait for an answer (clocks)
   signal rx_start, rx_valid, rx_end, rx_ok : std_logic := '0';
   signal rx_byte    : std_logic_vector(7 downto 0) := (others => '0');
   signal tx_start, tx_busy : std_logic := '0';
   signal tx_len     : unsigned(10 downto 0);
   signal tx_addr    : unsigned(10 downto 0) := (others => '0');
   signal tx_data    : std_logic_vector(7 downto 0);
   signal dbg        : std_logic_vector(47 downto 0);
   constant C_MAC    : std_logic_vector(47 downto 0) := x"0800074D3635";

   type t_mem is array (0 to 16383) of std_logic_vector(31 downto 0);   -- 64 KB of Macintosh RAM from 0
   signal mem        : t_mem := (others => (others => '0'));
   type t_bytes is array (0 to 2047) of std_logic_vector(7 downto 0);
   signal tx_cap     : t_bytes := (others => (others => '0'));
   signal tx_cap_n   : natural := 0;
   signal tx_frames  : natural := 0;
   signal snoops     : natural := 0;
   signal pk_addr    : natural := 0;                      -- the test's pokes into the RAM (one driver: p_mem)
   signal pk_data    : std_logic_vector(31 downto 0) := (others => '0');
   signal pk_be      : std_logic_vector(3 downto 0) := (others => '0');
   signal pk_we      : std_logic := '0';
   signal errors     : natural := 0;
   signal oob        : natural := 0;                      -- DMA writes outside the host's structures
   signal dma_writes : natural := 0;
   -- the host's structures (Macintosh byte addresses): where the SONIC may write
   function allowed(a : natural) return boolean is
   begin
      return (a >= 16#4000# and a < 16#4200#) or (a >= 16#5000# and a < 16#5200#) or
             (a >= 16#6000# and a < 16#6200#) or (a >= 16#7000# and a < 16#7200#) or
             (a >= 16#2000# and a < 16#2200#);
   end function;

   procedure check(cond : boolean; msg : string; signal e : inout natural) is
   begin
      if not cond then report "FAIL: " & msg severity error; e <= e + 1;
      else report "ok: " & msg; end if;
   end procedure;
begin
   clk   <= not clk after 17.62 ns;
   clk50 <= not clk50 after 10 ns;

   uut : entity work.mac_sonic
      port map (
         clk_i => clk, rst_i => rst,
         reg_addr_i => reg_addr, reg_wr_i => reg_wr, reg_data_i => reg_din, reg_data_o => reg_dout, irq_o => irq,
         mac_i => C_MAC, djmemc_bases_i => x"00000000",
         dm_req_o => dm_req, dm_we_o => dm_we, dm_addr_o => dm_addr, dm_be_o => dm_be, dm_data_o => dm_data,
         dm_rdata_i => dm_rdata, dm_ack_i => dm_ack, snoop_stb_o => snoop_stb, snoop_addr_o => snoop_addr,
         dc_req_o => dc_req, dc_we_o => dc_we, dc_addr_o => dc_addr, dc_ack_i => dc_ack,
         clk50_i => clk50, rst50_i => rst,
         rx_start_i => rx_start, rx_valid_i => rx_valid, rx_byte_i => rx_byte, rx_end_i => rx_end, rx_ok_i => rx_ok,
         tx_start_o => tx_start, tx_len_o => tx_len, tx_addr_i => tx_addr, tx_data_o => tx_data, tx_busy_i => tx_busy,
         dbg_o => dbg);

   -- the RAM on the DMA port: the SDRAM longword address minus the ROM's megabyte; a read
   -- answers the 16-byte line as the controller does (the first longword in the top bits)
   p_mem : process (clk)
      variable v_i   : natural;
      variable v_lat : natural := 0;
      variable v_w   : std_logic_vector(31 downto 0);
   begin
      if rising_edge(clk) then
         if dm_req /= dm_ack then
            if v_lat < 5 then
               v_lat := v_lat + 1;
            else
               v_lat := 0;
               v_i := to_integer(unsigned(dm_addr)) - 16#40000#;
               if dm_we = '1' then
                  dma_writes <= dma_writes + 1;
                  if not allowed(v_i * 4) then
                     report "DMA WRITE OUTSIDE THE HOST'S STRUCTURES: Macintosh address " & integer'image(v_i * 4) severity error;
                     oob <= oob + 1;
                  end if;
                  v_w := mem(v_i);
                  for b in 0 to 3 loop
                     if dm_be(3 - b) = '1' then v_w(31 - 8 * b downto 24 - 8 * b) := dm_data(31 - 8 * b downto 24 - 8 * b); end if;
                  end loop;
                  mem(v_i) <= v_w;
               else
                  for k in 0 to 3 loop
                     dm_rdata(127 - 32 * k downto 96 - 32 * k) <= mem((v_i / 4) * 4 + k);
                  end loop;
               end if;
               dm_ack <= dm_req;
            end if;
         end if;
         if snoop_stb = '1' then snoops <= snoops + 1; end if;
         -- the island's coherency answer, three clocks after the request (the address must
         -- be the Macintosh address of the access about to go out)
         if dc_req /= dc_ack then
            if dc_cnt < 3 then dc_cnt <= dc_cnt + 1;
            else
               dc_cnt <= 0;
               dc_ack <= dc_req;
               if dc_we = '1' then dc_wr <= dc_wr + 1; end if;
               assert unsigned(dc_addr(25 downto 2)) = unsigned(dm_addr) - 16#40000#
                  report "sonic-coh: the request's address is not the access's" severity failure;
            end if;
         end if;
         if pk_we = '1' then
            v_w := mem(pk_addr / 4);
            for b in 0 to 3 loop
               if pk_be(3 - b) = '1' then v_w(31 - 8 * b downto 24 - 8 * b) := pk_data(31 - 8 * b downto 24 - 8 * b); end if;
            end loop;
            mem(pk_addr / 4) <= v_w;
         end if;
      end if;
   end process;

   -- the MAC's transmit side: reads the frame out, one byte a clock, data a clock after the address
   p_txmac : process (clk50)
      variable v_n    : natural := 0;
      variable v_run  : boolean := false;
      variable v_gap  : natural := 0;
   begin
      if rising_edge(clk50) then
         if tx_start = '1' then
            v_run := true; v_n := 0; tx_busy <= '1'; tx_addr <= (others => '0');
         elsif v_run then
            if v_n > 0 then tx_cap(v_n - 1) <= tx_data; end if;   -- (the byte of the address presented a clock ago)
            if v_n = to_integer(tx_len) then
               v_run := false; tx_cap_n <= v_n; v_gap := 20;
            else
               v_n := v_n + 1;
               tx_addr <= to_unsigned(v_n, 11);
            end if;
         elsif v_gap > 0 then
            v_gap := v_gap - 1;
            if v_gap = 0 then tx_busy <= '0'; tx_frames <= tx_frames + 1; end if;
         end if;
      end if;
   end process;

   p_test : process
      variable v : std_logic_vector(15 downto 0);
      variable t : natural;
      variable v_i : natural;
      procedure wr(reg : natural; val : std_logic_vector(15 downto 0)) is
      begin
         wait until rising_edge(clk);
         reg_addr <= '1' & "00000" & std_logic_vector(to_unsigned(reg, 6)) & '1';
         reg_din  <= val;
         reg_wr   <= '1';
         wait until rising_edge(clk);
         reg_wr   <= '0';
         wait until rising_edge(clk);
      end procedure;
      procedure rdreg(reg : natural; variable val : out std_logic_vector(15 downto 0)) is
      begin
         wait until rising_edge(clk);
         reg_addr <= '1' & "00000" & std_logic_vector(to_unsigned(reg, 6)) & '1';
         wait until rising_edge(clk);
         val := reg_dout;
      end procedure;
      procedure putw(a : natural; d : std_logic_vector(31 downto 0); be : std_logic_vector(3 downto 0)) is
      begin
         wait until rising_edge(clk);
         pk_addr <= a; pk_data <= d; pk_be <= be; pk_we <= '1';
         wait until rising_edge(clk);
         pk_we <= '0';
         wait until rising_edge(clk);
      end procedure;
      procedure putf(base : natural; n : natural; val : std_logic_vector(15 downto 0)) is   -- a field (DW: 4 bytes apart)
      begin
         putw(base + 4 * n, x"0000" & val, "1111");
      end procedure;
      impure function getf(base : natural; n : natural) return std_logic_vector is
      begin
         return mem((base + 4 * n) / 4)(15 downto 0);
      end function;
      procedure putb(a : natural; b : std_logic_vector(7 downto 0)) is
         variable be : std_logic_vector(3 downto 0) := "0000";
      begin
         be(3 - (a mod 4)) := '1';
         putw(a, b & b & b & b, be);
      end procedure;
      impure function getb(a : natural) return std_logic_vector is
      begin
         return mem(a / 4)(31 - 8 * (a mod 4) downto 24 - 8 * (a mod 4));
      end function;
      -- a frame from the MAC: dst, src, type, n payload bytes (value = index), 4 FCS bytes
      procedure inject(dst : std_logic_vector(47 downto 0); n : natural) is
         variable b : std_logic_vector(7 downto 0);
      begin
         wait until rising_edge(clk50);
         rx_start <= '1';
         wait until rising_edge(clk50);
         rx_start <= '0';
         for i in 0 to 14 + n + 4 - 1 loop
            if i < 6 then b := dst(47 - 8 * i downto 40 - 8 * i);
            elsif i < 12 then b := std_logic_vector(to_unsigned(16#10# + i, 8));
            elsif i = 12 then b := x"08";
            elsif i = 13 then b := x"00";
            elsif i < 14 + n then b := std_logic_vector(to_unsigned((i - 14) mod 256, 8));
            else b := x"CC"; end if;
            rx_valid <= '1'; rx_byte <= b;
            wait until rising_edge(clk50);
            rx_valid <= '0';
            wait until rising_edge(clk50);
         end loop;
         rx_end <= '1'; rx_ok <= '1';
         wait until rising_edge(clk50);
         rx_end <= '0';
      end procedure;
      procedure waitbit(reg : natural; bit : natural; val : std_logic; msg : string; signal e : inout natural) is
         variable vv : std_logic_vector(15 downto 0);
         variable tt : natural := 0;
      begin
         loop
            rdreg(reg, vv);
            exit when vv(bit) = val or tt > 20000;
            tt := tt + 1;
         end loop;
         check(vv(bit) = val, msg, e);
      end procedure;
   begin
      wait for 200 ns; rst <= '0'; wait for 100 ns;

      -- the ROM driver's setup: DCR 8023, RCR E000 (BRD), EOBC, one RRA with 2 buffers of
      -- 512 bytes, 8 descriptors, CAM 1 entry
      wr(1, x"8023");
      wr(0, x"0000");
      wr(16#13#, x"0040");                                    -- EOBC: 64 words
      wr(16#14#, x"0000"); wr(16#15#, x"1000"); wr(16#16#, x"1040"); wr(16#17#, x"1000"); wr(16#18#, x"1020");   -- RRA: RSA 1000, REA 1040, RRP 1000, RWP 1020 (2 entries)
      wr(16#0D#, x"0000"); wr(16#0E#, x"2000");               -- RDA
      wr(16#06#, x"0000"); wr(16#07#, x"6000");               -- TDA (unused)
      wr(16#26#, x"3000"); wr(16#27#, x"0001");               -- CDA
      wr(16#04#, x"7FFF");                                    -- IMR
      wr(2, x"E000");                                         -- RCR: ERR RNT BRD
      putf(16#1000#, 0, x"4000"); putf(16#1000#, 1, x"0000"); putf(16#1000#, 2, x"0100"); putf(16#1000#, 3, x"0000");   -- buffer 0: 512 B
      putf(16#1010#, 0, x"5000"); putf(16#1010#, 1, x"0000"); putf(16#1010#, 2, x"0100"); putf(16#1010#, 3, x"0000");   -- buffer 1
      putf(16#1020#, 0, x"6000"); putf(16#1020#, 1, x"0000"); putf(16#1020#, 2, x"0100"); putf(16#1020#, 3, x"0000");   -- buffer 2 (not yet given: RWP)
      putf(16#1030#, 0, x"7000"); putf(16#1030#, 1, x"0000"); putf(16#1030#, 2, x"0100"); putf(16#1030#, 3, x"0000");   -- buffer 3
      for i in 0 to 7 loop                                     -- descriptors 0..7 at 2000 + 32 i, 7 EOL
         if i < 7 then putf(16#2000# + 32 * i, 5, std_logic_vector(to_unsigned(16#2020# + 32 * i, 16)));
         else putf(16#2000# + 32 * i, 5, std_logic_vector(to_unsigned(16#2001# + 32 * i, 16))); end if;
         putf(16#2000# + 32 * i, 6, x"FFFF");
      end loop;
      putf(16#3000#, 0, x"0000"); putf(16#3000#, 1, x"0008"); putf(16#3000#, 2, x"4D07"); putf(16#3000#, 3, x"3536");
      putf(16#3010#, 0, x"0001");
      wr(0, x"0200"); waitbit(0, 9, '0', "LCAM done", errors);
      wr(0, x"0100"); waitbit(0, 8, '0', "RRRA done", errors);
      wr(5, x"7FFF");
      wr(0, x"0008");                                         -- RXEN
      rdreg(0, v); check(v(3) = '1', "RXEN", errors);

      -- 1. the flood: 24 broadcasts of 200 bytes, no host service at all
      for i in 1 to 24 loop
         inject(x"FFFFFFFFFFFF", 200);
      end loop;
      wait for 400 us;
      rdreg(5, v); report "ISR after the flood: " & to_hstring(v);
      rdreg(16#2C#, v); report "RSC " & to_hstring(v);
      rdreg(16#0F#, v); report "CRBA0 " & to_hstring(v);
      rdreg(16#11#, v); report "RBWC0 " & to_hstring(v);
      rdreg(16#0B#, v); report "CRDA " & to_hstring(v);
      check(oob = 0, "no DMA write outside the host's structures (" & integer'image(oob) & ")", errors);
      check(getf(16#2000#, 0)(0) = '1' and getf(16#2020#, 0)(0) = '1', "descriptors 0, 1 received", errors);
      check(getf(16#2080#, 0) = x"0000", "descriptor 4 untouched: no buffer for a 5th frame", errors);

      -- 2. the host re-arms while frames keep coming: two more buffers (RWP), descriptor 7
      --    re-linked to 0 .. (the driver's way: clear EOL by re-pointing the chain), RBE cleared
      for i in 0 to 7 loop putf(16#2000# + 32 * i, 0, x"0000"); putf(16#2000# + 32 * i, 6, x"FFFF"); end loop;
      wr(16#18#, x"1040");                                    -- RWP: entries 2, 3 added
      wr(5, x"7FFF");                                         -- clear (RBE -> RRRA inside)
      for i in 1 to 24 loop
         inject(x"FFFFFFFFFFFF", 200);
         if i = 6 then wr(16#18#, x"1000"); end if;           -- the ring wraps: all 4 entries valid again
         if i = 12 then wr(5, x"7FFF"); end if;
      end loop;
      wait for 400 us;
      rdreg(5, v); report "ISR after phase 2: " & to_hstring(v);
      check(oob = 0, "still no DMA write outside the host's structures (" & integer'image(oob) & ")", errors);
      report "DMA writes " & integer'image(dma_writes);

      if errors = 0 then report "PASS: tb_sonicflood"; else report "FAILED: tb_sonicflood, " & integer'image(errors) & " errors"; end if;
      wait;
   end process;
end architecture;
