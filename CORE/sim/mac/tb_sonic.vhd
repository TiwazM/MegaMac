-- MegaMac: the SONIC (mac_sonic.vhd) against a RAM model on the DMA port and a MAC model:
-- the PROM, LCAM, RRRA, a unicast frame into the RDA/RRA structures (status, count,
-- pointer, in_use, CRDA, CRBA/RBWC), a foreign frame dropped, a broadcast with BRD, the
-- EOL -> RDE, a two-fragment transmit (odd-aligned fragment), the watchdog. PASS/FAILED.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_sonic is
end entity;

architecture sim of tb_sonic is
   signal clk, clk50 : std_logic := '0';
   signal rst        : std_logic := '1';
   signal rst50      : std_logic := '1';     -- the MAC side's reset: the Ethernet clock's, NOT the Macintosh's (sonic-stale2)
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
   signal dma_rec    : std_logic_vector(69 downto 0);     -- sonic-dmatrace: the access record for the trace
   signal exp_i      : natural := 0;                      -- the last acked access: longword index, write, data
   signal exp_we     : std_logic := '0';
   signal exp_data   : std_logic_vector(31 downto 0) := (others => '0');
   signal ack_n, rec_n, rec_bad : natural := 0;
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
         dma_o => dma_rec,
         dc_req_o => dc_req, dc_we_o => dc_we, dc_addr_o => dc_addr, dc_ack_i => dc_ack,
         clk50_i => clk50, rst50_i => rst50,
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
               exp_i  <= v_i; exp_we <= dm_we; ack_n <= ack_n + 1;
               if dm_we = '1' then exp_data <= dm_data; else exp_data <= mem(v_i); end if;
            end if;
         end if;
         -- sonic-dmatrace: every acked access comes out on dma_o once, with its Macintosh
         -- address (bits 21..2 = the longword index here: bank 0 at 0) and the data
         if dma_rec(69) = '1' then
            rec_n <= rec_n + 1;
            if to_integer(unsigned(dma_rec(53 downto 34))) /= exp_i or dma_rec(68) /= exp_we or dma_rec(31 downto 0) /= exp_data then
               rec_bad <= rec_bad + 1;
               report "dma_o mismatch: addr " & integer'image(to_integer(unsigned(dma_rec(53 downto 34)))) & " exp " & integer'image(exp_i) severity warning;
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
      wait for 200 ns; rst <= '0'; rst50 <= '0'; wait for 100 ns;

      -- the PROM: bit-reversed bytes and the checksum (QEMU's q800 layout)
      reg_addr <= (others => '0'); wait for 1 ns;
      check(reg_dout = x"1000", "PROM bytes 0, 1: 08 00 bit-reversed = 10 00", errors);
      reg_addr <= "000" & "000000" & "0001" ; wait for 1 ns;   -- byte offset 2
      check(reg_dout = x"E0B2", "PROM bytes 2, 3: 07 4D -> E0 B2", errors);
      reg_addr <= "000" & "000000" & "0011" ; wait for 1 ns;   -- byte offset 6
      check(reg_dout = x"007D", "PROM bytes 6, 7: 00 and the checksum 7D", errors);

      -- reset state, then the driver's setup (32-bit mode)
      rdreg(0, v); check(v = x"0094", "CR after reset: RST STP RXDIS", errors);
      rdreg(16#28#, v); check(v = x"0004", "SR = 4", errors);
      wr(1, x"A032");                                         -- DCR: EXBUS, DW, RFT1, TFT0 (in reset)
      rdreg(1, v); check(v = x"A032", "DCR written while in reset", errors);
      wr(0, x"0000");                                         -- leave reset
      rdreg(0, v); check(v = x"0014", "leaving reset clears RST only", errors);
      wr(16#14#, x"0000"); wr(16#15#, x"1000"); wr(16#16#, x"1020"); wr(16#17#, x"1000"); wr(16#18#, x"1020");   -- RRA: 2 entries
      wr(16#0D#, x"0000"); wr(16#0E#, x"2000");               -- RDA
      wr(16#06#, x"0000"); wr(16#07#, x"6000");               -- TDA
      wr(16#26#, x"3000"); wr(16#27#, x"0001");               -- CDA: one entry
      wr(16#04#, x"7FFF");                                    -- IMR: everything
      -- the structures in RAM
      putf(16#1000#, 0, x"4000"); putf(16#1000#, 1, x"0000"); putf(16#1000#, 2, x"0400"); putf(16#1000#, 3, x"0000");   -- buffer 0: 2 KB
      putf(16#1010#, 0, x"5000"); putf(16#1010#, 1, x"0000"); putf(16#1010#, 2, x"0400"); putf(16#1010#, 3, x"0000");   -- buffer 1
      putf(16#2000#, 5, x"2020"); putf(16#2000#, 6, x"FFFF");  -- descriptor 0 -> 1
      putf(16#2020#, 5, x"2001"); putf(16#2020#, 6, x"FFFF");  -- descriptor 1: EOL
      putf(16#3000#, 0, x"0000"); putf(16#3000#, 1, x"0008"); putf(16#3000#, 2, x"4D07"); putf(16#3000#, 3, x"3536");   -- CAM 0 = our address
      putf(16#3010#, 0, x"0001");                              -- CE after the entries

      -- LCAM
      wr(0, x"0200");
      waitbit(0, 9, '0', "LCAM done: CR.LCAM clear", errors);
      rdreg(16#25#, v); check(v = x"0001", "CE loaded from behind the entries", errors);
      rdreg(5, v); check(v(12) = '1', "ISR.LCD", errors);
      check(irq = '1', "the interrupt line follows ISR and IMR", errors);
      wr(16#21#, x"0000"); rdreg(16#24#, v); check(v = x"0008", "CAP0 reads the entry's first word", errors);
      rdreg(16#23#, v); check(v = x"4D07", "CAP1", errors);
      wr(5, x"1000"); rdreg(5, v); check(v(12) = '0', "ISR write-1-to-clear", errors);
      check(irq = '0', "... and the line drops", errors);

      -- RRRA
      wr(0, x"0100");
      waitbit(0, 8, '0', "RRRA done", errors);
      rdreg(16#0F#, v); check(v = x"4000", "CRBA0 from the RRA", errors);
      rdreg(16#11#, v); check(v = x"0400", "RBWC0 from the RRA", errors);
      rdreg(16#17#, v); check(v = x"1010", "RRP advanced one entry", errors);
      rdreg(5, v); check(v(5) = '0', "no RBE yet", errors);

      -- sonic-stale (2026-11-17): a frame that arrives while the receiver is still disabled
      -- is not kept for later (the real chip receives nothing then; the model's ring used
      -- to hold it and deliver it at RXEN, ahead of everything)
      inject(C_MAC, 80);                                      -- 98 bytes, not 64: its length would show
      wait for 20 us;
      -- RXEN, a frame for us
      wr(0, x"0008");
      wait for 20 us;
      rdreg(5, v); check(v(10) = '0', "a frame from before RXEN is not delivered at RXEN", errors);
      rdreg(16#0E#, v); check(v = x"2000", "... CRDA still on descriptor 0", errors);
      inject(C_MAC, 46);                                      -- 14 + 46 + 4 = 64 bytes
      waitbit(5, 10, '1', "ISR.PKTRX after a frame for our address", errors);
      check(getf(16#2000#, 0)(0) = '1', "descriptor 0: status PRX", errors);
      check(getf(16#2000#, 0)(7) = '0', "descriptor 0: not a broadcast", errors);
      check(getf(16#2000#, 1) = x"0040", "descriptor 0: byte count 64 (with the FCS)", errors);
      check(getf(16#2000#, 2) = x"4000" and getf(16#2000#, 3) = x"0000", "descriptor 0: the buffer pointer", errors);
      check(getf(16#2000#, 4) = x"0000", "descriptor 0: sequence 0", errors);
      check(getf(16#2000#, 6) = x"0000", "descriptor 0: in_use cleared", errors);
      rdreg(16#0E#, v); check(v = x"2020", "CRDA moved to descriptor 1", errors);
      check(getb(16#4000#) = x"08" and getb(16#4005#) = x"35" and getb(16#4006#) = x"16" and getb(16#400E#) = x"00" and getb(16#4010#) = x"02" and getb(16#403F#) = x"CC",
            "the frame's bytes landed at $4000 (dst, src, payload, FCS)", errors);
      rdreg(16#0F#, v); check(v = x"4040", "CRBA0 advanced by the padded length", errors);
      rdreg(16#11#, v); check(v = x"03E0", "RBWC0 down by 32 words", errors);
      rdreg(16#2B#, v); check(v = x"0001", "RSC counted", errors);
      t := dc_wr;
      check(t >= 16 + 6, "every DMA write asked the island for coherency first (" & integer'image(t) & ")", errors);
      wr(5, x"7FFF");

      -- a frame for someone else: dropped
      inject(x"0011223344AA", 46);
      wait for 20 us;
      rdreg(5, v); check(v(10) = '0', "a foreign frame raises nothing", errors);
      rdreg(16#0E#, v); check(v = x"2020", "... and moves no descriptor", errors);

      -- a broadcast with BRD: descriptor 1, then EOL -> RDE
      wr(2, x"2000");
      inject(x"FFFFFFFFFFFF", 100);                           -- 118 bytes -> padded 120
      waitbit(5, 10, '1', "ISR.PKTRX for the broadcast", errors);
      rdreg(5, v); check(v(6) = '1', "ISR.RDE: the list ended", errors);
      check(getf(16#2020#, 0)(7) = '1' and getf(16#2020#, 0)(0) = '1', "descriptor 1: PRX and BC", errors);
      check(getf(16#2020#, 1) = x"0076", "descriptor 1: byte count 118", errors);
      check(getf(16#2020#, 2) = x"4040", "descriptor 1: the buffer pointer behind frame 0 (" & to_hstring(getf(16#2020#, 2)) & ")", errors);
      check(getf(16#2020#, 6) = x"FFFF", "descriptor 1: in_use kept (EOL)", errors);
      rdreg(16#0E#, v); check(v = x"2020", "CRDA stays on the EOL descriptor", errors);
      rdreg(16#0F#, v); check(v = x"40B8", "CRBA0 advanced by 120 (" & to_hstring(v) & ")", errors);
      wr(5, x"7FFF");
      -- the host links a third descriptor and the next frame goes there
      putf(16#2040#, 5, x"2041"); putf(16#2040#, 6, x"FFFF");
      putf(16#2020#, 5, x"2040");
      inject(C_MAC, 20);                                      -- 38 bytes: a runt below 64 -> dropped by the ring
      inject(C_MAC, 50);                                      -- 68 bytes
      waitbit(5, 10, '1', "ISR.PKTRX after the host extended the list", errors);
      check(getf(16#2020#, 6) = x"0000", "descriptor 1: in_use cleared when the list went on", errors);
      check(getf(16#2040#, 1) = x"0044", "descriptor 2: byte count 68 (" & to_hstring(getf(16#2040#, 1)) & ")", errors);
      rdreg(16#0E#, v); check(v = x"2040", "CRDA on descriptor 2", errors);
      rdreg(16#2B#, v); check(v = x"0003", "RSC = 3 (" & to_hstring(v) & ")", errors);
      wr(5, x"7FFF");

      -- transmit: two fragments, the second oddly aligned
      putf(16#6000#, 1, x"0000"); putf(16#6000#, 2, x"0046"); putf(16#6000#, 3, x"0002");
      putf(16#6000#, 4, x"7000"); putf(16#6000#, 5, x"0000"); putf(16#6000#, 6, x"001E");   -- 30 bytes at $7000
      putf(16#6000#, 7, x"7101"); putf(16#6000#, 8, x"0000"); putf(16#6000#, 9, x"0028");   -- 40 bytes at $7101
      putf(16#6000#, 10, x"6001");                                                            -- link: EOL
      for i in 0 to 29 loop putb(16#7000# + i, std_logic_vector(to_unsigned(16#A0# + i, 8))); end loop;
      for i in 0 to 39 loop putb(16#7101# + i, std_logic_vector(to_unsigned(16#40# + i, 8))); end loop;
      wr(0, x"0002");
      waitbit(5, 9, '1', "ISR.TXDN", errors);
      rdreg(0, v); check(v(1) = '0', "CR.TXP clear", errors);
      check(tx_frames = 1 and tx_cap_n = 70, "the MAC sent one frame of 70 bytes (" & integer'image(tx_cap_n) & ")", errors);
      check(tx_cap(0) = x"A0" and tx_cap(29) = x"BD" and tx_cap(30) = x"40" and tx_cap(69) = x"67", "the fragments' bytes in order", errors);
      check(getf(16#6000#, 0)(0) = '1', "the descriptor's status: PTX", errors);
      rdreg(3, v); check(v(0) = '1', "TCR.PTX", errors);
      rdreg(16#07#, v); check(v = x"6000", "CTDA = the EOL link's target (" & to_hstring(v) & ")", errors);
      wr(5, x"7FFF");

      -- (sonic-coh) TXP twice while the list runs: one frame, the second command is not lost
      -- and not doubled; then a descriptor at the EOL link's target and TXP: it goes alone
      putf(16#6000#, 10, x"6201");                                                            -- A's link: $6200, EOL
      wr(0, x"0002");
      wait for 300 ns;
      wr(0, x"0002");
      waitbit(5, 9, '1', "ISR.TXDN after TXP twice", errors);
      check(tx_frames = 2, "one frame for the two commands (" & integer'image(tx_frames) & ")", errors);
      rdreg(0, v); check(v(1) = '0', "CR.TXP clear after it", errors);
      rdreg(16#07#, v); check(v = x"6200", "CTDA at the appended slot (" & to_hstring(v) & ")", errors);
      wr(5, x"7FFF");
      putf(16#6200#, 1, x"0000"); putf(16#6200#, 2, x"0040"); putf(16#6200#, 3, x"0001");
      putf(16#6200#, 4, x"7300"); putf(16#6200#, 5, x"0000"); putf(16#6200#, 6, x"0040");   -- 64 bytes at $7300
      putf(16#6200#, 7, x"6201");                                                            -- link: itself, EOL
      for i in 0 to 63 loop putb(16#7300# + i, std_logic_vector(to_unsigned(16#C0# + i, 8))); end loop;
      wr(0, x"0002");
      waitbit(5, 9, '1', "ISR.TXDN for the appended descriptor", errors);
      check(tx_frames = 3 and tx_cap_n = 64 and tx_cap(0) = x"C0", "the appended frame went alone (" & integer'image(tx_frames) & ", " & integer'image(tx_cap_n) & ")", errors);
      wr(5, x"7FFF");

      -- loopback (RCR LB0): the same descriptor again; the frame comes back through the ring into
      -- descriptor 2's successor (link it first), with LBK in its status, nothing on the wire
      putf(16#2060#, 5, x"2061"); putf(16#2060#, 6, x"FFFF");
      putf(16#2040#, 5, x"2060");
      putf(16#6000#, 10, x"6001"); wr(16#07#, x"6000");            -- (the list of $6000 alone again, CTDA back on it)
      putf(16#6000#, 0, x"0000");
      putb(16#7000#, x"08"); putb(16#7001#, x"00"); putb(16#7002#, x"07");  -- the frame's destination = our address
      putb(16#7003#, x"4D"); putb(16#7004#, x"36"); putb(16#7005#, x"35");
      wr(2, x"2200");                                                        -- BRD, LB0
      inject(x"FFFFFFFFFFFF", 100);                           -- sonic-lbwire: a wire broadcast in loopback mode is not heard
      wait for 20 us;
      rdreg(5, v); check(v(10) = '0', "a wire broadcast in loopback mode raises nothing", errors);
      wr(0, x"0002");
      waitbit(5, 9, '1', "ISR.TXDN in loopback", errors);
      waitbit(5, 10, '1', "ISR.PKTRX: the frame came back", errors);
      check(tx_frames = 3, "nothing went to the wire", errors);                       -- (3 frames before this test)
      check(getf(16#2060#, 0)(1) = '1' and getf(16#2060#, 0)(0) = '1', "descriptor 3: PRX and LBK", errors);
      check(getf(16#2060#, 1) = x"004A", "descriptor 3: 70 + 4 bytes", errors);
      rdreg(3, v); check(v(7) = '1', "TCR.CRSL in loopback", errors);
      rdreg(16#2B#, v); check(v = x"0004", "RSC = 4: the echo, not the wire broadcast (" & to_hstring(v) & ")", errors);
      check(getb(16#40FC#) = x"08" and getb(16#40FC# + 6) = x"A6", "the looped bytes landed behind the third frame's ($40FC)", errors);
      wr(2, x"2000"); wr(5, x"7FFF");

      -- sonic-stale2 (2026-11-17): the board's sequence - a session that received frames, then
      -- the Macintosh's reset (the MAC side keeps its clock and its ring pointer), then the
      -- driver's open with the loopback self-test: the echo must be the ONE frame delivered,
      -- nothing from before the reset, nothing twice
      inject(C_MAC, 46); inject(C_MAC, 46);                   -- two more frames delivered before the reset
      wait for 60 us;
      wr(5, x"7FFF");
      t := to_integer(unsigned(dbg(7 downto 0)));             -- frames received so far
      rst <= '1'; wait for 200 ns; rst <= '0'; wait for 200 ns;
      wr(0, x"0080");                                         -- the system resets the chip (RST)
      wr(1, x"A032");                                         -- the driver's open, as the first one: DCR in reset,
      wr(0, x"0000");                                         -- leaving reset, the descriptor areas (a fresh RDA list),
      waitbit(0, 7, '0', "RST clear after the reset sequence", errors);
      wr(16#0D#, x"0000"); wr(16#0E#, x"2080");
      putf(16#2080#, 5, x"2081"); putf(16#2080#, 6, x"FFFF");
      wr(16#14#, x"0000"); wr(16#15#, x"1000"); wr(16#16#, x"1040"); wr(16#17#, x"1000"); wr(16#18#, x"1040");
      wr(16#07#, x"6000"); wr(16#06#, x"0000");
      wr(16#26#, x"3000"); wr(16#27#, x"0001"); wr(16#04#, x"7FFF");
      wr(0, x"0200"); waitbit(0, 9, '0', "LCAM after the reset", errors);   -- the CAM again (CE was cleared)
      wr(0, x"0100"); waitbit(0, 8, '0', "RRRA after the reset", errors);
      wr(0, x"0008");                                         -- RXEN (before the loopback, as the driver)
      wr(2, x"2200");                                         -- BRD, LB0
      putf(16#6000#, 0, x"0000"); wr(0, x"0002");             -- the loopback frame
      waitbit(5, 10, '1', "ISR.PKTRX: the echo after the reset", errors);
      wait for 60 us;
      check(to_integer(unsigned(dbg(7 downto 0))) = t + 1, "exactly ONE frame delivered after the reset: the echo (" & integer'image(to_integer(unsigned(dbg(7 downto 0))) - t) & ")", errors);
      check(getf(16#2080#, 0)(1) = '1' and getf(16#2080#, 0)(0) = '1', "the echo's descriptor: PRX and LBK", errors);
      check(getf(16#2080#, 1) = x"004A", "the echo's byte count 74", errors);
      rdreg(5, v); check(v(4) = '0', "no RBAE", errors);
      wr(2, x"2000"); wr(5, x"7FFF");

      -- sonic-txcfg (2026-11-24): the transmit's FIRST descriptor read (the config word, TCR bits
      -- 15..12) went to the PREVIOUS descriptor base (f_base was assigned in the same clock as the
      -- read): after an LCAM that is the CAM descriptor + 16, whose "field 1" is whatever follows it
      -- in memory - in the ROM driver's block the RRA's first buffer pointer, and its bit 13 is
      -- CRCI, so the echo lost its last 4 data bytes and the open's self-test failed on every boot
      -- where that address had bit 13 set (the per-boot dice of 2026-11-07..23)
      putf(16#3010#, 1, x"2000");                             -- behind the CAM descriptor: a word with bit 13 set
      wr(0, x"0200"); waitbit(0, 9, '0', "LCAM right before the loopback frame", errors);
      putf(16#20A0#, 5, x"20A1"); putf(16#20A0#, 6, x"FFFF"); -- one more RDA descriptor for this echo,
      putf(16#2080#, 5, x"20A0");                              -- linked behind the last one (its EOL bit cleared, as the driver does)
      wr(2, x"2200");                                         -- BRD, LB0
      putf(16#6000#, 0, x"0000"); wr(0, x"0002");             -- the loopback frame (config word 0: no CRCI)
      waitbit(5, 10, '1', "ISR.PKTRX: the echo after an LCAM", errors);
      wait for 60 us;
      check(getf(16#20A0#, 1) = x"004A", "the echo's byte count 74 after an LCAM (" & to_hstring(getf(16#20A0#, 1)) & ")", errors);
      rdreg(3, v); check(v(13) = '0', "TCR.CRCI clear: the config word came from the transmit descriptor", errors);
      wr(2, x"2000"); wr(5, x"7FFF");

      -- the watchdog: 10 ticks of 200 ns
      wr(16#29#, x"000A"); wr(16#2A#, x"0000");
      wr(0, x"0020");                                         -- ST
      waitbit(5, 7, '1', "ISR.TC after the timer ran down", errors);
      wr(0, x"0010");                                         -- STP

      -- HTX reads back set until the next TXP (the ROM driver polls for it), sonic-coh

      wr(0, x"0001");

      rdreg(0, v); check(v(0) = '1', "HTX stays set in the CR", errors);

      wr(0, x"0002");

      wait for 2 us;

      rdreg(0, v); check(v(0) = '0', "... until a TXP command", errors);

      wait for 40 us;

      wr(5, x"7FFF");


      check(rec_n = ack_n and ack_n > 50, "dma_o: one record per DMA access (" & integer'image(rec_n) & " of " & integer'image(ack_n) & ")", errors);
      check(rec_bad = 0, "dma_o records carry the access's address, kind and data", errors);

      if errors = 0 then report "PASS: tb_sonic"; else report "FAILED: tb_sonic, " & integer'image(errors) & " errors"; end if;
      wait;
   end process;
end architecture;
