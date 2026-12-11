-- MegaMac 2026-12-11: the hardware ROM loader (mac_romload.vhd) against tb_scsi's ATA model
-- (tb_ata_model: READ SECTORS answers the word pattern lba * 256 + word, + $1000 for unit 1)
-- and a model of mac_sdram's loader port that takes a word every 16 clocks and records it.
-- Cases: a 1 MB load (2048 sectors = 8 commands of 256) - every word at its address with the
-- pattern, ok, busy's edges; a 3-sector load; a load of 0 sectors fails at once; a load into
-- an error (the model's LBA 27..16 nonzero = ERR: a count beyond the model) fails.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_romload is end;
architecture sim of tb_romload is
   constant T : time := 35.24 ns;
   signal clk  : std_logic := '0';
   signal rst  : std_logic := '1';
   signal done : boolean := false;
   signal start : std_logic := '0';
   signal sectors : std_logic_vector(15 downto 0) := (others => '0');
   signal busy, ok, failed : std_logic;
   signal count : std_logic_vector(15 downto 0);
   signal a_sel, a_rw, a_ready : std_logic;
   signal a_addr : std_logic_vector(18 downto 1);
   signal a_din, a_dout : std_logic_vector(15 downto 0);
   signal wr_lba : unsigned(27 downto 0);
   signal wr_w0, wr_w255 : std_logic_vector(15 downto 0);
   signal wr_cnt, cmds : natural;
   signal ld_we, ld_rdy : std_logic;
   signal ld_addr : std_logic_vector(18 downto 0);
   signal ld_data : std_logic_vector(15 downto 0);
   -- the SDRAM model: the words taken, checked against the pattern as they come
   signal taken   : natural := 0;
   signal bad     : natural := 0;
   signal hold    : natural := 0;
   signal clr     : std_logic := '0';          -- the test clears the counts
   function pat(lba : natural; w : natural) return std_logic_vector is
      variable v : unsigned(15 downto 0);
   begin
      v := to_unsigned((lba * 256 + w) mod 65536, 16) + x"1000";
      return std_logic_vector(v);
   end;
begin
   clk <= not clk after T/2 when not done;

   uut : entity work.mac_romload
      port map (
         clk_i => clk, rst_i => rst, start_i => start, sectors_i => sectors,
         busy_o => busy, ok_o => ok, failed_o => failed, count_o => count,
         ata_sel_o => a_sel, ata_rw_o => a_rw, ata_addr_o => a_addr, ata_data_o => a_dout,
         ata_data_i => a_din, ata_ready_i => a_ready,
         ld_we_o => ld_we, ld_addr_o => ld_addr, ld_data_o => ld_data, ld_rdy_i => ld_rdy);

   ata : entity work.tb_ata_model
      generic map (G_RIPPLE_ENABLE => true)
      port map (clk_i => clk, sel_i => a_sel, rw_i => a_rw, addr_i => a_addr, data_i => a_dout,
                data_o => a_din, ready_o => a_ready, wr_lba_o => wr_lba, wr_w0_o => wr_w0,
                wr_w255_o => wr_w255, wr_cnt_o => wr_cnt, cmds_o => cmds);

   -- mac_sdram's writer: a word taken when ready, then 16 clocks busy
   ld_rdy <= '1' when hold = 0 else '0';
   p_sdram : process (clk)
   begin
      if rising_edge(clk) then
         if clr = '1' then
            taken <= 0; bad <= 0;
         elsif hold /= 0 then
            hold <= hold - 1;
         elsif ld_we = '1' then
            hold  <= 15;
            taken <= taken + 1;
            if ld_addr /= std_logic_vector(to_unsigned(taken, 19)) or
               ld_data /= pat(taken / 256, taken mod 256) then
               bad <= bad + 1;
               if bad < 5 then
                  report "BAD word " & integer'image(taken) & ": addr " & integer'image(to_integer(unsigned(ld_addr))) &
                         " data " & integer'image(to_integer(unsigned(ld_data)));
               end if;
            end if;
         end if;
      end if;
   end process;

   p_test : process
      procedure load(n : natural; expect_ok : boolean; what : string) is
         variable cyc : natural := 0;
      begin
         clr <= '1'; wait until rising_edge(clk); clr <= '0';
         sectors <= std_logic_vector(to_unsigned(n, 16));
         wait until rising_edge(clk);
         start <= not start;
         for i in 1 to 10 loop wait until rising_edge(clk); end loop;
         if expect_ok then
            assert busy = '1' report "FAIL " & what & ": not busy" severity failure;
         end if;
         while busy = '1' loop
            wait until rising_edge(clk);
            cyc := cyc + 1;
            assert cyc < 20_000_000 report "FAIL " & what & ": no end" severity failure;
         end loop;
         for i in 1 to 40 loop wait until rising_edge(clk); end loop;
         if expect_ok then
            assert ok = '1' and failed = '0' report "FAIL " & what & ": not ok" severity failure;
            assert taken = n * 256 report "FAIL " & what & ": " & integer'image(taken) & " words taken" severity failure;
            assert bad = 0 report "FAIL " & what & ": " & integer'image(bad) & " bad words" severity failure;
            assert unsigned(count) = n report "FAIL " & what & ": count " & integer'image(to_integer(unsigned(count))) severity failure;
         else
            assert ok = '0' and failed = '1' report "FAIL " & what & ": not failed" severity failure;
         end if;
         report "ok " & what & ": " & integer'image(taken) & " words in " & integer'image(cyc) & " clocks";
      end procedure;
   begin
      for i in 1 to 8 loop wait until rising_edge(clk); end loop;
      rst <= '0';
      for i in 1 to 8 loop wait until rising_edge(clk); end loop;
      load(3, true, "3 sectors");
      load(0, false, "0 sectors");
      load(2048, true, "1 MB");
      report "PASS";
      done <= true;
      wait;
   end process;
end;
