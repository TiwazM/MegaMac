----------------------------------------------------------------------------------
-- MegaMac: a random stress of the whole VRAM chain (2026-12-08, after PatCheck froze
-- M9-pf2-R6 with a 16-bit-port store that never completed): the instances of tb_vchain
-- (mac_vramfp -> mac_vexp -> rtg_vram -> avm_fifo -> rtg_wcomb -> avm_arbit -> the
-- HyperRAM model) under a random mix of what the island issues - fire-and-forget writes of
-- every size, line and longword reads, short stride loops (the detector's prefetches), and
-- the 16-bit port's word accesses (a misaligned longword, a word at 3 mod 4: the island's
-- bus, issued only while no fast-port read is outstanding, as the island does) - with the
-- blitter's busy level (inval_i) in random bursts and the expander at a 1-bit screen.
-- Every access has a timeout (a hang is the FAIL), every read is checked against a word
-- model kept at issue time (the chain must keep program order). Generics: the seed, the
-- iterations, the depth, the busy bursts.
----------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

entity tb_vstress is
   generic (
      G_RD_LAT  : natural := 14;     -- HyperRAM clocks from the accepted read to its first word
      G_WR_LAT  : natural := 10;     -- ... from the accepted write to its first word taken
      G_BODY    : natural := 3;      -- the core's clocks between the answer and the RMW write, and after it
      G_SEED    : natural := 1;
      G_ITER    : natural := 20000;
      G_DEPTH   : std_logic_vector(1 downto 0) := "01";   -- the expander's depth: "00" off, "01" a 1-bit screen
      G_INVAL   : boolean := true;   -- the blitter's busy level in random bursts
      G_DRAIN   : boolean := true    -- the quiet condition with the core side's idle (blit-drain); false = the old one (red)
   );
end entity;

architecture sim of tb_vstress is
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
   signal depth : std_logic_vector(1 downto 0) := G_DEPTH;
   signal inval : std_logic := '0';
   signal fast_rises : natural := 0;
   -- blit-drain (2026-12-08): the three idle outputs, the quiet condition as mega65.vhd builds it for
   -- the blitter's start (core-side idle synchronised into the HyperRAM clock, the FIFO's output
   -- idle, the combiner idle) held for 16 HyperRAM clocks - then every write issued has landed
   signal vfp_wr_idle, vx_idle, vram_wr_idle, core_idle, core_idle_m, core_idle_s : std_logic := '0';
   signal quiet16 : std_logic := '0';   -- vramfp's fast rising while a 16-bit-port access waits (the lost-ready window)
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
         acc_wr_o => open, acc_rd_o => open, inval_i => inval, wr_idle_o => vfp_wr_idle,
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
         data_i => x_wdata, data_o => x_rdata, ready_o => x_ready, inval_i => inval, strm_i => x_strm, ready_c_o => x_ready_c,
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

   -- the quiet condition (mega65.vhd blit-drain): core idle registered on the core clock, two flops
   -- into the HyperRAM clock, and-ed with the FIFO's output idle and the combiner idle; 16 clocks
   core_idle <= vfp_wr_idle and vx_idle and vram_wr_idle;
   p_quiet : process (hclk)
      variable cnt : natural range 0 to 16 := 0;
   begin
      if rising_edge(hclk) then
         core_idle_m <= core_idle; core_idle_s <= core_idle_m;
         if (core_idle_s = '1' or not G_DRAIN) and wc_idle = '1' and f_write = '0' and f_read = '0' then
            if cnt < 16 then cnt := cnt + 1; end if;
         else
            cnt := 0;
         end if;
         if cnt = 16 then quiet16 <= '1'; else quiet16 <= '0'; end if;
      end if;
   end process;

   -- the blitter's busy level: random bursts
   p_inval : process
      variable s1, s2 : positive;
      variable r : real;
      variable n : natural;
   begin
      s1 := 7 + G_SEED; s2 := 1000 + 3 * G_SEED;
      inval <= '0';
      if not G_INVAL then wait; end if;
      loop
         uniform(s1, s2, r); n := 20 + natural(r * 400.0);
         for i in 1 to n loop wait until rising_edge(clk); end loop;
         inval <= '1';
         uniform(s1, s2, r); n := 5 + natural(r * 150.0);
         for i in 1 to n loop wait until rising_edge(clk); end loop;
         inval <= '0';
         exit when done;
      end loop;
      wait;
   end process;

   -- the lost-ready window: vramfp's fast rising while the 16-bit port's select is up
   p_mon : process (clk)
      alias dut_fast is <<signal dut.fast : std_logic>>;
      variable last : std_logic := '0';
   begin
      if rising_edge(clk) then
         if dut_fast = '1' and last = '0' and c_sel = '1' then fast_rises <= fast_rises + 1; end if;
         last := dut_fast;
      end if;
   end process;

   p_test : process
      variable s1, s2 : positive;
      variable r : real;
      variable ref : t_mem := (others => x"0000");      -- the words as the chain must show them
      variable it : natural := 0;
      variable opname : string(1 to 8) := "        ";
      -- a random natural below n
      impure function rnd(n : natural) return natural is
         variable x : real;
      begin
         uniform(s1, s2, x);
         return natural(x * real(n)) mod n;
      end function;
      procedure hang(what : string) is
      begin
         report "FAIL: " & what & " never completed (iteration " & integer'image(it) & ", seed " & integer'image(G_SEED) & ")" severity error;
         errors <= errors + 1;
         wait for 100 ns;
         report "FAILED: tb_vstress" severity failure;
      end procedure;
      -- the fast port's view of ref: longword at byte a = word a/2 (lo, hi), word a/2 + 1 (lo, hi)
      impure function ref_long(a : natural) return std_logic_vector is
      begin
         return ref(a / 2)(7 downto 0) & ref(a / 2)(15 downto 8) & ref(a / 2 + 1)(7 downto 0) & ref(a / 2 + 1)(15 downto 8);
      end function;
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
         if n > 5000 then hang("a fast-port read"); end if;
         if line = '1' then
            for k in 0 to 3 loop
               if fp_rline(127 - 32 * k downto 96 - 32 * k) /= ref_long((a / 16) * 16 + 4 * k) then
                  report "FAIL: line read at " & integer'image(a) & " longword " & integer'image(k) & " = " & to_hstring(fp_rline(127 - 32 * k downto 96 - 32 * k)) & " expected " & to_hstring(ref_long((a / 16) * 16 + 4 * k)) & " (iteration " & integer'image(it) & ", seed " & integer'image(G_SEED) & ")" severity error;
                  errors <= errors + 1;
               end if;
            end loop;
         elsif fp_rdata /= ref_long(a) then
            report "FAIL: longword read at " & integer'image(a) & " = " & to_hstring(fp_rdata) & " expected " & to_hstring(ref_long(a)) & " (iteration " & integer'image(it) & ")" severity error;
            errors <= errors + 1;
         end if;
      end procedure;
      -- a fire-and-forget write: a longword at a (aligned) with the byte enables, like the island's
      procedure wr(a : natural; be : std_logic_vector(3 downto 0); d : std_logic_vector(31 downto 0)) is
         variable n : natural := 0;
      begin
         while fp_wfull = '1' loop wait until rising_edge(clk); n := n + 1; if n > 5000 then hang("the write queue (wfull)"); end if; end loop;
         fp_we <= '1'; fp_line <= '0'; fp_be <= be; fp_wdata <= d;
         fp_addr <= '1' & "000" & std_logic_vector(to_unsigned(a, 22)(21 downto 2));
         fp_wr <= '1';
         if be(3) = '1' then ref(a / 2)(7 downto 0)      := d(31 downto 24); end if;
         if be(2) = '1' then ref(a / 2)(15 downto 8)     := d(23 downto 16); end if;
         if be(1) = '1' then ref(a / 2 + 1)(7 downto 0)  := d(15 downto 8);  end if;
         if be(0) = '1' then ref(a / 2 + 1)(15 downto 8) := d(7 downto 0);   end if;
         wait until rising_edge(clk);
         fp_wr <= '0';
      end procedure;
      -- a 16-bit-port access the way mac_bus drives it: the select held until the ready, dropped the clock after
      procedure slow_wr(a : natural; d : std_logic_vector(15 downto 0)) is
         variable n : natural := 0;
      begin
         c_we <= '1'; c_wdata <= d; c_addr <= std_logic_vector(to_unsigned(a, 22)(21 downto 1)); c_lds_n <= '0'; c_uds_n <= '0';
         c_sel <= '1';
         ref(a / 2) := d;
         loop wait until rising_edge(clk); n := n + 1; exit when c_ready = '1' or n > 5000; end loop;
         c_sel <= '0'; c_we <= '0';
         if n > 5000 then hang("a 16-bit-port write"); end if;
         wait until rising_edge(clk);
      end procedure;
      procedure slow_rd(a : natural) is
         variable n : natural := 0;
         variable d : std_logic_vector(15 downto 0);
      begin
         c_we <= '0'; c_addr <= std_logic_vector(to_unsigned(a, 22)(21 downto 1)); c_lds_n <= '0'; c_uds_n <= '0';
         c_sel <= '1';
         loop wait until rising_edge(clk); n := n + 1; exit when c_ready = '1' or n > 5000; end loop;
         d := c_rdata;
         c_sel <= '0';
         if n > 5000 then hang("a 16-bit-port read"); end if;
         if d /= ref(a / 2) then
            report "FAIL: 16-bit-port read at " & integer'image(a) & " = " & to_hstring(d) & " expected " & to_hstring(ref(a / 2)) & " (iteration " & integer'image(it) & ", seed " & integer'image(G_SEED) & ")" severity error;
            errors <= errors + 1;
         end if;
         wait until rising_edge(clk);
      end procedure;
      procedure body_wait(n : natural) is
      begin
         for i in 1 to n loop wait until rising_edge(clk); end loop;
      end procedure;
      -- a random address in one of the two regions: the 1-bit screen (the expander's, 512 bytes at 0)
      -- or the plain region at 512 KB - 8 KB
      impure function raddr(align : natural) return natural is
         variable a : natural;
      begin
         if rnd(10) < 3 then a := rnd(512); else a := 16#78000# + rnd(8192); end if;
         return (a / align) * align;
      end function;
      impure function rdata return std_logic_vector is
         variable d : std_logic_vector(31 downto 0);
      begin
         d := std_logic_vector(to_unsigned(rnd(65536), 16)) & std_logic_vector(to_unsigned(rnd(65536), 16));
         return d;
      end function;
      impure function rword return std_logic_vector is
      begin
         return std_logic_vector(to_unsigned(rnd(65536), 16));
      end function;
      variable a, w, k, stride, op : natural;
      variable be : std_logic_vector(3 downto 0);
   begin
      s1 := 11 + G_SEED; s2 := 5000 + 7 * G_SEED;
      wait for 200 ns; rst <= '0'; wait for 200 ns;
      wait until rising_edge(clk);
      while it < G_ITER loop
         it := it + 1;
         op := rnd(100);
         if op < 35 then
            -- a fire-and-forget write of a random size
            k := rnd(3);
            if k = 0 then a := raddr(4); be := "1111";
            elsif k = 1 then a := raddr(2); if a mod 4 = 0 then be := "1100"; else a := a - 2; be := "0011"; end if;
            else a := raddr(1); case a mod 4 is when 0 => be := "1000"; when 1 => be := "0100"; when 2 => be := "0010"; when others => be := "0001"; end case; a := (a / 4) * 4;
            end if;
            wr(a, be, rdata);
            if rnd(4) = 0 then                       -- blit-drain: once quiet, the word must be in the HyperRAM
               -- as the blitter's start sees it: the flag's drop reaches the HyperRAM clock before
               -- the start toggle would (one core clock + two flops against two core clocks + two
               -- flops), so wait for the drop first - a level still high from before the write is
               -- stale - then for the window
               k := 0;
               while quiet16 = '1' and k < 12 loop wait until rising_edge(hclk); k := k + 1; end loop;
               k := 0;
               while quiet16 = '0' and k < 20000 loop wait until rising_edge(hclk); k := k + 1; end loop;
               if k >= 20000 then hang("the quiet condition (blit-drain)"); end if;
               if mem(a / 2) /= ref(a / 2) or mem(a / 2 + 1) /= ref(a / 2 + 1) then
                  report "FAIL: quiet but the write at " & integer'image(a) & " has not landed: " & to_hstring(mem(a / 2)) & " " & to_hstring(mem(a / 2 + 1)) & " expected " & to_hstring(ref(a / 2)) & " " & to_hstring(ref(a / 2 + 1)) & " (iteration " & integer'image(it) & ", seed " & integer'image(G_SEED) & ")" severity error;
                  errors <= errors + 1;
               end if;
               wait until rising_edge(clk);
            end if;
         elsif op < 60 then
            rd(raddr(16), '1');
         elsif op < 70 then
            rd(raddr(4), '0');
         elsif op < 85 then
            -- the 16-bit port: a word write or read (only while no fast read is outstanding: the island's rule)
            a := raddr(2);
            if rnd(2) = 0 then slow_wr(a, rword); else slow_rd(a); end if;
         elsif op < 94 then
            -- a short stride loop: line reads at a stride with RMW writes between (the detector's prefetches),
            -- half of them followed at once by a 16-bit-port access
            case rnd(5) is when 0 => stride := 16; when 1 => stride := 32; when 2 => stride := 64; when 3 => stride := 104; when others => stride := 1024; end case;
            a := 16#78000# + rnd(2048); a := (a / 16) * 16;
            w := 3 + rnd(4);
            for i in 0 to w - 1 loop
               rd(a + i * stride, '1'); body_wait(rnd(4));
               if rnd(3) /= 0 then wr(a + i * stride, "1111", rdata); body_wait(rnd(3)); end if;
            end loop;
            if rnd(2) = 0 then
               a := a + w * stride + rnd(4) * 2;
               if rnd(2) = 0 then slow_wr(a, rword); else slow_rd(a); end if;
            end if;
         else
            body_wait(1 + rnd(20));
         end if;
      end loop;
      -- drain, then the memory itself against the model (the screen region's shadow aside)
      wait for 20 us;
      for i in 16#78000# / 2 to (16#78000# + 8192) / 2 - 1 loop
         if mem(i) /= ref(i) then
            report "FAIL: memory word " & integer'image(i) & " = " & to_hstring(mem(i)) & " expected " & to_hstring(ref(i)) severity error; errors <= errors + 1; exit;
         end if;
      end loop;
      wait for 100 ns;
      report "tb_vstress seed " & integer'image(G_SEED) & ": " & integer'image(it) & " iterations, " & integer'image(fast_rises) & " lost-ready windows, " & integer'image(hr_busy_n) & " HyperRAM clocks busy";
      if errors = 0 then report "PASS: tb_vstress"; else report "FAILED: tb_vstress" severity failure; end if;
      done <= true; wait;
   end process;
end architecture sim;
