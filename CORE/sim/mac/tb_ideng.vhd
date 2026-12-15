---------------------------------------------------------------------------------------------------------
-- MegaMac: ide_engine on a fragmented image (2026-10-29).
--
-- The extent map of disk.old on Steve's card (33 pieces, 31 of them in the first 2.4 MB, where
-- HFS keeps its catalog): READ/WRITE SECTORS of random lengths all over that region, each
-- sector checked against the SD block the FAT32 layout says it lives in. The SD host engine
-- port is modelled (one byte per clock, the flow control of sd_limit), the rings are the
-- testbench's arrays. PASS/FAILED.
---------------------------------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_ideng is
end entity;

architecture sim of tb_ideng is
   constant RING_LOG2 : natural := 3;
   constant RING      : natural := 2 ** RING_LOG2;
   constant SHIFT     : natural := 6;                  -- 64 sectors per cluster
   constant DEV_CLUS  : natural := 32 + 2 * 29952;     -- block of cluster 2 on the card
   constant BASE      : natural := DEV_CLUS - 2 * 64;  -- block of "cluster 0"
   constant SECTS     : natural := 8192000;

   type t_ext is array (natural range <>) of natural;
   constant EXT_FIRST : t_ext := (17, 20, 23, 29, 31, 62, 65, 68, 82, 91, 94, 97, 100, 102, 139, 146, 148,
                                  172, 194, 197, 204, 206, 9002, 14891, 137007, 137011, 137014, 137025,
                                  137031, 137101, 137112, 137127, 140638);
   constant EXT_LEN   : t_ext := (1, 2, 5, 1, 1, 2, 1, 1, 7, 2, 1, 1, 1, 2, 2, 1, 11,
                                  1, 1, 2, 1, 1, 1, 1, 3, 2, 3, 1,
                                  1, 1, 13, 3510, 124416);
   constant N_EXT      : natural := EXT_FIRST'length;

   -- the block of an image sector, from the extent list
   function blk_of(lba : natural) return natural is
      variable ci, cum : natural;
   begin
      ci := lba / 64; cum := 0;
      for i in 0 to N_EXT - 1 loop
         if ci < cum + EXT_LEN(i) then
            return BASE + (EXT_FIRST(i) + ci - cum) * 64 + (lba mod 64);
         end if;
         cum := cum + EXT_LEN(i);
      end loop;
      return 0;
   end function;

   signal clk      : std_logic := '0';
   signal rst      : std_logic := '1';
   signal rst_tgl  : std_logic := '0';          -- eng-wait: a reset event while the engine waits
   signal sd_ready : std_logic := '1';          -- eng-wait: the card's controller initialised
   signal fwd_last : std_logic_vector(79 downto 0);   -- fwd-last: the last forward and why
   signal tf       : std_logic_vector(55 downto 0) := (others => '0');
   signal cmd_tgl  : std_logic := '0';
   signal fw_tgl   : std_logic;
   signal cfg_wr   : std_logic := '0';
   signal map_addr : std_logic_vector(11 downto 0);
   signal map_data : std_logic_vector(15 downto 0) := (others => '0');
   signal acc_tgl, acc_wr, rdy_tgl, fin_tgl, fin_err : std_logic;
   signal free_tgl : std_logic := '0';
   signal rr_we    : std_logic;
   signal rr_addr  : std_logic_vector(RING_LOG2 + 7 downto 0);
   signal rr_data  : std_logic_vector(15 downto 0);
   signal wr_addr  : std_logic_vector(RING_LOG2 + 7 downto 0);
   signal wr_data  : std_logic_vector(15 downto 0) := (others => '0');
   signal sd_start, sd_write, sd_abort : std_logic;
   signal sd_addr  : std_logic_vector(31 downto 0);
   signal sd_count, sd_limit : std_logic_vector(15 downto 0);
   signal sd_busy, sd_done, sd_error, sd_blk, sd_rd_we : std_logic := '0';
   signal sd_rd_blk, sd_wr_blk : std_logic_vector(15 downto 0) := (others => '0');
   signal sd_rd_idx, sd_wr_idx : std_logic_vector(8 downto 0) := (others => '0');
   signal sd_rd_data : std_logic_vector(7 downto 0) := (others => '0');
   signal sd_wr_data : std_logic_vector(7 downto 0);

   type t_mem is array (natural range <>) of std_logic_vector(15 downto 0);
   signal map_mem  : t_mem(0 to 4095) := (others => (others => '0'));
   signal rring    : t_mem(0 to RING * 256 - 1) := (others => (others => '0'));
   signal wring    : t_mem(0 to RING * 256 - 1) := (others => (others => '0'));

   signal errors   : natural := 0;
   signal sd_errs  : natural := 0;
   signal rdy_n    : natural := 0;       -- rdy toggles seen
   signal fin_n    : natural := 0;
   signal acc_n    : natural := 0;
   signal fw_n     : natural := 0;
   signal done     : boolean := false;
begin
   clk <= not clk after 10 ns when not done;

   uut : entity work.ide_engine
      generic map (G_RING_LOG2 => RING_LOG2)
      port map (
         clk_i => clk, rst_i => rst, tf_i => tf, cmd_tgl_i => cmd_tgl, rst_tgl_i => rst_tgl,
         fw_cmd_tgl_o => fw_tgl,
         cfg_mode0_i => "01", cfg_mode1_i => "00",
         cfg_sects0_i => std_logic_vector(to_unsigned(SECTS, 32)), cfg_sects1_i => (others => '0'),
         cfg_base0_i => std_logic_vector(to_unsigned(BASE, 32)), cfg_base1_i => (others => '0'),
         cfg_shift0_i => std_logic_vector(to_unsigned(SHIFT, 3)), cfg_shift1_i => "000",
         cfg_wr_i => cfg_wr, map_addr_o => map_addr, map_data_i => map_data,
         acc_tgl_o => acc_tgl, acc_wr_o => acc_wr, rdy_tgl_o => rdy_tgl, fin_tgl_o => fin_tgl,
         fin_err_o => fin_err, free_tgl_i => free_tgl, fwd_last_o => fwd_last,
         rring_we_o => rr_we, rring_addr_o => rr_addr, rring_data_o => rr_data,
         wring_addr_o => wr_addr, wring_data_i => wr_data,
         sd_ready_i => sd_ready, sd_gnt_i => '1',
         sd_start_o => sd_start, sd_write_o => sd_write, sd_addr_o => sd_addr, sd_count_o => sd_count,
         sd_limit_o => sd_limit, sd_abort_o => sd_abort, sd_busy_i => sd_busy, sd_done_i => sd_done,
         sd_error_i => sd_error, sd_blk_i => sd_blk, sd_rd_we_i => sd_rd_we, sd_rd_blk_i => sd_rd_blk,
         sd_rd_idx_i => sd_rd_idx, sd_rd_data_i => sd_rd_data, sd_wr_blk_i => sd_wr_blk,
         sd_wr_idx_i => sd_wr_idx, sd_wr_data_o => sd_wr_data);

   -- the memories: map and write ring read one clock after the address, read ring written
   mems : process (clk)
   begin
      if rising_edge(clk) then
         map_data <= map_mem(to_integer(unsigned(map_addr)));
         wr_data  <= wring(to_integer(unsigned(wr_addr)));
         if rr_we = '1' then
            rring(to_integer(unsigned(rr_addr))) <= rr_data;
         end if;
      end if;
   end process;

   -- toggles counted
   cnt : process (clk)
      variable rdy_q, fin_q, acc_q, fw_q : std_logic := '0';
   begin
      if rising_edge(clk) then
         if rdy_tgl /= rdy_q then rdy_q := rdy_tgl; rdy_n <= rdy_n + 1; end if;
         if fin_tgl /= fin_q then fin_q := fin_tgl; fin_n <= fin_n + 1; end if;
         if acc_tgl /= acc_q then acc_q := acc_tgl; acc_n <= acc_n + 1; end if;
         if fw_tgl /= fw_q then fw_q := fw_tgl; fw_n <= fw_n + 1; end if;
      end if;
   end process;

   -- the SD host engine port: a read delivers block A as bytes A(31..0), then (A + idx) mod 256;
   -- a write receives a sector whose first 4 bytes name the image sector the CPU put there, and
   -- checks that it is going to that sector's block
   sdm : process
      variable a, n, lba, got : natural;
      variable pre : natural := 0;
      variable w : boolean;
      variable by : std_logic_vector(7 downto 0);
   begin
      wait until rising_edge(clk) and sd_start = '1';
      a := to_integer(unsigned(sd_addr)); n := to_integer(unsigned(sd_count)); w := sd_write = '1';
      -- preemption: a QNICE command ends the transfer early at a block boundary (every 3rd
      -- transfer of more than one block delivers a part of it)
      pre := (pre + 1) mod 3;
      if pre = 0 and n > 1 then n := 1 + (a mod (n - 1)); end if;
      sd_busy <= '1';
      for b in 0 to n - 1 loop
         -- flow control
         while b >= to_integer(unsigned(sd_limit)) loop wait until rising_edge(clk); end loop;
         if not w then
            for idx in 0 to 511 loop
               case idx is
                  when 0 => by := std_logic_vector(to_unsigned((a + b) / 16777216 mod 256, 8));
                  when 1 => by := std_logic_vector(to_unsigned((a + b) / 65536 mod 256, 8));
                  when 2 => by := std_logic_vector(to_unsigned((a + b) / 256 mod 256, 8));
                  when 3 => by := std_logic_vector(to_unsigned((a + b) mod 256, 8));
                  when others => by := std_logic_vector(to_unsigned((a + b + idx) mod 256, 8));
               end case;
               sd_rd_we <= '1'; sd_rd_blk <= std_logic_vector(to_unsigned(b, 16));
               sd_rd_idx <= std_logic_vector(to_unsigned(idx, 9)); sd_rd_data <= by;
               wait until rising_edge(clk);
            end loop;
            sd_rd_we <= '0';
         else
            got := 0;
            for idx in 0 to 511 loop
               sd_wr_blk <= std_logic_vector(to_unsigned(b, 16));
               sd_wr_idx <= std_logic_vector(to_unsigned(idx, 9));
               wait until rising_edge(clk); wait until rising_edge(clk); wait until rising_edge(clk);
               if idx < 4 then got := got * 256 + to_integer(unsigned(sd_wr_data)); end if;
               if idx = 4 then
                  if blk_of(got) /= a + b then
                     report "WRITE: sector " & integer'image(got) & " went to block " & integer'image(a + b) &
                            " instead of " & integer'image(blk_of(got)) severity error;
                     sd_errs <= sd_errs + 1;
                  end if;
               end if;
            end loop;
         end if;
         sd_blk <= '1'; wait until rising_edge(clk); sd_blk <= '0';
      end loop;
      wait until rising_edge(clk);
      sd_done <= '1'; sd_busy <= '0'; wait until rising_edge(clk); sd_done <= '0';
   end process;

   -- the CPU side: commands
   stim : process
      variable seed : natural := 12345;
      variable lba, n, k, exp, got, fin0, acc0, fw0 : natural;
      variable w : boolean;
      procedure rnd(limit : natural; v : out natural) is
      begin
         seed := (seed * 75 + 74) mod 65537;
         v := seed mod limit;
      end procedure;
      -- the task file of a READ/WRITE SECTORS of unit 0
      procedure settf(l : natural; cnt : natural; cb : std_logic_vector(7 downto 0)) is
      begin
         tf <= "0100" & std_logic_vector(to_unsigned(l / 16777216, 4)) &           -- devh: LBA, unit 0
               std_logic_vector(to_unsigned(l / 65536 mod 256, 8)) &
               std_logic_vector(to_unsigned(l / 256 mod 256, 8)) &
               std_logic_vector(to_unsigned(l mod 256, 8)) &
               std_logic_vector(to_unsigned(cnt mod 256, 8)) & x"00" & cb;
      end procedure;
      -- dip > 0 (eng-wait, 2026-12-16): the card is not ready when the command arrives and comes back
      -- dip clocks later; the engine must neither accept nor forward the command meanwhile
      procedure command(l : natural; cnt : natural; wr : boolean; dip : natural := 0) is
         variable rdy0 : natural;
         variable cb : std_logic_vector(7 downto 0);
      begin
         acc0 := acc_n; fw0 := fw_n; fin0 := fin_n; rdy0 := rdy_n;
         if wr then cb := x"30"; else cb := x"20"; end if;
         settf(l, cnt, cb);
         if dip > 0 then sd_ready <= '0'; end if;
         wait until rising_edge(clk);
         cmd_tgl <= not cmd_tgl;
         if dip > 0 then
            for i in 1 to dip loop wait until rising_edge(clk); end loop;
            if acc_n /= acc0 or fw_n /= fw0 then
               report "eng-wait: the engine did not wait for the card: lba " & integer'image(l) &
                      " accepted " & integer'image(acc_n - acc0) & " forwarded " & integer'image(fw_n - fw0) severity error;
               errors <= errors + 1; wait until rising_edge(clk);
            end if;
            sd_ready <= '1';
         end if;
         while acc_n = acc0 and fw_n = fw0 loop wait until rising_edge(clk); end loop;
         if fw_n /= fw0 then
            report "command forwarded to the firmware: lba " & integer'image(l) & " n " & integer'image(cnt) severity error;
            errors <= errors + 1; wait until rising_edge(clk); return;
         end if;
         for k in 0 to cnt - 1 loop
            if not wr then
               while rdy_n < rdy0 + k + 1 loop wait until rising_edge(clk); end loop;
               wait until rising_edge(clk);
               exp := blk_of(l + k);
               got := to_integer(unsigned(rring((k mod RING) * 256))) * 65536 +
                      to_integer(unsigned(rring((k mod RING) * 256 + 1)));
               if got /= exp then
                  report "READ: sector " & integer'image(l + k) & " came from block " & integer'image(got) &
                         " instead of " & integer'image(exp) & " (k " & integer'image(k) & " of " & integer'image(cnt) & ")" severity error;
                  errors <= errors + 1;
               end if;
               if to_integer(unsigned(rring((k mod RING) * 256 + 255))) /=
                  ((exp + 510) mod 256) * 256 + (exp + 511) mod 256 then
                  report "READ: last word wrong in sector " & integer'image(l + k) severity error;
                  errors <= errors + 1;
               end if;
               free_tgl <= not free_tgl;              -- the slot is free again
            else
               -- fill slot k mod RING (at most RING ahead of what the card took)
               while k >= rdy_n - rdy0 + RING loop wait until rising_edge(clk); end loop;
               wring((k mod RING) * 256)     <= std_logic_vector(to_unsigned((l + k) / 65536, 16));
               wring((k mod RING) * 256 + 1) <= std_logic_vector(to_unsigned((l + k) mod 65536, 16));
               wait until rising_edge(clk);
               free_tgl <= not free_tgl;              -- the slot is filled
            end if;
            wait until rising_edge(clk);
         end loop;
         if wr then
            while fin_n = fin0 loop wait until rising_edge(clk); end loop;
            if fin_err = '1' then
               report "WRITE: fin_err at lba " & integer'image(l) severity error; errors <= errors + 1;
            end if;
         end if;
         for i in 1 to 8 loop wait until rising_edge(clk); end loop;
      end procedure;
   begin
      -- the map, FAT32$FILE_MAP format: n, then first lo/hi, len lo/hi per extent
      map_mem(0) <= std_logic_vector(to_unsigned(N_EXT, 16));
      for i in 0 to N_EXT - 1 loop
         map_mem(1 + 4 * i) <= std_logic_vector(to_unsigned(EXT_FIRST(i) mod 65536, 16));
         map_mem(2 + 4 * i) <= std_logic_vector(to_unsigned(EXT_FIRST(i) / 65536, 16));
         map_mem(3 + 4 * i) <= std_logic_vector(to_unsigned(EXT_LEN(i) mod 65536, 16));
         map_mem(4 + 4 * i) <= std_logic_vector(to_unsigned(EXT_LEN(i) / 65536, 16));
      end loop;
      for i in 1 to 4 loop wait until rising_edge(clk); end loop;
      rst <= '0';
      cfg_wr <= '1'; wait until rising_edge(clk); cfg_wr <= '0';
      for i in 1 to 4 loop wait until rising_edge(clk); end loop;

      -- 1. every sector of the fragmented region once, in runs of 1..256, forwards
      lba := 0;
      while lba < 5000 loop
         rnd(256, n); n := n + 1;
         command(lba, n, false);
         lba := lba + n;
      end loop;
      report "forward sweep done: errors " & integer'image(errors);
      -- 2. random reads and writes, both directions (the extent cache)
      for i in 1 to 300 loop
         rnd(4800, lba); rnd(256, n); n := n + 1; rnd(2, k);
         command(lba, n, k = 1);
      end loop;
      report "random sweep done: errors " & integer'image(errors) & " sd " & integer'image(sd_errs);
      -- 3. single sectors, backwards (HFS catalog nodes)
      lba := 4700;
      while lba > 41 loop
         command(lba, 1, false);
         rnd(40, n); lba := lba - n - 1;
      end loop;
      -- 4. a read spanning the two big pieces at the far end
      command(2424832 / 512 - 100, 200, false);
      command(117440512 / 512 - 3, 8, true);

      -- 5. eng-wait (2026-12-16): the card not ready (its controller re-initialising) when an in-range
      --    command arrives: the engine waits - neither accepts nor forwards - and serves it when the card
      --    is back. Before, it forwarded the command to the firmware's ATA server, which knows no image
      --    and answers zeros: the ROM's read of the disk's block 0 at its scan got a driverless DDM and
      --    the disk was dropped (M9-bp..bpT-R6). An out-of-range command is forwarded at once as before,
      --    and a reset while waiting drops the command.
      command(100, 2, false, 400);
      command(4000, 1, true, 300);
      command(2424832 / 512 - 10, 20, false, 1000);
      report "eng-wait: the three dips done, errors " & integer'image(errors);
      sd_ready <= '0'; fw0 := fw_n; acc0 := acc_n;
      settf(SECTS + 5, 1, x"20");                 -- beyond the image: the firmware's
      wait until rising_edge(clk); cmd_tgl <= not cmd_tgl;
      k := 0;
      while fw_n = fw0 and k < 200 loop wait until rising_edge(clk); k := k + 1; end loop;
      if fw_n = fw0 or acc_n /= acc0 then
         report "eng-wait: an out-of-range command was not forwarded while the card was not ready" severity error;
         errors <= errors + 1; wait until rising_edge(clk);
      end if;
      -- fwd-last: that forward's record - the task file and the verdicts (ready 0, gnt 1, LBA mode, an engine
      -- command, the mode set, OUT of range, behind the skip, no CHS, no bound)
      if fwd_last(15 downto 0) /= x"005E" or fwd_last(31 downto 16) /= x"0020" or
         fwd_last(47 downto 32) /= std_logic_vector(to_unsigned((SECTS + 5) mod 256, 8)) & x"01" or
         fwd_last(63 downto 48) /= std_logic_vector(to_unsigned((SECTS + 5) / 65536 mod 256, 8)) &
                                   std_logic_vector(to_unsigned((SECTS + 5) / 256 mod 256, 8)) or
         fwd_last(79 downto 64) /= x"00" & "0100" & std_logic_vector(to_unsigned((SECTS + 5) / 16777216, 4)) then
         report "fwd-last: wrong record " & to_hstring(fwd_last) severity error;
         errors <= errors + 1; wait until rising_edge(clk);
      else
         report "fwd-last: the out-of-range forward's record is right: " & to_hstring(fwd_last);
      end if;
      fw0 := fw_n;
      settf(300, 1, x"20");                       -- in range, the card not ready: waits
      wait until rising_edge(clk); cmd_tgl <= not cmd_tgl;
      for i in 1 to 100 loop wait until rising_edge(clk); end loop;
      rst_tgl <= not rst_tgl;                     -- a reset: the command is dropped
      for i in 1 to 100 loop wait until rising_edge(clk); end loop;
      sd_ready <= '1';
      for i in 1 to 200 loop wait until rising_edge(clk); end loop;
      if acc_n /= acc0 or fw_n /= fw0 then
         report "eng-wait: a reset while waiting did not drop the command: accepted " & integer'image(acc_n - acc0) &
                " forwarded " & integer'image(fw_n - fw0) severity error;
         errors <= errors + 1; wait until rising_edge(clk);
      end if;
      command(300, 1, false);                     -- and the engine is idle again
      -- the bound: a card that never comes back - after 2^26 clocks the command goes to the firmware
      sd_ready <= '0'; fw0 := fw_n; acc0 := acc_n;
      settf(301, 1, x"20");
      wait until rising_edge(clk); cmd_tgl <= not cmd_tgl;
      k := 0;
      while fw_n = fw0 and acc_n = acc0 and k < 80000000 loop wait until rising_edge(clk); k := k + 1; end loop;
      if fw_n = fw0 or acc_n /= acc0 or k < 67000000 then
         report "eng-wait: the bound: forwarded " & integer'image(fw_n - fw0) & " accepted " & integer'image(acc_n - acc0) &
                " after " & integer'image(k) & " clocks" severity error;
         errors <= errors + 1; wait until rising_edge(clk);
      elsif fwd_last(15 downto 0) /= x"117E" or fwd_last(79 downto 72) /= x"01" then
         report "fwd-last: the bound's record is wrong: " & to_hstring(fwd_last) severity error;
         errors <= errors + 1; wait until rising_edge(clk);
      else
         report "eng-wait: the bound forwarded the command after " & integer'image(k) & " clocks, record " & to_hstring(fwd_last);
      end if;
      sd_ready <= '1';
      command(301, 1, false);
      report "eng-wait done: errors " & integer'image(errors);

      if errors = 0 and sd_errs = 0 then
         report "PASS: tb_ideng - " & integer'image(acc_n) & " commands on the 33-piece map";
      else
         report "FAILED: tb_ideng - " & integer'image(errors) & " data errors, " & integer'image(sd_errs) & " write placement errors" severity error;
      end if;
      done <= true;
      wait;
   end process;
end architecture;
