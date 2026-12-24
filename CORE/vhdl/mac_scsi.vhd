----------------------------------------------------------------------------------
-- MegaMac: the SCSI targets behind the 53C96 (increment M4, 2026-10-22)
--
-- Two targets on the Quadra's SCSI bus, a hard disk (SCSI ID G_ID_DISK, unit 0 of
-- the IDE board) and a CD-ROM (G_ID_CD, unit 1), both served from images on the SD
-- card by Megamiga's IDE board + sector engine (ide_board.vhd / ide_engine.vhd) -
-- and a third, the "floppy" (G_ID_FLP, 2026-11-07): a floppy image mounted as a small
-- hard disk, served from UNIT 0's address space behind the hard disk's image: unit 0 =
-- [the hard disk image] [the floppy image] [128 virtual blocks beyond the engine's
-- sector count, which the firmware's ATA server answers with a synthetic driver
-- descriptor, partition map and the driver copied from the hard disk]. The floppy
-- target's blocks 0..127 are the virtual ones (unit 0 LBA u2_vbase_i + block), its
-- blocks 128.. the image (u2_ibase_i + block - 128); the hard disk target is as it was.
-- The engine and the board are as they were; the third target has its own sense, block
-- size and medium state.
-- this block is the SCSI initiator's counterpart AND the ATA host of that board.
-- A READ(10) becomes READ SECTORS commands on the board's register file (LBA mode,
-- up to 256 sectors each), the data words come out of its data register and go to
-- the 53C96's FIFO byte by byte (D15..D8 first: the board hands sector byte 0 on the
-- upper byte, RIPPLE's byte-swapped bus); a WRITE(10) the other way round.
--
-- The bus between mac_esp.vhd and this block is a byte-level SCSI bus: a selection
-- (ID, ATN), the phase the target drives (DO 0, DI 1, CD 2, ST 3, MO 6, MI 7, the
-- 53C96's status bits), bytes from the initiator (tx: message out, command, data
-- out) and bytes to it (rx: data in, status, message in), MESSAGE ACCEPTED and the
-- bus reset. Timing is the FIFO's: the initiator pops a byte for the target only
-- while tx_rdy_o, the target offers rx_valid_o until rx_ack_i.
--
-- Commands (the ones Mac OS, its ROM, Apple HD SC Setup / Drive Setup and the Apple
-- CD-ROM driver use; QEMU's hw/scsi/scsi-disk.c with the q800 quirks is the model):
-- TEST UNIT READY, REQUEST SENSE (18 bytes), INQUIRY (36 bytes: "CONNER  CFA540S" /
-- "MATSHITA CD-ROM CR-8005", the CD-ROM QEMU's q800 announces because Apple's tools
-- know them), MODE SENSE 6/10 (pages 1, 3, 4, 8, $30 "APPLE COMPUTER, INC", 0 for the
-- disk; 1, $E, $2A, $30 for the CD; $3F = all; a block descriptor unless DBD, never
-- for page $30), MODE
-- SELECT 6/10 (a block descriptor sets the block size, 512 or 2048; pages ignored),
-- READ CAPACITY, READ 6/10/12, WRITE 6/10/12 (not on the CD or a write-protected
-- image: DATA PROTECT), VERIFY, SEEK, START STOP, PREVENT ALLOW, RESERVE, RELEASE,
-- FORMAT UNIT, REZERO, SEND DIAGNOSTIC, SYNCHRONIZE CACHE (all GOOD, nothing done),
-- READ TOC (one data track; LBA addresses even when MSF is asked). Everything else:
-- CHECK CONDITION, ILLEGAL REQUEST / INVALID COMMAND OPERATION CODE. LUNs other
-- than 0 answer INQUIRY with type $7F and every other command with LOGICAL UNIT NOT
-- SUPPORTED.
--
-- Configuration (from the firmware through mega65.vhd's C_DEV_MAC_SCSI): per unit
-- present, CD-ROM, write-protected and the image's size in 512-byte sectors. The
-- firmware sets up the sector engine (unit mode, extent map) first and this block
-- last; a unit that is not present is not selected (the 53C96 reports a disconnect,
-- as for an empty ID). An ATA command the board does not finish within
-- 2 ** G_TMO_LOG2 clocks (2.4 s) ends the SCSI command with a HARDWARE ERROR.
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mac_scsi is
   generic (
      G_ID_DISK   : natural := 0;
      G_ID_CD     : natural := 3;
      G_ID_FLP    : natural := 1;
      G_ID_EXC    : natural := 4;     -- the exchange volume (2026-12-23): the card's folder as a read-only HFS disk
      G_TMO_LOG2  : natural := 26
   );
   port (
      clk_i          : in  std_logic;
      rst_i          : in  std_logic;

      -- the units (quasi-static; read when a command is decoded)
      u0_present_i   : in  std_logic;
      u0_cdrom_i     : in  std_logic;
      u0_wprot_i     : in  std_logic;
      u0_sects_i     : in  std_logic_vector(31 downto 0);
      u1_present_i   : in  std_logic;
      u1_cdrom_i     : in  std_logic;
      u1_wprot_i     : in  std_logic;
      u1_sects_i     : in  std_logic_vector(31 downto 0);
      -- cue/bin (2026-12-04): the CD image's raw sectors - 0 = 2048-byte sectors (an ISO),
      -- 1 = 2352 with the user data at 16 (MODE1/2352), 2 = 2352 at 24 (MODE2/2352 form 1),
      -- 3 = 2336 at 8 (MODE2/2336); u1_rbase_i = the image's byte of block 0 (a cue's
      -- INDEX 01 pregap in the file). u1_sects_i then counts 4 x the 2048-byte blocks.
      u1_raw_i       : in  std_logic_vector(1 downto 0) := "00";
      u1_rbase_i     : in  std_logic_vector(31 downto 0) := (others => '0');
      u2_present_i   : in  std_logic := '0';                                   -- the floppy target
      u2_wprot_i     : in  std_logic := '0';
      u2_sects_i     : in  std_logic_vector(31 downto 0) := (others => '0');   -- 128 virtual blocks + the image
      u2_vbase_i     : in  std_logic_vector(31 downto 0) := (others => '0');   -- unit 0 LBA of its virtual block 0
      u2_ibase_i     : in  std_logic_vector(31 downto 0) := (others => '0');   -- unit 0 LBA of its image's block 0
      -- the exchange target (2026-12-23): the floppy's scheme with a VARIABLE number of virtual
      -- blocks (the partition map and the HFS metadata the firmware builds), then the files'
      -- clusters through the engine's map; always write-protected, removable
      u3_present_i   : in  std_logic := '0';
      u3_sects_i     : in  std_logic_vector(31 downto 0) := (others => '0');   -- virtual blocks + the files' sectors
      u3_vbase_i     : in  std_logic_vector(31 downto 0) := (others => '0');   -- unit 0 LBA of its virtual block 0
      u3_vcount_i    : in  std_logic_vector(15 downto 0) := (others => '0');   -- the virtual blocks
      u3_ibase_i     : in  std_logic_vector(31 downto 0) := (others => '0');   -- unit 0 LBA of its first file sector

      -- the units' state for the firmware (2026-10-25): 1..0 the tray locked (PREVENT MEDIUM
      -- REMOVAL: the Mac holds the disc, a mount must wait for its eject), 3..2 a medium,
      -- 5..4 ejected
      state_o        : out std_logic_vector(11 downto 0);
      -- scsi-log (2026-12-04): every command as it is decoded, for the trace ring in the DMA
      -- entries' format (mac_sonic dma_o): [69] strobe, [68] 0, [67..66] the target (0 disk,
      -- 1 CD, 2 floppy), [65..64] its block size shift (0 = 512, 2 = 2048), [63..32] $C, the
      -- target and the shift again (the dump shows no byte enables), the opcode, the transfer
      -- length x 4 (14 bits; the trace drops a DMA address's two low bits), [31..0] the LBA
      -- (6-byte CDBs: 21 bits)
      log_o          : out std_logic_vector(69 downto 0);

      -- the SCSI bus (mac_esp.vhd)
      sel_stb_i      : in  std_logic;                      -- a selection attempt
      sel_id_i       : in  std_logic_vector(2 downto 0);
      sel_atn_i      : in  std_logic;
      sel_ok_o       : out std_logic;                      -- (with sel_stb_i) a target answers
      bsy_o          : out std_logic;
      phase_o        : out std_logic_vector(2 downto 0);
      tx_stb_i       : in  std_logic;                      -- a byte from the initiator
      tx_data_i      : in  std_logic_vector(7 downto 0);
      tx_rdy_o       : out std_logic;                      -- ... may come now
      rx_valid_o     : out std_logic;                      -- a byte for the initiator
      rx_data_o      : out std_logic_vector(7 downto 0);
      rx_ack_i       : in  std_logic;                      -- ... was taken
      msgacc_i       : in  std_logic;                      -- MESSAGE ACCEPTED: bus free
      busrst_i       : in  std_logic;                      -- bus / chip reset

      -- the ATA host port (ide_board.vhd's core-side bus)
      ata_sel_o      : out std_logic;
      ata_rw_o       : out std_logic;
      ata_addr_o     : out std_logic_vector(18 downto 1);
      ata_uds_n_o    : out std_logic;
      ata_lds_n_o    : out std_logic;
      ata_data_o     : out std_logic_vector(15 downto 0);
      ata_data_i     : in  std_logic_vector(15 downto 0);
      ata_ready_i    : in  std_logic;

      activity_o     : out std_logic
   );
end entity mac_scsi;

architecture synthesis of mac_scsi is

   -- phases
   constant PH_DO : std_logic_vector(2 downto 0) := "000";
   constant PH_DI : std_logic_vector(2 downto 0) := "001";
   constant PH_CD : std_logic_vector(2 downto 0) := "010";
   constant PH_ST : std_logic_vector(2 downto 0) := "011";
   constant PH_MO : std_logic_vector(2 downto 0) := "110";
   constant PH_MI : std_logic_vector(2 downto 0) := "111";

   -- sense keys / codes
   constant SK_NONE     : std_logic_vector(3 downto 0) := x"0";
   constant SK_NOTREADY : std_logic_vector(3 downto 0) := x"2";
   constant SK_MEDIUM   : std_logic_vector(3 downto 0) := x"3";
   constant SK_UNITATTN : std_logic_vector(3 downto 0) := x"6";
   constant SK_HARDWARE : std_logic_vector(3 downto 0) := x"4";
   constant SK_ILLEGAL  : std_logic_vector(3 downto 0) := x"5";
   constant SK_PROTECT  : std_logic_vector(3 downto 0) := x"7";

   -- ATA registers (offset 0x1000 + n * 0x200, byte on D15..D8)
   constant ATA_DATA : natural := 0;
   constant ATA_ERR  : natural := 1;
   constant ATA_SCNT : natural := 2;
   constant ATA_LBA0 : natural := 3;
   constant ATA_LBA1 : natural := 4;
   constant ATA_LBA2 : natural := 5;
   constant ATA_DEVH : natural := 6;
   constant ATA_CMD  : natural := 7;

   type t_state is (
      S_FREE, S_MSGOUT, S_CMD, S_DECODE, S_BUILD, S_DIN, S_DOUT, S_MSEL,
      S_XFER_SETUP, S_ATA_TF, S_ATA_POLL, S_RD_WORD, S_RD_CHK, S_RD_LPOLL, S_RD_B0, S_RD_B1, S_WR_B0, S_WR_B1, S_WR_WORD, S_SINK_B0, S_SINK_B1,
      S_SECT_END, S_RAW_CALC, S_RD_NEXT, S_STATUS, S_MSGIN, S_WAIT_ACC
   );
   signal state     : t_state := S_FREE;
   signal ret_state : t_state := S_FREE;        -- after an ATA access

   -- ATA access sub-machine
   type t_ata is (A_IDLE, A_GO, A_GAP);
   signal ata_st    : t_ata := A_IDLE;
   signal ata_sel   : std_logic := '0';
   signal ata_rw    : std_logic := '1';
   signal ata_reg   : natural range 0 to 7 := 0;
   signal ata_wdata : std_logic_vector(15 downto 0) := (others => '0');
   signal ata_rdata : std_logic_vector(15 downto 0) := (others => '0');
   signal tmo       : unsigned(G_TMO_LOG2 downto 0) := (others => '0');

   -- the connection
   signal unit      : std_logic := '0';                      -- the ATA unit of the command
   signal tgt       : natural range 0 to 3 := 0;             -- the target: 0 disk, 1 CD, 2 floppy, 3 exchange
   signal lun       : unsigned(2 downto 0) := (others => '0');
   signal phase     : std_logic_vector(2 downto 0) := PH_DO;
   signal bsy       : std_logic := '0';
   type t_cdb is array (0 to 11) of std_logic_vector(7 downto 0);
   signal cdb       : t_cdb := (others => (others => '0'));
   signal cdb_n     : natural range 0 to 12 := 0;
   signal cdb_len   : natural range 6 to 12 := 6;
   signal status    : std_logic_vector(7 downto 0) := (others => '0');
   signal rx_valid  : std_logic := '0';
   signal rx_data   : std_logic_vector(7 downto 0) := (others => '0');
   signal tx_rdy    : std_logic := '0';
   signal sel_ok    : std_logic;

   -- per unit: sense, block size shift (0 = 512, 2 = 2048)
   type t_sense is record key : std_logic_vector(3 downto 0); asc, ascq : std_logic_vector(7 downto 0); end record;
   type t_sense_arr is array (0 to 3) of t_sense;   -- one per target (the inbox since 2026-12-23; 0 to 2 until 2026-12-24: target 3 indexed past the array)
   signal sense     : t_sense_arr := (others => (x"0", x"00", x"00"));
   -- the medium (M5, 2026-10-25): a present unit with zero sectors has no medium (the CD
   -- drive without a disc: the firmware keeps the CD target present from the start, a mount
   -- only sets the sectors, no restart); a START STOP UNIT with LoEj ejects it until the
   -- sectors change; the first command after a medium arrived gets UNIT ATTENTION, medium
   -- changed, which is what the CD-ROM extension's poll waits for
   signal ejected   : std_logic_vector(3 downto 0) := "0000";
   signal attn      : std_logic_vector(3 downto 0) := "0000";
   signal medium    : std_logic_vector(3 downto 0) := "0000";  -- registered: present, sectors, not ejected
   signal sects_q   : std_logic_vector(127 downto 0) := (others => '0');
   signal attn_clr, eject_set : std_logic := '0';
   signal attn_tgt  : natural range 0 to 3 := 0;
   signal locked    : std_logic_vector(3 downto 0) := "0000";  -- PREVENT ALLOW MEDIUM REMOVAL
   signal lock_set, lock_clr : std_logic := '0';
   type t_shift_arr is array (0 to 3) of natural range 0 to 2;
   signal bs_shift  : t_shift_arr := (0, 2, 0, 0);

   -- the unit of the current command
   signal u_cdrom, u_wprot : std_logic := '0';
   signal u_sects   : unsigned(31 downto 0) := (others => '0');
   signal u_vbase, u_ibase : unsigned(31 downto 0) := (others => '0');   -- the floppy's / the exchange's two pieces in unit 0
   signal u_vcount  : unsigned(31 downto 0) := (others => '0');          -- the virtual blocks in front (128 for the floppy)
   signal u_rmb     : std_logic := '0';                           -- the floppy: a removable disk (INQUIRY RMB), so the
                                                                  -- Mac's driver watches it for a medium like a cartridge drive
   signal u_shift   : natural range 0 to 2 := 0;
   -- cue/bin (2026-12-04): a raw-sector CD image - each 2048-byte block is read as the 4 or 5
   -- ATA sectors that hold it (its first byte = rbase + block * ssize + offset), the words
   -- before and after its 2048 bytes taken from the board but not sent
   signal u_raw     : std_logic_vector(1 downto 0) := "00";
   signal u_rbase   : unsigned(31 downto 0) := (others => '0');
   signal rw_on     : std_logic := '0';                           -- this transfer is raw
   signal rw_step   : natural range 0 to 2 := 0;
   signal blk_lba   : unsigned(31 downto 0) := (others => '0');   -- the block being read
   signal rw_byte   : unsigned(32 downto 0) := (others => '0');   -- its first data byte in the image
   signal rw_skip   : unsigned(8 downto 0) := (others => '0');    -- bytes before it in its first ATA sector
   signal rw_pos    : unsigned(11 downto 0) := (others => '0');   -- bytes taken of the block's ATA sectors
   signal log_stb   : std_logic := '0';                           -- scsi-log
   signal log_be    : std_logic_vector(3 downto 0) := (others => '0');
   signal log_addr  : std_logic_vector(31 downto 0) := (others => '0');
   signal log_data  : std_logic_vector(31 downto 0) := (others => '0');
   signal rw_len    : unsigned(11 downto 0) := (others => '0');   -- the block's data: 2048, or 512 after a MODE SELECT to
                                                                  -- 512-byte blocks (the AppleCD driver's way to an HFS
                                                                  -- partition on a 512-byte boundary: a quarter of a sector)

   -- generated data: a 256-byte buffer
   type t_buf is array (0 to 255) of std_logic_vector(7 downto 0);
   signal buf       : t_buf := (others => (others => '0'));
   signal buf_len   : natural range 0 to 256 := 0;       -- bytes built
   signal xfer_len  : natural range 0 to 256 := 0;       -- bytes to move (min with the allocation)
   signal buf_idx   : natural range 0 to 256 := 0;
   signal buf_rd    : std_logic_vector(7 downto 0);

   -- the builder
   type t_kind is (K_INQ, K_SENSE, K_CAP, K_TOC, K_MODE);
   signal kind      : t_kind := K_INQ;
   type t_bstep is (B_HDR, B_BD, B_PAGE, B_FIX, B_DONE);
   signal bstep     : t_bstep := B_DONE;
   signal b_i       : natural range 0 to 255 := 0;        -- byte within the piece
   signal b_pi      : natural range 0 to 7 := 0;          -- page list index
   signal b_pg    : std_logic_vector(5 downto 0) := (others => '0');
   signal ms_hdr    : natural range 4 to 8 := 4;          -- MODE SENSE header length
   signal ms_bd     : natural range 0 to 8 := 0;          -- block descriptor length
   signal ms_all    : std_logic := '0';                   -- page $3F
   signal ms_page   : std_logic_vector(5 downto 0) := (others => '0');
   signal toc_fmt   : std_logic_vector(3 downto 0) := (others => '0');
   -- READ TOC format 2, the raw TOC (2026-12-16): the CD's lead-out in MSF, BCD, recomputed
   -- whenever the CD's size changes (Apple CD-ROM 5.1.7 sizes its drive from that descriptor)
   signal lo_m, lo_s, lo_f : std_logic_vector(7 downto 0) := (others => '0');
   signal lo_sects_q : std_logic_vector(31 downto 0) := (others => '0');
   signal lo_rem     : unsigned(19 downto 0) := (others => '0');
   signal lo_st      : natural range 0 to 3 := 0;        -- 0 idle, 1 minutes, 2 seconds, 3 frames
   signal inq_lun   : std_logic := '0';                   -- INQUIRY of a LUN that is not there

   -- data transfer
   signal lba       : unsigned(31 downto 0) := (others => '0');   -- ATA sector
   signal remain    : unsigned(32 downto 0) := (others => '0');   -- ATA sectors left
   signal chunk     : unsigned(8 downto 0) := (others => '0');    -- sectors of this ATA command
   signal words     : unsigned(7 downto 0) := (others => '0');    -- words left in the sector
   signal is_write  : std_logic := '0';
   signal tf_step   : natural range 0 to 5 := 0;
   signal word      : std_logic_vector(15 downto 0) := (others => '0');
   signal lpolled   : std_logic := '0';                   -- READ: the board's final status came before the last word

   function f_pad(s : string; n : natural) return string is
      variable r : string(1 to n) := (others => ' ');
   begin
      r(1 to s'length) := s;
      return r;
   end function;
   -- the disk is no longer QEMU's " SEAGATE ST225N": Apple HD SC Setup 7.3.5 accepts
   -- only the 44 drives of its 'drvs' table (INQUIRY vendor + product, each entry with its
   -- compare length), and that entry carries a fixed 38,965 blocks - an 18.6 MB volume on
   -- a 500 MB image (2026-10-24). A name outside the table: "Unable to locate a suitable
   -- drive". CONNER CFA540S is in the table (15 characters compared) with block count 0 =
   -- the size from READ CAPACITY. The Apple vendor page ($30) stays.
   constant C_INQ_DISK : string := "CONNER  " & f_pad("CFA540S", 16) & "1.0 ";
   constant C_INQ_CD   : string := "MATSHITA" & f_pad("CD-ROM CR-8005", 16) & "1.0k";
   constant C_APPLE    : string := f_pad("APPLE COMPUTER, INC", 22);

   function f_chr(s : string; i : natural) return std_logic_vector is    -- byte i (from 0)
   begin
      return std_logic_vector(to_unsigned(character'pos(s(s'low + i)), 8));
   end function;

   function f_sel(u, a, b : std_logic) return std_logic is
   begin
      if u = '0' then return a; else return b; end if;
   end function;

   -- the length of a mode page's parameters (bytes after the 2-byte page header)
   function f_page_len(p : std_logic_vector(5 downto 0)) return natural is
   begin
      case p is
         when "000000" => return 2;        -- vendor specific (QEMU's q800 disk)
         when "000001" => return 10;       -- read/write error recovery
         when "000011" => return 22;       -- format device (disk)
         when "000100" => return 22;       -- rigid disk geometry
         when "001000" => return 18;       -- caching
         when "001110" => return 14;       -- CD audio control
         when "101010" => return 20;       -- CD capabilities
         when "110000" => return 30;       -- Apple vendor
         when others   => return 0;
      end case;
   end function;

   -- page lists for $3F (disk: the vendor page 0 last, as the standard wants)
   type t_plist is array (0 to 5) of std_logic_vector(5 downto 0);
   constant C_PL_DISK : t_plist := ("000001", "000011", "000100", "001000", "110000", "000000");
   constant C_PL_CD   : t_plist := ("000001", "001110", "101010", "110000", "111111", "111111");
   constant C_PL_DISK_N : natural := 6;
   constant C_PL_CD_N   : natural := 4;

   function f_has_page(p : std_logic_vector(5 downto 0); cd : std_logic) return boolean is
   begin
      if cd = '1' then
         return p = "000001" or p = "001110" or p = "101010" or p = "110000";
      else
         return p = "000000" or p = "000001" or p = "000011" or p = "000100" or p = "001000" or p = "110000";
      end if;
   end function;

   -- byte i (0 = page code) of mode page p
   function f_page_byte(p : std_logic_vector(5 downto 0); i : natural; sects : unsigned(31 downto 0);
                        shift : natural) return std_logic_vector is
      variable cyl : unsigned(23 downto 0);
   begin
      if i = 0 then return "00" & p; end if;
      if i = 1 then return std_logic_vector(to_unsigned(f_page_len(p), 8)); end if;
      case p is
         when "000001" =>
            if i = 2 then return x"80"; end if;                            -- AWRE
         when "000011" =>
            -- format device: 16 tracks per zone, 32 sectors per track of 512 bytes,
            -- interleave 1, hard sectored. HD SC Setup 7.3.5 reads bytes 10..11 (sectors
            -- per track) of this page for every drive of its table with flag bit 7 (every
            -- drive newer than the ST225N) and gives up on the drive if the page fails.
            case i is
               when 3  => return x"10";                                    -- tracks per zone
               when 11 => return x"20";                                    -- sectors per track
               when 12 => return x"02";                                    -- 512 bytes per sector
               when 15 => return x"01";                                    -- interleave 1
               when 20 => return x"40";                                    -- HSEC
               when others => null;
            end case;
         when "000100" =>
            -- 16 heads x 32 sectors = 512 blocks per cylinder
            cyl := resize(shift_right(sects, 9), 24);
            case i is
               when 2  => return std_logic_vector(cyl(23 downto 16));
               when 3  => return std_logic_vector(cyl(15 downto 8));
               when 4  => return std_logic_vector(cyl(7 downto 0));
               when 5  => return x"10";                                    -- heads
               when 20 => return x"15";                                    -- 5400 rpm
               when 21 => return x"18";
               when others => null;
            end case;
         when "101010" =>
            case i is
               when 2  => return x"3B";
               when 4  => return x"7F";
               when 5  => return x"FF";
               when 6  => return x"2D";
               when 8  => return x"22";
               when 9  => return x"60";
               when 11 => return x"02";
               when 12 => return x"08";
               when 14 => return x"0B";
               when 18 => return x"0B";
               when 20 => return x"0B";
               when others => null;
            end case;
         when "110000" =>
            if i >= 10 then return f_chr(C_APPLE, i - 10); end if;
         when others => null;
      end case;
      return x"00";
   end function;

begin

   bsy_o      <= bsy;
   phase_o    <= phase;
   tx_rdy_o   <= tx_rdy;
   rx_valid_o <= rx_valid;
   rx_data_o  <= rx_data;
   p_medium : process (clk_i)
      variable v_sects : std_logic_vector(127 downto 0);
      variable v_med   : std_logic_vector(3 downto 0);
   begin
      if rising_edge(clk_i) then
         v_sects := u3_sects_i & u2_sects_i & u1_sects_i & u0_sects_i;
         for u in 0 to 3 loop
            if v_sects(32 * u + 31 downto 32 * u) /= sects_q(32 * u + 31 downto 32 * u) then
               ejected(u) <= '0';                                   -- a mount (or an unmount) ends an eject
            end if;
         end loop;
         sects_q <= v_sects;
         v_med(0) := u0_present_i and not ejected(0) when unsigned(u0_sects_i) /= 0 else '0';
         v_med(1) := u1_present_i and not ejected(1) when unsigned(u1_sects_i) /= 0 else '0';
         v_med(2) := u2_present_i and not ejected(2) when unsigned(u2_sects_i) /= 0 else '0';
         v_med(3) := u3_present_i and not ejected(3) when unsigned(u3_sects_i) /= 0 else '0';
         for u in 0 to 3 loop
            if v_med(u) = '1' and medium(u) = '0' then attn(u) <= '1'; end if;   -- a medium arrived
         end loop;
         medium <= v_med;
         if attn_clr = '1' then attn(attn_tgt) <= '0'; end if;
         if eject_set = '1' then
            ejected(attn_tgt) <= '1';
            locked(attn_tgt)  <= '0';   -- the tray opens
         end if;
         if lock_set = '1' then locked(attn_tgt) <= '1'; end if;
         if lock_clr = '1' then locked(attn_tgt) <= '0'; end if;
         if rst_i = '1' then
            ejected <= "0000"; attn <= "0000"; locked <= "0000";
         end if;
      end if;
   end process p_medium;

   -- 5..0 as before (the disk and the CD: locked, medium, ejected), then the floppy's and the
   -- exchange's (2026-12-24): 7..6 ejected(3..2), 9..8 medium(3..2), 11..10 locked(3..2)
   state_o <= locked(3 downto 2) & medium(3 downto 2) & ejected(3 downto 2) &
              ejected(1 downto 0) & medium(1 downto 0) & locked(1 downto 0);

   -- the CD's lead-out as the raw TOC gives it: minutes, seconds and frames in BCD of the
   -- frame count (2048-byte blocks + the 150 of the 2-second lead-in), counted down over a
   -- few hundred clocks after the size changed - a TOC comes seconds after a mount
   p_leadout : process (clk_i)
      function inc_bcd(x : std_logic_vector(7 downto 0)) return std_logic_vector is
      begin
         if x(3 downto 0) = x"9" then
            return std_logic_vector(unsigned(x) + 7);
         else
            return std_logic_vector(unsigned(x) + 1);
         end if;
      end function;
      variable v_fr : unsigned(31 downto 0);
   begin
      if rising_edge(clk_i) then
         case lo_st is
            when 0 =>
               if u1_sects_i /= lo_sects_q then
                  lo_sects_q <= u1_sects_i;
                  v_fr := shift_right(unsigned(u1_sects_i), 2) + 150;
                  if v_fr > 449999 then v_fr := to_unsigned(449999, 32); end if;   -- 99:59:74
                  lo_rem <= v_fr(19 downto 0);
                  lo_m   <= x"00"; lo_s <= x"00"; lo_f <= x"00";
                  lo_st  <= 1;
               end if;
            when 1 => if lo_rem >= 4500 then lo_rem <= lo_rem - 4500; lo_m <= inc_bcd(lo_m); else lo_st <= 2; end if;
            when 2 => if lo_rem >= 75   then lo_rem <= lo_rem - 75;   lo_s <= inc_bcd(lo_s); else lo_st <= 3; end if;
            when 3 => if lo_rem /= 0    then lo_rem <= lo_rem - 1;    lo_f <= inc_bcd(lo_f); else lo_st <= 0; end if;
         end case;
      end if;
   end process p_leadout;

   sel_ok     <= '1' when (unsigned(sel_id_i) = G_ID_DISK and u0_present_i = '1') or
                          (unsigned(sel_id_i) = G_ID_CD   and u1_present_i = '1') or
                          (unsigned(sel_id_i) = G_ID_FLP  and u2_present_i = '1') or
                          (unsigned(sel_id_i) = G_ID_EXC  and u3_present_i = '1') else '0';
   sel_ok_o   <= sel_ok;
   log_o      <= log_stb & '0' & log_be & log_addr & log_data;   -- scsi-log

   ata_sel_o   <= ata_sel;
   ata_rw_o    <= ata_rw;
   ata_addr_o  <= std_logic_vector(to_unsigned(16#1000# + ata_reg * 16#200#, 19)(18 downto 1));
   ata_uds_n_o <= '0';
   ata_lds_n_o <= '0';
   ata_data_o  <= ata_wdata;
   activity_o  <= '1' when state = S_RD_WORD or state = S_RD_B0 or state = S_RD_B1 or state = S_WR_B0 or
                           state = S_WR_B1 or state = S_WR_WORD or state = S_ATA_POLL or state = S_ATA_TF else '0';

   buf_rd <= buf(buf_idx) when buf_idx < 256 else x"00";

   p_main : process (clk_i)
      variable v_byte  : std_logic_vector(7 downto 0);
      variable v_u     : natural range 0 to 3;
      variable v_n     : unsigned(32 downto 0);
      variable v_lba   : unsigned(31 downto 0);
      variable v_sec   : unsigned(31 downto 0);                     -- cue/bin: the raw sector of the block
      variable v_alloc : natural range 0 to 65535;
      variable v_plist : t_plist;
      variable v_pn    : natural range 0 to 6;
      variable v_len   : natural range 0 to 256;
      variable v_blen  : unsigned(23 downto 0);

      -- start an ATA register access; the result lands in ata_rdata, then ret_state
      procedure ata(reg : natural; rw : std_logic; d : std_logic_vector(15 downto 0); nxt : t_state) is
      begin
         ata_reg   <= reg;
         ata_rw    <= rw;
         ata_wdata <= d;
         ata_sel   <= '1';
         ata_st    <= A_GO;
         ret_state <= nxt;
      end procedure;

      procedure set_sense(k : std_logic_vector(3 downto 0); a, q : std_logic_vector(7 downto 0)) is
      begin
         sense(v_u) <= (k, a, q);
         status     <= x"02";              -- CHECK CONDITION
      end procedure;

      procedure to_status is
      begin
         phase <= PH_ST;
         state <= S_STATUS;
      end procedure;

      -- generated data: build, then DATA IN of min(alloc, built)
      procedure gen(k : t_kind; alloc : natural) is
      begin
         kind    <= k;
         if alloc > 256 then xfer_len <= 256; else xfer_len <= alloc; end if;
         b_i     <= 0;
         b_pi    <= 0;
         buf_len <= 0;
         bstep   <= B_HDR;
         state   <= S_BUILD;
      end procedure;
   begin
      if rising_edge(clk_i) then
         v_u := tgt;
         attn_clr  <= '0';
         eject_set <= '0';
         lock_set  <= '0';
         log_stb   <= '0';
         lock_clr  <= '0';

         ------------------------------------------------------------------
         -- the ATA access sub-machine
         ------------------------------------------------------------------
         case ata_st is
            when A_IDLE => null;
            when A_GO =>
               tmo <= tmo + 1;
               if ata_ready_i = '1' then
                  ata_rdata <= ata_data_i;
                  ata_sel   <= '0';
                  ata_st    <= A_GAP;
               elsif tmo(G_TMO_LOG2) = '1' then       -- no answer at all (cannot happen)
                  ata_sel   <= '0';
                  ata_rdata <= x"FFFF";
                  ata_st    <= A_GAP;
               end if;
            when A_GAP =>
               ata_st <= A_IDLE;
               state  <= ret_state;
         end case;

         ------------------------------------------------------------------
         -- the target
         ------------------------------------------------------------------
         if ata_st = A_IDLE then
            case state is

               when S_FREE =>
                  bsy      <= '0';
                  tx_rdy   <= '0';
                  rx_valid <= '0';
                  if sel_stb_i = '1' and sel_ok = '1' then
                     if unsigned(sel_id_i) = G_ID_DISK then unit <= '0'; tgt <= 0;
                     elsif unsigned(sel_id_i) = G_ID_CD then unit <= '1'; tgt <= 1;
                     elsif unsigned(sel_id_i) = G_ID_FLP then unit <= '0'; tgt <= 2;   -- the floppy: unit 0 from block 0
                     else unit <= '0'; tgt <= 3; end if;                 -- the exchange: unit 0 too
                     lun   <= (others => '0');
                     bsy   <= '1';
                     cdb_n <= 0;
                     if sel_atn_i = '1' then
                        phase  <= PH_MO;
                        tx_rdy <= '1';
                        state  <= S_MSGOUT;
                     else
                        phase  <= PH_CD;
                        tx_rdy <= '1';
                        state  <= S_CMD;
                     end if;
                  end if;

               when S_MSGOUT =>
                  if tx_stb_i = '1' then
                     if tx_data_i(7) = '1' then                        -- IDENTIFY
                        lun <= unsigned(tx_data_i(2 downto 0));
                     end if;
                     phase <= PH_CD;
                     state <= S_CMD;
                  end if;

               when S_CMD =>
                  if tx_stb_i = '1' then
                     cdb(cdb_n) <= tx_data_i;
                     if cdb_n = 0 then
                        case tx_data_i(7 downto 5) is
                           when "000"  => cdb_len <= 6;
                           when "001" | "010" => cdb_len <= 10;
                           when "101"  => cdb_len <= 12;
                           when others => cdb_len <= 6;
                        end case;
                     end if;
                     if cdb_n + 1 = cdb_len then
                        tx_rdy <= '0';
                        state  <= S_DECODE;
                     end if;
                     cdb_n <= cdb_n + 1;
                  end if;

               when S_DECODE =>
                  -- scsi-log: the command for the trace ring
                  log_stb <= '1';
                  log_be  <= std_logic_vector(to_unsigned(tgt, 2)) & std_logic_vector(to_unsigned(bs_shift(v_u), 2));
                  -- (the record's top byte: $C, the target, its block size shift - the dump prints
                  -- no byte-enable bits for a DMA entry, so they ride in the address; the transfer
                  -- length x 4, because the trace stores a DMA record's address without its two low
                  -- bits (the half marker lives there): a READ(10) of one block read as "n=0" and
                  -- REQUEST SENSE's 18 as 16 on 2026-12-04, the model was fine)
                  if cdb(0)(7 downto 5) = "000" then
                     log_addr <= x"C" & std_logic_vector(to_unsigned(tgt, 2)) & std_logic_vector(to_unsigned(bs_shift(v_u), 2)) & cdb(0) & "000000" & cdb(4) & "00";
                     log_data <= "00000000000" & cdb(1)(4 downto 0) & cdb(2) & cdb(3);
                  else
                     log_addr <= x"C" & std_logic_vector(to_unsigned(tgt, 2)) & std_logic_vector(to_unsigned(bs_shift(v_u), 2)) & cdb(0) & cdb(7)(5 downto 0) & cdb(8) & "00";
                     log_data <= cdb(2) & cdb(3) & cdb(4) & cdb(5);
                  end if;
                  -- the unit's parameters
                  if tgt = 0 then
                     u_cdrom <= u0_cdrom_i; u_wprot <= u0_wprot_i or u0_cdrom_i; u_sects <= unsigned(u0_sects_i);
                  elsif tgt = 1 then
                     u_cdrom <= u1_cdrom_i; u_wprot <= u1_wprot_i or u1_cdrom_i; u_sects <= unsigned(u1_sects_i);
                     u_raw <= u1_raw_i; u_rbase <= unsigned(u1_rbase_i);
                  elsif tgt = 2 then
                     u_cdrom <= '0'; u_wprot <= u2_wprot_i; u_sects <= unsigned(u2_sects_i);
                  else
                     u_cdrom <= '0'; u_wprot <= '1'; u_sects <= unsigned(u3_sects_i);
                  end if;
                  if tgt >= 2 then u_rmb <= '1'; else u_rmb <= '0'; end if;
                  if tgt = 3 then
                     u_vbase  <= unsigned(u3_vbase_i);
                     u_ibase  <= unsigned(u3_ibase_i);
                     u_vcount <= resize(unsigned(u3_vcount_i), 32);
                  else
                     u_vbase  <= unsigned(u2_vbase_i);
                     u_ibase  <= unsigned(u2_ibase_i);
                     u_vcount <= to_unsigned(128, 32);
                  end if;
                  u_shift <= bs_shift(v_u);
                  status  <= x"00";                                      -- GOOD unless told otherwise
                  inq_lun <= '0';
                  if cdb(1)(7 downto 5) /= "000" then                    -- the LUN in the CDB (SCSI-1)
                     lun <= unsigned(cdb(1)(7 downto 5));
                  end if;
                  if cdb(0) /= x"03" then
                     sense(v_u) <= (SK_NONE, x"00", x"00");              -- a new command clears the sense
                  end if;
                  -- the next state is set below; the data phases need the unit's values, which
                  -- are registered this clock, so S_XFER_SETUP / S_BUILD read them next clock
                  if lun /= 0 or cdb(1)(7 downto 5) /= "000" then
                     if cdb(0) = x"12" then
                        inq_lun <= '1';
                        gen(K_INQ, to_integer(unsigned(cdb(4))));
                     else
                        set_sense(SK_ILLEGAL, x"25", x"00");             -- LOGICAL UNIT NOT SUPPORTED
                        to_status;
                     end if;
                  elsif attn(v_u) = '1' and cdb(0) /= x"03" and cdb(0) /= x"12" then
                     set_sense(SK_UNITATTN, x"28", x"00");                -- NOT READY TO READY CHANGE, MEDIUM MAY HAVE CHANGED
                     attn_clr  <= '1';
                     attn_tgt <= tgt;
                     to_status;
                  elsif medium(v_u) = '0' and (cdb(0) = x"00" or cdb(0) = x"08" or cdb(0) = x"0A" or cdb(0) = x"0B" or
                                               cdb(0) = x"25" or cdb(0) = x"28" or cdb(0) = x"2A" or cdb(0) = x"2B" or
                                               cdb(0) = x"43" or cdb(0) = x"A8" or cdb(0) = x"AA") then
                     set_sense(SK_NOTREADY, x"3A", x"00");                -- MEDIUM NOT PRESENT
                     to_status;
                  else
                     case cdb(0) is
                        when x"1B" =>                                    -- START STOP UNIT: LoEj + Stop = eject
                           if cdb(4)(1) = '1' and cdb(4)(0) = '0' then
                              eject_set <= '1';
                              attn_tgt <= tgt;
                           end if;
                           to_status;
                        when x"1E" =>                                    -- PREVENT ALLOW MEDIUM REMOVAL: the tray lock
                           if cdb(4)(0) = '1' then lock_set <= '1'; else lock_clr <= '1'; end if;
                           attn_tgt <= tgt;
                           to_status;
                        when x"00" | x"01" | x"04" | x"0B" | x"16" | x"17" | x"1D" | x"2B" | x"2F" | x"35" =>
                           to_status;                                    -- GOOD, nothing to do
                        when x"03" =>                                    -- REQUEST SENSE
                           v_alloc := to_integer(unsigned(cdb(4)));
                           if v_alloc = 0 then v_alloc := 4; end if;
                           gen(K_SENSE, v_alloc);
                        when x"12" =>                                    -- INQUIRY
                           if cdb(1)(0) = '1' or cdb(2) /= x"00" then
                              set_sense(SK_ILLEGAL, x"24", x"00");       -- INVALID FIELD IN CDB (no EVPD pages)
                              to_status;
                           else
                              gen(K_INQ, to_integer(unsigned(cdb(4))));
                           end if;
                        when x"25" =>                                    -- READ CAPACITY
                           gen(K_CAP, 8);
                        when x"1A" | x"5A" =>                            -- MODE SENSE 6 / 10
                           if cdb(0) = x"1A" then
                              ms_hdr  <= 4;
                              v_alloc := to_integer(unsigned(cdb(4)));
                           else
                              ms_hdr  <= 8;
                              v_alloc := to_integer(unsigned(cdb(7)) & unsigned(cdb(8)));
                           end if;
                           -- the Apple vendor page never has a block descriptor (QEMU's rule for
                           -- it, scsi-disk.c): HD SC Setup compares "APPLE COMPUTER, INC" at
                           -- byte 14 of the reply = right behind the 4-byte header, and takes
                           -- the drive for a foreign one when a descriptor sits there (2026-10-24)
                           if cdb(1)(3) = '1' or cdb(2)(5 downto 0) = "110000" then ms_bd <= 0; else ms_bd <= 8; end if;
                           ms_page <= cdb(2)(5 downto 0);
                           if cdb(2)(5 downto 0) = "111111" then
                              ms_all <= '1';
                              gen(K_MODE, v_alloc);
                           elsif f_has_page(cdb(2)(5 downto 0), f_sel(unit, u0_cdrom_i, u1_cdrom_i)) then
                              ms_all <= '0';
                              gen(K_MODE, v_alloc);
                           else
                              set_sense(SK_ILLEGAL, x"24", x"00");
                              to_status;
                           end if;
                        when x"15" | x"55" =>                            -- MODE SELECT 6 / 10
                           if cdb(0) = x"15" then
                              ms_hdr  <= 4;
                              v_alloc := to_integer(unsigned(cdb(4)));
                           else
                              ms_hdr  <= 8;
                              v_alloc := to_integer(unsigned(cdb(7)) & unsigned(cdb(8)));
                           end if;
                           if v_alloc = 0 then
                              to_status;
                           else
                              if v_alloc > 256 then xfer_len <= 256; else xfer_len <= v_alloc; end if;
                              buf_idx <= 0;
                              phase   <= PH_DO;
                              tx_rdy  <= '1';
                              state   <= S_DOUT;
                           end if;
                        when x"08" | x"0A" | x"28" | x"2A" | x"A8" | x"AA" =>   -- READ / WRITE 6 / 10 / 12
                           is_write <= cdb(0)(1);
                           if cdb(0)(7 downto 5) = "000" then
                              v_lba := resize(unsigned(cdb(1)(4 downto 0)) & unsigned(cdb(2)) & unsigned(cdb(3)), 32);
                              v_n   := resize(unsigned(cdb(4)), 33);
                              if v_n = 0 then v_n := to_unsigned(256, 33); end if;
                           else
                              v_lba := unsigned(cdb(2)) & unsigned(cdb(3)) & unsigned(cdb(4)) & unsigned(cdb(5));
                              if cdb(0)(7 downto 5) = "101" then
                                 v_n := resize(unsigned(cdb(6)) & unsigned(cdb(7)) & unsigned(cdb(8)) & unsigned(cdb(9)), 33);
                              else
                                 v_n := resize(unsigned(cdb(7)) & unsigned(cdb(8)), 33);
                              end if;
                           end if;
                           lba    <= v_lba;
                           remain <= v_n;
                           state  <= S_XFER_SETUP;
                        when x"43" =>                                    -- READ TOC (CD)
                           if f_sel(unit, u0_cdrom_i, u1_cdrom_i) = '0' then
                              set_sense(SK_ILLEGAL, x"20", x"00");
                              to_status;
                           else
                              if cdb(2)(3 downto 0) /= "0000" then
                                 toc_fmt <= cdb(2)(3 downto 0);
                              else
                                 toc_fmt <= "00" & cdb(9)(7 downto 6);
                              end if;
                              gen(K_TOC, to_integer(unsigned(cdb(7)) & unsigned(cdb(8))));
                           end if;
                        when others =>
                           set_sense(SK_ILLEGAL, x"20", x"00");          -- INVALID COMMAND OPERATION CODE
                           to_status;
                     end case;
                  end if;

               ------------------------------------------------------------
               -- generated data
               ------------------------------------------------------------
               when S_BUILD =>
                  case kind is
                     when K_INQ =>
                        if inq_lun = '1' and b_i = 0 then v_byte := x"7F";
                        elsif b_i = 0 then if u_cdrom = '1' then v_byte := x"05"; else v_byte := x"00"; end if;
                        elsif b_i = 1 then v_byte := (u_cdrom or u_rmb) & "0000000";   -- RMB: the CD and the floppy (a removable disk, 2026-11-07)
                        elsif b_i = 2 then v_byte := x"02";
                        elsif b_i = 3 then v_byte := x"02";
                        elsif b_i = 4 then v_byte := x"1F";
                        elsif b_i = 7 then v_byte := x"10";
                        elsif b_i >= 8 and b_i < 36 then
                           if u_cdrom = '1' then v_byte := f_chr(C_INQ_CD, b_i - 8); else v_byte := f_chr(C_INQ_DISK, b_i - 8); end if;
                        else v_byte := x"00"; end if;
                        buf(b_i) <= v_byte;
                        if b_i = 35 then buf_len <= 36; bstep <= B_DONE; else b_i <= b_i + 1; end if;
                     when K_SENSE =>
                        case b_i is
                           when 0  => v_byte := x"70";
                           when 2  => v_byte := x"0" & sense(v_u).key;
                           when 7  => v_byte := x"0A";
                           when 12 => v_byte := sense(v_u).asc;
                           when 13 => v_byte := sense(v_u).ascq;
                           when others => v_byte := x"00";
                        end case;
                        buf(b_i) <= v_byte;
                        if b_i = 17 then
                           buf_len <= 18;
                           bstep   <= B_DONE;
                           sense(v_u) <= (SK_NONE, x"00", x"00");
                        else
                           b_i <= b_i + 1;
                        end if;
                     when K_CAP =>
                        v_n := resize(shift_right(u_sects, u_shift), 33) - 1;
                        case b_i is
                           when 0 => v_byte := std_logic_vector(v_n(31 downto 24));
                           when 1 => v_byte := std_logic_vector(v_n(23 downto 16));
                           when 2 => v_byte := std_logic_vector(v_n(15 downto 8));
                           when 3 => v_byte := std_logic_vector(v_n(7 downto 0));
                           when 6 => if u_shift = 2 then v_byte := x"08"; else v_byte := x"02"; end if;
                           when others => v_byte := x"00";
                        end case;
                        buf(b_i) <= v_byte;
                        if b_i = 7 then buf_len <= 8; bstep <= B_DONE; else b_i <= b_i + 1; end if;
                     when K_TOC =>
                        v_n := resize(shift_right(u_sects, u_shift), 33);   -- the lead-out
                        if toc_fmt = "0001" then
                           -- session info: one session, its first track
                           case b_i is
                              when 1 => v_byte := x"0A";
                              when 2 | 3 | 6 => v_byte := x"01";
                              when 5 => v_byte := x"14";
                              when others => v_byte := x"00";
                           end case;
                           buf(b_i) <= v_byte;
                           if b_i = 11 then buf_len <= 12; bstep <= B_DONE; else b_i <= b_i + 1; end if;
                        elsif toc_fmt = "0010" then
                           -- the raw TOC (format 2, 2026-12-16): a 4-byte header and four 11-byte descriptors
                           -- (session, ADR/control, 0, POINT, min, sec, frame, 0, PMIN, PSEC, PFRAME) in MSF,
                           -- BCD as the Apple/Sony drives give it: A0 (first track 1, disc type 0), A1 (last
                           -- track 1), A2 (the lead-out) and track 1 at 00:02:00. Apple CD-ROM 5.1.7 asks for
                           -- the session info (format 1), then this for each session (48 bytes) and sizes its
                           -- drive from the A2 descriptor at byte 26 (lead-out minus the track's start, x 4):
                           -- the 20-byte plain answer left bytes 20..47 to its stack, the drive got 970 blocks
                           -- and the Finder's copy of a file beyond them a "disk error" (The 7th Guest).
                           case b_i is
                              when 1  => v_byte := x"2E";
                              when 2 | 3 | 4 | 15 | 26 | 37 => v_byte := x"01";
                              when 5 | 16 | 27 | 38 => v_byte := x"14";
                              when 7  => v_byte := x"A0";
                              when 18 => v_byte := x"A1";
                              when 29 => v_byte := x"A2";
                              when 40 => v_byte := x"01";
                              when 12 | 23 => v_byte := x"01";      -- A0: the first track, A1: the last track
                              when 34 => v_byte := lo_m;
                              when 35 => v_byte := lo_s;
                              when 36 => v_byte := lo_f;
                              when 46 => v_byte := x"02";           -- track 1 at 00:02:00
                              when others => v_byte := x"00";
                           end case;
                           buf(b_i) <= v_byte;
                           if b_i = 47 then buf_len <= 48; bstep <= B_DONE; else b_i <= b_i + 1; end if;
                        else
                           -- one data track (1) and the lead-out (AA)
                           case b_i is
                              when 1  => v_byte := x"12";
                              when 2 | 3 | 6 => v_byte := x"01";
                              when 5 | 13 => v_byte := x"14";
                              when 14 => v_byte := x"AA";
                              when 16 => v_byte := std_logic_vector(v_n(31 downto 24));
                              when 17 => v_byte := std_logic_vector(v_n(23 downto 16));
                              when 18 => v_byte := std_logic_vector(v_n(15 downto 8));
                              when 19 => v_byte := std_logic_vector(v_n(7 downto 0));
                              when others => v_byte := x"00";
                           end case;
                           buf(b_i) <= v_byte;
                           if b_i = 19 then buf_len <= 20; bstep <= B_DONE; else b_i <= b_i + 1; end if;
                        end if;
                     when K_MODE =>
                        if u_cdrom = '1' then v_plist := C_PL_CD; v_pn := C_PL_CD_N;
                        else v_plist := C_PL_DISK; v_pn := C_PL_DISK_N; end if;
                        case bstep is
                           when B_HDR =>
                              -- the length fields are patched in B_FIX; the device-specific byte
                              -- (6: byte 2, 10: byte 3) carries write protection
                              v_byte := x"00";
                              if (ms_hdr = 4 and b_i = 2) or (ms_hdr = 8 and b_i = 3) then
                                 if u_wprot = '1' and u_cdrom = '0' then v_byte := x"80"; end if;
                              end if;
                              if (ms_hdr = 4 and b_i = 3) or (ms_hdr = 8 and b_i = 7) then
                                 v_byte := std_logic_vector(to_unsigned(ms_bd, 8));
                              end if;
                              buf(buf_len) <= v_byte;
                              buf_len <= buf_len + 1;
                              if b_i + 1 = ms_hdr then
                                 b_i <= 0;
                                 if ms_bd = 8 then bstep <= B_BD; else bstep <= B_PAGE; end if;
                              else
                                 b_i <= b_i + 1;
                              end if;
                           when B_BD =>
                              v_n := resize(shift_right(u_sects, u_shift), 33);
                              if v_n > 16#FFFFFF# then v_n := (others => '0'); end if;
                              case b_i is
                                 when 1 => v_byte := std_logic_vector(v_n(23 downto 16));
                                 when 2 => v_byte := std_logic_vector(v_n(15 downto 8));
                                 when 3 => v_byte := std_logic_vector(v_n(7 downto 0));
                                 when 6 => if u_shift = 2 then v_byte := x"08"; else v_byte := x"02"; end if;
                                 when others => v_byte := x"00";
                              end case;
                              buf(buf_len) <= v_byte;
                              buf_len <= buf_len + 1;
                              if b_i = 7 then b_i <= 0; bstep <= B_PAGE; else b_i <= b_i + 1; end if;
                           when B_PAGE =>
                              if ms_all = '1' then b_pg <= v_plist(b_pi); else b_pg <= ms_page; end if;
                              if b_i = 0 then
                                 -- (b_pg is set this clock: the first byte is the code itself)
                                 if ms_all = '1' then v_byte := "00" & v_plist(b_pi); else v_byte := "00" & ms_page; end if;
                              else
                                 v_byte := f_page_byte(b_pg, b_i, u_sects, u_shift);
                              end if;
                              if buf_len < 256 then
                                 buf(buf_len) <= v_byte;
                                 buf_len <= buf_len + 1;
                              end if;
                              if b_i + 1 = f_page_len(b_pg) + 2 then
                                 b_i <= 0;
                                 if ms_all = '1' and b_pi + 1 < v_pn then
                                    b_pi <= b_pi + 1;
                                 else
                                    bstep <= B_FIX;
                                 end if;
                              else
                                 b_i <= b_i + 1;
                              end if;
                           when B_FIX =>
                              if ms_hdr = 4 then
                                 buf(0) <= std_logic_vector(to_unsigned(buf_len - 1, 8));
                              else
                                 buf(0) <= std_logic_vector(to_unsigned(buf_len - 2, 16)(15 downto 8));
                                 buf(1) <= std_logic_vector(to_unsigned(buf_len - 2, 16)(7 downto 0));
                              end if;
                              bstep <= B_DONE;
                           when others => null;
                        end case;
                  end case;
                  if bstep = B_DONE then
                     if xfer_len > buf_len then xfer_len <= buf_len; end if;
                     if xfer_len = 0 or buf_len = 0 then
                        to_status;
                     else
                        buf_idx  <= 0;
                        phase    <= PH_DI;
                        state    <= S_DIN;
                     end if;
                  end if;

               when S_DIN =>
                  -- the buffer, byte by byte
                  if rx_valid = '0' then
                     rx_data  <= buf_rd;
                     rx_valid <= '1';
                  elsif rx_ack_i = '1' then
                     rx_valid <= '0';
                     if buf_idx + 1 >= xfer_len then
                        to_status;
                     else
                        buf_idx <= buf_idx + 1;
                     end if;
                  end if;

               when S_DOUT =>
                  -- MODE SELECT parameters into the buffer
                  if tx_stb_i = '1' then
                     buf(buf_idx) <= tx_data_i;
                     if buf_idx + 1 >= xfer_len then
                        tx_rdy <= '0';
                        state  <= S_MSEL;
                     else
                        buf_idx <= buf_idx + 1;
                     end if;
                  end if;

               when S_MSEL =>
                  -- a block descriptor of 8 bytes: its block length sets the unit's block size
                  if ms_hdr = 4 then v_len := to_integer(unsigned(buf(3)));
                  else v_len := to_integer(unsigned(buf(6)) & unsigned(buf(7))); end if;
                  if v_len = 8 and xfer_len >= ms_hdr + 8 then
                     v_blen := unsigned(buf(ms_hdr + 5)) & unsigned(buf(ms_hdr + 6)) & unsigned(buf(ms_hdr + 7));
                     if v_blen = 512 then
                        bs_shift(v_u) <= 0;
                     elsif v_blen = 2048 then
                        bs_shift(v_u) <= 2;
                     end if;
                  end if;
                  to_status;

               ------------------------------------------------------------
               -- READ / WRITE through the IDE board
               ------------------------------------------------------------
               when S_XFER_SETUP =>
                  -- blocks -> ATA sectors; range check
                  v_n   := shift_left(remain, u_shift);
                  v_lba := shift_left(lba, u_shift);
                  if is_write = '1' and u_wprot = '1' and tgt /= 3 then
                     set_sense(SK_PROTECT, x"27", x"00");                 -- WRITE PROTECTED
                     to_status;
                  elsif resize(v_lba, 33) + v_n > resize(u_sects, 33) then
                     set_sense(SK_ILLEGAL, x"21", x"00");                 -- LBA OUT OF RANGE
                     to_status;
                  elsif v_n = 0 then
                     to_status;
                  elsif is_write = '1' and tgt = 3 then
                     -- the inbox (2026-12-24): the Mac is told the disk is write-protected (MODE
                     -- SENSE), but A/UX's kernel retries a REFUSED write of the volume's MDB area
                     -- forever at boot (WRITE(6) 16 blocks at 128 -> DATA PROTECT -> REQUEST SENSE
                     -- -> again, the boot never finishes): the target TAKES the data and drops it -
                     -- DATA OUT of every byte, then GOOD; nothing reaches the card (the volume is
                     -- read-only, README)
                     remain <= v_n;
                     words  <= (others => '0');
                     phase  <= PH_DO;
                     tx_rdy <= '1';
                     state  <= S_SINK_B0;
                  elsif tgt = 1 and u_raw /= "00" then
                     -- cue/bin: block by block (lba, remain stay in the unit's blocks: 2048, or 512
                     -- after a MODE SELECT - then a block is a quarter of a raw sector's data)
                     if u_shift = 2 then rw_len <= to_unsigned(2048, 12); else rw_len <= to_unsigned(512, 12); end if;
                     rw_on   <= '1';
                     blk_lba <= lba;
                     rw_step <= 0;
                     state   <= S_RAW_CALC;
                  else
                     rw_on <= '0';
                     if tgt < 2 then lba <= v_lba;                       -- the floppy / the exchange: two pieces in unit 0 (a transfer
                     elsif v_lba < u_vcount then lba <= v_lba + u_vbase; -- never spans the two: the Mac reads the map, the driver
                     else lba <= v_lba - u_vcount + u_ibase; end if;     -- and the metadata block by block; the files start at vcount)
                     remain  <= v_n;
                     if v_n > 256 then chunk <= to_unsigned(256, 9); else chunk <= v_n(8 downto 0); end if;
                     tf_step <= 0;
                     lpolled <= '0';
                     state   <= S_ATA_TF;
                  end if;

               when S_ATA_TF =>
                  -- the task file: device/head (LBA mode, the unit, LBA 27..24), LBA 23..0,
                  -- the sector count (0 = 256), then the command
                  case tf_step is
                     when 0 => ata(ATA_DEVH, '0', "111" & unit & std_logic_vector(lba(27 downto 24)) & x"00", S_ATA_TF);
                     when 1 => ata(ATA_LBA2, '0', std_logic_vector(lba(23 downto 16)) & x"00", S_ATA_TF);
                     when 2 => ata(ATA_LBA1, '0', std_logic_vector(lba(15 downto 8)) & x"00", S_ATA_TF);
                     when 3 => ata(ATA_LBA0, '0', std_logic_vector(lba(7 downto 0)) & x"00", S_ATA_TF);
                     when 4 => ata(ATA_SCNT, '0', std_logic_vector(chunk(7 downto 0)) & x"00", S_ATA_TF);
                     when 5 =>
                        if is_write = '1' then
                           ata(ATA_CMD, '0', x"3000", S_ATA_POLL);          -- WRITE SECTORS
                        else
                           ata(ATA_CMD, '0', x"2000", S_ATA_POLL);          -- READ SECTORS
                        end if;
                  end case;
                  if tf_step = 5 then tmo <= (others => '0'); end if;
                  if tf_step < 5 then tf_step <= tf_step + 1; end if;
                  -- (the phase stays COMMAND until the board has the first sector or takes
                  -- data: an error goes straight to STATUS, as a real drive does)

               when S_ATA_POLL =>
                  -- the status: BSY -> again; ERR -> fail; DRQ -> a sector; else the command is done
                  if ata_rdata(15) = '1' and ata_reg = ATA_CMD and ata_rw = '1' then
                     if tmo(G_TMO_LOG2) = '1' then
                        set_sense(SK_HARDWARE, x"44", x"00");              -- INTERNAL TARGET FAILURE
                        to_status;
                     else
                        ata(ATA_CMD, '1', x"0000", S_ATA_POLL);
                        tmo <= tmo + 1;
                     end if;
                  elsif ata_reg /= ATA_CMD or ata_rw = '0' then
                     ata(ATA_CMD, '1', x"0000", S_ATA_POLL);               -- the first status read
                  elsif ata_rdata(8) = '1' then
                     if is_write = '1' then
                        set_sense(SK_MEDIUM, x"03", x"00");                -- PERIPHERAL DEVICE WRITE FAULT
                     else
                        set_sense(SK_MEDIUM, x"11", x"00");                -- UNRECOVERED READ ERROR
                     end if;
                     to_status;
                  elsif ata_rdata(11) = '1' and chunk /= 0 then
                     words <= (others => '0');
                     if is_write = '1' then
                        phase  <= PH_DO;
                        tx_rdy <= '1';
                        state  <= S_WR_B0;
                     else
                        phase  <= PH_DI;
                        state  <= S_RD_WORD;
                     end if;
                  elsif chunk = 0 then
                     -- the ATA command is over (status without DRQ)
                     if remain = 0 then
                        to_status;
                     elsif rw_on = '1' then
                        rw_step <= 0;                                     -- cue/bin: the next block
                        state   <= S_RAW_CALC;
                     else
                        if remain > 256 then chunk <= to_unsigned(256, 9); else chunk <= remain(8 downto 0); end if;
                        tf_step <= 0;
                        state   <= S_ATA_TF;
                     end if;
                  else
                     -- ready without DRQ although sectors are left: the board gave up
                     set_sense(SK_HARDWARE, x"44", x"00");
                     to_status;
                  end if;

               when S_RD_WORD =>
                  ata(ATA_DATA, '1', x"0000", S_RD_CHK);

               when S_RD_CHK =>
                  -- the last word of the whole transfer: the board's final status first, so
                  -- that the STATUS phase follows the last byte at once
                  word <= ata_rdata;
                  if words = 255 and chunk = 1 and remain = 1 then
                     ata(ATA_CMD, '1', x"0000", S_RD_LPOLL);
                  else
                     state <= S_RD_B0;
                  end if;

               when S_RD_LPOLL =>
                  if ata_rdata(15) = '1' then
                     if tmo(G_TMO_LOG2) = '1' then
                        set_sense(SK_HARDWARE, x"44", x"00");
                        lpolled <= '1';
                        state   <= S_RD_B0;
                     else
                        tmo <= tmo + 1;
                        ata(ATA_CMD, '1', x"0000", S_RD_LPOLL);
                     end if;
                  else
                     if ata_rdata(8) = '1' then
                        set_sense(SK_MEDIUM, x"11", x"00");
                     end if;
                     lpolled <= '1';
                     state   <= S_RD_B0;
                  end if;

               when S_RD_B0 =>
                  if rw_on = '1' and (rw_pos < resize(rw_skip, 12) or rw_pos >= resize(rw_skip, 12) + rw_len) then
                     rw_pos <= rw_pos + 2;                                -- cue/bin: outside the block's data: taken, not sent
                     state  <= S_RD_NEXT;
                  elsif rx_valid = '0' then
                     rx_data  <= word(15 downto 8);
                     rx_valid <= '1';
                  elsif rx_ack_i = '1' then
                     rx_valid <= '0';
                     state    <= S_RD_B1;
                  end if;

               when S_RD_B1 =>
                  if rx_valid = '0' then
                     rx_data  <= word(7 downto 0);
                     rx_valid <= '1';
                  elsif rx_ack_i = '1' then
                     rx_valid <= '0';
                     rw_pos   <= rw_pos + 2;
                     state    <= S_RD_NEXT;
                  end if;

               when S_RD_NEXT =>
                  -- after a word (sent or skipped): the sector's next, the sector's end, or the end.
                  -- cue/bin: the last block's data complete - the STATUS phase now, while the raw
                  -- sector's tail is still taken from the board (the initiator reads the phase
                  -- right after its count; the status byte follows when the drain is done)
                  if rw_on = '1' and remain = 1 and rw_pos = resize(rw_skip, 12) + rw_len then
                     phase <= PH_ST;
                  end if;
                  if lpolled = '1' then
                     to_status;
                  elsif words = 255 then
                     state <= S_SECT_END;
                  else
                     words <= words + 1;
                     state <= S_RD_WORD;
                  end if;

               when S_RAW_CALC =>
                  if u_shift = 2 then v_sec := blk_lba; else v_sec := shift_right(blk_lba, 2); end if;
                  -- cue/bin: the block's first data byte = rbase + block * ssize + offset, in three
                  -- steps (2352 = 2048 + 256 + 32 + 16, 2336 = 2048 + 256 + 32); then its ATA
                  -- sector, the bytes before it there, and 4 or 5 sectors to read
                  -- (v_sec: the raw sector's number = the block in 2048-byte mode, the block / 4 in 512-byte
                  -- mode, where the quarter adds 512 bytes each)
                  case rw_step is
                     when 0 =>
                        if u_shift = 2 then
                           rw_byte <= resize(u_rbase, 33) + shift_left(resize(blk_lba, 33), 11) + shift_left(resize(blk_lba, 33), 8);
                        else
                           rw_byte <= resize(u_rbase, 33) + shift_left(resize(blk_lba(31 downto 2), 33), 11) + shift_left(resize(blk_lba(31 downto 2), 33), 8)
                                      + shift_left(resize(blk_lba(1 downto 0), 33), 9);
                        end if;
                        rw_step <= 1;
                     when 1 =>
                        if u_raw = "11" then
                           rw_byte <= rw_byte + shift_left(resize(v_sec, 33), 5) + 8;
                        elsif u_raw = "10" then
                           rw_byte <= rw_byte + shift_left(resize(v_sec, 33), 5) + shift_left(resize(v_sec, 33), 4) + 24;
                        else
                           rw_byte <= rw_byte + shift_left(resize(v_sec, 33), 5) + shift_left(resize(v_sec, 33), 4) + 16;
                        end if;
                        rw_step <= 2;
                     when others =>
                        lba     <= resize(rw_byte(32 downto 9), 32);
                        rw_skip <= rw_byte(8 downto 0);
                        rw_pos  <= (others => '0');
                        if rw_len = 2048 then
                           if rw_byte(8 downto 0) = 0 then chunk <= to_unsigned(4, 9); else chunk <= to_unsigned(5, 9); end if;
                        else
                           if rw_byte(8 downto 0) = 0 then chunk <= to_unsigned(1, 9); else chunk <= to_unsigned(2, 9); end if;
                        end if;
                        tf_step <= 0;
                        lpolled <= '0';
                        state   <= S_ATA_TF;
                  end case;

               when S_WR_B0 =>
                  if tx_stb_i = '1' then
                     word(15 downto 8) <= tx_data_i;
                     state <= S_WR_B1;
                  end if;

               when S_WR_B1 =>
                  if tx_stb_i = '1' then
                     tx_rdy <= '0';
                     ata(ATA_DATA, '0', word(15 downto 8) & tx_data_i, S_WR_WORD);
                  end if;

               when S_WR_WORD =>
                  if words = 255 then
                     state <= S_SECT_END;
                  else
                     words  <= words + 1;
                     tx_rdy <= '1';
                     state  <= S_WR_B0;
                  end if;

               when S_SINK_B0 =>                                       -- the inbox's write sink: a byte,
                  if tx_stb_i = '1' then state <= S_SINK_B1; end if;    -- its word's second byte, 256 words
               when S_SINK_B1 =>                                       -- a sector; GOOD after the last
                  if tx_stb_i = '1' then
                     if words = 255 then
                        words <= (others => '0');
                        if remain = 1 then
                           tx_rdy <= '0';
                           to_status;
                        else
                           remain <= remain - 1;
                           state  <= S_SINK_B0;
                        end if;
                     else
                        words <= words + 1;
                        state <= S_SINK_B0;
                     end if;
                  end if;

               when S_SECT_END =>
                  lba    <= lba + 1;
                  chunk  <= chunk - 1;
                  if rw_on = '0' then
                     remain <= remain - 1;
                  elsif chunk = 1 then                                    -- cue/bin: the block's last sector
                     remain  <= remain - 1;
                     blk_lba <= blk_lba + 1;
                  end if;
                  tmo    <= (others => '0');
                  -- a WRITE's last sector: the STATUS phase at once, while the board still
                  -- puts it on the card (tens of ms); the status byte follows when it is done
                  -- (S_STATUS). A target that stays in DATA OUT after the last byte is one
                  -- that wants more data to the SCSI Manager: HD SC Setup's "Unable to write
                  -- to the disk" at "Updating driver", 2026-10-24. (A READ pre-polls the
                  -- board before its last word, S_RD_LPOLL, for the same reason.)
                  if is_write = '1' and remain = 1 then
                     phase <= PH_ST;
                  end if;
                  ata(ATA_CMD, '1', x"0000", S_ATA_POLL);

               ------------------------------------------------------------
               -- STATUS, MESSAGE IN, bus free
               ------------------------------------------------------------
               when S_STATUS =>
                  tx_rdy <= '0';
                  if rx_valid = '0' then
                     rx_data  <= status;
                     rx_valid <= '1';
                  elsif rx_ack_i = '1' then
                     rx_valid <= '0';
                     phase    <= PH_MI;
                     state    <= S_MSGIN;
                  end if;

               when S_MSGIN =>
                  if rx_valid = '0' then
                     rx_data  <= x"00";                                   -- COMMAND COMPLETE
                     rx_valid <= '1';
                  elsif rx_ack_i = '1' then
                     rx_valid <= '0';
                     state    <= S_WAIT_ACC;
                  end if;

               when S_WAIT_ACC =>
                  if msgacc_i = '1' then
                     bsy   <= '0';
                     state <= S_FREE;
                  end if;

            end case;
         end if;

         if busrst_i = '1' or rst_i = '1' then
            state    <= S_FREE;
            bsy      <= '0';
            tx_rdy   <= '0';
            rx_valid <= '0';
            phase    <= PH_DO;
            if rst_i = '1' then
               ata_st   <= A_IDLE;
               ata_sel  <= '0';
               sense    <= (others => (x"0", x"00", x"00"));
               bs_shift <= (0, 2, 0, 0);
            end if;
         end if;
      end if;
   end process p_main;

end architecture synthesis;
