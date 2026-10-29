---------------------------------------------------------------------------------------------------------
-- MegaMac: the whole disk read/write chain on a fragmented image (2026-10-29).
--
-- mac_esp (the 53C96) -> mac_scsi -> ide_board (its sector engine, rings, map) -> a model of
-- the SD host's engine port, with the extent map of disk.old on Steve's card (33 pieces, 31
-- of them in the first 2.4 MB). The host side issues READ(10)/WRITE(10) the way the Mac's ROM
-- driver does and checks every byte against the SD block the FAT says the sector lives in;
-- the SD model checks where every written sector lands. PASS/FAILED.
---------------------------------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_fragdisk is end;
architecture sim of tb_fragdisk is
   constant T  : time := 35.24 ns;              -- the core clock
   constant TQ : time := 20 ns;                 -- the QNICE clock (50 MHz)
   constant SHIFT    : natural := 6;
   constant DEV_CLUS : natural := 32 + 2 * 29952 + 32768;    -- block of cluster 2 (card absolute)
   constant BASE     : natural := DEV_CLUS - 2 * 64;
   constant SECTS    : natural := 8192000;

   type t_ext is array (natural range <>) of natural;
   constant EXT_FIRST : t_ext := (17, 20, 23, 29, 31, 62, 65, 68, 82, 91, 94, 97, 100, 102, 139, 146, 148,
                                  172, 194, 197, 204, 206, 9002, 14891, 137007, 137011, 137014, 137025,
                                  137031, 137101, 137112, 137127, 140638);
   constant EXT_LEN   : t_ext := (1, 2, 5, 1, 1, 2, 1, 1, 7, 2, 1, 1, 1, 2, 2, 1, 11,
                                  1, 1, 2, 1, 1, 1, 1, 3, 2, 3, 1, 1, 1, 13, 3510, 124416);
   constant N_EXT     : natural := EXT_FIRST'length;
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
   -- byte idx of SD block a
   function sd_byte(a : natural; idx : natural) return std_logic_vector is
   begin
      case idx is
         when 0 => return std_logic_vector(to_unsigned(a / 16777216 mod 256, 8));
         when 1 => return std_logic_vector(to_unsigned(a / 65536 mod 256, 8));
         when 2 => return std_logic_vector(to_unsigned(a / 256 mod 256, 8));
         when 3 => return std_logic_vector(to_unsigned(a mod 256, 8));
         when others => return std_logic_vector(to_unsigned((a + idx) mod 256, 8));
      end case;
   end function;

   signal clk, qclk : std_logic := '0';
   signal rst  : std_logic := '1';
   signal qrst : std_logic := '1';
   signal done : boolean := false;
   -- the host side (as mac_io drives it)
   signal stb, pdma, rw : std_logic := '0';
   signal uds_n, lds_n  : std_logic := '0';
   signal reg  : std_logic_vector(3 downto 0) := x"0";
   signal wd, rd : std_logic_vector(15 downto 0) := x"0000";
   signal wait_s, irq, drq : std_logic;
   -- the SCSI bus
   signal sel_stb, sel_atn, sel_ok, bsy, tx_stb, tx_rdy, rx_valid, rx_ack, msgacc, busrst : std_logic;
   signal sel_id : std_logic_vector(2 downto 0);
   signal phase  : std_logic_vector(2 downto 0);
   signal tx_data, rx_data : std_logic_vector(7 downto 0);
   -- the ATA port
   signal a_sel, a_rw, a_uds_n, a_lds_n, a_ready, activity : std_logic;
   signal a_addr : std_logic_vector(18 downto 1);
   signal a_din, a_dout : std_logic_vector(15 downto 0);
   signal ustate : std_logic_vector(5 downto 0);
   -- the board's QNICE side
   signal q_addr : std_logic_vector(27 downto 0) := (others => '0');
   signal q_data : std_logic_vector(15 downto 0) := (others => '0');
   signal q_ce, q_we : std_logic := '0';
   signal q_rdata : std_logic_vector(15 downto 0);
   signal q_wait  : std_logic;
   signal ide_irq, ide_act : std_logic;
   signal dm_req : std_logic;
   -- the SD engine port
   signal sd_start, sd_write, sd_abort, sd_slot : std_logic;
   signal sd_addr  : std_logic_vector(31 downto 0);
   signal sd_count, sd_limit : std_logic_vector(15 downto 0);
   signal sd_busy, sd_done, sd_error, sd_blk, sd_rd_we : std_logic := '0';
   signal sd_rd_blk, sd_wr_blk : std_logic_vector(15 downto 0) := (others => '0');
   signal sd_rd_idx, sd_wr_idx : std_logic_vector(8 downto 0) := (others => '0');
   signal sd_rd_data : std_logic_vector(7 downto 0) := (others => '0');
   signal sd_wr_data : std_logic_vector(7 downto 0);
   signal sd_errs  : natural := 0;
   signal cfg_done : boolean := false;
   signal sd_xfers : natural := 0;
begin
   clk  <= not clk after T / 2 when not done;
   qclk <= not qclk after TQ / 2 when not done;

   uut_esp : entity work.mac_esp
      port map (clk_i => clk, rst_i => rst, stb_i => stb, pdma_i => pdma, reg_i => reg, rw_i => rw,
                uds_n_i => uds_n, lds_n_i => lds_n, wdata_i => wd, rdata_o => rd, wait_o => wait_s,
                irq_o => irq, drq_o => drq,
                sel_stb_o => sel_stb, sel_id_o => sel_id, sel_atn_o => sel_atn, sel_ok_i => sel_ok, bsy_i => bsy,
                phase_i => phase, tx_stb_o => tx_stb, tx_data_o => tx_data, tx_rdy_i => tx_rdy,
                rx_valid_i => rx_valid, rx_data_i => rx_data, rx_ack_o => rx_ack, msgacc_o => msgacc, busrst_o => busrst);

   uut_scsi : entity work.mac_scsi
      generic map (G_TMO_LOG2 => 20)
      port map (clk_i => clk, rst_i => rst,
                u0_present_i => '1', u0_cdrom_i => '0', u0_wprot_i => '0', u0_sects_i => std_logic_vector(to_unsigned(SECTS, 32)),
                u1_present_i => '0', u1_cdrom_i => '1', u1_wprot_i => '0', u1_sects_i => (others => '0'), state_o => ustate,
                sel_stb_i => sel_stb, sel_id_i => sel_id, sel_atn_i => sel_atn, sel_ok_o => sel_ok, bsy_o => bsy,
                phase_o => phase, tx_stb_i => tx_stb, tx_data_i => tx_data, tx_rdy_o => tx_rdy,
                rx_valid_o => rx_valid, rx_data_o => rx_data, rx_ack_i => rx_ack, msgacc_i => msgacc, busrst_i => busrst,
                ata_sel_o => a_sel, ata_rw_o => a_rw, ata_addr_o => a_addr, ata_uds_n_o => a_uds_n, ata_lds_n_o => a_lds_n,
                ata_data_o => a_din, ata_data_i => a_dout, ata_ready_i => a_ready, activity_o => activity);

   uut_board : entity work.ide_board
      generic map (G_ROM_BASE => (others => '0'))
      port map (
         clk_i => clk, rst_i => rst, sel_i => a_sel, rw_i => a_rw, uds_n_i => a_uds_n, lds_n_i => a_lds_n,
         gayle_i => '0', addr_i => a_addr, data_i => a_din, data_o => a_dout, ready_o => a_ready,
         board_ena_o => open, activity_o => ide_act, irq_o => ide_irq,
         ids_rdy_i => '0', ids_we_o => open, ids_data_o => open, ids_last_o => open, ids_cons_i => "00",
         dm_req_o => dm_req, dm_we_o => open, dm_line_o => open, dm_addr_o => open, dm_be_o => open,
         dm_data_o => open, dm_rdata_i => (others => '0'), dm_ack_i => dm_req,
         rom_avm_read_o => open, rom_avm_address_o => open, rom_avm_waitrequest_i => '0',
         rom_avm_readdata_i => x"FFFF", rom_avm_readdatavalid_i => '0',
         qnice_clk_i => qclk, qnice_rst_i => qrst, qnice_addr_i => q_addr, qnice_data_i => q_data,
         qnice_ce_i => q_ce, qnice_we_i => q_we, qnice_data_o => q_rdata, qnice_wait_o => q_wait,
         sd_slot_o => sd_slot, sd_ready_i => '1', sd_gnt_i => '1',
         sd_start_o => sd_start, sd_write_o => sd_write, sd_addr_o => sd_addr, sd_count_o => sd_count,
         sd_limit_o => sd_limit, sd_abort_o => sd_abort, sd_busy_i => sd_busy, sd_done_i => sd_done,
         sd_error_i => sd_error, sd_blk_i => sd_blk, sd_rd_we_i => sd_rd_we, sd_rd_blk_i => sd_rd_blk,
         sd_rd_idx_i => sd_rd_idx, sd_rd_data_i => sd_rd_data, sd_wr_blk_i => sd_wr_blk,
         sd_wr_idx_i => sd_wr_idx, sd_wr_data_o => sd_wr_data);

   -- the SD host engine port (QNICE clock): block A reads as sd_byte(A, idx); a written
   -- sector names its image sector in its first 4 bytes, checked against its block
   sdm : process
      variable a, n, got : natural;
      variable pre : natural := 0;
      variable w : boolean;
   begin
      wait until rising_edge(qclk) and sd_start = '1';
      a := to_integer(unsigned(sd_addr)); n := to_integer(unsigned(sd_count)); w := sd_write = '1';
      pre := (pre + 1) mod 3;
      if pre = 0 and n > 1 then n := 1 + (a mod (n - 1)); end if;    -- preempted by QNICE
      sd_busy <= '1'; sd_xfers <= sd_xfers + 1;
      for b in 0 to n - 1 loop
         while b >= to_integer(unsigned(sd_limit)) loop wait until rising_edge(qclk); end loop;
         if not w then
            for idx in 0 to 511 loop
               sd_rd_we <= '1'; sd_rd_blk <= std_logic_vector(to_unsigned(b, 16));
               sd_rd_idx <= std_logic_vector(to_unsigned(idx, 9)); sd_rd_data <= sd_byte(a + b, idx);
               wait until rising_edge(qclk);
            end loop;
            sd_rd_we <= '0';
         else
            got := 0;
            for idx in 0 to 511 loop
               sd_wr_blk <= std_logic_vector(to_unsigned(b, 16));
               sd_wr_idx <= std_logic_vector(to_unsigned(idx, 9));
               wait until rising_edge(qclk); wait until rising_edge(qclk); wait until rising_edge(qclk);
               if idx < 4 then got := got * 256 + to_integer(unsigned(sd_wr_data)); end if;
               if idx = 4 and blk_of(got) /= a + b then
                  report "WRITE: sector " & integer'image(got) & " went to block " & integer'image(a + b) &
                         " instead of " & integer'image(blk_of(got)) severity error;
                  sd_errs <= sd_errs + 1;
               end if;
            end loop;
         end if;
         sd_blk <= '1'; wait until rising_edge(qclk); sd_blk <= '0';
      end loop;
      wait until rising_edge(qclk);
      sd_done <= '1'; sd_busy <= '0'; wait until rising_edge(qclk); sd_done <= '0';
   end process;

   -- monitor: the first 24 ATA bus cycles mac_scsi issues
   mon : process (clk)
      variable n : natural := 0;
      variable seen : std_logic := '0';
   begin
      if rising_edge(clk) then
         if a_sel = '1' and a_ready = '1' and seen = '0' and n < 24 then
            report "ATA " & std_logic'image(a_rw) & " addr " & integer'image(to_integer(unsigned(a_addr))) &
                   " data " & integer'image(to_integer(unsigned(a_din))) & " rdata " & integer'image(to_integer(unsigned(a_dout))) &
                   " uds " & std_logic'image(a_uds_n) & " lds " & std_logic'image(a_lds_n);
            n := n + 1;
         end if;
         seen := a_sel and a_ready;
      end if;
   end process;

   mon2 : process (clk)
      variable last : std_logic_vector(7 downto 0) := x"00";
      variable lastp, laste : std_logic := 'U';
      alias dv is <<signal .tb_fragdisk.uut_board.tf_devh : std_logic_vector(7 downto 0)>>;
      alias pr is <<signal .tb_fragdisk.uut_board.m_present : std_logic>>;
      alias en is <<signal .tb_fragdisk.uut_board.m_board_ena : std_logic>>;
   begin
      if rising_edge(clk) then
         if dv /= last then report "board tf_devh -> " & integer'image(to_integer(unsigned(dv))); last := dv; end if;
         if pr /= lastp then report "board m_present -> " & std_logic'image(pr); lastp := pr; end if;
         if en /= laste then report "board m_board_ena -> " & std_logic'image(en); laste := en; end if;
      end if;
   end process;

   -- the firmware: the mount (map, engine unit 0, the board), then its ATA server for the
   -- commands the engine forwards (here: the RIPPLE warm-up only): status DRDY|DSC|ERR, ABRT
   fw : process
      alias fwcmd is <<signal .tb_fragdisk.uut_board.q_fw_cmd : std_logic>>;
      variable last : std_logic;
      procedure qw(win : natural; off : natural; d : std_logic_vector(15 downto 0)) is
      begin
         wait until rising_edge(qclk);
         q_addr <= std_logic_vector(to_unsigned(win, 16)) & std_logic_vector(to_unsigned(off, 12));
         q_data <= d; q_ce <= '1'; q_we <= '1';
         wait until rising_edge(qclk);
         q_ce <= '0'; q_we <= '0';
         wait until rising_edge(qclk);
      end;
   begin
      wait until qrst = '0';
      wait for 10 * TQ;
      qw(1, 0, std_logic_vector(to_unsigned(N_EXT, 16)));
      for i in 0 to N_EXT - 1 loop
         qw(1, 1 + 4 * i, std_logic_vector(to_unsigned(EXT_FIRST(i) mod 65536, 16)));
         qw(1, 2 + 4 * i, std_logic_vector(to_unsigned(EXT_FIRST(i) / 65536, 16)));
         qw(1, 3 + 4 * i, std_logic_vector(to_unsigned(EXT_LEN(i) mod 65536, 16)));
         qw(1, 4 + 4 * i, std_logic_vector(to_unsigned(EXT_LEN(i) / 65536, 16)));
      end loop;
      qw(0, 16#120#, x"0000");
      qw(0, 16#121#, std_logic_vector(to_unsigned(SECTS mod 65536, 16)));
      qw(0, 16#122#, std_logic_vector(to_unsigned(SECTS / 65536, 16)));
      qw(0, 16#123#, std_logic_vector(to_unsigned(BASE mod 65536, 16)));
      qw(0, 16#124#, std_logic_vector(to_unsigned(BASE / 65536, 16)));
      qw(0, 16#125#, std_logic_vector(to_unsigned(SHIFT, 16)));
      qw(0, 16#120#, x"0001");                  -- mode = file
      qw(0, 16#118#, x"0003");                  -- master present, board enabled
      wait for 100 * T;
      cfg_done <= true;
      last := fwcmd;
      loop
         wait until rising_edge(qclk);
         if fwcmd /= last then
            last := fwcmd;
            report "firmware: a forwarded command, answered with ABRT";
            qw(0, 16#110#, x"0051");
            qw(0, 16#111#, x"0004");
            qw(0, 16#112#, x"0000");
            qw(0, 16#11F#, x"0001");
         end if;
      end loop;
   end process;

   process
      variable errs : integer := 0;
      variable v    : std_logic_vector(7 downto 0);
      variable w    : std_logic_vector(15 downto 0);
      type t_bytes is array (natural range <>) of std_logic_vector(7 downto 0);
      variable cdb10 : t_bytes(0 to 9);
      variable seed : natural := 777;
      variable lba, n, k : natural;
      variable bad : natural;
      variable nodata : boolean := false;

      procedure rnd(limit : natural; vv : out natural) is
      begin
         seed := (seed * 75 + 74) mod 65537;
         vv := seed mod limit;
      end procedure;
      procedure check(cond : boolean; what : string) is
      begin
         if not cond then report "FAIL " & what severity error; errs := errs + 1; end if;
      end;
      procedure wr(r : std_logic_vector(3 downto 0); d : std_logic_vector(7 downto 0)) is
      begin
         pdma <= '0'; reg <= r; wd <= d & x"00"; rw <= '0'; uds_n <= '0'; lds_n <= '1';
         wait until rising_edge(clk); wait for T/4;
         stb <= '1'; wait for T; stb <= '0'; wait for T;
      end;
      procedure rdr(r : std_logic_vector(3 downto 0); d : out std_logic_vector(7 downto 0)) is
      begin
         pdma <= '0'; reg <= r; rw <= '1'; uds_n <= '0'; lds_n <= '1';
         wait until rising_edge(clk); wait for T/4;
         stb <= '1'; d := rd(15 downto 8); wait for T; stb <= '0'; wait for T;
      end;
      procedure pw16(d : std_logic_vector(15 downto 0)) is
         variable kk : natural := 0;
      begin
         pdma <= '1'; rw <= '0'; wd <= d; uds_n <= '0'; lds_n <= '0';
         loop
            wait until rising_edge(clk); wait for T/4;
            exit when wait_s = '0';
            kk := kk + 1;
            if kk = 2000000 then report "FAIL PDMA write: no room" severity error; exit; end if;
         end loop;
         stb <= '1'; wait for T; stb <= '0'; pdma <= '0'; wait for T;
      end;
      procedure pw8(d : std_logic_vector(7 downto 0)) is
      begin
         pdma <= '1'; rw <= '0'; wd <= d & x"00"; uds_n <= '0'; lds_n <= '1';
         loop
            wait until rising_edge(clk); wait for T/4;
            exit when wait_s = '0';
         end loop;
         stb <= '1'; wait for T; stb <= '0'; pdma <= '0'; wait for T;
      end;
      procedure pr16(d : out std_logic_vector(15 downto 0)) is
         variable kk : natural := 0;
      begin
         pdma <= '1'; rw <= '1'; uds_n <= '0'; lds_n <= '0';
         loop
            wait until rising_edge(clk); wait for T/4;
            exit when wait_s = '0';
            kk := kk + 1;
            if kk = 2000000 then report "FAIL PDMA read: no data" severity error; errs := errs + 1; nodata := true; exit; end if;
         end loop;
         stb <= '1'; d := rd; wait for T; stb <= '0'; pdma <= '0'; wait for T;
      end;
      procedure wait_irq(what : string) is
         variable kk : natural := 0;
      begin
         while irq = '0' and kk < 2000000 loop wait for T; kk := kk + 1; end loop;
         check(irq = '1', "interrupt: " & what);
      end;
      procedure select_cmd(id : natural; cdb : t_bytes; expect_phase : std_logic_vector(2 downto 0)) is
         variable len : natural := cdb'length + 1;
         variable msg : t_bytes(0 to 13);
         variable i   : natural;
      begin
         msg(0) := x"80";
         for kk in 0 to cdb'length - 1 loop msg(kk + 1) := cdb(cdb'low + kk); end loop;
         wr(x"0", std_logic_vector(to_unsigned(len, 8))); wr(x"1", x"00");
         wr(x"4", std_logic_vector(to_unsigned(id, 8)));
         wr(x"3", x"C2");
         i := 0;
         while i < len loop
            if i + 1 < len then pw16(msg(i) & msg(i + 1)); else pw8(msg(i)); end if;
            i := i + 2;
         end loop;
         wait_irq("selection done");
         rdr(x"5", v); check(v = x"18", "selection: BS|FC");
         rdr(x"4", v); check(v(2 downto 0) = expect_phase, "selection: the phase");
      end;
      -- DATA IN of n sectors from image sector l, every byte checked
      procedure data_in_check(l : natural; nsec : natural) is
         variable i, s, a : natural := 0;
         variable e0, e1 : std_logic_vector(7 downto 0);
         variable ew : std_logic_vector(15 downto 0);
      begin
         bad := 0;
         wr(x"0", std_logic_vector(to_unsigned((nsec * 512) mod 256, 8))); wr(x"1", std_logic_vector(to_unsigned((nsec * 512) / 256 mod 256, 8)));
         wr(x"3", x"90");
         nodata := false;
         while i < nsec * 512 and not nodata loop
            pr16(w);
            exit when nodata;
            s := l + i / 512; a := blk_of(s);
            e0 := sd_byte(a, i mod 512); e1 := sd_byte(a, (i + 1) mod 512);
            ew := e0 & e1;
            if w /= ew then
               if bad < 3 then
                  report "READ: sector " & integer'image(s) & " byte " & integer'image(i mod 512) & " got " &
                         integer'image(to_integer(unsigned(w))) & " expected " & integer'image(to_integer(unsigned(ew))) &
                         " (block " & integer'image(a) & ")" severity error;
               end if;
               bad := bad + 1;
            end if;
            i := i + 2;
         end loop;
         if bad /= 0 then
            report "READ of " & integer'image(nsec) & " sectors at " & integer'image(l) & ": " & integer'image(bad) & " bad words" severity error;
            errs := errs + 1;
         end if;
         if nodata then return; end if;
         wait_irq("data in done");
         rdr(x"5", v); check(v(4) = '1', "data in: BS");
         rdr(x"4", v); check(v(2 downto 0) = "011", "data in: status phase follows");
      end;
      procedure data_out_pat(l : natural; nsec : natural) is
         variable i, s : natural := 0;
         variable b0, b1 : std_logic_vector(7 downto 0);
         function pat(ss : natural; idx : natural) return std_logic_vector is
         begin
            case idx is
               when 0 => return std_logic_vector(to_unsigned(ss / 16777216 mod 256, 8));
               when 1 => return std_logic_vector(to_unsigned(ss / 65536 mod 256, 8));
               when 2 => return std_logic_vector(to_unsigned(ss / 256 mod 256, 8));
               when 3 => return std_logic_vector(to_unsigned(ss mod 256, 8));
               when others => return std_logic_vector(to_unsigned((ss + idx) mod 256, 8));
            end case;
         end;
      begin
         wr(x"0", std_logic_vector(to_unsigned((nsec * 512) mod 256, 8))); wr(x"1", std_logic_vector(to_unsigned((nsec * 512) / 256 mod 256, 8)));
         wr(x"3", x"90");
         while i < nsec * 512 loop
            s := l + i / 512;
            pw16(pat(s, i mod 512) & pat(s, (i + 1) mod 512));
            i := i + 2;
         end loop;
         wait_irq("data out done");
         rdr(x"5", v); check(v(4) = '1', "data out: BS");
         rdr(x"4", v); check(v(2 downto 0) = "011", "data out: status phase follows");
      end;
      procedure finish(what : string; expect : std_logic_vector(7 downto 0) := x"00") is
      begin
         wr(x"3", x"11");
         wait_irq("ICCS");
         rdr(x"7", v); check(v = x"02", "ICCS: two bytes in the FIFO");
         rdr(x"2", v); check(v = expect, what & ": status " & integer'image(to_integer(unsigned(v))));
         rdr(x"2", v);
         wr(x"3", x"12");
         wait_irq("MSGACC");
         rdr(x"5", v);
      end;
      procedure rd10(l : natural; nsec : natural) is
      begin
         cdb10 := (x"28", x"00", std_logic_vector(to_unsigned(l / 16777216, 8)), std_logic_vector(to_unsigned(l / 65536 mod 256, 8)),
                   std_logic_vector(to_unsigned(l / 256 mod 256, 8)), std_logic_vector(to_unsigned(l mod 256, 8)),
                   x"00", std_logic_vector(to_unsigned(nsec / 256, 8)), std_logic_vector(to_unsigned(nsec mod 256, 8)), x"00");
         select_cmd(0, cdb10, "001");
         data_in_check(l, nsec);
         if nodata then return; end if;
         finish("READ(10) " & integer'image(nsec) & " at " & integer'image(l));
      end;
      procedure wr10(l : natural; nsec : natural) is
      begin
         cdb10 := (x"2A", x"00", std_logic_vector(to_unsigned(l / 16777216, 8)), std_logic_vector(to_unsigned(l / 65536 mod 256, 8)),
                   std_logic_vector(to_unsigned(l / 256 mod 256, 8)), std_logic_vector(to_unsigned(l mod 256, 8)),
                   x"00", std_logic_vector(to_unsigned(nsec / 256, 8)), std_logic_vector(to_unsigned(nsec mod 256, 8)), x"00");
         select_cmd(0, cdb10, "000");
         data_out_pat(l, nsec);
         finish("WRITE(10) " & integer'image(nsec) & " at " & integer'image(l));
      end;
   begin
      wait for 10 * T;
      rst <= '0'; qrst <= '0';
      wait for 10 * T;
      wait until cfg_done;
      -- the RIPPLE board maps its registers in at the first write: that command goes to the
      -- firmware (none here: mac_scsi's timeout ends it with CHECK CONDITION), as on the board
      cdb10 := (x"28", x"00", x"00", x"00", x"00", x"00", x"00", x"00", x"01", x"00");
      select_cmd(0, cdb10, "011");
      finish("warm-up (forwarded, timed out)", x"02");
      rd10(0, 1);

      -- 1. the ROM's reads at boot: single sectors and short runs through the pieces
      lba := 0;
      while lba < 3000 loop
         rnd(16, n); n := n + 1;
         rd10(lba, n);
         lba := lba + n;
      end loop;
      report "sweep 1 done: errors " & integer'image(errs);
      -- 2. long reads across pieces (up to 64 KB per DMA transfer)
      for i in 1 to 40 loop
         rnd(4700, lba); rnd(120, n); n := n + 8;
         rd10(lba, n);
      end loop;
      report "sweep 2 done: errors " & integer'image(errs);
      -- 3. writes across pieces, then read back
      for i in 1 to 30 loop
         rnd(4700, lba); rnd(60, n); n := n + 1;
         wr10(lba, n);
      end loop;
      report "sweep 3 done: errors " & integer'image(errs) & " placement " & integer'image(sd_errs);
      -- 4. single sectors backwards (catalog nodes)
      lba := 4600;
      while lba > 40 loop
         rd10(lba, 1);
         rnd(37, n); lba := lba - n - 1;
      end loop;

      if errs = 0 and sd_errs = 0 then
         report "PASS: tb_fragdisk - " & integer'image(sd_xfers) & " SD transfers on the 33-piece map";
      else
         report "FAILED: tb_fragdisk - " & integer'image(errs) & " errors, " & integer'image(sd_errs) & " misplaced writes" severity error;
      end if;
      done <= true;
      wait;
   end process;
end;
