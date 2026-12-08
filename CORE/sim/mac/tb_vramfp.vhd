----------------------------------------------------------------------------------
-- MegaMac: mac_vramfp.vhd (the VRAM through the fast port) in front of the real
-- mac_vexp.vhd and rtg_vram.vhd, with a HyperRAM model on the Avalon side (2026-10-27).
-- Checks: a fast longword write lands as the right bytes in the right words, a byte
-- write touches one lane, a fast read returns the longword in every lane, a RAM request
-- the CPU's own 16-bit port works between fast accesses, and the request/ack toggles
-- stay consistent back to back.
----------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_vramfp is
end entity;

architecture sim of tb_vramfp is
   constant C_BASE   : natural := 16#200000#;
   signal clk        : std_logic := '0';
   signal rst        : std_logic := '1';
   -- the fast port
   signal fp_req, fp_we, fp_ack : std_logic := '0';
   signal fp_addr    : std_logic_vector(25 downto 2) := (others => '0');
   signal fp_be      : std_logic_vector(3 downto 0) := (others => '0');
   signal fp_wdata   : std_logic_vector(31 downto 0) := (others => '0');
   signal fp_rdata   : std_logic_vector(31 downto 0);
   signal fp_rline   : std_logic_vector(127 downto 0);
   signal fp_line    : std_logic := '0';
   signal fp_wr, fp_wfull : std_logic := '0';          -- the fire-and-forget strobe and its backpressure (vramff)
   -- the CPU's port
   signal c_sel, c_we, c_lds_n, c_uds_n, c_ready : std_logic := '0';
   signal c_addr     : std_logic_vector(21 downto 1) := (others => '0');
   signal c_wdata, c_rdata : std_logic_vector(15 downto 0) := (others => '0');
   -- block -> expander -> adapter
   signal v_sel, v_we, v_lds_n, v_uds_n, v_ready, x_sel, x_we, x_lds_n, x_uds_n, x_ready, wr : std_logic;
   signal v_strm, v_ready_c, x_strm, x_ready_c : std_logic;
   signal depth      : std_logic_vector(1 downto 0) := "00";
   signal wr_count   : natural := 0;
   signal acc_wr, acc_rd : std_logic;
   signal lf_req, lf_valid, lf_done, lf_half, lf_a4, lf_take : std_logic;
   signal lf_addr : std_logic_vector(21 downto 5);
   signal lf_data : std_logic_vector(15 downto 0);
   signal acc_wr_n, acc_rd_n : natural := 0;
   signal v_addr, x_addr : std_logic_vector(21 downto 1);
   signal v_wdata, v_rdata, x_wdata, x_rdata : std_logic_vector(15 downto 0);
   -- Avalon
   signal avm_write, avm_read, avm_rdv, avm_wait : std_logic := '0';
   signal avm_addr   : std_logic_vector(31 downto 0);
   signal avm_wdata, avm_rdata : std_logic_vector(15 downto 0) := (others => '0');
   signal avm_be     : std_logic_vector(1 downto 0);
   signal avm_burst  : std_logic_vector(7 downto 0);
   type t_mem is array (0 to 4095) of std_logic_vector(15 downto 0);
   signal mem        : t_mem := (others => x"0000");
   signal errors     : natural := 0;

   procedure check(cond : boolean; msg : string; signal e : inout natural) is
   begin
      if not cond then report "FAIL: " & msg severity error; e <= e + 1;
      else report "ok: " & msg; end if;
   end procedure;
begin
   clk <= not clk after 17.6 ns;   -- 28.4 MHz

   dut : entity work.mac_vramfp
      port map (clk_i => clk, rst_i => rst,
         fpv_req_i => fp_req, fp_we_i => fp_we, fp_addr_i => fp_addr, fp_be_i => fp_be, fp_wdata_i => fp_wdata,
         fpv_rdata_o => fp_rdata, fpv_rline_o => fp_rline, fpv_ack_o => fp_ack, fp_line_i => fp_line,
         fpv_wr_i => fp_wr, fpv_wfull_o => fp_wfull,
         c_sel_i => c_sel, c_we_i => c_we, c_addr_i => c_addr, c_lds_n_i => c_lds_n, c_uds_n_i => c_uds_n,
         c_data_i => c_wdata, c_data_o => c_rdata, c_ready_o => c_ready,
         v_sel_o => v_sel, v_we_o => v_we, v_addr_o => v_addr, v_lds_n_o => v_lds_n, v_uds_n_o => v_uds_n,
         v_data_o => v_wdata, v_data_i => v_rdata, v_ready_i => v_ready, v_strm_o => v_strm, v_ready_c_i => v_ready_c, wr_o => wr,
         acc_wr_o => acc_wr, acc_rd_o => acc_rd, inval_i => '0',
         lf_req_o => lf_req, lf_addr_o => lf_addr, lf_half_o => lf_half, lf_a4_o => lf_a4, lf_take_i => lf_take, lf_data_i => lf_data, lf_valid_i => lf_valid, lf_done_i => lf_done);

   vexp : entity work.mac_vexp
      generic map (G_SHADOW => to_unsigned(16#1000#, 22))
      port map (clk_i => clk, rst_i => rst, depth_i => depth, base_i => (others => '0'), stride_i => std_logic_vector(to_unsigned(64, 14)),
         size_i => std_logic_vector(to_unsigned(64 * 8, 22)), pitch_i => std_logic_vector(to_unsigned(1024, 14)),
         c_sel_i => v_sel, c_we_i => v_we, c_addr_i => v_addr, c_lds_n_i => v_lds_n, c_uds_n_i => v_uds_n,
         c_data_i => v_wdata, c_data_o => v_rdata, c_ready_o => v_ready, c_strm_i => v_strm, c_ready_c_o => v_ready_c,
         v_sel_o => x_sel, v_we_o => x_we, v_addr_o => x_addr, v_lds_n_o => x_lds_n, v_uds_n_o => x_uds_n,
         v_data_o => x_wdata, v_data_i => x_rdata, v_ready_i => x_ready, v_strm_o => x_strm, v_ready_c_i => x_ready_c);

   vram : entity work.rtg_vram
      generic map (G_BASE_WORD => C_BASE)
      port map (clk_i => clk, rst_i => rst,
         sel_i => x_sel, we_i => x_we, addr_i => x_addr, lds_n_i => x_lds_n, uds_n_i => x_uds_n,
         data_i => x_wdata, data_o => x_rdata, ready_o => x_ready, inval_i => '0', strm_i => x_strm, ready_c_o => x_ready_c,
         lf_req_i => lf_req, lf_addr_i => lf_addr, lf_half_i => lf_half, lf_a4_i => lf_a4, lf_take_o => lf_take, lf_data_o => lf_data, lf_valid_o => lf_valid, lf_done_o => lf_done,
         avm_write_o => avm_write, avm_read_o => avm_read, avm_address_o => avm_addr, avm_writedata_o => avm_wdata,
         avm_byteenable_o => avm_be, avm_burstcount_o => avm_burst, avm_readdata_i => avm_rdata,
         avm_readdatavalid_i => avm_rdv, avm_waitrequest_i => avm_wait);

   p_wr : process (clk) begin
      if rising_edge(clk) then
         if wr = '1' then wr_count <= wr_count + 1; end if;
         if acc_wr = '1' then acc_wr_n <= acc_wr_n + 1; end if;
         if acc_rd = '1' then acc_rd_n <= acc_rd_n + 1; end if;
      end if;
   end process;

   -- the HyperRAM model: writes land at once; a read burst answers one word a clock from two clocks on
   p_mem : process (clk)
      variable w  : std_logic_vector(15 downto 0);
      variable rd_left : natural := 0;
      variable rd_addr : natural := 0;
      variable d1, d2  : natural := 0;    -- a two-clock pipeline of "words to deliver"
      variable p_left, p_addr : natural := 0;   -- a second read command queued while a burst is delivered (prefetch round 2: the FIFO holds it)
   begin
      if rising_edge(clk) then
         avm_rdv <= '0';
         if avm_write = '1' then
            w := mem(to_integer(unsigned(avm_addr)) - C_BASE);
            if avm_be(0) = '1' then w(7 downto 0) := avm_wdata(7 downto 0); end if;
            if avm_be(1) = '1' then w(15 downto 8) := avm_wdata(15 downto 8); end if;
            mem(to_integer(unsigned(avm_addr)) - C_BASE) <= w;
         end if;
         if avm_read = '1' and rd_left = 0 then
            rd_left := to_integer(unsigned(avm_burst)); rd_addr := to_integer(unsigned(avm_addr)) - C_BASE;
         elsif rd_left > 0 then
            if avm_read = '1' then                       -- a read behind the burst: queued, as the FIFO does
               p_left := to_integer(unsigned(avm_burst)); p_addr := to_integer(unsigned(avm_addr)) - C_BASE;
            end if;
            avm_rdata <= mem(rd_addr); avm_rdv <= '1';
            rd_addr := rd_addr + 1; rd_left := rd_left - 1;
            if rd_left = 0 and p_left > 0 then rd_left := p_left; rd_addr := p_addr; p_left := 0; end if;
         end if;
      end if;
   end process;

   p_test : process
      variable clk_n : natural;
      procedure fast(we : std_logic; a : natural; be : std_logic_vector(3 downto 0); d : std_logic_vector(31 downto 0)) is
         variable t : natural := 0;
      begin
         wait until rising_edge(clk);
         fp_we <= we; fp_be <= be; fp_wdata <= d;
         fp_addr <= '1' & "000" & std_logic_vector(to_unsigned(a, 22)(21 downto 2));
         fp_req <= not fp_req;
         loop
            wait until rising_edge(clk); t := t + 1;
            exit when fp_ack = fp_req or t > 200;
         end loop;
         check(t <= 200, "the request was acknowledged after " & integer'image(t) & " clocks", errors);
      end procedure;
      -- N longword writes from byte address a on, issued like the island does: the next request
      -- in the second clock after the ack; returns the clocks from the first request to the last ack
      procedure burst(a : natural; n : natural; variable clocks : out natural) is
         variable t : natural := 0;
      begin
         wait until rising_edge(clk);
         for i in 0 to n - 1 loop
            fp_we <= '1'; fp_be <= "1111"; fp_wdata <= std_logic_vector(to_unsigned(16#A0# + i, 8)) & std_logic_vector(to_unsigned(i, 8)) & std_logic_vector(to_unsigned(i, 8)) & std_logic_vector(to_unsigned(i, 8));
            fp_addr <= '1' & "000" & std_logic_vector(to_unsigned(a + 4 * i, 22)(21 downto 2));
            fp_req <= not fp_req;
            loop
               wait until rising_edge(clk); t := t + 1;
               exit when fp_ack = fp_req or t > 2000;
            end loop;
            wait until rising_edge(clk); t := t + 1;
         end loop;
         clocks := t;
      end procedure;
      -- N longword writes from byte address a on as fire-and-forget strobes, issued like the
      -- island does: one a clock, none in a clock that starts with the flag up (the strobe is
      -- registered: it reaches the block a clock after the decision); returns the clocks from
      -- the first strobe to the last
      procedure ffburst(a : natural; n : natural; variable clocks : out natural) is
         variable t : natural := 0;
         variable i : natural := 0;
      begin
         wait until rising_edge(clk);
         while i < n loop
            if fp_wfull = '0' then
               fp_we <= '1'; fp_be <= "1111"; fp_wdata <= std_logic_vector(to_unsigned(16#A0# + i, 8)) & std_logic_vector(to_unsigned(i, 8)) & std_logic_vector(to_unsigned(i, 8)) & std_logic_vector(to_unsigned(i, 8));
               fp_addr <= '1' & "000" & std_logic_vector(to_unsigned(a + 4 * i, 22)(21 downto 2));
               fp_wr <= '1';
               i := i + 1;
            else
               fp_wr <= '0';
            end if;
            wait until rising_edge(clk); t := t + 1;
         end loop;
         fp_wr <= '0';
         clocks := t;
      end procedure;
      procedure cpu(we : std_logic; wa : natural; lds_n, uds_n : std_logic; d : std_logic_vector(15 downto 0)) is
         variable t : natural := 0;
      begin
         wait until rising_edge(clk);
         c_sel <= '1'; c_we <= we; c_addr <= std_logic_vector(to_unsigned(wa, 21)); c_lds_n <= lds_n; c_uds_n <= uds_n; c_wdata <= d;
         loop
            wait until rising_edge(clk); t := t + 1;
            exit when c_ready = '1' or t > 200;
         end loop;
         check(t <= 200, "the CPU's access was answered", errors);
         c_sel <= '0';
         wait until rising_edge(clk);
      end procedure;
   begin
      wait for 200 ns; rst <= '0'; wait for 100 ns;

      -- 1: a fast longword write at VRAM byte $100: bytes 11 22 33 44
      fast('1', 16#100#, "1111", x"11223344");
      wait for 400 ns;
      check(mem(16#80#) = x"2211", "word 0 of the longword: even byte 11 in lane 0, odd 22 in lane 1", errors);
      check(mem(16#81#) = x"4433", "word 1: 33 / 44", errors);
      -- 2: a byte write of the byte at +1 (fp_be(2)) only
      fast('1', 16#100#, "0100", x"00AA0000");
      wait for 400 ns;
      check(mem(16#80#) = x"AA11" and mem(16#81#) = x"4433", "a byte write touches one lane", errors);
      -- 3: a write with the first word's strobes off: only word 1
      fast('1', 16#100#, "0011", x"0000BBCC");
      wait for 400 ns;
      check(mem(16#80#) = x"AA11" and mem(16#81#) = x"CCBB", "a write skipping word 0", errors);
      -- 4: a fast read of the longword: 11 AA BB CC in every lane
      fast('0', 16#100#, "1111", x"00000000");
      check(fp_rdata = x"11AABBCC", "a fast read: 11AABBCC", errors);
      -- 6: the CPU's own port between fast accesses: a word write and a read back
      cpu('1', 16#90#, '0', '0', x"5678");
      wait for 300 ns;
      check(mem(16#90#) = x"5678", "the CPU's 16-bit write went through", errors);
      cpu('0', 16#90#, '0', '0', x"0000");
      check(c_rdata = x"5678", "the CPU's 16-bit read came back", errors);
      -- 7: back to back: write, read, write, read - the toggles stay consistent
      fast('1', 16#200#, "1111", x"DEADBEEF");
      fast('0', 16#200#, "1111", x"00000000");
      check(fp_rdata = x"DEADBEEF", "a fast read right behind its write", errors);
      fast('1', 16#204#, "1111", x"01020304");
      fast('0', 16#204#, "1111", x"00000000");
      check(fp_rdata = x"01020304", "and the next pair too", errors);

      -- 7b: a burst of 16 longwords at $400: the acks come at once, the words stream out
      burst(16#400#, 16, clk_n);
      report "a 16-longword burst: " & integer'image(clk_n) & " clocks to the last ack";
      check(clk_n < 16 * 5, "the burst's acks took less than 5 clocks a longword (" & integer'image(clk_n) & ")", errors);
      fast('0', 16#43C#, "1111", x"00000000");
      check(fp_rdata = x"AF0F0F0F", "a read behind the burst waits for it: the last longword", errors);
      fast('0', 16#400#, "1111", x"00000000");
      check(fp_rdata = x"A0000000", "the first longword of the burst", errors);
      -- 7c: 120 longwords: the queue fills (16 entries; the drain is a clock a longword slower
      --     than the island's issue) and the island's requests wait for slots
      burst(16#800#, 120, clk_n);
      report "a 120-longword burst: " & integer'image(clk_n) & " clocks to the last ack";
      wait for 5 us;                                       -- the queue drains after the last ack
      for i in 0 to 119 loop                               -- byte $800 = VRAM word $400; a word = odd byte & even byte
         if mem(16#400# + 2 * i) /= std_logic_vector(to_unsigned(i, 8)) & std_logic_vector(to_unsigned(16#A0# + i, 8)) then
            check(false, "burst word " & integer'image(i) & " landed", errors);
         end if;
      end loop;
      -- 7d: the read cache: the first read of a block fetches it (a miss), the next in the
      --     same block is answered from the line; a queued write updates the line
      fast('0', 16#830#, "1111", x"00000000");             -- (the 120-burst's data: longword 12)
      check(fp_rdata = x"AC0C0C0C", "a read that misses fetches its block", errors);
      fast('0', 16#834#, "1111", x"00000000");
      check(fp_rdata = x"AD0D0D0D", "a read in the same block hits", errors);
      fast('1', 16#834#, "1111", x"CAFEBABE");
      fast('0', 16#834#, "1111", x"00000000");
      check(fp_rdata = x"CAFEBABE", "a write updates the line: the read behind it hits with the new data", errors);
      fast('1', 16#834#, "0100", x"00EE0000");
      fast('0', 16#834#, "1111", x"00000000");
      check(fp_rdata = x"CAEEBABE", "a byte write updates one byte of the line", errors);
      cpu('1', 16#41A#, '0', '0', x"5678");                -- the CPU's 16-bit port writes word 0 of $834: every line dropped
      wait for 300 ns;
      fast('0', 16#834#, "1111", x"00000000");
      check(fp_rdata = x"7856BABE", "a write by the 16-bit port drops the lines: the read fetches again", errors);
      -- 7e: line fills (the 68040's data cache in write-through mode, vramwt): 16 bytes at once,
      --     the first longword in the top bits; a hit from the cache, a miss fetched
      fp_line <= '1';
      fast('0', 16#830#, "1111", x"00000000");             -- the block fetched in 7d (hit)
      check(fp_rline = x"AC0C0C0C" & x"7856BABE" & x"AE0E0E0E" & x"AF0F0F0F", "a line fill answered from the cache: longwords 12..15 (13 as 7d left it)", errors);
      fast('0', 16#8A0#, "1111", x"00000000");             -- longwords 40..43: a miss
      check(fp_rline = x"C8282828" & x"C9292929" & x"CA2A2A2A" & x"CB2B2B2B", "a line fill that misses fetches its block", errors);
      fp_line <= '0';
      check(acc_wr_n = 1 + 1 + 1 + 2 + 16 + 120 + 2 and acc_rd_n = 1 + 2 + 2 + 5 + 2, "the counters saw the requests (" & integer'image(acc_wr_n) & " writes, " & integer'image(acc_rd_n) & " reads)", errors);

      -- 7f: fire-and-forget writes (vramff): 16 strobes go in at one a clock, nothing acknowledged;
      --     a read behind them waits for the drain; 120 strobes: the flag holds the issue while the
      --     queue is nearly full, nothing is lost (the block's assertion would stop the run)
      ffburst(16#C00#, 16, clk_n);
      report "16 fire-and-forget writes: " & integer'image(clk_n) & " clocks";
      check(clk_n <= 18, "16 strobes went in at one a clock (" & integer'image(clk_n) & ")", errors);
      fast('0', 16#C3C#, "1111", x"00000000");
      check(fp_rdata = x"AF0F0F0F", "a read behind the strobes waits for them: the last longword", errors);
      ffburst(16#1000#, 120, clk_n);
      report "120 fire-and-forget writes: " & integer'image(clk_n) & " clocks";
      check(clk_n < 120 * 3, "120 strobes took less than 3 clocks a longword (" & integer'image(clk_n) & ")", errors);
      wait for 5 us;
      for i in 0 to 119 loop
         if mem(16#800# + 2 * i) /= std_logic_vector(to_unsigned(i, 8)) & std_logic_vector(to_unsigned(16#A0# + i, 8)) then
            check(false, "fire-and-forget word " & integer'image(i) & " landed", errors);
         end if;
      end loop;
      -- a strobe with a read toggled in the next clock (the island pops the read right behind the
      -- write): the read sees the write
      wait until rising_edge(clk);
      fp_we <= '1'; fp_be <= "1111"; fp_wdata <= x"13579BDF"; fp_addr <= '1' & "000" & std_logic_vector(to_unsigned(16#1200#, 22)(21 downto 2)); fp_wr <= '1';
      wait until rising_edge(clk);
      fp_wr <= '0'; fp_we <= '0'; fp_req <= not fp_req;
      clk_n := 0;
      loop
         wait until rising_edge(clk); clk_n := clk_n + 1;
         exit when fp_ack = fp_req or clk_n > 200;
      end loop;
      check(fp_rdata = x"13579BDF", "a read toggled the clock after a strobe sees the write", errors);
      -- a strobe into a line the cache holds updates the line: the read hits with the new data
      fast('0', 16#1204#, "1111", x"00000000");            -- (the block of $1200 is in the cache now; $1204 was never written)
      check(fp_rdata = x"00000000", "the longword behind it is still blank", errors);
      wait until rising_edge(clk);
      fp_we <= '1'; fp_be <= "0011"; fp_wdata <= x"0000EEFF"; fp_addr <= '1' & "000" & std_logic_vector(to_unsigned(16#1204#, 22)(21 downto 2)); fp_wr <= '1';
      wait until rising_edge(clk);
      fp_wr <= '0'; fp_we <= '0';
      fast('0', 16#1204#, "1111", x"00000000");
      check(fp_rdata = x"0000EEFF", "a strobe updates the cached line: the read hits with the new bytes (" & to_hstring(fp_rdata) & ")", errors);
      check(acc_wr_n = 1 + 1 + 1 + 2 + 16 + 120 + 2 + 16 + 120 + 2 and acc_rd_n = 1 + 2 + 2 + 5 + 2 + 1 + 1 + 2, "the counters saw the strobes too (" & integer'image(acc_wr_n) & " writes, " & integer'image(acc_rd_n) & " reads)", errors);

      -- 8: the 1-bit screen (the expander on): a fast write of the first screen word mirrors 16 shadow
      --    bytes at $1000 (word $800..): AA55 -> even byte AA = pixels 1010..., odd 55 = 0101...
      depth <= "01"; wait for 100 ns;
      fast('1', 16#0#, "1100", x"AA550000");
      wait for 3 us;
      check(mem(16#0#) = x"55AA", "the packed word itself", errors);
      check(mem(16#800#) = x"0001" and mem(16#801#) = x"0001" and mem(16#804#) = x"0100", "the shadow bytes of AA then 55 (palette indices)", errors);
      check(wr_count >= 8, "the write count saw the words (" & integer'image(wr_count) & ")", errors);
      depth <= "00";

      -- 9 (MISLINE, 2026-10-30): the CPU's 16-bit port right behind fire-and-forget strobes - a
      --    misaligned longword's two word cycles through the adapter while the queue still drains
      --    (the ROM's Sad Mac fill: longwords at 2 mod 4 into the 1-bit screen)
      depth <= "01"; wait for 100 ns;
      ffburst(16#1400#, 16, clk_n);
      cpu('1', 16#A13#, '0', '0', x"FFFF");                -- byte $1426: the burst wrote these words first
      cpu('1', 16#A14#, '0', '0', x"FFFF");
      wait for 5 us;
      check(mem(16#A13#) = x"FFFF" and mem(16#A14#) = x"FFFF", "two 16-bit port writes behind a burst land after it (" & to_hstring(mem(16#A13#)) & " " & to_hstring(mem(16#A14#)) & ")", errors);
      check(mem(16#A12#) = x"09A9" and mem(16#A15#) = x"0A0A", "the burst's neighbours are untouched (" & to_hstring(mem(16#A12#)) & " " & to_hstring(mem(16#A15#)) & ")", errors);
      depth <= "00";

      if errors = 0 then report "PASS: tb_vramfp"; else report "FAILED: tb_vramfp, " & integer'image(errors) & " errors"; end if;
      wait;
   end process;
end architecture;
