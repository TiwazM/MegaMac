----------------------------------------------------------------------------------
-- MegaMac: the VRAM chain WITH the blitter (2026-12-08 night): tb_vchain's instances, rtg_blitter on
-- the arbiter's second port, the quiet condition and the sweep hold as mega65.vhd / main.vhd have
-- them, and a hook model writing the registers as the extension does (BltWait, ROP, DST, DSTRIDE,
-- WIDTH, HEIGHT, PAT, BPP, MASK, CMD - 16-bit bus cycles G_GAP clocks apart). It replays the pieces
-- of PatCheck's "marquee as a region difference" loops 40..63 and the compare's erase
-- (marquee_pieces.vhd from CORE/tools/marquee_replay.py), each a one-line XOR fill, back to back
-- as the ROM's InvertRgn hands them to the hook, and compares the HyperRAM with a byte model:
-- on the board one XOR of window (199,176) (byte 179941) is lost.
----------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.marquee_pieces.all;

entity tb_vblit is
   generic (
      G_RD_LAT  : natural := 14;     -- HyperRAM clocks from the accepted read to its first word
      G_WR_LAT  : natural := 10;     -- ... from the accepted write to its first word taken
      G_BODY    : natural := 3;      -- the core's clocks between the answer and the RMW write, and after it
      G_GAP     : natural := 4;      -- core clocks between the hook's register writes (a 16-bit bus cycle each)
      G_HOLD    : natural := 90      -- core clocks the CMD register reads busy after a command (the island's sweep, ~3 us)
   );
end entity;

architecture sim of tb_vblit is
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
   -- the screen: a known pattern (byte i = i * 7 + i / 832), the even byte in bits 7:0 (rtg_vram's layout)
   function init_mem return t_mem is
      variable m : t_mem;
   begin
      for i in 0 to 262143 loop
         m(i) := std_logic_vector(to_unsigned(((2 * i + 1) * 7 + (2 * i + 1) / 832) mod 256, 8)) &
                 std_logic_vector(to_unsigned((2 * i * 7 + (2 * i) / 832) mod 256, 8));
      end loop;
      return m;
   end function;
   signal mem : t_mem := init_mem;
   signal errors : natural := 0;
   -- the blitter (hr_clk) on the arbiter's second port, its registers on the core clock, as mega65.vhd
   signal m_sel, m_wr : std_logic := '0';
   signal m_rs : std_logic_vector(7 downto 1) := (others => '0');
   signal m_din, m_dout : std_logic_vector(15 downto 0) := (others => '0');
   signal m_busy, m_hold, h_quiet, h_flush : std_logic := '0';
   signal b_write, b_read, b_rdv, b_wait : std_logic;
   signal b_addr : std_logic_vector(31 downto 0);
   signal b_wdata, b_rdata : std_logic_vector(15 downto 0);
   signal b_be : std_logic_vector(1 downto 0);
   signal b_burst : std_logic_vector(7 downto 0);
   signal vfp_wr_idle, vx_idle, vram_wr_idle : std_logic;
   signal core_idle, core_idle_r, core_idle_m, core_idle_s : std_logic := '0';
   signal busy_d : std_logic := '0';
   signal hold_cnt : natural := 0;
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
         acc_wr_o => open, acc_rd_o => open, inval_i => m_busy, wr_idle_o => vfp_wr_idle,
         lf_req_o => lf_req, lf_addr_o => lf_addr, lf_half_o => lf_half, lf_a4_o => lf_a4, lf_take_i => lf_take, lf_data_i => lf_data, lf_valid_i => lf_valid, lf_done_i => lf_done);

   vexp : entity work.mac_vexp
      generic map (G_SHADOW => to_unsigned(16#1000#, 22))
      port map (clk_i => clk, rst_i => rst, depth_i => depth, base_i => (others => '0'), stride_i => std_logic_vector(to_unsigned(64, 14)),
         size_i => std_logic_vector(to_unsigned(64 * 8, 22)), pitch_i => std_logic_vector(to_unsigned(1024, 14)),
         c_sel_i => v_sel, c_we_i => v_we, c_addr_i => v_addr, c_lds_n_i => v_lds_n, c_uds_n_i => v_uds_n,
         c_data_i => v_wdata, c_data_o => v_rdata, c_ready_o => v_ready, c_strm_i => v_strm, c_ready_c_o => v_ready_c, idle_o => vx_idle,
         v_sel_o => x_sel, v_we_o => x_we, v_addr_o => x_addr, v_lds_n_o => x_lds_n, v_uds_n_o => x_uds_n,
         v_data_o => x_wdata, v_data_i => x_rdata, v_ready_i => x_ready, v_strm_o => x_strm, v_ready_c_i => x_ready_c);

   vram : entity work.rtg_vram
      generic map (G_BASE_WORD => C_BASE)
      port map (clk_i => clk, rst_i => rst,
         sel_i => x_sel, we_i => x_we, addr_i => x_addr, lds_n_i => x_lds_n, uds_n_i => x_uds_n,
         data_i => x_wdata, data_o => x_rdata, ready_o => x_ready, inval_i => m_busy, strm_i => x_strm, ready_c_o => x_ready_c,
         lf_req_i => lf_req, lf_addr_i => lf_addr, lf_half_i => lf_half, lf_a4_i => lf_a4, lf_take_o => lf_take, lf_data_o => lf_data, lf_valid_o => lf_valid, lf_done_o => lf_done,
         avm_write_o => a_write, avm_read_o => a_read, wr_idle_o => vram_wr_idle, avm_address_o => a_addr, avm_writedata_o => a_wdata,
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
         m_avm_readdatavalid_i => w_rdv, m_avm_waitrequest_i => w_wait, flush_i => h_flush, idle_o => wc_idle);

   arb : entity work.avm_arbit
      generic map (G_PREFER_SWAP => false, G_FREQ_HZ => 100_000_000, G_ADDRESS_SIZE => 32, G_DATA_SIZE => 16)
      port map (clk_i => hclk, rst_i => rst,
         s0_avm_write_i => w_write, s0_avm_read_i => w_read, s0_avm_address_i => w_addr, s0_avm_writedata_i => w_wdata,
         s0_avm_byteenable_i => w_be, s0_avm_burstcount_i => w_burst, s0_avm_readdata_o => w_rdata,
         s0_avm_readdatavalid_o => w_rdv, s0_avm_waitrequest_o => w_wait,
         s1_avm_write_i => b_write, s1_avm_read_i => b_read, s1_avm_address_i => b_addr, s1_avm_writedata_i => b_wdata,
         s1_avm_byteenable_i => b_be, s1_avm_burstcount_i => b_burst, s1_avm_readdata_o => b_rdata,
         s1_avm_readdatavalid_o => b_rdv, s1_avm_waitrequest_o => b_wait,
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

   -- the blitter, as mega65.vhd wires it: the registers on the core clock, the engine on the HyperRAM clock
   blt : entity work.rtg_blitter
      generic map (G_BASE_WORD => C_BASE)
      port map (m_clk_i => clk, m_sel_i => m_sel, m_wr_i => m_wr, m_rs_i => m_rs, m_data_i => m_din,
         m_data_o => m_dout, m_busy_o => m_busy, m_hold_i => m_hold,
         h_clk_i => hclk, h_rst_i => rst, h_quiet_i => h_quiet, h_flush_o => h_flush, h_busy_o => open,
         avm_write_o => b_write, avm_read_o => b_read, avm_address_o => b_addr, avm_writedata_o => b_wdata,
         avm_byteenable_o => b_be, avm_burstcount_o => b_burst, avm_readdata_i => b_rdata,
         avm_readdatavalid_i => b_rdv, avm_waitrequest_i => b_wait);

   -- the quiet condition as mega65.vhd (blit-drain) builds it, and the island's sweep hold as main.vhd's
   -- p_sweep (busy stays set G_HOLD core clocks after a command, covering the clock busy falls)
   core_idle <= vfp_wr_idle and vx_idle and vram_wr_idle;
   p_core : process (clk)
   begin
      if rising_edge(clk) then
         core_idle_r <= core_idle;
         busy_d <= m_busy;
         if busy_d = '1' and m_busy = '0' then hold_cnt <= G_HOLD;
         elsif hold_cnt > 0 then hold_cnt <= hold_cnt - 1; end if;
      end if;
   end process;
   m_hold <= '1' when hold_cnt > 0 or busy_d = '1' else '0';
   p_sync : process (hclk)
   begin
      if rising_edge(hclk) then core_idle_m <= core_idle_r; core_idle_s <= core_idle_m; end if;
   end process;
   h_quiet <= wc_idle and core_idle_s and not (f_write or f_read);

   p_test : process
      type t_ref is array (0 to 524287) of std_logic_vector(7 downto 0);
      variable ref : t_ref;
      variable v : std_logic_vector(15 downto 0);
      variable n, nerr, nb, a0, x, y : natural;
      -- a register write as the hook's 16-bit bus cycle, G_GAP clocks apart
      procedure reg(rs : natural; d : std_logic_vector(15 downto 0)) is
      begin
         wait until rising_edge(clk);
         m_sel <= '1'; m_wr <= '1'; m_rs <= std_logic_vector(to_unsigned(rs, 7)); m_din <= d;
         wait until rising_edge(clk);
         m_sel <= '0'; m_wr <= '0';
         for i in 1 to G_GAP loop wait until rising_edge(clk); end loop;
      end procedure;
      procedure reg(rs : natural; d : natural) is begin reg(rs, std_logic_vector(to_unsigned(d, 16))); end procedure;
      procedure rdreg(rs : natural; d : out std_logic_vector(15 downto 0)) is
      begin
         wait until rising_edge(clk);
         m_sel <= '1'; m_wr <= '0'; m_rs <= std_logic_vector(to_unsigned(rs, 7));
         wait until rising_edge(clk);
         m_sel <= '0';
         wait until rising_edge(clk);
         d := m_dout;
         for i in 1 to G_GAP loop wait until rising_edge(clk); end loop;
      end procedure;
      procedure bltwait is
         variable d : std_logic_vector(15 downto 0);
         variable k : natural := 0;
      begin
         loop rdreg(11, d); k := k + 1; exit when d(0) = '0' or k > 100000; end loop;
         if k > 100000 then report "FAIL: busy never dropped" severity failure; end if;
      end procedure;
      -- the hook's XOR fill of one piece: BltWait, ROP, DST, DSTRIDE, WIDTH, HEIGHT, PAT, BPP, MASK, CMD (BltFillM's order)
      procedure piece(a, w : natural) is
      begin
         bltwait;
         reg(19, 2);
         reg(2, a / 65536); reg(3, a mod 65536);
         reg(5, 832);
         reg(6, w); reg(7, 1);
         reg(8, x"FFFF"); reg(9, x"FFFF");
         reg(10, 1);
         reg(18, x"00FF");
         reg(11, 1);
         for k in 0 to w - 1 loop ref(a + k) := ref(a + k) xor x"FF"; end loop;
      end procedure;
   begin
      -- the screen: a known pattern in the HyperRAM and the model (byte i = i * 7 + i / 832)
      for i in 0 to 524287 loop
         ref(i) := std_logic_vector(to_unsigned((i * 7 + i / 832) mod 256, 8));
      end loop;
      wait for 200 ns; rst <= '0'; wait for 400 ns;
      for p in C_PIECES'range loop
         piece(C_PIECES(p).a, C_PIECES(p).w);
      end loop;
      bltwait;
      wait for 20 us;
      -- the area: window 150..450 x 110..360 = screen 180..480 x 150..400
      nerr := 0;
      for yy in 150 to 399 loop
         for xx in 180 to 479 loop
            nb := yy * 832 + xx;
            v := mem(nb / 2);
            if (nb mod 2 = 0 and v(7 downto 0) /= ref(nb)) or (nb mod 2 = 1 and v(15 downto 8) /= ref(nb)) then
               if nerr < 6 then
                  report "LEFTOVER at window +" & integer'image(xx - 180) & "," & integer'image(yy - 150) & " (screen " & integer'image(xx) & "," & integer'image(yy) & ", byte " & integer'image(nb) & "): memory " & to_hstring(v) & " model " & to_hstring(ref(nb)) severity error;
               end if;
               nerr := nerr + 1;
            end if;
         end loop;
      end loop;
      if nerr = 0 then report "PASS: tb_vblit (" & integer'image(C_PIECES'length) & " pieces, gap " & integer'image(G_GAP) & ")";
      else report "FAILED: tb_vblit: " & integer'image(nerr) & " bytes differ" severity failure; end if;
      done <= true; wait;
   end process;
end architecture sim;
