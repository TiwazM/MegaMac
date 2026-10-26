----------------------------------------------------------------------------------
-- MegaMac: mac_vramfp.vhd (the VRAM through the fast port) in front of the real
-- mac_vexp.vhd and rtg_vram.vhd, with a HyperRAM model on the Avalon side (2026-10-27).
-- Checks: a fast longword write lands as the right bytes in the right words, a byte
-- write touches one lane, a fast read returns the longword in every lane, a RAM request
-- passes to the SDRAM side with no clock of delay and its ack comes back, the CPU's own
-- 16-bit port works between fast accesses, and the toggles stay consistent over a mix.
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
   signal fp_rdata   : std_logic_vector(127 downto 0);
   -- the SDRAM model: acks two clocks after a request, data = the address
   signal sd_req, sd_ack : std_logic := '0';
   signal sd_rdata   : std_logic_vector(127 downto 0) := (others => '0');
   -- the CPU's port
   signal c_sel, c_we, c_lds_n, c_uds_n, c_ready : std_logic := '0';
   signal c_addr     : std_logic_vector(21 downto 1) := (others => '0');
   signal c_wdata, c_rdata : std_logic_vector(15 downto 0) := (others => '0');
   -- block -> expander -> adapter
   signal v_sel, v_we, v_lds_n, v_uds_n, v_ready, x_sel, x_we, x_lds_n, x_uds_n, x_ready, wr : std_logic;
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
         fp_req_i => fp_req, fp_we_i => fp_we, fp_addr_i => fp_addr, fp_be_i => fp_be, fp_wdata_i => fp_wdata,
         fp_rdata_o => fp_rdata, fp_ack_o => fp_ack,
         sd_req_o => sd_req, sd_rdata_i => sd_rdata, sd_ack_i => sd_ack,
         c_sel_i => c_sel, c_we_i => c_we, c_addr_i => c_addr, c_lds_n_i => c_lds_n, c_uds_n_i => c_uds_n,
         c_data_i => c_wdata, c_data_o => c_rdata, c_ready_o => c_ready,
         v_sel_o => v_sel, v_we_o => v_we, v_addr_o => v_addr, v_lds_n_o => v_lds_n, v_uds_n_o => v_uds_n,
         v_data_o => v_wdata, v_data_i => v_rdata, v_ready_i => v_ready, wr_o => wr);

   vexp : entity work.mac_vexp
      port map (clk_i => clk, rst_i => rst, depth_i => "00", base_i => (others => '0'), stride_i => (others => '0'),
         size_i => (others => '0'), pitch_i => (others => '0'),
         c_sel_i => v_sel, c_we_i => v_we, c_addr_i => v_addr, c_lds_n_i => v_lds_n, c_uds_n_i => v_uds_n,
         c_data_i => v_wdata, c_data_o => v_rdata, c_ready_o => v_ready,
         v_sel_o => x_sel, v_we_o => x_we, v_addr_o => x_addr, v_lds_n_o => x_lds_n, v_uds_n_o => x_uds_n,
         v_data_o => x_wdata, v_data_i => x_rdata, v_ready_i => x_ready);

   vram : entity work.rtg_vram
      generic map (G_BASE_WORD => C_BASE)
      port map (clk_i => clk, rst_i => rst,
         sel_i => x_sel, we_i => x_we, addr_i => x_addr, lds_n_i => x_lds_n, uds_n_i => x_uds_n,
         data_i => x_wdata, data_o => x_rdata, ready_o => x_ready, inval_i => '0',
         avm_write_o => avm_write, avm_read_o => avm_read, avm_address_o => avm_addr, avm_writedata_o => avm_wdata,
         avm_byteenable_o => avm_be, avm_burstcount_o => avm_burst, avm_readdata_i => avm_rdata,
         avm_readdatavalid_i => avm_rdv, avm_waitrequest_i => avm_wait);

   -- the HyperRAM model: writes land at once; a read burst answers one word a clock from two clocks on
   p_mem : process (clk)
      variable w  : std_logic_vector(15 downto 0);
      variable rd_left : natural := 0;
      variable rd_addr : natural := 0;
      variable d1, d2  : natural := 0;    -- a two-clock pipeline of "words to deliver"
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
            avm_rdata <= mem(rd_addr); avm_rdv <= '1';
            rd_addr := rd_addr + 1; rd_left := rd_left - 1;
         end if;
      end if;
   end process;

   -- the SDRAM model: the ack two clocks after the request, the data = the address replicated
   p_sd : process (clk)
      variable n : natural := 0;
   begin
      if rising_edge(clk) then
         if sd_req /= sd_ack and n = 0 then n := 2;
         elsif n > 0 then
            n := n - 1;
            if n = 0 then
               sd_rdata <= "000000" & fp_addr & "00" & "000000" & fp_addr & "00" & "000000" & fp_addr & "00" & "000000" & fp_addr & "00";
               sd_ack <= sd_req;
            end if;
         end if;
      end if;
   end process;

   p_test : process
      procedure fast(we : std_logic; a : natural; be : std_logic_vector(3 downto 0); d : std_logic_vector(31 downto 0); vram : boolean) is
         variable t : natural := 0;
      begin
         wait until rising_edge(clk);
         fp_we <= we; fp_be <= be; fp_wdata <= d;
         if vram then fp_addr <= '1' & "000" & std_logic_vector(to_unsigned(a, 22)(21 downto 2));
         else fp_addr <= std_logic_vector(to_unsigned(a, 26)(25 downto 2)); end if;
         fp_req <= not fp_req;
         loop
            wait until rising_edge(clk); t := t + 1;
            exit when fp_ack = fp_req or t > 200;
         end loop;
         check(t <= 200, "the request was acknowledged", errors);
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
      variable sd_before : std_logic;
   begin
      wait for 200 ns; rst <= '0'; wait for 100 ns;

      -- 1: a fast longword write at VRAM byte $100: bytes 11 22 33 44
      fast('1', 16#100#, "1111", x"11223344", true);
      wait for 400 ns;
      check(mem(16#80#) = x"2211", "word 0 of the longword: even byte 11 in lane 0, odd 22 in lane 1", errors);
      check(mem(16#81#) = x"4433", "word 1: 33 / 44", errors);
      -- 2: a byte write of the byte at +1 (fp_be(2)) only
      fast('1', 16#100#, "0100", x"00AA0000", true);
      wait for 400 ns;
      check(mem(16#80#) = x"AA11" and mem(16#81#) = x"4433", "a byte write touches one lane", errors);
      -- 3: a write with the first word's strobes off: only word 1
      fast('1', 16#100#, "0011", x"0000BBCC", true);
      wait for 400 ns;
      check(mem(16#80#) = x"AA11" and mem(16#81#) = x"CCBB", "a write skipping word 0", errors);
      -- 4: a fast read of the longword: 11 AA BB CC in every lane
      fast('0', 16#100#, "1111", x"00000000", true);
      check(fp_rdata(31 downto 0) = x"11AABBCC" and fp_rdata(127 downto 96) = x"11AABBCC", "a fast read: 11AABBCC in the lanes", errors);
      -- 5: a RAM request passes in its clock and comes back
      sd_before := sd_req;
      fast('0', 16#1234#, "1111", x"00000000", false);
      check(sd_req /= sd_before, "a RAM request reached the SDRAM side", errors);
      check(fp_rdata(25 downto 2) = fp_addr, "the SDRAM's answer came back", errors);
      -- 6: the CPU's own port between fast accesses: a word write and a read back
      cpu('1', 16#90#, '0', '0', x"5678");
      wait for 300 ns;
      check(mem(16#90#) = x"5678", "the CPU's 16-bit write went through", errors);
      cpu('0', 16#90#, '0', '0', x"0000");
      check(c_rdata = x"5678", "the CPU's 16-bit read came back", errors);
      -- 7: a mix: fast write, RAM, fast read, RAM: the toggles stay consistent
      fast('1', 16#200#, "1111", x"DEADBEEF", true);
      fast('1', 16#3000#, "1111", x"00000000", false);
      fast('0', 16#200#, "1111", x"00000000", true);
      check(fp_rdata(63 downto 32) = x"DEADBEEF", "after a mix the fast read is right", errors);
      fast('0', 16#4000#, "1111", x"00000000", false);
      check(fp_rdata(25 downto 2) = fp_addr, "and the next RAM answer too", errors);

      if errors = 0 then report "PASS: tb_vramfp"; else report "FAILED: tb_vramfp, " & integer'image(errors) & " errors"; end if;
      wait;
   end process;
end architecture;
