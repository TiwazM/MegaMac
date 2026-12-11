----------------------------------------------------------------------------------
-- MegaMac: the Macintosh ROM from the SD card into the SDRAM by hardware (2026-12-11,
-- after MegaPPC's megappc_romload.sv)
--
-- The firmware used to stream the 1 MB ROM file byte by byte through M2M's loader into
-- mac_sdram's ROM port (~11 s of every cold start). Now the firmware mounts the ROM file
-- as unit 1 of the IDE board's sector engine (DISK_PREP: its extent map and size, the
-- same way as a disk image) and writes the sector count into the ROM device's window
-- 0xFFFD; this block then plays the ATA host on the board's core-side bus, where
-- mac_scsi.vhd normally is (mega65.vhd switches the bus over while `busy`): READ
-- SECTORS of up to 256 sectors at a time from LBA 0 on, every data word straight into
-- mac_sdram's loader port (ld_*: the maintenance writer's words, which the firmware's
-- byte path fed before). 2048 sectors = the 1 MB ROM in about a third of a second.
--
-- The ATA registers sit at 0x1000 + n * 0x200 of the board (RIPPLE layout), a register's
-- byte on D15..D8, the data register a whole word; a cycle is sel high with the address
-- and the data until ready, then a clock's gap (mac_scsi's A_GO/A_GAP). The status word:
-- bit 15 BSY, 11 DRQ, 8 ERR. The Macintosh is held in reset by the firmware for the load
-- (the board's reset follows the Macintosh's, so mega65.vhd masks it while `busy`).
--
-- The board is in reset until this runs (main.vhd folds the hold into the CPU's reset,
-- which the board follows), and the RIPPLE board's FIRST write after a reset only maps its
-- registers in and is dropped (ide_board.vhd "the first write maps the IDE in"): so every
-- command writes the device register twice and reads it back; a mismatch fails the load at
-- once. (Found on the board 2026-12-11: the first build's loader talked to unit 0, which
-- was not present, and every status read answered all ones until the timeout.)
--
-- failed: no sectors, the device register not taken, an ERR status, ready without DRQ while
-- sectors are left, or no answer within the timeout. ok/failed/count are read back by the firmware (QNICE
-- clock, through cdc_stable in mega65.vhd).
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mac_romload is
   generic (
      G_UNIT     : std_logic := '1';            -- the engine unit the ROM file is mounted as
      G_TMO_LOG2 : natural := 27                -- clocks a status poll may take (2^27 = 4.7 s)
   );
   port (
      clk_i          : in  std_logic;
      rst_i          : in  std_logic;

      start_i        : in  std_logic;           -- a toggle (another clock: synchronised here)
      sectors_i      : in  std_logic_vector(15 downto 0);   -- to load (quasi-static before the toggle)
      busy_o         : out std_logic;
      ok_o           : out std_logic;
      failed_o       : out std_logic;
      count_o        : out std_logic_vector(15 downto 0);   -- sectors done

      -- the ATA host port (ide_board.vhd's core-side bus)
      ata_sel_o      : out std_logic;
      ata_rw_o       : out std_logic;
      ata_addr_o     : out std_logic_vector(18 downto 1);
      ata_data_o     : out std_logic_vector(15 downto 0);
      ata_data_i     : in  std_logic_vector(15 downto 0);
      ata_ready_i    : in  std_logic;

      -- mac_sdram's loader port: a word with its ROM word address, taken when ld_rdy_i
      ld_we_o        : out std_logic;
      ld_addr_o      : out std_logic_vector(18 downto 0);
      ld_data_o      : out std_logic_vector(15 downto 0);
      ld_rdy_i       : in  std_logic
   );
end entity mac_romload;

architecture synthesis of mac_romload is
   constant ATA_DATA : natural := 0;
   constant ATA_SCNT : natural := 2;
   constant ATA_LBA0 : natural := 3;
   constant ATA_LBA1 : natural := 4;
   constant ATA_LBA2 : natural := 5;
   constant ATA_DEVH : natural := 6;
   constant ATA_CMD  : natural := 7;
   constant C_MAX    : natural := 2048;         -- 1 MB

   type t_state is (S_IDLE, S_TF, S_POLL, S_WORD, S_PUT, S_END);
   type t_ata is (A_IDLE, A_GO, A_GAP);
   signal state     : t_state := S_IDLE;
   signal ata_st    : t_ata := A_IDLE;
   signal ata_sel   : std_logic := '0';
   signal ata_rw    : std_logic := '1';
   signal ata_reg   : natural range 0 to 7 := 0;
   signal ata_wdata : std_logic_vector(15 downto 0) := (others => '0');
   signal ata_rdata : std_logic_vector(15 downto 0) := (others => '0');
   signal ret_state : t_state := S_IDLE;
   signal start_s   : std_logic_vector(2 downto 0) := "000";
   attribute async_reg : string;
   attribute async_reg of start_s : signal is "true";
   signal busy, ok, failed : std_logic := '0';
   signal total     : unsigned(11 downto 0) := (others => '0');   -- sectors to load (<= 2048)
   signal count     : unsigned(11 downto 0) := (others => '0');   -- sectors done = the next LBA
   signal chunk     : unsigned(8 downto 0) := (others => '0');    -- sectors of the command left
   signal tf_step   : natural range 0 to 7 := 0;
   signal polled    : std_logic := '0';                           -- a status read is in ata_rdata
   signal words     : unsigned(8 downto 0) := (others => '0');
   signal tmo       : unsigned(G_TMO_LOG2 downto 0) := (others => '0');
   signal ld_we     : std_logic := '0';
   signal ld_addr   : std_logic_vector(18 downto 0) := (others => '0');
   signal ld_data   : std_logic_vector(15 downto 0) := (others => '0');
begin
   busy_o      <= busy;
   ok_o        <= ok;
   failed_o    <= failed;
   count_o     <= std_logic_vector(resize(count, 16));
   ata_sel_o   <= ata_sel;
   ata_rw_o    <= ata_rw;
   ata_addr_o  <= std_logic_vector(to_unsigned(16#1000# + ata_reg * 16#200#, 19)(18 downto 1));
   ata_data_o  <= ata_wdata;
   ld_we_o     <= ld_we;
   ld_addr_o   <= ld_addr;
   ld_data_o   <= ld_data;

   p_main : process (clk_i)
      variable v_left : unsigned(11 downto 0);
      procedure ata(reg : natural; rw : std_logic; d : std_logic_vector(15 downto 0); nxt : t_state) is
      begin
         ata_reg   <= reg;
         ata_rw    <= rw;
         ata_wdata <= d;
         ata_sel   <= '1';
         ata_st    <= A_GO;
         ret_state <= nxt;
      end procedure;
      procedure fail is
      begin
         failed <= '1';
         busy   <= '0';
         state  <= S_IDLE;
      end procedure;
   begin
      if rising_edge(clk_i) then
         start_s <= start_s(1 downto 0) & start_i;
         if ld_we = '1' and ld_rdy_i = '1' then
            ld_we <= '0';
         end if;

         -- the ATA access sub-machine
         case ata_st is
            when A_IDLE => null;
            when A_GO =>
               tmo <= tmo + 1;
               if ata_ready_i = '1' then
                  ata_rdata <= ata_data_i;
                  ata_sel   <= '0';
                  ata_st    <= A_GAP;
               elsif tmo(G_TMO_LOG2) = '1' then
                  ata_sel   <= '0';
                  ata_rdata <= x"FFFF";
                  ata_st    <= A_GAP;
               end if;
            when A_GAP =>
               ata_st <= A_IDLE;
               state  <= ret_state;
         end case;

         if ata_st = A_IDLE then
            v_left := total - count;
            case state is
               when S_IDLE =>
                  if start_s(2) /= start_s(1) then
                     ok     <= '0';
                     failed <= '0';
                     count  <= (others => '0');
                     if unsigned(sectors_i) = 0 then
                        failed <= '1';
                     else
                        if unsigned(sectors_i) > C_MAX then total <= to_unsigned(C_MAX, 12);
                        else total <= resize(unsigned(sectors_i), 12); end if;
                        busy    <= '1';
                        tf_step <= 0;
                        state   <= S_TF;
                     end if;
                  end if;

               -- the task file: the unit in LBA mode (twice: the first write after the board's
               -- reset is its enable, and read back), the LBA (= the sector index), the count, the command
               when S_TF =>
                  case tf_step is
                     when 0 => ata(ATA_DEVH, '0', "111" & G_UNIT & x"0" & x"00", S_TF);
                     when 1 => ata(ATA_DEVH, '0', "111" & G_UNIT & x"0" & x"00", S_TF);
                     when 2 => ata(ATA_DEVH, '1', x"0000", S_TF);
                     when 3 =>
                        if ata_rdata(15 downto 8) /= "111" & G_UNIT & x"0" then
                           fail;
                        else
                           ata(ATA_LBA2, '0', x"00" & x"00", S_TF);
                        end if;
                     when 4 => ata(ATA_LBA1, '0', std_logic_vector(resize(count(11 downto 8), 8)) & x"00", S_TF);
                     when 5 => ata(ATA_LBA0, '0', std_logic_vector(count(7 downto 0)) & x"00", S_TF);
                     when 6 =>
                        if v_left >= 256 then
                           chunk <= to_unsigned(256, 9);
                           ata(ATA_SCNT, '0', x"0000", S_TF);                        -- 0 = 256 sectors
                        else
                           chunk <= v_left(8 downto 0);
                           ata(ATA_SCNT, '0', std_logic_vector(v_left(7 downto 0)) & x"00", S_TF);
                        end if;
                     when 7 => ata(ATA_CMD, '0', x"2000", S_POLL);          -- READ SECTORS
                  end case;
                  if tf_step = 7 then tmo <= (others => '0'); polled <= '0'; end if;
                  if tf_step < 7 then tf_step <= tf_step + 1; end if;

               -- the status: BSY -> again; ERR -> fail; DRQ -> a sector; else the command is over
               when S_POLL =>
                  if polled = '0' then
                     polled <= '1';
                     ata(ATA_CMD, '1', x"0000", S_POLL);
                  elsif ata_rdata(15) = '1' then
                     if tmo(G_TMO_LOG2) = '1' then fail;
                     else tmo <= tmo + 1; ata(ATA_CMD, '1', x"0000", S_POLL); end if;
                  elsif ata_rdata(8) = '1' then
                     fail;
                  elsif ata_rdata(11) = '1' and chunk /= 0 then
                     words <= (others => '0');
                     state <= S_WORD;
                  elsif chunk = 0 then
                     if count = total then state <= S_END;
                     else tf_step <= 0; state <= S_TF; end if;
                  else
                     fail;                                                   -- ready without DRQ, sectors left
                  end if;

               when S_WORD =>
                  ata(ATA_DATA, '1', x"0000", S_PUT);

               when S_PUT =>                                                 -- the word into the SDRAM
                  if ld_we = '0' then
                     ld_we   <= '1';
                     ld_addr <= std_logic_vector(count(10 downto 0)) & std_logic_vector(words(7 downto 0));
                     ld_data <= ata_rdata;
                     if words = 255 then
                        count  <= count + 1;
                        chunk  <= chunk - 1;
                        tmo    <= (others => '0');
                        polled <= '0';
                        state  <= S_POLL;
                     else
                        words <= words + 1;
                        state <= S_WORD;
                     end if;
                  end if;

               when S_END =>                                                 -- the last word is taken
                  if ld_we = '0' then
                     ok    <= '1';
                     busy  <= '0';
                     state <= S_IDLE;
                  end if;
            end case;
         end if;

         if rst_i = '1' then
            state   <= S_IDLE;
            ata_st  <= A_IDLE;
            ata_sel <= '0';
            busy    <= '0';
            ld_we   <= '0';
         end if;
      end if;
   end process p_main;
end architecture synthesis;
