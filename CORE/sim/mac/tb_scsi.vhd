-- MegaMac: the SCSI targets behind the 53C96 - selection, INQUIRY, READ CAPACITY, READ/
-- WRITE through a stand-in of the IDE board, MODE SENSE/SELECT, REQUEST SENSE, the CD-ROM
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- a stand-in for ide_board.vhd: the task file, READ/WRITE SECTORS (0x20/0x30) with a data
-- pattern per sector (word w of sector l of unit u = (l * 256 + w + u * 0x1000) mod 2^16),
-- BSY between sectors, ERR for a sector above 0xFFFF
entity tb_ata_model is
   generic (
      G_RIPPLE_ENABLE : boolean := false   -- 2026-12-11: the first write only maps the registers in (ide_board.vhd)
   );
   port (
      clk_i      : in  std_logic;
      sel_i      : in  std_logic;
      rw_i       : in  std_logic;
      addr_i     : in  std_logic_vector(18 downto 1);
      data_i     : in  std_logic_vector(15 downto 0);
      data_o     : out std_logic_vector(15 downto 0);
      ready_o    : out std_logic;
      -- what the last WRITE SECTORS left: the sector and its first/last word
      wr_lba_o   : out unsigned(27 downto 0);
      wr_w0_o    : out std_logic_vector(15 downto 0);
      wr_w255_o  : out std_logic_vector(15 downto 0);
      wr_cnt_o   : out natural;
      cmds_o     : out natural
   );
end;
architecture sim of tb_ata_model is
   signal status  : std_logic_vector(7 downto 0) := x"50";
   signal scnt, lba0, lba1, lba2, devh : std_logic_vector(7 downto 0) := x"00";
   signal ready   : std_logic := '0';
   signal rdata   : std_logic_vector(15 downto 0) := x"FFFF";
   signal ptr     : natural range 0 to 256 := 0;
   signal left    : natural range 0 to 256 := 0;
   signal lba     : unsigned(27 downto 0) := (others => '0');
   signal wr      : std_logic := '0';
   signal bsy_cnt : natural := 0;
   signal acked   : std_logic := '0';
   signal wr_cnt  : natural := 0;
   signal cmds    : natural := 0;
   signal enabled : std_logic := '0';
   function pat(l : unsigned(27 downto 0); w : natural; u : std_logic) return std_logic_vector is
      variable v : unsigned(15 downto 0);
   begin
      v := resize(l * 256, 16) + to_unsigned(w, 16);
      if u = '1' then v := v + x"1000"; end if;
      return std_logic_vector(v);
   end;
begin
   ready_o   <= ready;
   data_o    <= rdata;
   wr_cnt_o  <= wr_cnt;
   cmds_o    <= cmds;
   process (clk_i)
      variable reg : natural range 0 to 7;
      variable is_tf : boolean;
   begin
      if rising_edge(clk_i) then
         ready <= '0';
         -- BSY for a while between sectors / after the command
         if bsy_cnt > 0 then
            bsy_cnt <= bsy_cnt - 1;
            if bsy_cnt = 1 then
               if lba(27 downto 16) /= 0 then
                  status <= x"51";                        -- ERR
                  left   <= 0;
               elsif left > 0 then
                  status <= x"58";                        -- DRQ
                  ptr    <= 0;
               else
                  status <= x"50";
               end if;
            end if;
         end if;
         if sel_i = '1' and acked = '0' then
            acked <= '1';
            ready <= '1';
            reg   := to_integer(unsigned(addr_i(11 downto 9)));
            is_tf := addr_i(18 downto 12) = "0000001";
            rdata <= x"FFFF";
            if G_RIPPLE_ENABLE and enabled = '0' then
               if rw_i = '0' then enabled <= '1'; end if;      -- the enabling write: dropped
               is_tf := false;
            end if;
            if is_tf then
               if rw_i = '1' then
                  case reg is
                     when 0 =>
                        if status(3) = '1' and wr = '0' then
                           rdata <= pat(lba, ptr, devh(4));
                           if ptr = 255 then
                              lba  <= lba + 1;
                              left <= left - 1;
                              status  <= x"80";
                              bsy_cnt <= 5;
                           else
                              ptr <= ptr + 1;
                           end if;
                        else
                           rdata <= x"0000";
                        end if;
                     when 6 => rdata <= devh & x"FF";          -- (2026-12-11: the loader reads it back)
                     when 7 => rdata <= status & x"FF";
                     when others => rdata <= x"00FF";
                  end case;
               else
                  case reg is
                     when 0 =>
                        if status(3) = '1' and wr = '1' then
                           if ptr = 0 then wr_w0_o <= data_i; end if;
                           if ptr = 255 then
                              wr_w255_o <= data_i;
                              wr_lba_o  <= lba;
                              wr_cnt    <= wr_cnt + 1;
                              lba  <= lba + 1;
                              left <= left - 1;
                              status  <= x"80";
                              -- the last sector: BSY for a long while (the card's program time)
                              if left = 1 then bsy_cnt <= 3000; else bsy_cnt <= 5; end if;
                           else
                              ptr <= ptr + 1;
                           end if;
                        end if;
                     when 2 => scnt <= data_i(15 downto 8);
                     when 3 => lba0 <= data_i(15 downto 8);
                     when 4 => lba1 <= data_i(15 downto 8);
                     when 5 => lba2 <= data_i(15 downto 8);
                     when 6 => devh <= data_i(15 downto 8);
                     when 7 =>
                        if status(7) = '0' then
                           cmds <= cmds + 1;
                           lba  <= unsigned(devh(3 downto 0)) & unsigned(lba2) & unsigned(lba1) & unsigned(lba0);
                           if scnt = x"00" then left <= 256; else left <= to_integer(unsigned(scnt)); end if;
                           wr <= data_i(12);                   -- 0x30
                           status  <= x"80";
                           bsy_cnt <= 20;
                           ptr     <= 0;
                        end if;
                     when others => null;
                  end case;
               end if;
            end if;
         elsif sel_i = '0' then
            acked <= '0';
         end if;
      end if;
   end process;
end;

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_scsi is end;
architecture sim of tb_scsi is
   constant T : time := 35.24 ns;
   signal clk  : std_logic := '0';
   signal rst  : std_logic := '1';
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
   signal wr_lba : unsigned(27 downto 0);
   signal wr_w0, wr_w255 : std_logic_vector(15 downto 0);
   signal wr_cnt, cmds : natural;
   -- the units
   signal u0_present : std_logic := '1';
   signal u1_present : std_logic := '1';
   constant C_U0_SECTS : natural := 131072;    -- 64 MB
   constant C_U1_SECTS : natural := 8192;      -- 4 MB CD = 2048 blocks of 2048
   signal u1_sects   : std_logic_vector(31 downto 0) := std_logic_vector(to_unsigned(C_U1_SECTS, 32));
   signal u1_raw     : std_logic_vector(1 downto 0) := "00";                  -- cue/bin
   signal u1_rbase   : std_logic_vector(31 downto 0) := (others => '0');
   signal ustate     : std_logic_vector(11 downto 0);
   signal log_o      : std_logic_vector(69 downto 0);
   signal slog       : std_logic_vector(63 downto 0) := (others => '0');   -- the last scsi-log record (addr & data)
   -- the floppy target (2026-11-07): its virtual blocks and its image in unit 0 behind the disk
   constant C_FLP_SECTS : natural := 3008;     -- 128 virtual blocks + a 1440 KB image
   signal u2_present : std_logic := '0';
   constant C_EXC_VCOUNT : natural := 160;         -- the inbox (ID 4, 2026-12-24): 128 map blocks + 32 of metadata
   constant C_EXC_SECTS  : natural := 160 + 300 + 2;
   constant C_EXC_VBASE  : natural := 20000 + 2880 + 300 + 2;
   constant C_EXC_IBASE  : natural := 20000 + 2880;
   signal u3_present : std_logic := '0';
   constant C_FLP_IBASE : natural := 20000;    -- (the bench's ATA model serves sectors below $10000: the
   constant C_FLP_VBASE : natural := 20000 + 2880;   -- bases are small here; on the board they follow the disk)
begin
   clk <= not clk after T/2 when not done;

   uut_esp : entity work.mac_esp
      port map (clk_i => clk, rst_i => rst, stb_i => stb, pdma_i => pdma, reg_i => reg, rw_i => rw,
                uds_n_i => uds_n, lds_n_i => lds_n, wdata_i => wd, rdata_o => rd, wait_o => wait_s,
                irq_o => irq, drq_o => drq,
                sel_stb_o => sel_stb, sel_id_o => sel_id, sel_atn_o => sel_atn, sel_ok_i => sel_ok, bsy_i => bsy,
                phase_i => phase, tx_stb_o => tx_stb, tx_data_o => tx_data, tx_rdy_i => tx_rdy,
                rx_valid_i => rx_valid, rx_data_i => rx_data, rx_ack_o => rx_ack, msgacc_o => msgacc, busrst_o => busrst);

   uut_scsi : entity work.mac_scsi
      generic map (G_TMO_LOG2 => 14)
      port map (clk_i => clk, rst_i => rst,
                u0_present_i => u0_present, u0_cdrom_i => '0', u0_wprot_i => '0', u0_sects_i => std_logic_vector(to_unsigned(C_U0_SECTS, 32)),
                u1_present_i => u1_present, u1_cdrom_i => '1', u1_wprot_i => '0', u1_sects_i => u1_sects, u1_raw_i => u1_raw, u1_rbase_i => u1_rbase, state_o => ustate,
                log_o => log_o,
                u2_present_i => u2_present, u2_wprot_i => '0',
                u2_sects_i => std_logic_vector(to_unsigned(C_FLP_SECTS, 32)),
                u2_vbase_i => std_logic_vector(to_unsigned(C_FLP_VBASE, 32)),
                u2_ibase_i => std_logic_vector(to_unsigned(C_FLP_IBASE, 32)),
                u3_present_i => u3_present,
                u3_sects_i => std_logic_vector(to_unsigned(C_EXC_SECTS, 32)),
                u3_vbase_i => std_logic_vector(to_unsigned(C_EXC_VBASE, 32)),
                u3_vcount_i => std_logic_vector(to_unsigned(C_EXC_VCOUNT, 16)),
                u3_ibase_i => std_logic_vector(to_unsigned(C_EXC_IBASE, 32)),
                sel_stb_i => sel_stb, sel_id_i => sel_id, sel_atn_i => sel_atn, sel_ok_o => sel_ok, bsy_o => bsy,
                phase_o => phase, tx_stb_i => tx_stb, tx_data_i => tx_data, tx_rdy_o => tx_rdy,
                rx_valid_o => rx_valid, rx_data_o => rx_data, rx_ack_i => rx_ack, msgacc_i => msgacc, busrst_i => busrst,
                ata_sel_o => a_sel, ata_rw_o => a_rw, ata_addr_o => a_addr, ata_uds_n_o => a_uds_n, ata_lds_n_o => a_lds_n,
                ata_data_o => a_din, ata_data_i => a_dout, ata_ready_i => a_ready, activity_o => activity);

   p_log : process (clk)
   begin
      if rising_edge(clk) then
         if log_o(69) = '1' then slog <= log_o(63 downto 0); end if;
      end if;
   end process;

   ata : entity work.tb_ata_model
      port map (clk_i => clk, sel_i => a_sel, rw_i => a_rw, addr_i => a_addr, data_i => a_din, data_o => a_dout,
                ready_o => a_ready, wr_lba_o => wr_lba, wr_w0_o => wr_w0, wr_w255_o => wr_w255, wr_cnt_o => wr_cnt, cmds_o => cmds);

   process
      variable errs : integer := 0;
      variable v    : std_logic_vector(7 downto 0);
      variable w    : std_logic_vector(15 downto 0);
      type t_bytes is array (natural range <>) of std_logic_vector(7 downto 0);
      variable buf  : t_bytes(0 to 4095);          -- (cue/bin: two 2048-byte blocks)
      variable v_wr : natural;
      variable n    : natural;

      procedure check(cond : boolean; what : string) is
      begin
         if cond then report "ok   " & what;
         else report "FAIL " & what severity error; errs := errs + 1; end if;
      end;
      -- a register write / read (byte on D15..D8, as mac_io does it)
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
      -- PDMA word accesses: wait for the FIFO (wait_o), then one clock
      procedure pw16(d : std_logic_vector(15 downto 0)) is
         variable k : natural := 0;
      begin
         pdma <= '1'; rw <= '0'; wd <= d; uds_n <= '0'; lds_n <= '0';
         loop
            wait until rising_edge(clk); wait for T/4;
            exit when wait_s = '0';
            k := k + 1;
            if k = 20000 then report "FAIL PDMA write: no room" severity error; exit; end if;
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
         variable k : natural := 0;
      begin
         pdma <= '1'; rw <= '1'; uds_n <= '0'; lds_n <= '0';
         loop
            wait until rising_edge(clk); wait for T/4;
            exit when wait_s = '0';
            k := k + 1;
            if k = 20000 then report "FAIL PDMA read: no data" severity error; exit; end if;
         end loop;
         stb <= '1'; d := rd; wait for T; stb <= '0'; pdma <= '0'; wait for T;
      end;
      procedure wait_irq(what : string) is
         variable k : natural := 0;
      begin
         while irq = '0' and k < 200000 loop wait for T; k := k + 1; end loop;
         check(irq = '1', "interrupt: " & what);
      end;
      -- the ROM's way: TC = the bytes, DMA SELECT WITH ATN, message + CDB through the PDMA window
      procedure select_cmd(id : natural; cdb : t_bytes; expect_phase : std_logic_vector(2 downto 0)) is
         variable len : natural := cdb'length + 1;
         variable msg : t_bytes(0 to 13);
         variable i   : natural;
      begin
         msg(0) := x"80";                                       -- IDENTIFY, LUN 0
         for k in 0 to cdb'length - 1 loop msg(k + 1) := cdb(cdb'low + k); end loop;
         wr(x"0", std_logic_vector(to_unsigned(len, 8))); wr(x"1", x"00");
         wr(x"4", std_logic_vector(to_unsigned(id, 8)));
         wr(x"3", x"C2");                                       -- DMA SELECT WITH ATN
         i := 0;
         while i < len loop
            if i + 1 < len then
               pw16(msg(i) & msg(i + 1));
            else
               pw8(msg(i));                                        -- the odd last byte
            end if;
            i := i + 2;
         end loop;
         wait_irq("selection done");
         rdr(x"5", v); check(v = x"18", "selection: BS|FC");
         rdr(x"6", v); check(v = x"04", "selection: seq step 4");
         rdr(x"4", v); check(v(2 downto 0) = expect_phase, "selection: the phase " & integer'image(to_integer(unsigned(v))) & " expected " & integer'image(to_integer(unsigned(expect_phase))));
      end;
      -- DMA TRANSFER INFORMATION, data in, n bytes (even) through the PDMA window
      procedure data_in(n : natural) is
         variable i : natural := 0;
      begin
         wr(x"0", std_logic_vector(to_unsigned(n mod 256, 8))); wr(x"1", std_logic_vector(to_unsigned(n / 256, 8)));
         wr(x"3", x"90");
         while i < n loop
            pr16(w);
            buf(i) := w(15 downto 8); buf(i + 1) := w(7 downto 0);
            i := i + 2;
         end loop;
         wait_irq("data in done");
         rdr(x"5", v); check(v(4) = '1', "data in: BS");
         rdr(x"4", v); check(v(2 downto 0) = "011", "data in: status phase follows (" & integer'image(to_integer(unsigned(v))) & ")");
      end;
      procedure data_out(n : natural) is
         variable i : natural := 0;
      begin
         wr(x"0", std_logic_vector(to_unsigned(n mod 256, 8))); wr(x"1", std_logic_vector(to_unsigned(n / 256, 8)));
         wr(x"3", x"90");
         while i < n loop
            pw16(buf(i) & buf(i + 1));
            i := i + 2;
         end loop;
         wait_irq("data out done");
         rdr(x"5", v); check(v(4) = '1', "data out: BS");
         rdr(x"4", v); check(v(2 downto 0) = "011", "data out: status phase follows");
      end;
      -- ICCS + MSGACC; returns the status byte
      procedure finish(expect_status : std_logic_vector(7 downto 0); what : string) is
      begin
         wr(x"3", x"11");
         wait_irq("ICCS");
         rdr(x"5", v); check(v = x"08", "ICCS: FC");
         rdr(x"7", v); check(v = x"02", "ICCS: two bytes in the FIFO");
         rdr(x"2", v); check(v = expect_status, what & ": status " & integer'image(to_integer(unsigned(v))));
         rdr(x"2", v); check(v = x"00", "message COMMAND COMPLETE");
         wr(x"3", x"12");
         wait_irq("MSGACC");
         rdr(x"5", v); check(v = x"20", "MSGACC: DC");
         check(bsy = '0', "bus free");
      end;
      variable cdb6  : t_bytes(0 to 5);
      variable cdb10 : t_bytes(0 to 9);
      variable l     : unsigned(27 downto 0);
      variable ok    : boolean;
   begin
      wait for 3*T; rst <= '0'; wait for 3*T;

      ---------------------------------------------------------------- an empty ID
      wr(x"0", x"07"); wr(x"1", x"00"); wr(x"4", x"05"); wr(x"3", x"C2");
      wait for 3*T;
      rdr(x"4", v); check(v = x"80", "empty ID 5: STATUS = INT only");
      rdr(x"5", v); check(v = x"20", "empty ID: DC");
      check(bsy = '0', "nobody connected");

      ---------------------------------------------------------------- TEST UNIT READY
      cdb6 := (x"00", x"00", x"00", x"00", x"00", x"00");
      select_cmd(0, cdb6, "011");
      finish(x"00", "TEST UNIT READY");

      ---------------------------------------------------------------- the CD without a disc (M5)
      u1_sects <= (others => '0'); wait for 3*T;
      cdb6 := (x"00", x"00", x"00", x"00", x"00", x"00");
      select_cmd(3, cdb6, "011");
      finish(x"02", "CD without a disc: TEST UNIT READY = CHECK CONDITION");
      cdb6 := (x"03", x"00", x"00", x"00", x"12", x"00");
      select_cmd(3, cdb6, "001");
      data_in(18);
      check(buf(2)(3 downto 0) = x"2" and buf(12) = x"3A", "sense: NOT READY, MEDIUM NOT PRESENT");
      finish(x"00", "REQUEST SENSE");
      cdb6 := (x"12", x"00", x"00", x"00", x"24", x"00");          -- INQUIRY works without a disc
      select_cmd(3, cdb6, "001");
      data_in(36);
      check(buf(0) = x"05", "INQUIRY without a disc: still a CD-ROM");
      finish(x"00", "INQUIRY without a disc");
      u1_sects <= std_logic_vector(to_unsigned(C_U1_SECTS, 32)); wait for 3*T;   -- a disc arrives
      cdb6 := (x"00", x"00", x"00", x"00", x"00", x"00");
      select_cmd(3, cdb6, "011");
      finish(x"02", "disc inserted: the first TEST UNIT READY = CHECK CONDITION");
      cdb6 := (x"03", x"00", x"00", x"00", x"12", x"00");
      select_cmd(3, cdb6, "001");
      data_in(18);
      check(buf(2)(3 downto 0) = x"6" and buf(12) = x"28", "sense: UNIT ATTENTION, medium changed");
      finish(x"00", "REQUEST SENSE");
      cdb6 := (x"00", x"00", x"00", x"00", x"00", x"00");
      select_cmd(3, cdb6, "011");
      finish(x"00", "then TEST UNIT READY = GOOD");
      cdb6 := (x"1E", x"00", x"00", x"00", x"01", x"00");          -- PREVENT MEDIUM REMOVAL: the tray locked
      select_cmd(3, cdb6, "011");
      finish(x"00", "tray locked");
      check(ustate(1) = '1' and ustate(3) = '1', "state: the CD unit locked, with a medium");
      cdb6 := (x"1B", x"00", x"00", x"00", x"02", x"00");          -- START STOP UNIT: eject
      select_cmd(3, cdb6, "011");
      finish(x"00", "eject accepted");
      wait for 3*T;
      check(ustate(1) = '0' and ustate(5) = '1', "state: the eject unlocked the tray, ejected");
      cdb6 := (x"00", x"00", x"00", x"00", x"00", x"00");
      select_cmd(3, cdb6, "011");
      finish(x"02", "ejected: TEST UNIT READY = CHECK CONDITION");
      u1_sects <= (others => '0'); wait for 3*T;                      -- the firmware unmounts, mounts again
      u1_sects <= std_logic_vector(to_unsigned(C_U1_SECTS, 32)); wait for 3*T;
      cdb6 := (x"00", x"00", x"00", x"00", x"00", x"00");
      select_cmd(3, cdb6, "011");
      finish(x"02", "a new disc after the eject: UNIT ATTENTION once");
      select_cmd(3, cdb6, "011");
      finish(x"00", "and GOOD again");

      ---------------------------------------------------------------- INQUIRY disk
      cdb6 := (x"12", x"00", x"00", x"00", x"24", x"00");
      select_cmd(0, cdb6, "001");
      data_in(36);
      check(buf(0) = x"00" and buf(1) = x"00" and buf(4) = x"1F", "INQUIRY disk: type 0, fixed, 31 more bytes");
      check(buf(8) = x"43" and buf(9) = x"4F" and buf(16) = x"43" and buf(17) = x"46" and buf(22) = x"53" and buf(23) = x"20", "INQUIRY disk: CONNER CFA540S");
      check(buf(32) = x"31" and buf(35) = x"20", "INQUIRY disk: revision 1.0 ");
      finish(x"00", "INQUIRY");

      ---------------------------------------------------------------- INQUIRY CD
      cdb6 := (x"12", x"00", x"00", x"00", x"24", x"00");
      select_cmd(3, cdb6, "001");
      data_in(36);
      check(buf(0) = x"05" and buf(1) = x"80", "INQUIRY CD: type 5, removable");
      check(buf(8) = x"4D" and buf(16) = x"43" and buf(35) = x"6B", "INQUIRY CD: MATSHITA CD-ROM 1.0k");
      finish(x"00", "INQUIRY CD");

      ---------------------------------------------------------------- READ CAPACITY
      cdb10 := (x"25", others => x"00");
      select_cmd(0, cdb10, "001");
      data_in(8);
      check(unsigned(std_logic_vector'(buf(0) & buf(1) & buf(2) & buf(3))) = C_U0_SECTS - 1 and buf(6) = x"02" and buf(7) = x"00", "READ CAPACITY disk: last block, 512");
      finish(x"00", "READ CAPACITY");
      select_cmd(3, cdb10, "001");
      data_in(8);
      check(unsigned(std_logic_vector'(buf(0) & buf(1) & buf(2) & buf(3))) = C_U1_SECTS / 4 - 1 and buf(6) = x"08", "READ CAPACITY CD: 2048-byte blocks");
      finish(x"00", "READ CAPACITY CD");

      ---------------------------------------------------------------- READ(10) 2 blocks at 0x1234
      cdb10 := (x"28", x"00", x"00", x"00", x"12", x"34", x"00", x"00", x"02", x"00");
      n := cmds;
      select_cmd(0, cdb10, "001");
      data_in(1024);
      ok := true;
      for i in 0 to 511 loop
         if i < 256 then
            w := std_logic_vector(to_unsigned((16#1234# * 256 + i) mod 65536, 16));
         else
            w := std_logic_vector(to_unsigned((16#1235# * 256 + i - 256) mod 65536, 16));
         end if;
         if buf(2 * i) /= w(15 downto 8) or buf(2 * i + 1) /= w(7 downto 0) then ok := false; end if;
      end loop;
      check(ok, "READ(10): 1024 bytes of both sectors, high byte first");
      check(cmds = n + 1, "READ(10): one ATA command for the two sectors");
      finish(x"00", "READ(10)");

      ---------------------------------------------------------------- READ(6) 1 block, CD (2048 bytes = ATA 4 sectors at lba*4)
      cdb6 := (x"08", x"00", x"00", x"10", x"01", x"00");
      select_cmd(3, cdb6, "001");
      data_in(2048);
      w := std_logic_vector(to_unsigned((16#40# * 256 + 0 + 16#1000#) mod 65536, 16));
      check(buf(0) = w(15 downto 8) and buf(1) = w(7 downto 0), "READ(6) CD block $10: ATA sector $40 of unit 1");
      w := std_logic_vector(to_unsigned((16#43# * 256 + 255 + 16#1000#) mod 65536, 16));
      check(buf(2046) = w(15 downto 8) and buf(2047) = w(7 downto 0), "READ(6) CD: last word of ATA sector $43");
      finish(x"00", "READ(6) CD");

      ---------------------------------------------------------------- cue/bin (2026-12-04): raw 2352-byte sectors, MODE1 (data at 16)
      -- block b's data starts at byte b * 2352 + 16: block $10 at 37648 = ATA sector 73 + 272, its last
      -- byte at 39695 = sector 77 + 271; one ATA command of 5 sectors
      u1_raw <= "01";
      wait for 1 us;
      n := cmds;
      cdb6 := (x"08", x"00", x"00", x"10", x"01", x"00");
      select_cmd(3, cdb6, "001");
      data_in(2048);
      w := std_logic_vector(to_unsigned((73 * 256 + 136 + 16#1000#) mod 65536, 16));
      check(buf(0) = w(15 downto 8) and buf(1) = w(7 downto 0), "raw MODE1 block $10: first word = sector 73, byte 272");
      w := std_logic_vector(to_unsigned((74 * 256 + 0 + 16#1000#) mod 65536, 16));
      check(buf(240) = w(15 downto 8) and buf(241) = w(7 downto 0), "raw MODE1 block $10: byte 240 = sector 74's first word");
      w := std_logic_vector(to_unsigned((77 * 256 + 135 + 16#1000#) mod 65536, 16));
      check(buf(2046) = w(15 downto 8) and buf(2047) = w(7 downto 0), "raw MODE1 block $10: last word = sector 77, byte 270");
      check(cmds = n + 1, "raw MODE1 block: one ATA command (5 sectors)");
      finish(x"00", "READ(6) raw MODE1");

      -- two blocks: $10 then $11 (its data at 40000 = sector 78 + 64); two ATA commands
      n := cmds;
      cdb10 := (x"28", x"00", x"00", x"00", x"00", x"10", x"00", x"00", x"02", x"00");
      select_cmd(3, cdb10, "001");
      data_in(4096);
      w := std_logic_vector(to_unsigned((73 * 256 + 136 + 16#1000#) mod 65536, 16));
      check(buf(0) = w(15 downto 8) and buf(1) = w(7 downto 0), "raw two blocks: block $10's first word");
      w := std_logic_vector(to_unsigned((78 * 256 + 32 + 16#1000#) mod 65536, 16));
      check(buf(2048) = w(15 downto 8) and buf(2049) = w(7 downto 0), "raw two blocks: block $11's first word = sector 78, byte 64");
      w := std_logic_vector(to_unsigned((82 * 256 + 31 + 16#1000#) mod 65536, 16));
      check(buf(4094) = w(15 downto 8) and buf(4095) = w(7 downto 0), "raw two blocks: block $11's last word = sector 82, byte 62");
      check(cmds = n + 2, "raw two blocks: two ATA commands");
      finish(x"00", "READ(10) raw two blocks");

      -- MODE2/2336 (data at 8): block 5 at 5 * 2336 + 8 = 11688 = sector 22 + 424
      u1_raw <= "11";
      wait for 1 us;
      cdb6 := (x"08", x"00", x"00", x"05", x"01", x"00");
      select_cmd(3, cdb6, "001");
      data_in(2048);
      w := std_logic_vector(to_unsigned((22 * 256 + 212 + 16#1000#) mod 65536, 16));
      check(buf(0) = w(15 downto 8) and buf(1) = w(7 downto 0), "raw MODE2/2336 block 5: first word = sector 22, byte 424");
      finish(x"00", "READ(6) raw MODE2/2336");

      -- a pregap base: MODE1/2352 with block 0 at byte 352800 (150 frames) -> 352816 = sector 689 + 48
      u1_raw <= "01";
      u1_rbase <= std_logic_vector(to_unsigned(352800, 32));
      wait for 1 us;
      cdb6 := (x"08", x"00", x"00", x"00", x"01", x"00");
      select_cmd(3, cdb6, "001");
      data_in(2048);
      w := std_logic_vector(to_unsigned((689 * 256 + 24 + 16#1000#) mod 65536, 16));
      check(buf(0) = w(15 downto 8) and buf(1) = w(7 downto 0), "raw with a pregap base: block 0 = sector 689, byte 48");
      finish(x"00", "READ(6) raw with a base");
      u1_raw <= "00";
      u1_rbase <= (others => '0');
      wait for 1 us;

      ---------------------------------------------------------------- WRITE(10) 1 block at 7
      cdb10 := (x"2A", x"00", x"00", x"00", x"00", x"07", x"00", x"00", x"01", x"00");
      for i in 0 to 511 loop buf(i) := std_logic_vector(to_unsigned((i * 3) mod 256, 8)); end loop;
      select_cmd(0, cdb10, "000");
      data_out(512);
      check(wr_cnt = 1 and wr_lba = 7 and wr_w0 = x"0003" and wr_w255 = x"FAFD", "WRITE(10): sector 7 written, bytes in order (" & integer'image(wr_cnt) & " " & integer'image(to_integer(wr_lba)) & " " & integer'image(to_integer(unsigned(wr_w0))) & " " & integer'image(to_integer(unsigned(wr_w255))) & ")");
      finish(x"00", "WRITE(10)");

      ---------------------------------------------------------------- WRITE(10) the HD SC Setup way: 16 FIFO bytes + non-DMA TI, 32 times
      cdb10 := (x"2A", x"00", x"00", x"00", x"00", x"09", x"00", x"00", x"01", x"00");
      for i in 0 to 511 loop buf(i) := std_logic_vector(to_unsigned((i * 5 + 1) mod 256, 8)); end loop;
      select_cmd(0, cdb10, "000");
      for k in 0 to 31 loop
         for i in 0 to 15 loop wr(x"2", buf(16 * k + i)); end loop;
         wr(x"3", x"10");                                       -- TI, no DMA
         wait_irq("non-DMA data out chunk " & integer'image(k));
         rdr(x"5", v);
         if k < 31 then
            check(v = x"10", "chunk " & integer'image(k) & ": BS after the FIFO drained");
         else
            check(v(4) = '1', "last chunk: BS");
         end if;
         rdr(x"7", v); check(v = x"00", "chunk " & integer'image(k) & ": FIFO empty");
      end loop;
      -- the STATUS phase at once, while the board still writes the sector (the SCSI Manager
      -- takes a target that stays in DATA OUT after the last byte for one that wants more)
      rdr(x"4", v); check(v(2 downto 0) = "011", "non-DMA write: status phase right after the last byte");
      check(wr_cnt = 2, "non-DMA write: the board got the sector");
      wr(x"3", x"11");                                            -- ICCS: the status byte when the board is done
      wait for 50*T;
      rdr(x"7", v); check(v = x"00", "non-DMA write: no status byte before the board finished");
      wait_irq("ICCS (write)");
      rdr(x"5", v); check(v = x"08", "ICCS: FC");
      rdr(x"2", v); check(v = x"00", "non-DMA WRITE(10): status GOOD after the board finished");
      rdr(x"2", v); check(v = x"00", "message COMMAND COMPLETE");
      wr(x"3", x"12");
      wait_irq("MSGACC");
      rdr(x"5", v); check(v = x"20", "MSGACC: DC");
      check(bsy = '0', "bus free");
      check(wr_cnt = 2 and wr_lba = 9 and wr_w0 = x"0106" and wr_w255 = x"F7FC", "non-DMA WRITE(10): sector 9 written, bytes in order (" & integer'image(wr_cnt) & " " & integer'image(to_integer(wr_lba)) & " " & integer'image(to_integer(unsigned(wr_w255))) & ")");

      ---------------------------------------------------------------- WRITE on the CD: DATA PROTECT
      select_cmd(3, cdb10, "011");
      finish(x"02", "WRITE on the CD: CHECK CONDITION");
      cdb6 := (x"03", x"00", x"00", x"00", x"12", x"00");
      select_cmd(3, cdb6, "001");
      data_in(18);
      check(buf(0) = x"70" and buf(2) = x"07" and buf(7) = x"0A" and buf(12) = x"27", "REQUEST SENSE: DATA PROTECT, WRITE PROTECTED");
      finish(x"00", "REQUEST SENSE");

      ---------------------------------------------------------------- an unknown opcode, the sense, then cleared
      cdb6 := (x"F3", x"00", x"00", x"00", x"00", x"00");
      select_cmd(0, cdb6, "011");
      finish(x"02", "unknown opcode: CHECK CONDITION");
      cdb6 := (x"03", x"00", x"00", x"00", x"12", x"00");
      select_cmd(0, cdb6, "001");
      data_in(18);
      check(buf(2) = x"05" and buf(12) = x"20", "REQUEST SENSE: ILLEGAL REQUEST, INVALID OPCODE");
      finish(x"00", "REQUEST SENSE");
      select_cmd(0, cdb6, "001");
      data_in(18);
      check(buf(2) = x"00" and buf(12) = x"00", "REQUEST SENSE again: NO SENSE");
      finish(x"00", "REQUEST SENSE 2");

      ---------------------------------------------------------------- out of range
      cdb10 := (x"28", x"00", x"00", x"01", x"FF", x"FF", x"00", x"00", x"02", x"00");   -- 131071 + 2 > 131072
      select_cmd(0, cdb10, "011");
      finish(x"02", "READ beyond the end: CHECK CONDITION");
      cdb6 := (x"03", x"00", x"00", x"00", x"12", x"00");
      select_cmd(0, cdb6, "001");
      data_in(18);
      check(buf(2) = x"05" and buf(12) = x"21", "REQUEST SENSE: LBA OUT OF RANGE");
      finish(x"00", "REQUEST SENSE 3");

      ---------------------------------------------------------------- MODE SENSE(6) msg pages, disk
      cdb6 := (x"1A", x"00", x"3F", x"00", x"FE", x"00");
      select_cmd(0, cdb6, "001");
      -- 4 header + 8 descriptor + (12 + 24 + 24 + 20 + 32 + 4) pages = 128
      data_in(128);
      check(unsigned(buf(0)) = 127 and buf(3) = x"08", "MODE SENSE(6): length 127, block descriptor");
      check(buf(5) = x"02" and buf(6) = x"00" and buf(7) = x"00" and buf(10) = x"02", "block descriptor: 131072 blocks of 512");
      check(buf(12) = x"01" and buf(13) = x"0A" and buf(14) = x"80", "page 1 first");
      check(buf(24) = x"03" and buf(25) = x"16" and buf(34) = x"00" and buf(35) = x"20" and buf(36) = x"02" and buf(37) = x"00", "page 3: 32 sectors per track of 512");
      check(buf(48) = x"04" and buf(49) = x"16" and buf(50) = x"00" and buf(51) = x"01" and buf(52) = x"00" and buf(53) = x"10", "page 4: 256 cylinders, 16 heads");
      check(buf(72) = x"08" and buf(73) = x"12", "page 8");
      check(buf(92) = x"30" and buf(93) = x"1E" and buf(102) = x"41" and buf(120) = x"43", "page $30: APPLE COMPUTER, INC at +10");
      check(buf(124) = x"00" and buf(125) = x"02", "page 0 last");
      finish(x"00", "MODE SENSE(6) $3F");

      ---------------------------------------------------------------- HD SC Setup's checks: page $30 without DBD, page 3
      cdb6 := (x"1A", x"00", x"30", x"00", x"22", x"00");
      select_cmd(0, cdb6, "001");
      data_in(34);
      check(buf(3) = x"00" and buf(4) = x"30" and buf(14) = x"41" and buf(15) = x"50" and buf(32) = x"43", "page $30 alone: no block descriptor, APPLE COMPUTER, INC at byte 14");
      finish(x"00", "MODE SENSE(6) $30");
      cdb6 := (x"1A", x"00", x"03", x"00", x"20", x"00");
      select_cmd(0, cdb6, "001");
      data_in(32);
      check(buf(3) = x"08" and buf(12) = x"03" and buf(22) = x"00" and buf(23) = x"20", "page 3 alone: descriptor, 32 sectors per track at byte 22");
      finish(x"00", "MODE SENSE(6) $03");

      ---------------------------------------------------------------- MODE SENSE(10) page $2A of the CD, DBD
      cdb10 := (x"5A", x"08", x"2A", x"00", x"00", x"00", x"00", x"00", x"FE", x"00");
      select_cmd(3, cdb10, "001");
      data_in(30);
      check(unsigned(std_logic_vector'(buf(0) & buf(1))) = 28 and buf(7) = x"00", "MODE SENSE(10): length 28, no descriptor");
      check(buf(8) = x"2A" and buf(9) = x"14" and buf(10) = x"3B" and buf(12) = x"7F", "page $2A");
      finish(x"00", "MODE SENSE(10)");

      ---------------------------------------------------------------- MODE SELECT(6) the disk driver's way: 8 bytes in the FIFO, non-DMA TI
      -- (Apple's Driver 4.3 at boot: an empty header + vendor page $31; it reads the status
      -- register the moment the interrupt comes and sets ATN on a phase it did not expect -
      -- the Mac hung at "starting up" with the phase still DATA OUT at that moment, 2026-10-24)
      cdb6 := (x"15", x"00", x"00", x"00", x"08", x"00");
      select_cmd(0, cdb6, "000");
      buf(0 to 7) := (x"00", x"00", x"00", x"00", x"31", x"02", x"FF", x"00");
      for i in 0 to 7 loop wr(x"2", buf(i)); end loop;
      wr(x"3", x"10");
      wait_irq("non-DMA MODE SELECT data");
      rdr(x"4", v); check(v(2 downto 0) = "011", "non-DMA data out of exactly the bytes wanted: STATUS phase with the interrupt (status " & integer'image(to_integer(unsigned(v))) & ")");
      rdr(x"5", v); check(v(4) = '1', "non-DMA data out: BS (intr " & integer'image(to_integer(unsigned(v))) & ")");
      rdr(x"7", v); check(v = x"00", "non-DMA data out: FIFO empty (" & integer'image(to_integer(unsigned(v))) & ")");
      finish(x"00", "MODE SELECT(6) non-DMA");

      ---------------------------------------------------------------- MODE SELECT(6): the CD to 512-byte blocks
      cdb6 := (x"15", x"10", x"00", x"00", x"0C", x"00");
      buf(0 to 11) := (x"00", x"00", x"00", x"08", x"00", x"00", x"00", x"00", x"00", x"00", x"02", x"00");
      select_cmd(3, cdb6, "000");
      data_out(12);
      finish(x"00", "MODE SELECT(6)");
      cdb10 := (x"25", others => x"00");
      select_cmd(3, cdb10, "001");
      data_in(8);
      check(unsigned(std_logic_vector'(buf(0) & buf(1) & buf(2) & buf(3))) = C_U1_SECTS - 1 and buf(6) = x"02", "READ CAPACITY CD after MODE SELECT: 512-byte blocks");
      finish(x"00", "READ CAPACITY CD 2");
      cdb6 := (x"08", x"00", x"00", x"10", x"01", x"00");
      select_cmd(3, cdb6, "001");
      data_in(512);
      w := std_logic_vector(to_unsigned((16#10# * 256 + 16#1000#) mod 65536, 16));
      check(buf(0) = w(15 downto 8) and buf(1) = w(7 downto 0), "READ(6) CD block $10 now = ATA sector $10");
      finish(x"00", "READ(6) CD 512");

      -- cue/bin in 512-byte mode (the AppleCD driver's MODE SELECT for an HFS partition on a 512-byte
      -- boundary - Monkey Island's starts at block 3): a block = a quarter of a raw sector's 2048 bytes.
      -- block 3 = raw sector 0, quarter 3: byte 16 + 1536 = 1552 = ATA sector 3 + 16, its last byte 2063 =
      -- sector 4 + 15 (two ATA sectors); block 7 = raw sector 1, quarter 3: 2352 + 16 + 1536 = 3904 = sector 7 + 320
      u1_raw <= "01";
      wait for 1 us;
      n := cmds;
      cdb6 := (x"08", x"00", x"00", x"03", x"01", x"00");
      select_cmd(3, cdb6, "001");
      data_in(512);
      w := std_logic_vector(to_unsigned((3 * 256 + 8 + 16#1000#) mod 65536, 16));
      check(buf(0) = w(15 downto 8) and buf(1) = w(7 downto 0), "raw 512-byte block 3: first word = sector 3, byte 16");
      w := std_logic_vector(to_unsigned((4 * 256 + 7 + 16#1000#) mod 65536, 16));
      check(buf(510) = w(15 downto 8) and buf(511) = w(7 downto 0), "raw 512-byte block 3: last word = sector 4, byte 14");
      check(cmds = n + 1, "raw 512-byte block: one ATA command (2 sectors)");
      finish(x"00", "READ(6) raw 512 block 3");
      cdb10 := (x"28", x"00", x"00", x"00", x"00", x"07", x"00", x"00", x"02", x"00");   -- blocks 7 and 8
      select_cmd(3, cdb10, "001");
      data_in(1024);
      w := std_logic_vector(to_unsigned((7 * 256 + 160 + 16#1000#) mod 65536, 16));
      check(buf(0) = w(15 downto 8) and buf(1) = w(7 downto 0), "raw 512-byte block 7: first word = sector 7, byte 320");
      -- block 8 = raw sector 2, quarter 0: 4704 + 16 = 4720 = sector 9 + 112
      w := std_logic_vector(to_unsigned((9 * 256 + 56 + 16#1000#) mod 65536, 16));
      check(buf(512) = w(15 downto 8) and buf(513) = w(7 downto 0), "raw 512-byte block 8: first word = sector 9, byte 112");
      finish(x"00", "READ(10) raw 512 blocks 7, 8");
      u1_raw <= "00";
      wait for 1 us;

      ---------------------------------------------------------------- READ TOC
      cdb10 := (x"43", x"00", x"00", x"00", x"00", x"00", x"00", x"00", x"14", x"00");
      select_cmd(3, cdb10, "001");
      data_in(20);
      check(buf(1) = x"12" and buf(2) = x"01" and buf(3) = x"01" and buf(5) = x"14" and buf(6) = x"01" and buf(14) = x"AA", "READ TOC: one track, lead-out");
      check(unsigned(std_logic_vector'(buf(16) & buf(17) & buf(18) & buf(19))) = C_U1_SECTS, "READ TOC: lead-out at the end (512-byte blocks)");
      finish(x"00", "READ TOC");
      -- the session info (format 1) and the raw TOC (format 2) the Apple CD-ROM driver asks for (2026-12-16)
      cdb10 := (x"43", x"00", x"00", x"00", x"00", x"00", x"00", x"00", x"0C", x"40");
      select_cmd(3, cdb10, "001");
      data_in(12);
      check(buf(1) = x"0A" and buf(2) = x"01" and buf(3) = x"01" and buf(5) = x"14" and buf(6) = x"01", "READ TOC format 1: one session, track 1");
      finish(x"00", "READ TOC format 1");
      cdb10 := (x"43", x"02", x"00", x"00", x"00", x"00", x"01", x"00", x"30", x"80");
      select_cmd(3, cdb10, "001");
      data_in(48);
      check(buf(1) = x"2E" and buf(2) = x"01" and buf(3) = x"01" and buf(7) = x"A0" and buf(12) = x"01" and buf(13) = x"00", "READ TOC format 2: header, A0 first track 1, disc type 0");
      check(buf(18) = x"A1" and buf(23) = x"01" and buf(29) = x"A2" and buf(27) = x"14", "READ TOC format 2: A1 last track 1, A2 lead-out");
      -- the lead-out of 2048 blocks + 150 = 2198 frames = 00:29:23, BCD
      check(buf(34) = x"00" and buf(35) = x"29" and buf(36) = x"23", "READ TOC format 2: lead-out 00:29:23 BCD (" & integer'image(to_integer(unsigned(buf(35)))) & " " & integer'image(to_integer(unsigned(buf(36)))) & ")");
      check(buf(40) = x"01" and buf(38) = x"14" and buf(45) = x"00" and buf(46) = x"02" and buf(47) = x"00", "READ TOC format 2: track 1 at 00:02:00");
      finish(x"00", "READ TOC format 2");

      ---------------------------------------------------------------- a medium error from the board (sector above 0xFFFF)
      cdb10 := (x"28", x"00", x"00", x"01", x"00", x"00", x"00", x"00", x"01", x"00");
      select_cmd(0, cdb10, "011");
      finish(x"02", "ATA error: CHECK CONDITION");
      cdb6 := (x"03", x"00", x"00", x"00", x"12", x"00");
      select_cmd(0, cdb6, "001");
      data_in(18);
      check(buf(2) = x"03" and buf(12) = x"11", "REQUEST SENSE: MEDIUM ERROR, UNRECOVERED READ (" & integer'image(to_integer(unsigned(buf(2)))) & " " & integer'image(to_integer(unsigned(buf(12)))) & ")");
      finish(x"00", "REQUEST SENSE 4");

      ---------------------------------------------------------------- the FIFO way (no DMA): TUR with the CDB pushed first
      wr(x"2", x"80"); wr(x"2", x"00"); wr(x"2", x"00"); wr(x"2", x"00"); wr(x"2", x"00"); wr(x"2", x"00"); wr(x"2", x"00");
      wr(x"4", x"00"); wr(x"3", x"42");
      wait_irq("non-DMA selection");
      rdr(x"5", v); check(v = x"18", "non-DMA selection: BS|FC");
      rdr(x"4", v); check(v(2 downto 0) = "011", "non-DMA: status phase");
      rdr(x"7", v); check(v = x"00", "non-DMA: FIFO drained");
      finish(x"00", "non-DMA TUR");

      ---------------------------------------------------------------- the FIFO way with ATN: the Apple CD-ROM driver's READ(10)
      -- (Monkey Island 2026-12-04: IDENTIFY + 10 CDB bytes pushed one by one, SELECT WITH ATN 42; the
      -- scsi-log in the trace ring showed the length as 0 - the trace keeps a DMA record's address
      -- without its two low bits, so the log now carries the length x 4 - and the data phase here.
      -- The CD is still in 512-byte-block mode from the MODE SELECT above.)
      wr(x"2", x"80"); wr(x"2", x"28"); wr(x"2", x"00"); wr(x"2", x"00"); wr(x"2", x"00"); wr(x"2", x"00");
      wr(x"2", x"10"); wr(x"2", x"00"); wr(x"2", x"00"); wr(x"2", x"01"); wr(x"2", x"00");
      wr(x"4", x"03"); wr(x"3", x"42");
      wait_irq("non-DMA READ(10) selection");
      rdr(x"5", v); check(v = x"18", "non-DMA READ(10): BS|FC");
      rdr(x"3", v); check(v = x"42", "non-DMA READ(10): the command register reads 42 (" & integer'image(to_integer(unsigned(v))) & ")");
      rdr(x"6", v); check(v = x"04", "non-DMA READ(10): seq step 4");
      rdr(x"4", v); check(v(2 downto 0) = "001", "non-DMA READ(10): data in phase (" & integer'image(to_integer(unsigned(v))) & ")");
      check(slog(63 downto 56) = x"C4" and slog(55 downto 48) = x"28", "non-DMA READ(10): the log's target 1, 512-byte blocks, opcode 28");
      check(slog(47 downto 32) = x"0004", "non-DMA READ(10): the log's length 1 (x 4: " & integer'image(to_integer(unsigned(slog(47 downto 32)))) & ")");
      check(slog(31 downto 0) = x"00000010", "non-DMA READ(10): the log's LBA 16");
      data_in(512);
      check(buf(0) = x"20" and buf(1) = x"00", "non-DMA READ(10): block 16's first word");
      finish(x"00", "non-DMA READ(10) CD");

      ---------------------------------------------------------------- the floppy target (ID 1)
      u2_present <= '1'; wait for 3*T;
      cdb6 := (x"00", x"00", x"00", x"00", x"00", x"00");
      select_cmd(1, cdb6, "011");                                       -- TUR: UNIT ATTENTION first (a medium arrived)
      finish(x"02", "floppy: first command CHECK CONDITION");
      select_cmd(1, cdb6, "011");
      finish(x"00", "floppy TUR");
      cdb10 := (x"25", x"00", x"00", x"00", x"00", x"00", x"00", x"00", x"00", x"00");
      select_cmd(1, cdb10, "001");
      data_in(8);
      check(unsigned(std_logic_vector'(buf(0) & buf(1) & buf(2) & buf(3))) = C_FLP_SECTS - 1 and buf(6) = x"02", "READ CAPACITY floppy: its own size");
      finish(x"00", "READ CAPACITY floppy");
      cdb10 := (x"28", x"00", x"00", x"00", x"00", x"05", x"00", x"00", x"01", x"00");   -- virtual block 5 -> unit 0 LBA vbase + 5
      select_cmd(1, cdb10, "001");
      data_in(512);
      ok := true;
      for i in 0 to 255 loop
         w := std_logic_vector(to_unsigned(((C_FLP_VBASE + 5) * 256 + i) mod 65536, 16));
         if buf(2 * i) /= w(15 downto 8) or buf(2 * i + 1) /= w(7 downto 0) then ok := false; end if;
      end loop;
      check(ok, "READ(10) floppy block 5: unit 0's sector vbase + 5");
      finish(x"00", "READ(10) floppy virtual");
      cdb10 := (x"28", x"00", x"00", x"00", x"00", x"82", x"00", x"00", x"01", x"00");   -- block 130 -> image block 2 -> unit 0 LBA ibase + 2
      select_cmd(1, cdb10, "001");
      data_in(512);
      ok := true;
      for i in 0 to 255 loop
         w := std_logic_vector(to_unsigned(((C_FLP_IBASE + 2) * 256 + i) mod 65536, 16));
         if buf(2 * i) /= w(15 downto 8) or buf(2 * i + 1) /= w(7 downto 0) then ok := false; end if;
      end loop;
      check(ok, "READ(10) floppy block 130: unit 0's sector ibase + 2");
      finish(x"00", "READ(10) floppy image");
      cdb10 := (x"28", x"00", x"00", x"00", x"0B", x"C0", x"00", x"00", x"01", x"00");   -- block 3008: out of range
      select_cmd(1, cdb10, "011");
      finish(x"02", "READ(10) floppy past its end: CHECK CONDITION");
      u2_present <= '0'; wait for 3*T;

      ---------------------------------------------------------------- the inbox (ID 4, 2026-12-24): a write is taken and dropped
      u3_present <= '1'; wait for 3*T;
      cdb6 := (x"00", x"00", x"00", x"00", x"00", x"00");
      select_cmd(4, cdb6, "011");                                       -- TUR: UNIT ATTENTION first (a medium arrived)
      finish(x"02", "inbox: first command CHECK CONDITION");
      select_cmd(4, cdb6, "011");
      finish(x"00", "inbox TUR");
      v_wr := wr_cnt;
      cdb6 := (x"0A", x"00", x"00", x"80", x"02", x"00");               -- WRITE(6) 2 blocks at 128: A/UX's MDB-area write
      for i in 0 to 1023 loop buf(i) := std_logic_vector(to_unsigned((i * 7) mod 256, 8)); end loop;
      select_cmd(4, cdb6, "000");
      data_out(1024);
      finish(x"00", "inbox WRITE(6): GOOD, the data taken");
      check(wr_cnt = v_wr, "inbox WRITE(6): nothing written to the board (" & integer'image(wr_cnt) & ")");
      cdb6 := (x"0A", x"00", x"01", x"C8", x"10", x"00");               -- WRITE(6) 16 blocks at 456: past the end (462)
      select_cmd(4, cdb6, "011");
      finish(x"02", "inbox WRITE(6) past the end: CHECK CONDITION");
      cdb10 := (x"28", x"00", x"00", x"00", x"00", x"05", x"00", x"00", x"01", x"00");   -- READ(10) virtual block 5
      select_cmd(4, cdb10, "001");
      data_in(512);
      ok := true;
      for i in 0 to 255 loop
         w := std_logic_vector(to_unsigned(((C_EXC_VBASE + 5) * 256 + i) mod 65536, 16));
         if buf(2 * i) /= w(15 downto 8) or buf(2 * i + 1) /= w(7 downto 0) then ok := false; end if;
      end loop;
      check(ok, "READ(10) inbox block 5: unit 0's sector vbase + 5");
      finish(x"00", "READ(10) inbox metadata");
      u3_present <= '0'; wait for 3*T;

      ---------------------------------------------------------------- a bus reset while connected
      cdb6 := (x"12", x"00", x"00", x"00", x"24", x"00");
      select_cmd(0, cdb6, "001");
      wr(x"3", x"03");
      wait for 3*T;
      check(bsy = '0', "bus reset: the target let go");
      rdr(x"5", v);

      if errs = 0 then report "PASS mac_scsi"; else report "FAILED mac_scsi" severity failure; end if;
      done <= true; wait;
   end process;
end;
