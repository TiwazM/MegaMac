----------------------------------------------------------------------------------
-- MegaPPC 2026-12-11 (its commit 17ba34b; z486 the same day: the same sdhost.vhd and the same
-- parked runs in disk_sd.vhd, behind the PC's last read; the old controller failed all 18 SPI
-- cases here)
--
-- Testbench: QNICE's own block reads (the firmware's FAT32 code) while the engine port has a
-- multi-block read run open on the card, as disk_sd keeps one behind the Mac's last read
-- (parked at its LIMIT, the card waiting with its clock stopped). Found on the board (M8k):
-- with the Mac idle the firmware read a FAT sector as 512 zeros and no error, the menu's
-- mount then said "Cannot read the image file (FAT32 error)".
--
-- A run of blocks in the model's upper half may move G_AHEAD blocks, then parks. QNICE reads block
-- 40; the run ends at its block boundary and the engine side starts the rest again (as
-- disk_sd does), which parks at once or after what its limit still allows. G_GAP clk_i clocks
-- after the first read's busy went away QNICE reads block 41, and so on (G_READS reads, the
-- limit one block further after each). Every byte QNICE reads and every byte of the run is
-- checked; no error bit, no protocol error at the card.
-- CORE/sim/run_sdhost_qmix.sh runs it (nvc) for both modes and a list of gaps.
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.sd_card_pkg.all;

entity tb_sdhost_qmix is
   generic (
      G_SPI_LOCKED : boolean := true;
      G_AHEAD      : natural := 2;
      G_GAP        : natural := 100;
      G_READS      : natural := 6;
      G_STREAM     : natural := 0;      -- blocks the run may go on by after each read
      G_NAME       : string  := "case";
      G_DEBUG      : boolean := false
   );
end entity tb_sdhost_qmix;

architecture sim of tb_sdhost_qmix is
   signal clk, clk2x : std_logic := '0';
   signal reset      : std_logic := '1';
   signal en, we     : std_logic := '0';
   signal reg        : std_logic_vector(2 downto 0) := "000";
   signal qd_i, qd_o : std_logic_vector(15 downto 0) := (others => '0');

   signal e_ready, e_start, e_abort : std_logic := '0';
   signal e_addr     : std_logic_vector(31 downto 0) := (others => '0');
   signal e_count    : std_logic_vector(15 downto 0) := (others => '0');
   signal e_limit    : std_logic_vector(15 downto 0) := x"0000";
   signal e_busy, e_done, e_error, e_blk, e_rd_we : std_logic;
   signal e_rd_blk, e_wr_blk : std_logic_vector(15 downto 0);
   signal e_rd_idx, e_wr_idx : std_logic_vector(8 downto 0);
   signal e_rd_data  : std_logic_vector(7 downto 0);

   signal sd_clk, h_cmd, h_cmd_oe, c_cmd, c_cmd_oe, cmd_line : std_logic;
   signal h_dat, h_dat_oe, c_dat, c_dat_oe, dat_line : std_logic_vector(3 downto 0);
   signal card_errors, card_writes : natural;
   signal card_spi : boolean;

   -- the run: blocks RUN_BASE .. RUN_BASE + 63; run_on starts it, run_allow = how many of its
   -- blocks may have been moved by now; run_done counts them, run_bad its wrong bytes,
   -- run_errs its transfers that ended with the error bit, run_starts its transfers
   constant RUN_BASE : natural := 32;       -- (the model has 64 blocks)
   constant RUN_LEN  : natural := 30;
   signal run_on     : std_logic := '0';
   signal run_allow  : natural := 0;
   signal run_done   : natural := 0;      -- blocks of the run that are in
   signal run_from   : natural := 0;      -- the current transfer's first block of the run
   signal run_bad, run_errs, run_starts, run_bytes : natural := 0;
   signal rd_we_d    : std_logic := '0';
begin

   p_clk : process
   begin
      clk2x <= '1'; clk <= '1'; wait for 5 ns;
      clk2x <= '0';             wait for 5 ns;
      clk2x <= '1'; clk <= '0'; wait for 5 ns;
      clk2x <= '0';             wait for 5 ns;
   end process p_clk;

   i_dut : entity work.sdhost
      generic map (G_HS => false, G_HALF_INIT => 16, G_MS => 1000)
      port map (
         clk_i => clk, clk2x_i => clk2x, reset_i => reset,
         en_i => en, we_i => we, reg_i => reg, data_i => qd_i, data_o => qd_o,
         e_ready_o => e_ready, e_start_i => e_start, e_write_i => '0',
         e_addr_i => e_addr, e_count_i => e_count, e_limit_i => e_limit, e_abort_i => e_abort,
         e_busy_o => e_busy, e_done_o => e_done, e_error_o => e_error, e_blk_o => e_blk,
         e_rd_we_o => e_rd_we, e_rd_blk_o => e_rd_blk, e_rd_idx_o => e_rd_idx,
         e_rd_data_o => e_rd_data,
         e_wr_blk_o => e_wr_blk, e_wr_idx_o => e_wr_idx, e_wr_data_i => x"00",
         sd_clk_o => sd_clk, cmd_o => h_cmd, cmd_oe_o => h_cmd_oe, cmd_i => cmd_line,
         dat_o => h_dat, dat_oe_o => h_dat_oe, dat_i => dat_line
      );

   cmd_line <= h_cmd when h_cmd_oe = '1' else c_cmd when c_cmd_oe = '1' else '1';
   g_dat : for l in 0 to 3 generate
      dat_line(l) <= h_dat(l) when h_dat_oe(l) = '1' else c_dat(l) when c_dat_oe(l) = '1' else '1';
   end generate;

   i_card : entity work.sd_card_model
      generic map (G_SPI_LOCKED => G_SPI_LOCKED, G_ABORT_ZERO => true, G_DEBUG => G_DEBUG)
      port map (
         clk_i => sd_clk, cmd_i => cmd_line, dat_i => dat_line,
         cmd_o => c_cmd, cmd_oe_o => c_cmd_oe, dat_o => c_dat, dat_oe_o => c_dat_oe,
         errors_o => card_errors, spi_o => card_spi, writes_o => card_writes
      );

   -- the engine side, as disk_sd's runner: a transfer for the rest of the run whenever none
   -- is open; its limit = what is allowed minus what is in; a transfer that ended early (QNICE
   -- came) goes on from the first block missing
   p_run : process (clk)
      variable b : natural;
      variable wait_n : natural := 0;
      variable open_x : boolean := false;   -- a transfer asked for and not yet over
   begin
      if rising_edge(clk) then
         e_start <= '0';
         if run_allow > run_from then
            e_limit <= std_logic_vector(to_unsigned(run_allow - run_from, 16));
         else
            e_limit <= x"0000";
         end if;
         rd_we_d <= e_rd_we;
         if e_rd_we = '1' and rd_we_d = '0' then
            b := RUN_BASE + run_from + to_integer(unsigned(e_rd_blk));
            run_bytes <= run_bytes + 1;
            if e_rd_data /= sd_init_byte(b, to_integer(unsigned(e_rd_idx))) then
               run_bad <= run_bad + 1;
            end if;
         end if;
         if e_blk = '1' then
            run_done <= run_done + 1;
         end if;
         if e_done = '1' then
            if e_error = '1' then
               run_errs <= run_errs + 1;
            end if;
            wait_n := 3;
            open_x := false;
         elsif wait_n /= 0 then
            wait_n := wait_n - 1;
         elsif run_on = '1' and not open_x and e_busy = '0' and e_start = '0' and e_ready = '1' and
               run_done < RUN_LEN then
            run_from <= run_done;
            e_addr   <= std_logic_vector(to_unsigned(RUN_BASE + run_done, 32));
            e_count  <= std_logic_vector(to_unsigned(RUN_LEN - run_done, 16));
            e_limit  <= std_logic_vector(to_unsigned(run_allow - run_done, 16));
            e_start  <= '1';
            run_starts <= run_starts + 1;
            open_x := true;
            wait_n := 2;
         end if;
      end if;
   end process p_run;

   p_test : process
      variable errors : natural := 0;
      variable v      : std_logic_vector(15 downto 0);
      variable bad, zeros : natural;

      procedure check(ok : boolean; what : string) is
      begin
         if ok then
            report "ok    " & what;
         else
            report "FAIL  " & what severity error;
            errors := errors + 1;
         end if;
      end procedure;

      procedure qread(r : natural; d : out std_logic_vector(15 downto 0)) is
      begin
         wait until falling_edge(clk);
         en <= '1'; we <= '0'; reg <= std_logic_vector(to_unsigned(r, 3));
         wait until rising_edge(clk);
         d := qd_o;
         wait until falling_edge(clk);
         en <= '0';
      end procedure;

      procedure qwrite(r : natural; d : natural) is
      begin
         wait until rising_edge(clk);
         en <= '1'; we <= '1'; reg <= std_logic_vector(to_unsigned(r, 3));
         qd_i <= std_logic_vector(to_unsigned(d, 16));
         wait until rising_edge(clk);        -- one falling edge: a command is a toggle
         en <= '0'; we <= '0';
         wait until rising_edge(clk);
      end procedure;

      -- QNICE reads block b as sd_library.asm does: address, command, wait for busy to go,
      -- then the 512 bytes through the cursor
      procedure qblock(b : natural; what : string) is
         variable c : std_logic_vector(15 downto 0);
         variable n : natural := 0;
      begin
         qwrite(0, b);
         qwrite(1, 0);
         qwrite(5, 1);
         loop
            qread(5, c);
            exit when c(15) = '0';
            n := n + 1;
            exit when n > 2_000_000;
         end loop;
         bad := 0; zeros := 0;
         for i in 0 to 511 loop
            qwrite(2, i);
            qread(3, v);
            if v(7 downto 0) /= sd_init_byte(b, i) then bad := bad + 1; end if;
            if v(7 downto 0) = x"00" then zeros := zeros + 1; end if;
         end loop;
         qread(4, v);
         check(bad = 0 and c(14) = '0',
               G_NAME & ": " & what & ": QNICE's read of block " & integer'image(b) & ": " &
               integer'image(bad) & " bytes wrong (" & integer'image(zeros) & " zero), CSR " &
               to_hstring(c) & ", error code " & to_hstring(v) & "; the run has " &
               integer'image(run_done) & " blocks in " & integer'image(run_starts) & " transfers");
      end procedure;
   begin
      reset <= '1';
      wait for 200 ns;
      wait until rising_edge(clk);
      reset <= '0';
      for t in 0 to 60_000_000 / 20 loop
         wait until rising_edge(clk);
         exit when e_ready = '1';
      end loop;
      check(e_ready = '1', G_NAME & ": init, card " & boolean'image(card_spi) & " SPI");

      run_allow <= G_AHEAD;
      run_on    <= '1';
      -- the run moves what it may and parks
      for t in 0 to 2_000_000 loop
         wait until rising_edge(clk);
         exit when run_done = G_AHEAD;
      end loop;
      for t in 1 to 5000 loop wait until rising_edge(clk); end loop;
      check(run_done = G_AHEAD, G_NAME & ": the run parked after " & integer'image(run_done) & " blocks");

      for r in 0 to G_READS - 1 loop
         qblock(40 + r, "read " & integer'image(r));
         for t in 1 to G_GAP loop wait until rising_edge(clk); end loop;
         if G_STREAM /= 0 then
            run_allow <= run_allow + G_STREAM;   -- the run streams again when QNICE comes next
         elsif r mod 2 = 1 then
            run_allow <= run_allow + 1;      -- every second read the Mac took a block
         end if;
      end loop;

      -- the run to its end
      run_allow <= RUN_LEN;
      for t in 0 to 20_000_000 loop
         wait until rising_edge(clk);
         exit when run_done = RUN_LEN and e_busy = '0';
      end loop;
      check(run_done = RUN_LEN and run_bad = 0 and run_errs = 0 and run_bytes = 512 * RUN_LEN,
            G_NAME & ": the run: " & integer'image(run_done) & " blocks, " & integer'image(run_bytes) &
            " bytes, " & integer'image(run_bad) & " wrong, " & integer'image(run_errs) &
            " transfers with an error, " & integer'image(run_starts) & " transfers");
      check(card_errors = 0, G_NAME & ": the card saw " & integer'image(card_errors) & " protocol errors");

      if errors = 0 then
         report "PASS: all checks (" & G_NAME & ")";
      else
         report "FAILED: " & integer'image(errors) & " checks (" & G_NAME & ")" severity error;
      end if;
      std.env.finish;
   end process p_test;

end architecture sim;
