----------------------------------------------------------------------------------
-- MegaMac: the whole VRAM chain under the ROM's drawing loops (the drawing round,
-- 2026-12-08): mac_vramfp -> mac_vexp -> rtg_vram -> avm_fifo (28.375 -> 100 MHz) ->
-- rtg_wcomb -> avm_arbit (the blitter's side idle) -> a HyperRAM model on the Avalon
-- side with the controller's timing (a read command: ~14 clocks to the first word,
-- a word a clock, 2 clocks of recovery; a write burst: ~10 clocks before the first
-- word is taken, then a word a clock; one transaction at a time, as hyperram_ctrl).
-- The island side is driven as the island does it: a line read is a toggled request
-- (fp_line) answered on fpv_rline, a write a fire-and-forget strobe under fpv_wfull.
-- Each loop shape reports bus clocks an iteration; ISL = the island's own round trip
-- (the CDC of a read, ~9 bus clocks) is NOT in the numbers, nor the core's work.
----------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_vchain is
   generic (
      G_RD_LAT  : natural := 14;     -- HyperRAM clocks from the accepted read to its first word
      G_WR_LAT  : natural := 10;     -- ... from the accepted write to its first word taken
      G_BODY    : natural := 3       -- the core's clocks between the answer and the RMW write, and after it
   );
end entity;

architecture sim of tb_vchain is
   constant C_BASE : natural := 16#200000#;   -- the VRAM's HyperRAM word base
   signal clk  : std_logic := '0';            -- 28.375 MHz
   signal hclk : std_logic := '0';            -- 100 MHz
   signal rst  : std_logic := '1';
   signal done : boolean := false;
   -- the fast port
   signal fp_req, fp_ack, fp_we, fp_line : std_logic := '0';
   signal fp_addr : std_logic_vector(25 downto 2) := (others => '0');
   signal fp_be   : std_logic_vector(3 downto 0) := "1111";
   signal fp_wdata, fp_rdata : std_logic_vector(31 downto 0) := (others => '0');
   signal fp_rline : std_logic_vector(127 downto 0);
   signal fp_wr, fp_wfull : std_logic := '0';
   -- the 16-bit port (the island's bus for what the fast port refuses: a misaligned longword, a word at 3 mod 4)
   signal c_sel, c_we, c_ready : std_logic := '0';
   signal c_lds_n, c_uds_n : std_logic := '1';
   signal c_addr : std_logic_vector(21 downto 1) := (others => '0');
   signal c_wdata, c_rdata : std_logic_vector(15 downto 0) := (others => '0');
   -- vramfp -> expander -> adapter
   signal v_sel, v_we, v_lds_n, v_uds_n, v_ready, v_strm, v_ready_c : std_logic;
   signal v_addr : std_logic_vector(21 downto 1);
   signal v_wdata, v_rdata : std_logic_vector(15 downto 0);
   signal x_sel, x_we, x_lds_n, x_uds_n, x_ready, x_strm, x_ready_c : std_logic;
   signal x_addr : std_logic_vector(21 downto 1);
   signal x_wdata, x_rdata : std_logic_vector(15 downto 0);
   signal lf_req, lf_valid, lf_done, lf_half, lf_a4, lf_take : std_logic;
   signal lf_addr : std_logic_vector(21 downto 5);
   signal lf_data : std_logic_vector(15 downto 0);
   signal depth : std_logic_vector(1 downto 0) := "00";
   signal x_idle, vr_idle : std_logic;                         -- (pf-coh) the expander's and the adapter's idle
   -- Avalon: adapter -> fifo (28 MHz side)
   signal a_write, a_read, a_rdv, a_wait : std_logic;
   signal a_addr : std_logic_vector(31 downto 0);
   signal a_wdata, a_rdata : std_logic_vector(15 downto 0);
   signal a_be : std_logic_vector(1 downto 0);
   signal a_burst : std_logic_vector(7 downto 0);
   -- fifo -> wcomb (100 MHz)
   signal f_write, f_read, f_rdv, f_wait : std_logic;
   signal f_addr : std_logic_vector(31 downto 0);
   signal f_wdata, f_rdata : std_logic_vector(15 downto 0);
   signal f_be : std_logic_vector(1 downto 0);
   signal f_burst : std_logic_vector(7 downto 0);
   -- wcomb -> arbiter
   signal w_write, w_read, w_rdv, w_wait : std_logic;
   signal w_addr : std_logic_vector(31 downto 0);
   signal w_wdata, w_rdata : std_logic_vector(15 downto 0);
   signal w_be : std_logic_vector(1 downto 0);
   signal w_burst : std_logic_vector(7 downto 0);
   signal wc_idle : std_logic;
   -- arbiter -> HyperRAM model
   signal h_write, h_read, h_rdv, h_wait : std_logic;
   signal h_addr : std_logic_vector(31 downto 0);
   signal h_wdata, h_rdata : std_logic_vector(15 downto 0);
   signal h_be : std_logic_vector(1 downto 0);
   signal h_burst : std_logic_vector(7 downto 0);
   -- the memory (512 KB of VRAM words)
   type t_mem is array (0 to 262143) of std_logic_vector(15 downto 0);
   signal mem : t_mem := (others => x"0000");
   signal errors : natural := 0;
   signal hr_busy_n : natural := 0;          -- HyperRAM clocks the model was busy (its utilisation)
begin
   clk  <= not clk after 17.6 ns;
   hclk <= not hclk after 5 ns;

   dut : entity work.mac_vramfp
      port map (clk_i => clk, rst_i => rst,
         fpv_req_i => fp_req, fp_we_i => fp_we, fp_addr_i => fp_addr, fp_be_i => fp_be, fp_wdata_i => fp_wdata,
         fpv_rdata_o => fp_rdata, fpv_rline_o => fp_rline, fpv_ack_o => fp_ack, fp_line_i => fp_line,
         fpv_wr_i => fp_wr, fpv_wfull_o => fp_wfull,
         c_sel_i => c_sel, c_we_i => c_we, c_addr_i => c_addr, c_lds_n_i => c_lds_n, c_uds_n_i => c_uds_n,
         c_data_i => c_wdata, c_data_o => c_rdata, c_ready_o => c_ready,
         v_sel_o => v_sel, v_we_o => v_we, v_addr_o => v_addr, v_lds_n_o => v_lds_n, v_uds_n_o => v_uds_n,
         v_data_o => v_wdata, v_data_i => v_rdata, v_ready_i => v_ready, v_strm_o => v_strm, v_ready_c_i => v_ready_c, wr_o => open,
         acc_wr_o => open, acc_rd_o => open, inval_i => '0',
         lf_req_o => lf_req, lf_addr_o => lf_addr, lf_half_o => lf_half, lf_a4_o => lf_a4, lf_take_i => lf_take, lf_data_i => lf_data, lf_valid_i => lf_valid, lf_done_i => lf_done);

   vexp : entity work.mac_vexp
      generic map (G_SHADOW => to_unsigned(16#1000#, 22))
      port map (clk_i => clk, rst_i => rst, depth_i => depth, base_i => (others => '0'), stride_i => std_logic_vector(to_unsigned(64, 14)),
         size_i => std_logic_vector(to_unsigned(64 * 8, 22)), pitch_i => std_logic_vector(to_unsigned(1024, 14)),
         c_sel_i => v_sel, c_we_i => v_we, c_addr_i => v_addr, c_lds_n_i => v_lds_n, c_uds_n_i => v_uds_n,
         c_data_i => v_wdata, c_data_o => v_rdata, c_ready_o => v_ready, c_strm_i => v_strm, c_ready_c_o => v_ready_c,
         v_sel_o => x_sel, v_we_o => x_we, v_addr_o => x_addr, v_lds_n_o => x_lds_n, v_uds_n_o => x_uds_n,
         v_data_o => x_wdata, v_data_i => x_rdata, v_ready_i => x_ready, v_strm_o => x_strm, v_ready_c_i => x_ready_c, idle_o => x_idle);

   vram : entity work.rtg_vram
      generic map (G_BASE_WORD => C_BASE)
      port map (clk_i => clk, rst_i => rst,
         sel_i => x_sel, we_i => x_we, addr_i => x_addr, lds_n_i => x_lds_n, uds_n_i => x_uds_n,
         data_i => x_wdata, data_o => x_rdata, ready_o => x_ready, inval_i => '0', strm_i => x_strm, ready_c_o => x_ready_c,
         lf_req_i => lf_req, lf_addr_i => lf_addr, lf_half_i => lf_half, lf_a4_i => lf_a4, lf_take_o => lf_take, lf_data_o => lf_data, lf_valid_o => lf_valid, lf_done_o => lf_done, wr_idle_o => vr_idle,
         avm_write_o => a_write, avm_read_o => a_read, avm_address_o => a_addr, avm_writedata_o => a_wdata,
         avm_byteenable_o => a_be, avm_burstcount_o => a_burst, avm_readdata_i => a_rdata,
         avm_readdatavalid_i => a_rdv, avm_waitrequest_i => a_wait);

   fifo : entity work.avm_fifo
      generic map (G_WR_DEPTH => 16, G_RD_DEPTH => 32, G_FILL_SIZE => 1, G_ADDRESS_SIZE => 32, G_DATA_SIZE => 16)
      port map (s_clk_i => clk, s_rst_i => rst, s_avm_waitrequest_o => a_wait, s_avm_write_i => a_write, s_avm_read_i => a_read,
         s_avm_address_i => a_addr, s_avm_writedata_i => a_wdata, s_avm_byteenable_i => a_be, s_avm_burstcount_i => a_burst,
         s_avm_readdata_o => a_rdata, s_avm_readdatavalid_o => a_rdv,
         m_clk_i => hclk, m_rst_i => rst, m_avm_waitrequest_i => f_wait, m_avm_write_o => f_write, m_avm_read_o => f_read,
         m_avm_address_o => f_addr, m_avm_writedata_o => f_wdata, m_avm_byteenable_o => f_be, m_avm_burstcount_o => f_burst,
         m_avm_readdata_i => f_rdata, m_avm_readdatavalid_i => f_rdv);

   wcomb : entity work.rtg_wcomb
      port map (clk_i => hclk, rst_i => rst,
         s_avm_write_i => f_write, s_avm_read_i => f_read, s_avm_address_i => f_addr, s_avm_burstcount_i => f_burst,
         s_avm_writedata_i => f_wdata, s_avm_byteenable_i => f_be, s_avm_waitrequest_o => f_wait,
         s_avm_readdata_o => f_rdata, s_avm_readdatavalid_o => f_rdv,
         m_avm_write_o => w_write, m_avm_read_o => w_read, m_avm_address_o => w_addr, m_avm_writedata_o => w_wdata,
         m_avm_byteenable_o => w_be, m_avm_burstcount_o => w_burst, m_avm_readdata_i => w_rdata,
         m_avm_readdatavalid_i => w_rdv, m_avm_waitrequest_i => w_wait, flush_i => '0', idle_o => wc_idle);

   arb : entity work.avm_arbit
      generic map (G_PREFER_SWAP => false, G_FREQ_HZ => 100_000_000, G_ADDRESS_SIZE => 32, G_DATA_SIZE => 16)
      port map (clk_i => hclk, rst_i => rst,
         s0_avm_write_i => w_write, s0_avm_read_i => w_read, s0_avm_address_i => w_addr, s0_avm_writedata_i => w_wdata,
         s0_avm_byteenable_i => w_be, s0_avm_burstcount_i => w_burst, s0_avm_readdata_o => w_rdata,
         s0_avm_readdatavalid_o => w_rdv, s0_avm_waitrequest_o => w_wait,
         s1_avm_write_i => '0', s1_avm_read_i => '0', s1_avm_address_i => (others => '0'), s1_avm_writedata_i => (others => '0'),
         s1_avm_byteenable_i => "00", s1_avm_burstcount_i => x"01", s1_avm_readdata_o => open,
         s1_avm_readdatavalid_o => open, s1_avm_waitrequest_o => open,
         m_avm_write_o => h_write, m_avm_read_o => h_read, m_avm_address_o => h_addr, m_avm_writedata_o => h_wdata,
         m_avm_byteenable_o => h_be, m_avm_burstcount_o => h_burst, m_avm_readdata_i => h_rdata,
         m_avm_readdatavalid_i => h_rdv, m_avm_waitrequest_i => h_wait);

   -- the HyperRAM model: one transaction at a time, the controller's timing
   p_hr : process (hclk)
      type t_hs is (H_IDLE, H_RDWAIT, H_RD, H_WRWAIT, H_WR, H_REC);
      variable st   : t_hs := H_IDLE;
      variable cnt  : natural := 0;
      variable left : natural := 0;
      variable addr : natural := 0;
      variable w    : std_logic_vector(15 downto 0);
   begin
      if rising_edge(hclk) then
         h_rdv <= '0';
         h_wait <= '1';
         case st is
            when H_IDLE =>
               h_wait <= '0';
               if h_wait = '1' then
                  null;                                    -- (the master saw wait: nothing taken this clock)
               elsif h_read = '1' then
                  h_wait <= '1';
                  addr := (to_integer(unsigned(h_addr)) - C_BASE) mod 262144; left := to_integer(unsigned(h_burst)); cnt := G_RD_LAT; st := H_RDWAIT;
               elsif h_write = '1' then
                  h_wait <= '1';
                  addr := (to_integer(unsigned(h_addr)) - C_BASE) mod 262144; left := to_integer(unsigned(h_burst)); cnt := G_WR_LAT; st := H_WRWAIT;
                  -- the first word is taken now (waitrequest was low): keep it
                  w := mem(addr);
                  if h_be(0) = '1' then w(7 downto 0) := h_wdata(7 downto 0); end if;
                  if h_be(1) = '1' then w(15 downto 8) := h_wdata(15 downto 8); end if;
                  mem(addr) <= w; addr := addr + 1; left := left - 1;
               end if;
            when H_RDWAIT =>
               if cnt > 0 then cnt := cnt - 1; else st := H_RD; end if;
               if st = H_RD then
                  h_rdata <= mem(addr); h_rdv <= '1'; addr := addr + 1; left := left - 1;
                  if left = 0 then cnt := 2; st := H_REC; end if;
               end if;
            when H_RD =>
               h_rdata <= mem(addr); h_rdv <= '1'; addr := addr + 1; left := left - 1;
               if left = 0 then cnt := 2; st := H_REC; end if;
            when H_WRWAIT =>
               if cnt > 0 then cnt := cnt - 1; else st := H_WR; end if;
               if left = 0 then cnt := 2; st := H_REC; end if;
            when H_WR =>
               h_wait <= '0';
               if h_write = '1' and h_wait = '0' then       -- (the handshake as the master sees it)
                  w := mem(addr);
                  if h_be(0) = '1' then w(7 downto 0) := h_wdata(7 downto 0); end if;
                  if h_be(1) = '1' then w(15 downto 8) := h_wdata(15 downto 8); end if;
                  mem(addr) <= w; addr := addr + 1; left := left - 1;
                  if left = 0 then h_wait <= '1'; cnt := 2; st := H_REC; end if;
               end if;
            when H_REC =>
               if cnt > 0 then cnt := cnt - 1; else st := H_IDLE; end if;
         end case;
         if st /= H_IDLE then hr_busy_n <= hr_busy_n + 1; end if;
      end if;
   end process;

   p_test : process
      variable t, t0 : natural;
      -- a line read (fp_line) or longword read at byte address a, like the island: toggle, wait for the ack
      procedure rd(a : natural; line : std_logic) is
         variable n : natural := 0;
      begin
         fp_we <= '0'; fp_line <= line; fp_be <= "1111";
         fp_addr <= '1' & "000" & std_logic_vector(to_unsigned(a, 22)(21 downto 2));
         fp_req <= not fp_req;
         loop
            wait until rising_edge(clk); n := n + 1;
            exit when fp_ack = fp_req or n > 5000;
         end loop;
         if n > 5000 then report "FAIL: a read was never answered" severity error; errors <= errors + 1; end if;
      end procedure;
      -- the read's request alone (no wait): for a write pushed while the fetch is only presented
      procedure rd_go(a : natural) is
      begin
         fp_we <= '0'; fp_line <= '1'; fp_be <= "1111";
         fp_addr <= '1' & "000" & std_logic_vector(to_unsigned(a, 22)(21 downto 2));
         fp_req <= not fp_req;
         wait until rising_edge(clk);
      end procedure;
      procedure rd_wait is
         variable n : natural := 0;
      begin
         loop
            wait until rising_edge(clk); n := n + 1;
            exit when fp_ack = fp_req or n > 5000;
         end loop;
         if n > 5000 then report "FAIL: a read was never answered" severity error; errors <= errors + 1; end if;
      end procedure;
      -- a fire-and-forget write strobe (one clock), held while the queue is full
      procedure wr(a : natural; be : std_logic_vector(3 downto 0); d : std_logic_vector(31 downto 0)) is
      begin
         while fp_wfull = '1' loop wait until rising_edge(clk); end loop;
         fp_we <= '1'; fp_line <= '0'; fp_be <= be; fp_wdata <= d;
         fp_addr <= '1' & "000" & std_logic_vector(to_unsigned(a, 22)(21 downto 2));
         fp_wr <= '1';
         wait until rising_edge(clk);
         fp_wr <= '0';
      end procedure;
      procedure body_wait(n : natural) is
      begin
         for i in 1 to n loop wait until rising_edge(clk); end loop;
      end procedure;
      -- the vertical RMW loop: a line read at each row, the RMW write of its longword, the stride on
      procedure vert_rmw(a0 : natural; stride : natural; rows : natural; what : string) is
         variable n0 : natural;
      begin
         wait until rising_edge(clk);
         n0 := now / 35.2 ns;
         for r in 0 to rows - 1 loop
            rd(a0 + r * stride, '1');
            body_wait(G_BODY);
            wr(a0 + r * stride, "1111", x"FFFFFFFF");
            body_wait(G_BODY);
         end loop;
         -- the last write must land before the next shape
         wait for 3 us;
         report what & ": " & real'image(real((now / 35.2 ns) - n0 - 85) / real(rows)) & " bus clocks a row (" & integer'image(rows) & " rows)";
      end procedure;
      -- the vertical READ loop (no write: the ROM's compare / copy source)
      procedure vert_rd(a0 : natural; stride : natural; rows : natural; what : string) is
         variable n0 : natural;
      begin
         wait until rising_edge(clk);
         n0 := now / 35.2 ns;
         for r in 0 to rows - 1 loop
            rd(a0 + r * stride, '1');
            body_wait(G_BODY);
         end loop;
         report what & ": " & real'image(real((now / 35.2 ns) - n0) / real(rows)) & " bus clocks a row (" & integer'image(rows) & " rows)";
      end procedure;
      -- the horizontal RMW loop: a line read per 16 bytes (the L1 keeps the line), four longword RMW writes
      procedure horiz_rmw(a0 : natural; longs : natural; what : string) is
         variable n0 : natural;
      begin
         wait until rising_edge(clk);
         n0 := now / 35.2 ns;
         for i in 0 to longs - 1 loop
            if i mod 4 = 0 then rd(a0 + 4 * i, '1'); body_wait(G_BODY); end if;
            wr(a0 + 4 * i, "1111", std_logic_vector(to_unsigned(i, 32)));
            body_wait(G_BODY);
         end loop;
         wait for 3 us;
         report what & ": " & real'image(real((now / 35.2 ns) - n0 - 85) / real(longs)) & " bus clocks a longword (" & integer'image(longs) & ")";
      end procedure;
      -- the fill with masked edges (System 7.5's $A88C0, the ROM's $4082FFC0): a row = an RMW read at the
      -- left edge, w stores, an RMW read at the right edge, the stride on (a period-2 read pattern)
      procedure edge_fill(a0 : natural; w : natural; stride : natural; rows : natural; what : string) is
         variable n0 : natural;
      begin
         wait until rising_edge(clk);
         n0 := now / 35.2 ns;
         for r in 0 to rows - 1 loop
            rd(a0 + r * stride, '1'); body_wait(G_BODY);
            wr(a0 + r * stride, "1111", x"F0F0F0F0"); body_wait(1);
            for i in 1 to w loop wr(a0 + r * stride + 4 * i, "1111", x"FFFFFFFF"); body_wait(1); end loop;
            rd(a0 + r * stride + 4 * (w + 1), '1'); body_wait(G_BODY);
            wr(a0 + r * stride + 4 * (w + 1), "1111", x"0F0F0F0F"); body_wait(G_BODY);
         end loop;
         wait for 3 us;
         report what & ": " & real'image(real((now / 35.2 ns) - n0 - 85) / real(rows)) & " bus clocks a row (" & integer'image(rows) & " rows, " & integer'image(w + 2) & " longwords)";
      end procedure;
      -- a sequential write stream: longwords, or bytes (Quake's doubling), one strobe a clock when allowed
      procedure seq_wr(a0 : natural; n : natural; bytes : boolean; what : string) is
         variable n0 : natural;
         variable be : std_logic_vector(3 downto 0);
      begin
         wait until rising_edge(clk);
         n0 := now / 35.2 ns;
         for i in 0 to n - 1 loop
            if bytes then
               case i mod 4 is when 0 => be := "1000"; when 1 => be := "0100"; when 2 => be := "0010"; when others => be := "0001"; end case;
               wr(a0 + i, be, std_logic_vector(to_unsigned(i mod 256, 8)) & std_logic_vector(to_unsigned(i mod 256, 8)) & std_logic_vector(to_unsigned(i mod 256, 8)) & std_logic_vector(to_unsigned(i mod 256, 8)));
            else
               wr(a0 + 4 * i, "1111", std_logic_vector(to_unsigned(i, 32)));
            end if;
         end loop;
         while fp_wfull = '1' loop wait until rising_edge(clk); end loop;
         wait for 3 us;
         report what & ": " & real'image(real((now / 35.2 ns) - n0 - 85) / real(n)) & " bus clocks a store (" & integer'image(n) & ")";
      end procedure;
      -- sequential line reads (a copy's VRAM source)
      procedure seq_rd(a0 : natural; lines : natural; what : string) is
         variable n0 : natural;
      begin
         wait until rising_edge(clk);
         n0 := now / 35.2 ns;
         for i in 0 to lines - 1 loop
            rd(a0 + 16 * i, '1');
            body_wait(G_BODY);
         end loop;
         report what & ": " & real'image(real((now / 35.2 ns) - n0) / real(lines)) & " bus clocks a line (" & integer'image(lines) & ")";
      end procedure;
      -- 2026-12-10 (the one-off pixel): the ROM's pattern fill of a rect over OLD content - per row the RMW
      -- read and the partial write at each edge, the full longwords between (StdRect's row loop) - and then,
      -- as PatCheck's Keep right after it, the rows read back line by line: every byte of the rect must be
      -- the fill's, never the old content (the board: the first read after the ROM's fill returned the old
      -- byte in the first rows, at the right part of the row; every later read was right)
      procedure rom_fill_rd(a0 : natural; wbytes : natural; stride : natural; rows : natural; gap : natural; what : string) is
         variable la0, la1, la, le, ra : natural;
         variable beL, beR : std_logic_vector(3 downto 0);
         variable fillb : std_logic_vector(7 downto 0);
         variable fillv : std_logic_vector(31 downto 0);
         variable bad : natural := 0;
      begin
         la0 := a0 / 4 * 4; la1 := (a0 + wbytes - 1) / 4 * 4;
         beL := "1111"; beR := "1111";
         for k in 0 to 3 loop
            if la0 + k < a0 then beL(3 - k) := '0'; end if;
            if la1 + k >= a0 + wbytes then beR(3 - k) := '0'; end if;
         end loop;
         -- the old content over the rows' lines
         for r in 0 to rows - 1 loop
            la := (la0 + r * stride) / 16 * 16 - 16; le := la1 + r * stride + 32;
            while la < le loop wr(la, "1111", x"55555555"); la := la + 4; end loop;
         end loop;
         while fp_wfull = '1' loop wait until rising_edge(clk); end loop;
         wait for 5 us;
         -- the fill, the ROM's way
         for r in 0 to rows - 1 loop
            fillb := std_logic_vector(to_unsigned(128 + r, 8)); fillv := fillb & fillb & fillb & fillb;
            ra := r * stride;
            rd(la0 + ra, '1'); body_wait(G_BODY);
            wr(la0 + ra, beL, fillv); body_wait(1);
            la := la0 + ra + 4;
            while la < la1 + ra loop wr(la, "1111", fillv); body_wait(1); la := la + 4; end loop;
            if la1 /= la0 then rd(la1 + ra, '1'); body_wait(G_BODY); wr(la1 + ra, beR, fillv); end if;
            body_wait(G_BODY);
         end loop;
         body_wait(40);                                        -- the ROM's return to the caller
         -- Keep: the rows read back line by line
         for r in 0 to rows - 1 loop
            fillb := std_logic_vector(to_unsigned(128 + r, 8));
            ra := r * stride;
            la := (a0 + ra) / 16 * 16; le := a0 + ra + wbytes;
            while la < le loop
               rd(la, '1'); body_wait(gap);
               for k in 0 to 15 loop
                  if la + k >= a0 + ra and la + k < le and fp_rline(127 - 8 * k downto 120 - 8 * k) /= fillb then
                     if bad < 6 then
                        report "FAIL: " & what & " row " & integer'image(r) & " byte +" & integer'image(la + k - a0 - ra) & " = " & to_hstring(fp_rline(127 - 8 * k downto 120 - 8 * k)) & " (the fill's " & to_hstring(fillb) & ")" severity error;
                     end if;
                     bad := bad + 1;
                  end if;
               end loop;
               la := la + 16;
            end loop;
         end loop;
         if bad > 0 then errors <= errors + 1; end if;
         report what & ": " & integer'image(bad) & " stale bytes of " & integer'image(rows * wbytes);
      end procedure;
      -- a 16-bit-port access the way mac_bus drives it: the select held until the ready, dropped the clock after
      procedure slow_wr(a : natural; d : std_logic_vector(15 downto 0)) is
         variable n : natural := 0;
      begin
         c_we <= '1'; c_wdata <= d; c_addr <= std_logic_vector(to_unsigned(a, 22)(21 downto 1)); c_lds_n <= '0'; c_uds_n <= '0';
         c_sel <= '1';
         loop wait until rising_edge(clk); n := n + 1; exit when c_ready = '1' or n > 5000; end loop;
         c_sel <= '0'; c_we <= '0';
         if n > 5000 then report "FAIL: a 16-bit-port write never completed" severity error; errors <= errors + 1; end if;
         wait until rising_edge(clk);
      end procedure;
      procedure slow_rd(a : natural; d : out std_logic_vector(15 downto 0)) is
         variable n : natural := 0;
      begin
         c_we <= '0'; c_addr <= std_logic_vector(to_unsigned(a, 22)(21 downto 1)); c_lds_n <= '0'; c_uds_n <= '0';
         c_sel <= '1';
         loop wait until rising_edge(clk); n := n + 1; exit when c_ready = '1' or n > 5000; end loop;
         d := c_rdata;
         c_sel <= '0';
         if n > 5000 then report "FAIL: a 16-bit-port read never completed" severity error; errors <= errors + 1; end if;
         wait until rising_edge(clk);
      end procedure;
      variable n0 : natural;
      variable base : natural;
      variable sw : std_logic_vector(15 downto 0);
      variable early : boolean;
   begin
      wait for 200 ns; rst <= '0'; wait for 200 ns;
      -- one cold miss, for the raw latency
      wait until rising_edge(clk); n0 := now / 35.2 ns;
      rd(16#10000#, '1');
      report "a cold line read: " & integer'image((now / 35.2 ns) - n0) & " bus clocks request to ack";
      wait until rising_edge(clk); n0 := now / 35.2 ns;
      rd(16#10010#, '1');
      report "the other half of its block: " & integer'image((now / 35.2 ns) - n0) & " bus clocks";
      wait until rising_edge(clk); n0 := now / 35.2 ns;
      rd(16#10000#, '1');
      report "a hit: " & integer'image((now / 35.2 ns) - n0) & " bus clocks";

      vert_rmw(16#20000#, 104, 200, "vertical RMW, stride 104 (1-bit 832 wide)");
      vert_rmw(16#20000#, 640, 200, "vertical RMW, stride 640 (8-bit 640 wide)");
      vert_rmw(16#20000#, 1024, 200, "vertical RMW, stride 1024");
      vert_rd(16#30000#, 104, 200, "vertical reads, stride 104");
      horiz_rmw(16#40000#, 256, "horizontal RMW");
      seq_rd(16#50000#, 128, "sequential line reads");
      edge_fill(16#58000#, 6, 104, 100, "edge fill 8 longwords wide, stride 104");
      edge_fill(16#5C000#, 30, 640, 60, "edge fill 32 longwords wide, stride 640");
      seq_wr(16#60000#, 512, false, "sequential longword stores");
      seq_wr(16#70000#, 512, true, "sequential byte stores");
      -- coherence under the prefetcher: (a) a vertical pattern established, then a write into the
      -- line the detector is about to fetch, pushed right behind the read that triggers the fetch:
      -- the next read of that line must see the write (the fill is spoiled, the line refetched)
      for r in 0 to 2 loop rd(16#60000# + 32 * r, '1'); body_wait(2); end loop;    -- reads at 0, 32, 64: the delta 32 repeats at the third
      wr(16#60000# + 32 * 3, "1111", x"CAFEBABE");                                -- the write into line 96, the predicted one, while its fetch runs
      body_wait(4);
      rd(16#60000# + 32 * 3, '1');
      if fp_rline(127 downto 96) /= x"CAFEBABE" then report "FAIL: a write into the line being prefetched was lost (" & to_hstring(fp_rline(127 downto 96)) & ")" severity error; errors <= errors + 1; end if;
      -- (b) a write into another cached line in the clocks a fill's words arrive: the line is
      -- updated or dropped, never stale - read it back after the fill
      for r in 4 to 6 loop rd(16#60000# + 32 * r, '1'); body_wait(2); end loop;    -- the pattern again (reads 128, 160, 192 -> the fetch of 224 starts)
      body_wait(6);                                                               -- into the fill's words
      wr(16#60000# + 32 * 6 + 8, "1111", x"0BADF00D");                            -- line 192 is cached (read a moment ago)
      rd(16#60000# + 32 * 7, '1');
      rd(16#60000# + 32 * 6, '1');
      if fp_rline(63 downto 32) /= x"0BADF00D" then report "FAIL: a write into a cached line during a fill was lost (" & to_hstring(fp_rline(63 downto 32)) & ")" severity error; errors <= errors + 1; end if;
      -- (c) the sequential block fetches return the right data: the longword-store region read back line by line
      for i in 0 to 63 loop
         rd(16#60000# + 16 * i, '1');
         if i >= 8 and fp_rline(127 downto 96) /= std_logic_vector(to_unsigned(4 * i, 32)) then
            report "FAIL: sequential line " & integer'image(i) & " = " & to_hstring(fp_rline(127 downto 96)) severity error; errors <= errors + 1; exit;
         end if;
      end loop;
      -- (d) the 16-bit port (2026-12-08, PatCheck's freeze on M9-pf2-R6): a prefetch request held back by
      -- queued stores into its line, and a slow access waiting for the same drain - the prefetch must
      -- not be presented in the clock the slow access starts (fast rose mid-access, the expander dropped
      -- its select, the access never completed: the island's bus watchdog bus-errored the store, halt)
      for k in 0 to 15 loop
         base := 16#80000# + k * 256;
         rd(base, '1'); body_wait(2); wr(base, "1111", x"11111111"); body_wait(2);
         rd(base + 16, '1'); body_wait(2); wr(base + 16, "1111", x"22222222"); body_wait(2);
         for i in 0 to (k mod 8) loop wr(base + 48 + 4 * (i mod 4), "1111", x"33333333"); end loop;   -- into the line the detector will predict
         rd(base + 32, '1');                                                                    -- the delta 16 repeats: the prefetch of +48 requested, held by the stores
         body_wait(k / 8);
         slow_wr(base + 48 + 8, x"ABCD");                                                       -- waits for the drain
         slow_rd(base + 48 + 8, sw);
         if sw /= x"ABCD" then report "FAIL: 16-bit port read back " & to_hstring(sw) & " (k " & integer'image(k) & ")" severity error; errors <= errors + 1; end if;
         rd(base + 48, '1');                                                                    -- the prefetched line holds the slow write
         if fp_rline(63 downto 48) /= x"CDAB" then report "FAIL: the slow write missing from the prefetched line (" & to_hstring(fp_rline(63 downto 48)) & ", k " & integer'image(k) & ")" severity error; errors <= errors + 1; end if;
      end loop;
      -- (f) 2026-12-10 night, the one-off pixel: a write pushed into the line of a fetch that is PRESENTED
      -- but not yet taken by the adapter (lf_req up, nothing in flight) - the island's bus unit lets a
      -- read pass a posted store to other bytes of the same line, so the ROM's edge read reaches the port
      -- a clock or two before the store of the row's last full longword; the write's bytes must be in
      -- the line the read is answered with (the mask was set, the arrays were not written: the copy-in
      -- then skipped bytes holding the index's previous occupant)
      -- (from k 2 on the write lands while the HIT answer of a line the prefetcher had is being assembled over
      -- four clocks - an order the island never produces, its bus side pops nothing while a read is
      -- outstanding, and a write from the 16-bit port waits for the read; the answer starts over then)
      for k in 0 to 7 loop
         base := 16#7C000# + k * 64;                           -- (inside the model's 512 KB: 16#A0000# aliased the RMW rows)
         wait for 3 us;                                       -- the stream idle, nothing queued
         rd_go(base + 4);                                     -- the edge read: a miss, the fetch presented at once
         body_wait(k);
         wait for 1 ns;                                       -- the edge's updates in (an ack in this very clock)
         early := fp_ack = fp_req;                            -- answered before the push (a hit on a prefetched line): the answer may lack the write
         wr(base, "1111", x"DEADBEEF");                       -- the row's last full longword, behind the read
         rd_wait;
         if not early and fp_rline(127 downto 96) /= x"DEADBEEF" then
            report "FAIL: a write pushed " & integer'image(k) & " clocks behind the read of its line is missing from the answer (" & to_hstring(fp_rline(127 downto 96)) & ")" severity error; errors <= errors + 1;
         end if;
         rd(base, '1');                                       -- and from the cached line
         if fp_rline(127 downto 96) /= x"DEADBEEF" then
            report "FAIL: ... and from the line cached (k " & integer'image(k) & ", " & to_hstring(fp_rline(127 downto 96)) & ")" severity error; errors <= errors + 1;
         end if;
      end loop;
      -- (e) the ROM's fill then PatCheck's read-back (2026-12-10): PatCheck's rects, 97..105 bytes wide at x 2 mod 4
      -- and at 0 mod 4, 61 rows at the 832-byte stride of the 800x600 screen
      rom_fill_rd(16#10000# + 50, 97, 832, 61, 2, "ROM fill 97 bytes at 2 mod 4, 61 rows, gap 2");
      rom_fill_rd(16#10000# + 44, 103, 832, 61, 2, "ROM fill 103 bytes at 0 mod 4, 61 rows, gap 2");
      for g in 0 to 36 loop                                  -- the island's L1 walk: 16 byte reads a line, 16..30 clocks between the line requests
         rom_fill_rd(16#10000# + 44 + (g mod 4) * 2, 97 + (g mod 8), 832, 12, g, "ROM fill, 12 rows, gap " & integer'image(g));
      end loop;
      -- the data: the vertical RMW rows hold FFFFFFFF, the horizontal ones i
      wait for 5 us;
      for r in 0 to 63 loop                                   -- (rows beyond 64 x 1024 overlap the other shapes' regions)
         if mem((16#20000# + r * 1024) / 2) /= x"FFFF" then report "FAIL: row " & integer'image(r) & " not written" severity error; errors <= errors + 1; exit; end if;
      end loop;
      for i in 0 to 255 loop
         if mem((16#40000# + 4 * i) / 2 + 1) /= std_logic_vector(to_unsigned(i, 8)) & std_logic_vector(to_unsigned(i / 256, 8)) then
            report "FAIL: horizontal longword " & integer'image(i) & " = " & to_hstring(mem((16#40000# + 4 * i) / 2 + 1)) severity error; errors <= errors + 1; exit; end if;
      end loop;
      for r in 0 to 99 loop
         if mem((16#58000# + r * 104) / 2) /= x"F0F0" or mem((16#58000# + r * 104 + 28) / 2 + 1) /= x"0F0F" or mem((16#58000# + r * 104 + 12) / 2) /= x"FFFF" then
            report "FAIL: edge fill row " & integer'image(r) severity error; errors <= errors + 1; exit; end if;
      end loop;
      for i in 0 to 511 loop
         if mem((16#70000# + i) / 2)(7 + 8 * (i mod 2) downto 8 * (i mod 2)) /= std_logic_vector(to_unsigned(i mod 256, 8)) then
            report "FAIL: byte " & integer'image(i) severity error; errors <= errors + 1; exit; end if;
      end loop;
      wait for 100 ns;
      if errors = 0 then report "PASS: tb_vchain"; else report "FAILED: tb_vchain" severity failure; end if;
      done <= true; wait;
   end process;
end architecture sim;
