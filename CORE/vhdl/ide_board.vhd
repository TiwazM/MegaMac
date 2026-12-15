---------------------------------------------------------------------------------------------------------
-- Amiga 500 for MEGA65 (AExp)
--
-- ide_board: a Zorro II IDE controller, register-compatible with RIPPLE
-- (github.com/LIV2/RIPPLE-IDE), so that the open-source lide.device boot ROM
-- (github.com/LIV2/lide.device) autoboots Kickstart 1.3 from it. The drive behind it
-- is an HDF image on the SD card, served by the QNICE firmware.
--
-- The autoconfig part lives in cpu_wrapper.v (it owns the chain); this module serves the
-- bus cycles of the configured 128 KB board (sel_i = ext_sel of cpu_wrapper):
--
--   ROM    Before the first write to the board the ROM fills the whole board; afterwards
--          it is at +64 KB, and also wherever address bits 13 and 12 are equal (RIPPLE's
--          IDE_ROMEN). ROM byte k is at board offset 2k on the upper data byte (an 8-bit
--          flash on D15..D8), so the nibble-wide DiagArea at offset 0x0008 is ROM byte 4.
--          The 32 KB lide.rom lives in HyperRAM (loaded by a byte-window bridge, even ROM
--          bytes in bits 7:0 of a word); reads go through rom_avm_* with a 1-word cache.
--   IDE    Channel 0 at offset 0x1000, register n at 0x1000 + n * 0x200 (A11..A9), so that
--          a MOVEM burst stays on the data register. A14 selects the control block
--          (device control, alternate status). The 8-bit registers are on D15..D8 (RIPPLE's
--          IDE bus is byte-swapped, so sector data needs no swapping). Channel 1 and an
--          absent drive read 0xFF: lide treats a register value with bits 7:6 = 11 as a
--          floating bus. Master and slave share the task file, the status and the data
--          buffer, as on a real ATA channel; DEV (device/head bit 4) picks the drive, and
--          the firmware serves the one the command was written to.
--
-- Work split: the hardware does what must happen within a bus cycle - BSY on a command
-- write, DRQ off with the 256th data word - and the firmware does everything else, like
-- MiSTer's HPS side (ide.cpp) does for Minimig's ide.v. Firmware interface: QNICE device,
-- word addresses within the 4k window:
--
--   0x000-0x0FF  W: data for the CPU (read buffer)      R: data from the CPU (write buffer)
--   0x100        R: events: bit 0 command, bit 1 buffer done, bit 2 reset, bit 3 commit
--                   acknowledge - each a toggle; the firmware compares with the last value
--   0x101-0x107  R: task file snapshot: command, features, sector count, LBA 7:0, LBA 15:8,
--                   LBA 23:16, device/head (frozen while BSY)
--   0x110        R/W: status to apply on commit (BSY, DRDY, DF, DSC, DRQ, ..., ERR)
--   0x111        R/W: error register to apply on commit
--   0x112        R/W: bit 0: the data phase started by a commit with DRQ is CPU -> buffer
--                     bit 1: also apply the task file values 0x113-0x117
--                     bit 2: raise INTRQ with this commit (Gayle mode only, see below)
--                     bit 3: the data phase started by this commit is the last one of a
--                            buffer -> CPU command: its 256th word ends the command (status
--                            DRDY|DSC instead of BSY, MiSTer's ATA_STATUS_END); the buffer
--                            event is raised as usual, the commit that follows is ignored
--                     bit 4: the data phase started by this commit is followed by another one
--                            of the same READ/WRITE MULTIPLE block (Megamiga 0.7): after its
--                            256th word the board holds data accesses until the next commit
--   0x113-0x117  R/W: sector count, LBA 7:0, 15:8, 23:16, device/head to apply on commit
--   0x118        R/W: bit 0: master (unit 0) present, bit 1: board enabled (in the autoconfig
--                     chain), bit 2: slave (unit 1) present (Megamiga 0.3.1)
--   0x119        R:   bit 0: Gayle mode (gayle_i, Megamiga 0.7)
--   0x11F        W: commit (any value)
--   0x120-0x125  R/W: sector engine, unit 0: mode (bits 1..0: 0 off, 1 file, 2 partition; bit 2:
--                     the SD slot, 0 = bottom tray, 1 = back), sectors lo/hi,
--                     base block lo/hi, log2(sectors per cluster) - see ide_engine.vhd
--   0x126        R/W: unit 0: the multiple count (SET MULTIPLE MODE, 0 = off, Megamiga 0.7)
--   0x127        R/W: unit 0: the CHS geometry for the engine (Megamiga 0.7): bits 15..12
--                     heads - 1, bits 8..0 sectors per track; 0 = CHS stays with the firmware
--   0x128-0x12F  R/W: the same for unit 1
--   0x130        R: bit 0 SD card ready (sdhost), bit 1 engine busy
--   0x131-0x133  R: engine statistics: commands taken, forwarded to the firmware, failed
--   0x134        W: diagnostics snapshot request (any value; Megamiga 0.7): the core side copies
--                   its free-running counters, readable a few us later at
--   0x140-0x15B  R: 14 x 32 bits (lo, hi): 0 commands, 1 data words, 2 interrupts latched,
--                   3 acknowledged, 4 clocks latched, 5 clocks a data access was held,
--                   6 clocks BSY, 7 clocks from an interrupt to the next data access or
--                   command, 8 core clocks, 9 status reads, 10 alternate status reads,
--                   11 last command (7..0), its count (15..8), MULTIPLE commands (31..16),
--                   12 the CPU's address, 13 its bus state (31..24: cpu_req, ramsel,
--                   chipreq, ext_sel, fastchip_selack, cpu040_sel, cpustate) and the clocks
--                   its current bus cycle has waited (23..0) - cpu_wrapper dbg_*
--   window 1     W: the extent maps of the engine, unit u at u * 2048 (FAT32$FILE_MAP format)
--
-- Sector engine (Megamiga 0.6.1): READ SECTORS and WRITE SECTORS of a unit whose engine mode is
-- not 0 are served by ide_engine.vhd (QNICE clock) through the engine port of the SD host
-- controller, with rings of 8 sector buffers in block RAM in both directions: the Amiga reads
-- sector n while sector n + 1.. arrive, and writes sector n + 1 while sector n goes to the
-- card. The core side keeps DRQ up across sector boundaries while the ring has data (read) or
-- room (write). The firmware never sees these commands (the engine forwards all others).
--
-- READ/WRITE MULTIPLE (Megamiga 0.7, 0xC4/0xC5): with a multiple count N (SET MULTIPLE MODE,
-- served by the firmware, which also writes the count into 0x126/0x12E for the engine and the
-- core side) the sectors come in blocks of N: one DRQ wait and one INTRQ per block instead of
-- per sector. A host then moves the block's sectors back to back without looking at the
-- status, so between two sectors of a block the board holds the data access (no DTACK, at
-- most a few ms: the 68040 bus watchdog is 37 ms) until the next sector is there - from the
-- engine's ring, or from the firmware (commit flag bit 4). The engine serves them for a unit
-- with a count, everything else (CHS, no count, engine off) goes to the firmware as before.
--   window 0xFFFF   the M2M CSR (qnice_csr.vhd): the OSM HDF mount line is a manual
--                CRT/ROM load into this device, so the Shell writes the file size and
--                STATUS=OK and then waits for PARSEST. PREP_LOAD_IMAGE moves the read
--                pointer to the end of the file (nothing is streamed: the firmware
--                serves the sectors from the file itself), and the responder answers
--                READY right away.
--
-- All registers above are in window 0; the firmware selects it before accessing them.
--
-- Gayle mode (Megamiga 0.7, gayle_i = 1, the profile's "Gayle IDE controller" toggle): the
-- same drive, but on the A600/A1200 Gayle registers instead of the RIPPLE board, for the
-- scsi.device in the A600/A1200 Kickstarts (and Linux's pata_gayle). cpu_wrapper then
-- leaves the board out of the autoconfig chain and selects this module (sel_i) for
-- $DA0000-$DAFFFF and $DE1000-$DE1FFF instead, both while board_ena_o is set (a disk is
-- mounted), so without a disk the machine has no Gayle IDE at all, as before. The decode
-- follows the real Gayle and Minimig's gayle.v (addr_i(18) tells $DE from $DA):
--   $DA0000/$DA2000  CS1, the command block, register n at +4n (A4..A2; A1 ignored, so a
--                    long access to the data register is two data words)
--   $DA1000/$DA3000  CS2, the control block: +$18 = device control / alternate status
--   $DA8000          card status: bit 15 = IDE interrupt (or cs_mask bit 5), then the
--                    written cs_mask/cs bits as in gayle.v (no PCMCIA card, ever)
--   $DA9000          interrupt request: bit 15 = the IDE interrupt LATCH, set when INTRQ rises,
--                    cleared by writing 0 to bit 15 (a real Gayle; gayle.v shows INTRQ itself,
--                    which loses an INTRQ that a status read clears before the server ran)
--   $DAA000          interrupt enable: bit 15
--   $DAB000          config: bits 15..12, read back
--   $DE1000          Gayle ID: bit 15 reads 1, 1, 0, 1 (a write restarts the sequence)
-- INTRQ follows ATA and MiSTer's ide.cpp: a commit with flag bit 2 sets it (unless nIEN,
-- device control bit 1, is set), and so do the sector engine's READ/WRITE SECTORS by the
-- same rules (Megamiga 0.7 on 0.6.1: every block of a READ, every block after the first
-- of a WRITE, the end of a WRITE, an error), reading the status register or writing the command
-- register clears it; its rising edge sets the $DA9000 latch, and irq_o = latch and the
-- enable bit goes to INT2 (Megamiga 0.7, was INTRQ and the enable). In RIPPLE mode
-- irq_o stays 0 (lide.device polls).
--
-- A commit is applied a few core clocks after its toggle crossed over (the payload was
-- written before it, so it has settled) and only while BSY is set: a late commit after an
-- Amiga reset can never raise DRQ. Each commit is acknowledged (event bit 3) either way.
-- Events are raised a few core clocks after the fact, so the snapshot has settled when
-- the firmware sees them. Resets (Amiga reset, 68000 RESET instruction, SRST) raise the
-- reset event, so the firmware can abandon a transfer in progress.
--
-- IDE data stream (Megamiga 0.7, ids_*, core clock; the AP68040's ap040_island.v): while the
-- sector engine serves a READ (DRQ, EM_READ), the words of the current sector from the read
-- pointer on are sent ahead, one per clock while ids_rdy_i, without counting them as read
-- (pf_off = words sent beyond ptr). The island answers data register reads from them and
-- reports what the CPU took with ids_cons_i, in order with its other accesses; that counts
-- like data register reads on the bus. Every bus cycle of the board starts the read-ahead
-- again at ptr (the island drops the words sent before it, and holds ids_rdy_i low while
-- such a cycle runs), so does everything that moves ptr to another sector or phase. With
-- ids_rdy_i low (TG68K, fx68k) the board is exactly as before.
--
-- IDE DMA (Megamiga 0.7, RIPPLE mode only; registers at board offset $A000, which
-- lide.device never touches - its channels are $1000/$2000 and +$4000): the board moves the
-- data of the current command between its buffers and Amiga Fast RAM itself, as if the CPU
-- read or wrote the data register (the same code: ptr, sector and block ends, DRQ/BSY behave
-- exactly so), through the second client of sdram_ctrl's fp_* slots (dm_*). Registers (words):
--   $A000 R: $444D ('DM'), $A002 R: version 1
--   $A004 R/W: address A31..A16, $A006 R/W: A15..A0 (long-aligned; written while idle)
--   $A008 W: bit 15 direction (0 = card -> memory, a READ; 1 = memory -> card, a WRITE),
--            bit 14 = abort, bits 8..0 sectors (1..256, 0 = 256): starts the transfer.
--         R: bit 15 busy, bit 14 error (the address range is not Fast RAM, or the command
--            ended or failed before the last word), bits 8..0 sectors still to move
--   $A00A R: words still to move (bits 15..0)
-- The range must lie in Zorro II Fast RAM ($200000-$9FFFFF, $200000-$3FFFFF with the Action
-- Replay) or in one Zorro III board (fmap_*, the same decode and SDRAM mapping as
-- cpu_wrapper.v / ap040_island.v; 0.7: the 16 MB or the 32 MB board - a range across both
-- is refused like any other). The transfer waits for DRQ by itself, so one start can
-- cover a whole command; the driver polls $A008 and must not touch the data register
-- meanwhile (ignored: reads give 0). Reads are spaced two clocks apart (the ring's
-- registered output), one long per SDRAM slot; the IDE data stream pauses meanwhile. Caches:
-- the driver's (CachePreDMA/CachePostDMA); sdram_ctrl snoops the TG68K's cache.
--
-- Done in 2026 (AExp fork, WIP-V2-A11-JS-01) and licensed under GPL v3.
---------------------------------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.qnice_csr_pkg.all;

entity ide_board is
   generic (
      G_ROM_BASE   : std_logic_vector(21 downto 0);  -- HyperRAM word address of lide.rom
      -- MegaMac 2026-12-16 (ripple-map): RIPPLE's "the first write after a reset only maps the IDE
      -- registers in (and is dropped)" is what lide.device expects of the Amiga board; a host that
      -- is no RIPPLE driver (MegaMac's mac_scsi writes the device/head register once, first) sets
      -- it false and finds the task file right after a reset. With it true the dropped first write
      -- was the device/head register of the ROM's first disk command after a reset: the command ran
      -- with the signature value 0xA0 (no LBA bit), the engine forwarded it to the firmware's ATA
      -- server, which answered its driverless DDM for LBA 0, and the ROM dropped the disk
      -- (M9-bp..fwd-R6; the fwd-last record of 2026-12-16 showed devh 0xA0 with LBA 0, count 1).
      G_RIPPLE_MAP : boolean := true
   );
   port (
      -- core clock domain: the board's bus cycles (cpu_wrapper ext_* port)
      clk_i                  : in  std_logic;
      rst_i                  : in  std_logic;        -- Amiga reset or RESET instruction
      sel_i                  : in  std_logic;        -- bus cycle to the board
      rw_i                   : in  std_logic;        -- '1' = read
      uds_n_i                : in  std_logic;
      lds_n_i                : in  std_logic;
      gayle_i                : in  std_logic;        -- Gayle mode (see header), static
      -- Megamiga 0.7 diagnostics: cpu_wrapper's address (63..32), bus state (31..24) and
      -- stall clocks (23..0), sampled into the snapshot as entries 12 and 13
      dbg_cpu_i              : in  std_logic_vector(63 downto 0) := (others => '0');
      addr_i                 : in  std_logic_vector(18 downto 1);  -- offset within the board
      data_i                 : in  std_logic_vector(15 downto 0);
      data_o                 : out std_logic_vector(15 downto 0);
      ready_o                : out std_logic;        -- -> DTACK
      board_ena_o            : out std_logic;        -- -> cpu_wrapper ide_ena
      activity_o             : out std_logic;        -- a command runs (BSY or DRQ): drive LED
      irq_o                  : out std_logic;        -- Gayle mode: the IDE interrupt (INT2)
      -- Megamiga 0.7: the IDE data stream to the AP68040's island (see above)
      ids_rdy_i              : in  std_logic := '0';
      ids_we_o               : out std_logic;
      ids_data_o             : out std_logic_vector(15 downto 0);
      ids_last_o             : out std_logic;
      ids_cons_i             : in  std_logic_vector(1 downto 0) := "00";
      -- Megamiga 0.7: IDE DMA (see above): the Fast RAM map (cpu_wrapper, core clock; it
      -- changes only at autoconfig) and the second client of sdram_ctrl's fp_* slots
      fmap_z2_i              : in  std_logic := '0';   -- Zorro II Fast RAM on
      fmap_ar3_i             : in  std_logic := '0';   -- ... $200000-$3FFFFF only (AR3)
      fmap_z3_i              : in  std_logic := '0';   -- the Zorro III board is configured
      fmap_z3base_i          : in  std_logic_vector(7 downto 0) := (others => '0');  -- A31..A24
      fmap_z3b_i             : in  std_logic := '0';   -- Megamiga 0.7: the 32 MB Zorro III board
      fmap_z3bbase_i         : in  std_logic_vector(6 downto 0) := (others => '0');  -- A31..A25
      dm_req_o               : out std_logic;
      dm_we_o                : out std_logic;
      dm_line_o              : out std_logic;
      dm_addr_o              : out std_logic_vector(25 downto 2);   -- (25 = column bit 9)
      dm_be_o                : out std_logic_vector(3 downto 0);
      dm_data_o              : out std_logic_vector(31 downto 0);
      dm_rdata_i             : in  std_logic_vector(127 downto 0) := (others => '0');
      dm_ack_i               : in  std_logic := '0';

      -- core clock domain: reading lide.rom from HyperRAM (via avm_fifo)
      rom_avm_read_o         : out std_logic;
      rom_avm_address_o      : out std_logic_vector(31 downto 0);
      rom_avm_waitrequest_i  : in  std_logic;
      rom_avm_readdata_i     : in  std_logic_vector(15 downto 0);
      rom_avm_readdatavalid_i: in  std_logic;

      -- QNICE clock domain: the firmware interface (see header)
      qnice_clk_i            : in  std_logic;
      qnice_rst_i            : in  std_logic;
      qnice_addr_i           : in  std_logic_vector(27 downto 0);
      qnice_data_i           : in  std_logic_vector(15 downto 0);
      qnice_ce_i             : in  std_logic;
      qnice_we_i             : in  std_logic;
      qnice_data_o           : out std_logic_vector(15 downto 0);
      qnice_wait_o           : out std_logic;
      -- which of the board's QNICE device ids is addressing (0 the Disk: line's, 1 the CD:
      -- line's, 2 the Floppy: line's): the CSR's load STATUS is kept per line (2026-11-15)
      qnice_line_i           : in  std_logic_vector(1 downto 0) := "00";

      -- QNICE clock domain: the engine port of the SD host controller (sdhost.vhd)
      sd_slot_o              : out std_logic;     -- the controller: 0 = bottom tray, 1 = back
      sd_ready_i             : in  std_logic := '0';
      sd_gnt_i               : in  std_logic := '1';   -- owns the shared engine port (sd_eng_arb)
      sd_start_o             : out std_logic;
      sd_write_o             : out std_logic;
      sd_addr_o              : out std_logic_vector(31 downto 0);
      sd_count_o             : out std_logic_vector(15 downto 0);
      sd_limit_o             : out std_logic_vector(15 downto 0);
      sd_abort_o             : out std_logic;
      sd_busy_i              : in  std_logic := '0';
      sd_done_i              : in  std_logic := '0';
      sd_error_i             : in  std_logic := '0';
      sd_blk_i               : in  std_logic := '0';
      sd_rd_we_i             : in  std_logic := '0';
      sd_rd_blk_i            : in  std_logic_vector(15 downto 0) := (others => '0');
      sd_rd_idx_i            : in  std_logic_vector(8 downto 0) := (others => '0');
      sd_rd_data_i           : in  std_logic_vector(7 downto 0) := (others => '0');
      sd_wr_blk_i            : in  std_logic_vector(15 downto 0) := (others => '0');
      sd_wr_idx_i            : in  std_logic_vector(8 downto 0) := (others => '0');
      sd_wr_data_o           : out std_logic_vector(7 downto 0)
   );
end entity ide_board;

architecture synthesis of ide_board is

   -- status bits
   constant C_BSY  : natural := 7;
   constant C_DRQ  : natural := 3;
   constant C_ST_READY : std_logic_vector(7 downto 0) := x"50";   -- DRDY | DSC
   constant C_ST_BUSY  : std_logic_vector(7 downto 0) := x"80";

   constant C_EVT_DELAY : natural := 8;   -- core clocks between an event and its toggle

   constant C_ERROR_STRINGS : string_vector(0 to 15) := (others => "OK                 \n");

   -- the two sector buffers: distributed RAM, one write port each, asynchronous read
   type t_buf is array (0 to 255) of std_logic_vector(15 downto 0);
   signal rd_buf : t_buf := (others => (others => '0'));   -- QNICE writes, CPU reads
   signal wr_buf : t_buf := (others => (others => '0'));   -- CPU writes, QNICE reads
   attribute ram_style : string;
   attribute ram_style of rd_buf : signal is "distributed";
   attribute ram_style of wr_buf : signal is "distributed";

   ---------------------------------------------------------------------------------------
   -- core clock domain
   ---------------------------------------------------------------------------------------

   type t_bus is (B_IDLE, B_ROM_REQ, B_ROM_WAIT, B_ACK);
   signal bus_state   : t_bus := B_IDLE;
   signal ready       : std_logic := '0';
   signal ack_rw      : std_logic := '1';
   signal rdata       : std_logic_vector(15 downto 0) := (others => '1');
   signal lat_addr    : std_logic_vector(18 downto 1) := (others => '0');

   function f_ide_init(ripple : boolean) return std_logic is
   begin
      if ripple then return '0'; else return '1'; end if;
   end function;
   signal ide_enabled : std_logic := f_ide_init(G_RIPPLE_MAP);   -- ripple-map: '1' from the start without it

   signal rom_read    : std_logic := '0';
   signal rom_c_valid : std_logic := '0';
   signal rom_c_addr  : std_logic_vector(13 downto 0) := (others => '0');
   signal rom_c_data  : std_logic_vector(15 downto 0) := (others => '0');

   -- ATA task file and state
   signal tf_feat, tf_scnt, tf_lba0, tf_lba1, tf_lba2, tf_cmd : std_logic_vector(7 downto 0) := (others => '0');
   signal tf_devh     : std_logic_vector(7 downto 0) := x"A0";
   signal status      : std_logic_vector(7 downto 0) := C_ST_READY;
   signal error       : std_logic_vector(7 downto 0) := x"01";
   signal srst        : std_logic := '0';
   signal phase_wr    : std_logic := '0';
   signal ptr         : unsigned(7 downto 0) := (others => '0');
   signal last_blk    : std_logic := '0';      -- the data phase ends the command (flag bit 3)
   signal blk_more    : std_logic := '0';      -- another sector of the block follows: hold
                                               -- data accesses while BSY (READ/WRITE MULTIPLE)
   -- the IDE data stream (Megamiga 0.7, see the header)
   signal pf_off      : unsigned(8 downto 0) := (others => '0');  -- words sent beyond ptr
   signal ids_we      : std_logic := '0';
   signal ids_last    : std_logic := '0';

   -- Gayle mode
   signal intrq       : std_logic := '0';      -- ATA INTRQ
   signal nien        : std_logic := '0';      -- device control bit 1
   signal g_intena    : std_logic := '0';      -- $DAA000 bit 15
   signal g_irq       : std_logic := '0';      -- $DA9000 bit 15: the IDE interrupt latch
   -- diagnostics (Megamiga 0.7): free-running counters, a snapshot for the firmware
   type t_dcnt is array (0 to 13) of unsigned(31 downto 0);
   signal dcnt, dsnap  : t_dcnt := (others => (others => '0'));
   signal d_wait      : std_logic := '0';      -- an interrupt is waiting for its access
   signal m_dreq_d, m_dreq_s, m_dreq_seen : std_logic := '0';
   signal q_dreq      : std_logic := '0';
   signal dsnap_v, q_dsnap_v : std_logic_vector(447 downto 0);
   signal intrq_d     : std_logic := '0';
   signal g_cs_mask   : std_logic_vector(5 downto 0) := (others => '0');
   signal g_cs        : std_logic_vector(1 downto 0) := (others => '0');
   signal g_cfg       : std_logic_vector(3 downto 0) := (others => '0');
   signal g_id_cnt    : unsigned(1 downto 0) := (others => '0');
   signal q_gayle_s0, q_gayle : std_logic := '0';

   -- events to the firmware (toggles, raised C_EVT_DELAY clocks late)
   signal evt_cmd, evt_buf, evt_rst, evt_ack : std_logic := '0';
   signal dly_cmd, dly_buf, dly_rst, dly_ack : natural range 0 to C_EVT_DELAY := 0;

   -- commit from the firmware
   signal m_present, m_present1, m_board_ena : std_logic;
   signal m_commit_tgl, commit_seen : std_logic := '0';
   signal m_nstat, m_nerr, m_nflags, m_nscnt, m_nlba0, m_nlba1, m_nlba2, m_ndevh : std_logic_vector(7 downto 0);
   signal dly_commit  : natural range 0 to C_EVT_DELAY := 0;

   ---------------------------------------------------------------------------------------
   -- QNICE clock domain
   ---------------------------------------------------------------------------------------

   signal q_nstat   : std_logic_vector(7 downto 0) := C_ST_READY;
   signal q_nerr    : std_logic_vector(7 downto 0) := (others => '0');
   signal q_nflags  : std_logic_vector(7 downto 0) := (others => '0');
   signal q_nscnt, q_nlba0, q_nlba1, q_nlba2 : std_logic_vector(7 downto 0) := (others => '0');
   signal q_ndevh   : std_logic_vector(7 downto 0) := x"A0";
   signal q_ctrl    : std_logic_vector(2 downto 0) := "000";
   signal q_commit  : std_logic := '0';
   signal q_win0, q_reg_ce, q_csr, q_csr_wait : std_logic;
   signal q_csr_data, q_rd : std_logic_vector(15 downto 0);
   signal q_req_status, q_resp_status : std_logic_vector(3 downto 0);
   -- the load STATUS the Shell wrote, per menu line (the three lines share this board and
   -- its one qnice_csr; the framework polls each line's STATUS while the menu is open and
   -- flips the line's "loaded" flag when it differs - with one register the three lines
   -- read each other's, 2026-11-15)
   type t_lst is array (0 to 3) of std_logic_vector(3 downto 0);
   signal q_lst    : t_lst := (others => (others => '0'));
   signal q_csr_st : std_logic;
   constant C_LST_STATUS : unsigned(11 downto 0) := x"000";   -- qnice_csr.vhd's C_CSR_STATUS (CRTROM_CSR_STATUS = window + 0)

   signal q_events  : std_logic_vector(3 downto 0);
   signal q_tf      : std_logic_vector(55 downto 0);

   signal q_bufaddr : unsigned(7 downto 0);

   -- CPU -> write buffer, one clock after the bus cycle (own process: LUTRAM inference)
   signal wb_we     : std_logic := '0';
   signal wb_addr   : unsigned(7 downto 0) := (others => '0');
   signal wb_data   : std_logic_vector(15 downto 0) := (others => '0');

   ---------------------------------------------------------------------------------------
   -- sector engine
   ---------------------------------------------------------------------------------------

   constant C_RING_LOG2 : natural := 3;
   constant C_RING      : natural := 2 ** C_RING_LOG2;
   constant C_ST_DRQ    : std_logic_vector(7 downto 0) := x"58";   -- DRDY | DSC | DRQ
   constant C_ST_ERR    : std_logic_vector(7 downto 0) := x"51";   -- DRDY | DSC | ERR

   -- core side
   type t_emode is (EM_NONE, EM_READ, EM_WRITE);
   signal e_mode      : t_emode := EM_NONE;
   signal e_left      : unsigned(8 downto 0) := (others => '0');   -- sectors left for the CPU
   signal e_avail     : unsigned(C_RING_LOG2 downto 0) := (others => '0');  -- read: full slots; write: free
   signal e_slot      : unsigned(C_RING_LOG2 - 1 downto 0) := (others => '0');
   signal e_err_pend  : std_logic := '0';
   signal e_bsize     : unsigned(7 downto 0) := x"01";             -- sectors per block (MULTIPLE)
   signal e_bpos      : unsigned(7 downto 0) := (others => '0');   -- sector within the block
   signal m_mult0, m_mult1 : std_logic_vector(7 downto 0);
   signal m_acc_d, m_acc_s, m_acc_seen : std_logic := '0';
   signal m_accwr_d, m_accwr_s         : std_logic := '0';
   signal m_rdy_d, m_rdy_s, m_rdy_seen : std_logic := '0';
   signal m_fin_d, m_fin_s, m_fin_seen : std_logic := '0';
   signal m_finerr_d, m_finerr_s       : std_logic := '0';
   signal m_free_tgl  : std_logic := '0';
   signal rr_q        : std_logic_vector(15 downto 0);
   signal rr_addr     : std_logic_vector(C_RING_LOG2 + 7 downto 0);
   signal wr_we       : std_logic := '0';
   signal wr_addr     : std_logic_vector(C_RING_LOG2 + 7 downto 0) := (others => '0');

   attribute async_reg : string;
   attribute async_reg of m_dreq_d, m_dreq_s : signal is "true";
   attribute async_reg of m_acc_d, m_acc_s, m_accwr_d, m_accwr_s, m_rdy_d, m_rdy_s,
                          m_fin_d, m_fin_s, m_finerr_d, m_finerr_s : signal is "true";

   -- QNICE side
   signal q_free_d, q_free_s : std_logic := '0';
   attribute async_reg of q_free_d, q_free_s : signal is "true";
   signal q_win1      : std_logic;
   signal q_map_we_f  : std_logic := '0';                          -- falling-edge capture
   signal q_map_wa    : std_logic_vector(11 downto 0) := (others => '0');
   signal q_map_wd    : std_logic_vector(15 downto 0) := (others => '0');
   signal q_map_we    : std_logic := '0';
   signal q_cfg_wr_f, q_cfg_wr : std_logic := '0';
   signal q_mode0, q_mode1   : std_logic_vector(2 downto 0) := "000";
   signal q_sects0, q_sects1 : std_logic_vector(31 downto 0) := (others => '0');
   signal q_base0, q_base1   : std_logic_vector(31 downto 0) := (others => '0');
   signal q_shift0, q_shift1 : std_logic_vector(2 downto 0) := (others => '0');
   signal q_mult0, q_mult1   : std_logic_vector(7 downto 0) := (others => '0');
   signal q_geom0, q_geom1   : std_logic_vector(15 downto 0) := (others => '0');
   signal q_skip0, q_skip1   : std_logic_vector(15 downto 0) := (others => '0');  -- Megamiga 0.7
   signal q_mult0_nz, q_mult1_nz : std_logic;
   signal q_map_addr  : std_logic_vector(11 downto 0);
   signal q_map_q     : std_logic_vector(15 downto 0);
   signal q_fw_cmd    : std_logic;
   signal q_acc, q_acc_wr, q_rdy, q_fin, q_fin_err : std_logic;
   signal q_rr_we     : std_logic;
   signal q_rr_addr   : std_logic_vector(C_RING_LOG2 + 7 downto 0);
   signal q_rr_data   : std_logic_vector(15 downto 0);
   signal q_wr_addr   : std_logic_vector(C_RING_LOG2 + 7 downto 0);
   signal q_wr_q      : std_logic_vector(15 downto 0);
   signal q_st_acc, q_st_fwd, q_st_err : std_logic_vector(15 downto 0);
   signal q_fwd_last  : std_logic_vector(79 downto 0);   -- fwd-last (ide_engine.vhd): the last forward and why
   signal q_eng_busy  : std_logic;

   -- IDE DMA (Megamiga 0.7, see the header)
   type t_dmst is (DM_IDLE, DM_CHECK, DM_RUN);
   signal dm_st       : t_dmst := DM_IDLE;
   signal dm_dir      : std_logic := '0';      -- '0' card -> memory, '1' memory -> card
   signal dm_err      : std_logic := '0';
   signal dm_ahi, dm_alo : std_logic_vector(15 downto 0) := (others => '0');  -- Amiga address
   signal dm_cnt      : unsigned(8 downto 0) := (others => '0');   -- sectors (1..256)
   signal dm_left     : unsigned(16 downto 0) := (others => '0');  -- words still to move
   signal dm_rqleft   : unsigned(15 downto 0) := (others => '0');  -- longs still to fetch
   signal dm_z3       : std_logic := '0';                          -- dm_a in the Z3 board
   signal dm_z3b      : std_logic := '0';                          -- ... in the 32 MB Z3 board
   signal dm_a        : unsigned(23 downto 0) := (others => '0');  -- next SDRAM long ([25:2])
   signal dm_req, dm_we : std_logic := '0';
   signal dm_out      : std_logic := '0';      -- a request is outstanding (until dm_ack_i)
   signal dm_ra       : std_logic_vector(25 downto 2) := (others => '0');
   signal dm_wd       : std_logic_vector(31 downto 0) := (others => '0');
   signal dm_hi       : std_logic_vector(15 downto 0) := (others => '0');
   signal dm_half     : std_logic := '0';      -- dm_hi holds the long's first word
   signal dm_nxt      : std_logic_vector(31 downto 0) := (others => '0');
   signal dm_nxt_v    : std_logic := '0';      -- dm_nxt waits for the SDRAM port
   signal dm_gap      : std_logic := '0';      -- read: a clock between two words
   signal dm_ok_d     : std_logic := '0';      -- read: DRQ was there in the clock before too
   type t_dmq is array (0 to 3) of std_logic_vector(15 downto 0);
   signal dm_q        : t_dmq := (others => (others => '0'));       -- write: fetched words
   signal dm_qi       : unsigned(1 downto 0) := (others => '0');   -- ... the next one
   signal dm_qn       : unsigned(2 downto 0) := (others => '0');   -- ... how many are left

   function f_z2(a : unsigned(31 downto 0); ar3 : std_logic) return boolean is
   begin
      if a(31 downto 24) /= 0 then
         return false;
      elsif ar3 = '1' then
         return a(23 downto 21) = "001";
      else
         return (a(23) xor (a(22) or a(21))) = '1';            -- addr[23:21] = 1..4
      end if;
   end function f_z2;

   -- helpers
   function rd8(v : std_logic_vector(7 downto 0)) return std_logic_vector is
   begin
      return v & x"FF";                      -- 8-bit registers are on D15..D8
   end function rd8;

begin

   ready_o     <= ready and sel_i and not (rw_i xor ack_rw);
   data_o      <= rdata;
   board_ena_o <= m_board_ena;
   activity_o  <= status(C_BSY) or status(C_DRQ);
   -- Megamiga 0.7: from the latch (real Gayle), not from INTRQ itself (gayle.v)
   --irq_o       <= gayle_i and intrq and g_intena;
   irq_o       <= gayle_i and g_irq and g_intena;

   dm_req_o    <= dm_req;
   dm_we_o     <= dm_we;
   dm_line_o   <= '0';
   dm_addr_o   <= dm_ra;
   dm_be_o     <= "1111";
   dm_data_o   <= dm_wd;

   rom_avm_read_o    <= rom_read;
   rom_avm_address_o <= std_logic_vector(resize(unsigned(G_ROM_BASE) + unsigned(lat_addr(15 downto 2)), 32));

   ---------------------------------------------------------------------------------------
   -- Bus cycles, ATA register file, events and commits (core clock)
   ---------------------------------------------------------------------------------------

   bus_proc : process (clk_i)
      variable a         : std_logic_vector(18 downto 1);
      variable is_rom    : boolean;
      variable is_tf     : boolean;   -- channel 0 command block
      variable is_ctl    : boolean;   -- channel 0 control block
      variable is_gid    : boolean;   -- Gayle mode: the Gayle ID ($DE1000)
      variable is_greg   : boolean;   -- Gayle mode: $DA8000-$DABFFF
      variable reg       : natural range 0 to 7;
      variable present   : boolean;
      variable byte      : std_logic_vector(7 downto 0);
      variable va        : unsigned(C_RING_LOG2 downto 0);   -- e_avail of this clock
      variable e_sect    : boolean;                           -- the CPU finished a sector
      variable e_irq     : boolean;                           -- Gayle: INTRQ for the engine
      variable ev_cmd, ev_word, ev_hold, ev_stat, ev_alt, ev_ack, ev_irq : boolean;  -- diagnostics
      variable ev_words  : unsigned(1 downto 0);                  -- data words this clock
      variable pf_clr    : boolean;                               -- restart the read-ahead
      variable pf_push   : boolean;                               -- send a word ahead
      variable n_cons    : unsigned(8 downto 0);
      variable is_dma    : boolean;                               -- the DMA registers
      variable w16       : std_logic_vector(15 downto 0);
      variable dm_start, dm_abort : boolean;
      variable dm_ov, dm_nv : std_logic;                          -- dm_out / dm_nxt_v of this clock
      variable dm_avail  : boolean;
      variable dm_aa, dm_ae : unsigned(31 downto 0);
      variable dm_n      : unsigned(1 downto 0);

      procedure buffer_done is
      begin
         status  <= C_ST_BUSY;
         dly_buf <= C_EVT_DELAY;
      end procedure;

      procedure device_reset is
      begin
         status   <= C_ST_READY;
         intrq    <= '0';
         last_blk <= '0';
         blk_more <= '0';
         error    <= x"01";                   -- diagnostic code: no error
         -- Megamiga 2026-10-19: the ATA signature after a reset (ATA/ATAPI-7 9.12: sector
         -- count 01, LBA low 01, LBA mid/high 00/00 = an ATA device). Linux's libata
         -- classifies the drive by it after SRST; the cylinder scsi.device had left
         -- there made it "found unknown device (class 0)".
         tf_scnt  <= x"01";
         tf_lba0  <= x"01";
         tf_lba1  <= x"00";
         tf_lba2  <= x"00";
         tf_devh  <= x"A0";
         ptr      <= (others => '0');
         pf_off   <= (others => '0');
         phase_wr <= '0';
         dly_rst  <= C_EVT_DELAY;
         e_mode   <= EM_NONE;
      end procedure;
      -- one data register access, the CPU's or the DMA's (Megamiga 0.7: shared code)
      procedure data_read(w : out std_logic_vector(15 downto 0)) is
      begin
         if e_mode = EM_READ then
            w := rr_q;                              -- the sector engine's ring
            ptr <= ptr + 1;
            ev_word := true;
            if ptr = 255 then
               e_sect := true;
            end if;
         else
            w := rd_buf(to_integer(ptr));
            ptr <= ptr + 1;
            ev_word := true;
            if ptr = 255 then
               if last_blk = '1' then               -- the command ends here
                  status  <= C_ST_READY;
                  dly_buf <= C_EVT_DELAY;
               else
                  buffer_done;
               end if;
            end if;
         end if;
      end procedure;

      procedure data_write(d : std_logic_vector(15 downto 0)) is
      begin
         wb_we   <= '1';
         wb_addr <= ptr;
         wb_data <= d;
         ptr     <= ptr + 1;
         ev_word := true;
         if e_mode = EM_WRITE then
            wr_we   <= '1';                         -- the sector engine's ring
            wr_addr <= std_logic_vector(e_slot) & std_logic_vector(ptr);
            if ptr = 255 then
               e_sect := true;
            end if;
         elsif ptr = 255 then
            buffer_done;
         end if;
      end procedure;

      -- the next SDRAM long of the DMA, n longs on (wraps like the CPU's mapping)
      procedure dm_step(n : natural) is
      begin
         if dm_z3b = '1' then
            dm_a(22 downto 0) <= dm_a(22 downto 0) + n;
         elsif dm_z3 = '1' then
            dm_a(21 downto 0) <= dm_a(21 downto 0) + n;
         else
            dm_a(20 downto 0) <= dm_a(20 downto 0) + n;
         end if;
      end procedure;
   begin
      if rising_edge(clk_i) then
         wb_we  <= '0';
         wr_we  <= '0';
         e_sect := false;
         e_irq  := false;
         ev_cmd := false; ev_word := false; ev_hold := false; ev_stat := false;
         ev_alt := false; ev_ack := false; ev_irq := false;
         ev_words := "00";
         pf_clr := false;
         dm_start := false;
         dm_abort := false;
         n_cons := resize(unsigned(ids_cons_i), 9);
         -- the IDE data stream: the word at ptr + pf_off (rr_addr) goes out in the next
         -- clock, from the ring's registered output
         pf_push := ids_rdy_i = '1' and status(C_DRQ) = '1' and phase_wr = '0' and
                    e_mode = EM_READ and ('0' & ptr) + pf_off <= 255 and dm_st = DM_IDLE;
         ids_we   <= '0';
         if pf_push then
            ids_we   <= '1';
            if ('0' & ptr) + pf_off = 255 then
               ids_last <= '1';
            else
               ids_last <= '0';
            end if;
         end if;

         -- sector engine handshake (single-bit toggles from the QNICE domain)
         m_acc_d    <= q_acc;     m_acc_s    <= m_acc_d;
         m_accwr_d  <= q_acc_wr;  m_accwr_s  <= m_accwr_d;
         m_rdy_d    <= q_rdy;     m_rdy_s    <= m_rdy_d;
         m_fin_d    <= q_fin;     m_fin_s    <= m_fin_d;
         m_finerr_d <= q_fin_err; m_finerr_s <= m_finerr_d;
         va := e_avail;
         if m_rdy_s /= m_rdy_seen then           -- read: a sector more; write: a slot free
            m_rdy_seen <= m_rdy_s;
            if e_mode /= EM_NONE then
               va := va + 1;
            end if;
         end if;

         -- delayed event toggles
         if dly_cmd = 1 then evt_cmd <= not evt_cmd; end if;
         if dly_buf = 1 then evt_buf <= not evt_buf; end if;
         if dly_rst = 1 then evt_rst <= not evt_rst; end if;
         if dly_ack = 1 then evt_ack <= not evt_ack; end if;
         if dly_cmd /= 0 then dly_cmd <= dly_cmd - 1; end if;
         if dly_buf /= 0 then dly_buf <= dly_buf - 1; end if;
         if dly_rst /= 0 then dly_rst <= dly_rst - 1; end if;
         if dly_ack /= 0 then dly_ack <= dly_ack - 1; end if;

         -- commits from the firmware: applied C_EVT_DELAY clocks after the toggle, only
         -- while BSY, always acknowledged
         if m_commit_tgl /= commit_seen then
            commit_seen <= m_commit_tgl;
            dly_commit  <= C_EVT_DELAY;
         end if;
         if dly_commit /= 0 then
            dly_commit <= dly_commit - 1;
            if dly_commit = 1 then
               if status(C_BSY) = '1' then
                  status <= m_nstat;
                  error  <= m_nerr;
                  if m_nflags(2) = '1' and nien = '0' then
                     intrq <= '1';
                  end if;
                  if m_nflags(1) = '1' then
                     tf_scnt <= m_nscnt;
                     tf_lba0 <= m_nlba0;
                     tf_lba1 <= m_nlba1;
                     tf_lba2 <= m_nlba2;
                     tf_devh <= m_ndevh;
                  end if;
                  if m_nstat(C_DRQ) = '1' then
                     ptr      <= (others => '0');
                     pf_clr   := true;
                     phase_wr <= m_nflags(0);
                     last_blk <= m_nflags(3);
                     blk_more <= m_nflags(4);    -- Megamiga 0.7: MULTIPLE, see the header
                  else
                     blk_more <= '0';            -- (an error ends a block too)
                  end if;
               end if;
               dly_ack <= C_EVT_DELAY;
            end if;
         end if;

         present := (m_present = '1' and tf_devh(4) = '0') or (m_present1 = '1' and tf_devh(4) = '1');

         case bus_state is

            when B_IDLE =>
               ready <= '0';
               -- a write starts once a data strobe is valid (the data is valid then)
               if sel_i = '1' and (rw_i = '1' or uds_n_i = '0' or lds_n_i = '0') then
                  pf_clr   := true;                  -- the island dropped what was sent
                  a        := addr_i;
                  lat_addr <= addr_i;
                  ack_rw   <= rw_i;
                  is_dma := gayle_i = '0' and ide_enabled = '1' and a(16 downto 12) = "01010";
                  if gayle_i = '1' then
                     is_rom  := false;
                     is_gid  := a(18) = '1';
                     is_tf   := a(18) = '0' and a(15 downto 14) = "00" and a(12) = '0';
                     is_ctl  := a(18) = '0' and a(15 downto 14) = "00" and a(12) = '1';
                     is_greg := a(18) = '0' and a(15 downto 14) = "10";
                     reg     := to_integer(unsigned(a(4 downto 2)));
                  else
                     is_gid  := false;
                     is_greg := false;
                     is_rom  := ide_enabled = '0' or a(16) = '1' or a(13) = a(12);
                     is_tf   := ide_enabled = '1' and a(16 downto 12) = "00001";
                     is_ctl  := ide_enabled = '1' and a(16 downto 12) = "00101";
                     reg     := to_integer(unsigned(a(11 downto 9)));
                  end if;
                  byte     := data_i(15 downto 8);
                  rdata    <= (others => '1');

                  -- Megamiga 0.7: READ/WRITE MULTIPLE - between two sectors of a block the
                  -- data access waits (no DTACK) until the next sector is there (see header)
                  if is_tf and reg = 0 and present and status(C_BSY) = '1' and blk_more = '1' then
                     ev_hold := true;
                  elsif rw_i = '1' then
                     -------------------------------------------------------------- reads
                     if is_rom then
                        if rom_c_valid = '1' and rom_c_addr = a(15 downto 2) then
                           rdata     <= (rom_c_data(7 downto 0) & x"FF") when a(1) = '0' else
                                        (rom_c_data(15 downto 8) & x"FF");
                           ready     <= '1';
                           bus_state <= B_ACK;
                        else
                           rom_read  <= '1';
                           bus_state <= B_ROM_REQ;
                        end if;
                     else
                        if is_gid then
                           -- 1, 1, 0, 1 on bit 15, one step per read (gayle.v)
                           rdata     <= (others => '0');
                           rdata(15) <= not g_id_cnt(1) or g_id_cnt(0);
                           g_id_cnt  <= g_id_cnt + 1;
                        elsif is_greg then
                           rdata <= (others => '0');
                           case a(13 downto 12) is
                              when "00"   => rdata <= (g_cs_mask(5) or intrq) & g_cs_mask(4 downto 0) &
                                                      g_cs & x"00";
                              --when "01"   => rdata(15) <= intrq;
                              when "01"   => rdata(15) <= g_irq;
                              when "10"   => rdata(15) <= g_intena;
                              when others => rdata(15 downto 12) <= g_cfg;
                           end case;
                        end if;
                        if is_dma then
                           case a(3 downto 1) is
                              when "000"  => rdata <= x"444D";             -- 'DM'
                              when "001"  => rdata <= x"0001";             -- version
                              when "010"  => rdata <= dm_ahi;
                              when "011"  => rdata <= dm_alo;
                              when "100"  => rdata <= (others => '0');
                                             if dm_st /= DM_IDLE then rdata(15) <= '1'; end if;
                                             rdata(14) <= dm_err;
                                             rdata(8 downto 0) <= std_logic_vector(dm_left(16 downto 8));
                              when others => rdata <= std_logic_vector(dm_left(15 downto 0));
                           end case;
                        end if;
                        if (is_tf or is_ctl) and present then
                           if is_ctl then
                              if reg = 6 then rdata <= rd8(status); ev_alt := true; end if;   -- alternate status
                           else
                              case reg is
                                 when 0 =>
                                    -- (Megamiga 0.7: data_read, shared with the DMA,
                                    -- which owns the data register while it runs)
                                    if status(C_DRQ) = '1' and phase_wr = '0' and dm_st = DM_IDLE then
                                       data_read(w16);
                                       rdata <= w16;
                                    else
                                       rdata <= (others => '0');
                                    end if;
                                 when 1 => rdata <= rd8(error);
                                 when 2 => rdata <= rd8(tf_scnt);
                                 when 3 => rdata <= rd8(tf_lba0);
                                 when 4 => rdata <= rd8(tf_lba1);
                                 when 5 => rdata <= rd8(tf_lba2);
                                 when 6 => rdata <= rd8(tf_devh);
                                 when others =>
                                    rdata <= rd8(status);
                                    ev_stat := true;
                                    intrq <= '0';            -- reading the status clears INTRQ
                              end case;
                           end if;
                        end if;
                        ready     <= '1';
                        bus_state <= B_ACK;
                     end if;
                  else
                     -------------------------------------------------------------- writes
                     if uds_n_i = '0' then
                        ide_enabled <= '1';          -- RIPPLE: the first write maps the IDE in
                     end if;
                     if is_gid then
                        g_id_cnt <= (others => '0');
                     elsif is_greg then
                        case a(13 downto 12) is
                           when "00"   => g_cs_mask <= data_i(15 downto 10);
                                          g_cs      <= data_i(9 downto 8);
                           when "10"   => g_intena  <= data_i(15);
                           when "11"   => g_cfg     <= data_i(15 downto 12);
                           -- $DA9000: a 0 in bit 15 acknowledges the IDE interrupt (real
                           -- Gayle: scsi.device / Linux write 0x7C), a 1 changes nothing
                           --when others => null;      -- $DA9000: writes ignored (gayle.v)
                           when others => if data_i(15) = '0' then
                                             if g_irq = '1' then ev_ack := true; end if;
                                             g_irq <= '0';
                                          end if;
                        end case;
                     end if;
                     if is_dma then
                        case a(3 downto 1) is
                           when "010"  => if dm_st = DM_IDLE then dm_ahi <= data_i; end if;
                           when "011"  => if dm_st = DM_IDLE then dm_alo <= data_i; end if;
                           when "100"  =>
                              if data_i(14) = '1' then
                                 dm_abort := true;
                              elsif dm_st = DM_IDLE then
                                 dm_start := true;
                                 dm_dir   <= data_i(15);
                                 if data_i(8 downto 0) = "000000000" then
                                    dm_cnt <= to_unsigned(256, 9);
                                 else
                                    dm_cnt <= unsigned(data_i(8 downto 0));
                                 end if;
                              end if;
                           when others => null;
                        end case;
                     end if;
                     if is_tf then
                        case reg is
                           when 0 =>
                              -- (Megamiga 0.7: data_write, shared with the DMA)
                              if present and status(C_DRQ) = '1' and phase_wr = '1' and dm_st = DM_IDLE then
                                 data_write(data_i);
                              end if;
                           when 6 =>
                              tf_devh <= byte;       -- always: it selects master/slave
                           when 7 =>
                              if present and status(C_BSY) = '0' then
                                 tf_cmd  <= byte;
                                 ev_cmd  := true;
                                 intrq   <= '0';
                                 blk_more <= '0';
                                 status  <= C_ST_BUSY;
                                 error   <= x"00";
                                 dly_cmd <= C_EVT_DELAY;
                              end if;
                           when others =>
                              if status(C_BSY) = '0' then
                                 case reg is
                                    when 1 => tf_feat <= byte;
                                    when 2 => tf_scnt <= byte;
                                    when 3 => tf_lba0 <= byte;
                                    when 4 => tf_lba1 <= byte;
                                    when 5 => tf_lba2 <= byte;
                                    when others => null;
                                 end case;
                              end if;
                        end case;
                     elsif is_ctl and reg = 6 then   -- device control: SRST bit 2, nIEN bit 1
                        srst <= byte(2);
                        nien <= byte(1);
                        if byte(2) = '1' then
                           status   <= C_ST_BUSY;
                           blk_more <= '0';
                        elsif srst = '1' then
                           device_reset;
                        end if;
                     end if;
                     ready     <= '1';
                     bus_state <= B_ACK;
                  end if;
               end if;

            when B_ROM_REQ =>
               if rom_avm_waitrequest_i = '0' then
                  rom_read  <= '0';
                  bus_state <= B_ROM_WAIT;
               end if;

            when B_ROM_WAIT =>
               if rom_avm_readdatavalid_i = '1' then
                  rom_c_valid <= '1';
                  rom_c_addr  <= lat_addr(15 downto 2);
                  rom_c_data  <= rom_avm_readdata_i;
                  rdata       <= (rom_avm_readdata_i(7 downto 0) & x"FF") when lat_addr(1) = '0' else
                                 (rom_avm_readdata_i(15 downto 8) & x"FF");
                  ready       <= '1';
                  bus_state   <= B_ACK;
               end if;

            when B_ACK =>
               -- hold DTACK until the cycle ends (AS negated or the direction changed)
               if sel_i = '0' or rw_i /= ack_rw then
                  ready     <= '0';
                  bus_state <= B_IDLE;
               end if;
         end case;

         -- the IDE data stream: words the CPU took from what was sent ahead count as data
         -- register reads (the island never sends this together with a bus cycle; a sector
         -- end only after its last word, which the island does not pair with another)
         if n_cons /= 0 and status(C_DRQ) = '1' and phase_wr = '0' and e_mode = EM_READ then
            ptr      <= ptr + n_cons(7 downto 0);
            ev_word  := true;
            ev_words := n_cons(1 downto 0);
            if ('0' & ptr) + n_cons >= 256 then
               e_sect := true;
            end if;
         end if;

         ---------------------------------------------------------------------------------
         -- IDE DMA (Megamiga 0.7, see the header)
         ---------------------------------------------------------------------------------
         dm_ov := dm_out;
         if dm_out = '1' and dm_ack_i = dm_req then
            dm_ov := '0';                           -- the SDRAM access is done
         end if;
         dm_nv := dm_nxt_v;
         case dm_st is
            when DM_IDLE =>
               if dm_start then
                  dm_err <= '0';
                  dm_st  <= DM_CHECK;
               end if;

            when DM_CHECK =>                        -- the first and the last long of the range
               dm_aa := unsigned(std_logic_vector'(dm_ahi & dm_alo));
               dm_ae := dm_aa + (dm_cnt & "000000000") - 4;
               dm_left   <= dm_cnt & x"00";
               dm_rqleft <= dm_cnt & "0000000";
               dm_half   <= '0';
               dm_qn     <= (others => '0');
               dm_gap    <= '0';
               dm_nv     := '0';                -- (nothing of an earlier transfer is left)
               if dm_aa(1 downto 0) /= "00" then
                  dm_err <= '1';
                  dm_st  <= DM_IDLE;
               -- Megamiga 0.7: + the 32 MB Zorro III board (the upper row halves, '1' & [24:2])
               elsif fmap_z3b_i = '1' and dm_aa(31 downto 25) = unsigned(fmap_z3bbase_i) and
                     dm_ae(31 downto 25) = unsigned(fmap_z3bbase_i) then
                  dm_z3  <= '0';
                  dm_z3b <= '1';
                  dm_a   <= '1' & dm_aa(24 downto 2);
                  dm_st  <= DM_RUN;
               elsif fmap_z3_i = '1' and dm_aa(31 downto 24) = unsigned(fmap_z3base_i) and
                     dm_ae(31 downto 24) = unsigned(fmap_z3base_i) then
                  dm_z3  <= '1';
                  dm_z3b <= '0';
                  --dm_a  <= '1' & dm_aa(23 downto 2);
                  dm_a   <= "01" & dm_aa(23 downto 2);
                  dm_st  <= DM_RUN;
               elsif fmap_z2_i = '1' and f_z2(dm_aa, fmap_ar3_i) and f_z2(dm_ae, fmap_ar3_i) then
                  dm_z3  <= '0';
                  dm_z3b <= '0';
                  --dm_a  <= "01" & dm_aa(22 downto 2);
                  dm_a   <= "001" & dm_aa(22 downto 2);
                  dm_st <= DM_RUN;
               else
                  dm_err <= '1';                    -- not (all) Fast RAM
                  dm_st  <= DM_IDLE;
               end if;

            when DM_RUN =>
               if dm_dir = '0' then
                  -------------------------------------------------- card -> memory
                  if dm_ov = '0' and dm_nv = '1' then
                     dm_we  <= '1';
                     dm_ra  <= std_logic_vector(dm_a);
                     dm_wd  <= dm_nxt;
                     dm_req <= not dm_req;
                     dm_step(1);
                     dm_ov  := '1';
                     dm_nv  := '0';
                  end if;
                  dm_avail := status(C_DRQ) = '1' and phase_wr = '0' and present;
                  if dm_avail then dm_ok_d <= '1'; else dm_ok_d <= '0'; end if;
                  if dm_left /= 0 and dm_avail and dm_ok_d = '1' and dm_gap = '0' and dm_nv = '0' then
                     data_read(w16);
                     dm_gap  <= '1';
                     dm_left <= dm_left - 1;
                     if dm_half = '0' then
                        dm_hi   <= w16;
                        dm_half <= '1';
                     else
                        dm_nxt  <= dm_hi & w16;
                        dm_nv   := '1';
                        dm_half <= '0';
                     end if;
                  else
                     dm_gap <= '0';
                  end if;
                  -- done, or stopped (dm_err): once the last long is written
                  if (dm_left = 0 or dm_err = '1') and dm_nv = '0' and dm_ov = '0' then
                     dm_st <= DM_IDLE;
                  end if;
               else
                  -------------------------------------------------- memory -> card
                  if dm_out = '1' and dm_ov = '0' and dm_we = '0' then
                     -- the read is back: the 8 bytes holding dm_ra, from dm_ra's long on
                     if dm_ra(3) = '0' then
                        dm_q(0) <= dm_rdata_i(127 downto 112); dm_q(1) <= dm_rdata_i(111 downto 96);
                        dm_q(2) <= dm_rdata_i(95 downto 80);   dm_q(3) <= dm_rdata_i(79 downto 64);
                     else
                        dm_q(0) <= dm_rdata_i(63 downto 48);   dm_q(1) <= dm_rdata_i(47 downto 32);
                        dm_q(2) <= dm_rdata_i(31 downto 16);   dm_q(3) <= dm_rdata_i(15 downto 0);
                     end if;
                     if dm_ra(2) = '1' or dm_rqleft = 1 then
                        dm_n := "01";
                     else
                        dm_n := "10";
                     end if;
                     if dm_ra(2) = '1' then dm_qi <= "10"; else dm_qi <= "00"; end if;
                     dm_qn     <= resize(dm_n & '0', 3);
                     dm_rqleft <= dm_rqleft - dm_n;
                     dm_step(to_integer(dm_n));
                  elsif dm_qn /= 0 then
                     if status(C_DRQ) = '1' and phase_wr = '1' and present then
                        data_write(dm_q(to_integer(dm_qi)));
                        dm_qi   <= dm_qi + 1;
                        dm_qn   <= dm_qn - 1;
                        dm_left <= dm_left - 1;
                     end if;
                  elsif dm_ov = '0' and dm_rqleft /= 0 then
                     dm_we  <= '0';
                     dm_ra  <= std_logic_vector(dm_a);
                     dm_req <= not dm_req;
                     dm_ov  := '1';
                  end if;
                  if (dm_left = 0 or dm_err = '1') and dm_ov = '0' then
                     dm_st <= DM_IDLE;
                  end if;
               end if;
               -- the command ended (or failed) before the last word: stop (no more words come;
               -- what was taken is still written, then the DMA ends with the error bit)
               if dm_left /= 0 and status(C_BSY) = '0' and status(C_DRQ) = '0' then
                  dm_err <= '1';
               end if;
         end case;
         if dm_abort then
            dm_st <= DM_IDLE;
         end if;
         dm_out   <= dm_ov;
         dm_nxt_v <= dm_nv;

         ---------------------------------------------------------------------------------
         -- sector engine: command taken, sectors, completion
         ---------------------------------------------------------------------------------
         if m_acc_s /= m_acc_seen then
            m_acc_seen <= m_acc_s;
            if status(C_BSY) = '1' and e_mode = EM_NONE then
               if tf_scnt = x"00" then
                  e_left <= to_unsigned(256, 9);
               else
                  e_left <= resize(unsigned(tf_scnt), 9);
               end if;
               e_slot     <= (others => '0');
               ptr        <= (others => '0');
               pf_clr     := true;
               e_err_pend <= '0';
               -- Megamiga 0.7: READ/WRITE MULTIPLE in blocks of the unit's multiple count
               -- (the engine takes them only for a unit with a count), else blocks of 1
               e_bpos     <= (others => '0');
               blk_more   <= '0';
               e_bsize    <= x"01";
               if tf_cmd = x"C4" or tf_cmd = x"C5" then
                  if tf_devh(4) = '0' and m_mult0 /= x"00" then
                     e_bsize <= unsigned(m_mult0);
                  elsif tf_devh(4) = '1' and m_mult1 /= x"00" then
                     e_bsize <= unsigned(m_mult1);
                  end if;
               end if;
               if m_accwr_s = '1' then
                  e_mode   <= EM_WRITE;
                  va       := to_unsigned(C_RING, C_RING_LOG2 + 1);
                  status   <= C_ST_DRQ;
                  phase_wr <= '1';
               else
                  e_mode   <= EM_READ;
                  va       := (others => '0');
                  phase_wr <= '0';
               end if;
            end if;
         end if;

         if m_fin_s /= m_fin_seen then
            m_fin_seen <= m_fin_s;
            if e_mode = EM_WRITE then
               if m_finerr_s = '1' then
                  status <= C_ST_ERR;
                  error  <= x"40";                -- UNC
               else
                  status <= C_ST_READY;
               end if;
               e_mode   <= EM_NONE;
               blk_more <= '0';
               e_irq    := true;                  -- WRITE complete
            elsif e_mode = EM_READ and m_finerr_s = '1' then
               e_err_pend <= '1';
            end if;
         end if;

         if e_sect then
            -- the CPU read (read) or filled (write) the sector of slot e_slot
            e_slot     <= e_slot + 1;
            m_free_tgl <= not m_free_tgl;
            va         := va - 1;
            e_left     <= e_left - 1;
            -- the block (MULTIPLE; else every sector is one): blk_more while the next
            -- sector belongs to the same block
            if e_bpos + 1 = e_bsize or e_left = 1 then
               e_bpos   <= (others => '0');
               blk_more <= '0';
            else
               e_bpos   <= e_bpos + 1;
               blk_more <= '1';
            end if;
            if e_left = 1 then
               if e_mode = EM_READ then
                  status <= C_ST_READY;           -- all data delivered
                  e_mode <= EM_NONE;
               else
                  status <= C_ST_BUSY;            -- until the last sector is on the card
               end if;
            elsif va /= 0 and not (e_mode = EM_READ and e_err_pend = '1') then
               -- DRQ stays, ptr wrapped to 0: the next sector (read or write); INTRQ
               -- only when it starts a block
               --e_irq := true;
               e_irq := e_bpos + 1 = e_bsize;
            else
               status <= C_ST_BUSY;
            end if;
         elsif e_mode = EM_READ and status(C_BSY) = '1' then
            if e_err_pend = '1' then
               status   <= C_ST_ERR;
               error    <= x"40";                 -- UNC
               e_mode   <= EM_NONE;
               blk_more <= '0';                   -- (releases a held data access)
               e_irq    := true;
            elsif va /= 0 then
               status   <= C_ST_DRQ;
               ptr      <= (others => '0');
               pf_clr   := true;
               phase_wr <= '0';
               --e_irq    := true;                -- a block for the CPU
               e_irq    := blk_more = '0';        -- a block for the CPU (not within one)
            end if;
         elsif e_mode = EM_WRITE and status(C_BSY) = '1' and e_left /= 0 and va /= 0 then
            status   <= C_ST_DRQ;
            ptr      <= (others => '0');
            pf_clr   := true;
            phase_wr <= '1';
            --e_irq    := true;                   -- room for the next block
            e_irq    := blk_more = '0';           -- room for the next block (not within one)
         end if;
         e_avail <= va;
         -- the read-ahead: words sent beyond ptr (a consume moves ptr, not what was sent)
         if pf_clr then
            pf_off <= (others => '0');
         elsif pf_push then
            pf_off <= pf_off + 1 - n_cons;
         else
            pf_off <= pf_off - n_cons;
         end if;
         -- Gayle mode: the engine's commands raise INTRQ like the firmware's commits (the
         -- rules of ide.cpp): each block for the CPU of a READ, each further block of a WRITE
         -- (not its first DRQ, set when the engine took the command), the end of a WRITE
         -- and an error. The end of a READ raises none: its last block ends the command.
         -- (Assigned after the bus cycle above, so it wins over a status read's clear in
         -- the same clock: it is a new event.)
         if e_irq and nien = '0' then
            intrq <= '1';
         end if;
         -- Gayle: INTRQ rising sets the interrupt latch (after the acknowledge above: a
         -- new interrupt in the same clock wins); a status read clears only INTRQ, so an
         -- INTRQ raised at once for the next block and cleared by the host's status read
         -- before the interrupt server ran is not lost
         intrq_d <= intrq;
         if intrq = '1' and intrq_d = '0' then
            g_irq <= '1';
            ev_irq := true;
         end if;

         -- diagnostics: free-running counters (never reset), snapshot on request
         dcnt(8) <= dcnt(8) + 1;
         if ev_cmd then
            dcnt(0) <= dcnt(0) + 1;
            dcnt(11)(15 downto 0) <= unsigned(tf_scnt) & unsigned(byte);
            if byte = x"C4" or byte = x"C5" then
               dcnt(11)(31 downto 16) <= dcnt(11)(31 downto 16) + 1;
            end if;
         end if;
         --if ev_word then dcnt(1) <= dcnt(1) + 1; end if;
         if ev_words /= 0 then
            dcnt(1) <= dcnt(1) + ev_words;           -- words the island took
         elsif ev_word then
            dcnt(1) <= dcnt(1) + 1;
         end if;
         if ev_irq  then dcnt(2) <= dcnt(2) + 1; end if;
         if ev_ack  then dcnt(3) <= dcnt(3) + 1; end if;
         if g_irq = '1' then dcnt(4) <= dcnt(4) + 1; end if;
         if ev_hold then dcnt(5) <= dcnt(5) + 1; end if;
         if status(C_BSY) = '1' then dcnt(6) <= dcnt(6) + 1; end if;
         if d_wait = '1' then dcnt(7) <= dcnt(7) + 1; end if;
         if ev_stat then dcnt(9) <= dcnt(9) + 1; end if;
         if ev_alt  then dcnt(10) <= dcnt(10) + 1; end if;
         dcnt(12) <= unsigned(dbg_cpu_i(63 downto 32));
         dcnt(13) <= unsigned(dbg_cpu_i(31 downto 0));
         if ev_irq then
            d_wait <= '1';
         elsif ev_word or ev_cmd then
            d_wait <= '0';
         end if;
         m_dreq_d <= q_dreq;
         m_dreq_s <= m_dreq_d;
         if m_dreq_s /= m_dreq_seen then
            m_dreq_seen <= m_dreq_s;
            dsnap       <= dcnt;
         end if;

         if rst_i = '1' then
            bus_state   <= B_IDLE;
            ready       <= '0';
            rom_read    <= '0';
            rom_c_valid <= '0';
            if G_RIPPLE_MAP then ide_enabled <= '0'; end if;   -- (ripple-map: stays mapped in otherwise)
            srst        <= '0';
            nien        <= '0';
            g_intena    <= '0';
            g_irq       <= '0';
            g_cs_mask   <= (others => '0');
            g_cs        <= (others => '0');
            g_cfg       <= (others => '0');
            g_id_cnt    <= (others => '0');
            tf_feat <= (others => '0'); tf_scnt <= (others => '0'); tf_lba0 <= (others => '0');
            tf_lba1 <= (others => '0'); tf_lba2 <= (others => '0'); tf_cmd  <= (others => '0');
            device_reset;
            dm_st    <= DM_IDLE;               -- (dm_out stays: an access in flight ends)
            dm_nxt_v <= '0';
            dm_err   <= '0';
         end if;
      end if;
   end process bus_proc;

   wr_buf_proc : process (clk_i)
   begin
      if rising_edge(clk_i) then
         if wb_we = '1' then
            wr_buf(to_integer(wb_addr)) <= wb_data;
         end if;
      end if;
   end process wr_buf_proc;

   ---------------------------------------------------------------------------------------
   -- Clock domain crossings (both directions: slowly changing values plus toggles; the
   -- toggles follow their payload, see the header)
   ---------------------------------------------------------------------------------------

   i_cdc_to_core : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => 84,
         G_REGISTER_SRC => true
      )
      port map (
         src_clk_i                => qnice_clk_i,
         src_data_i( 7 downto  0) => q_nstat,
         src_data_i(15 downto  8) => q_nerr,
         src_data_i(23 downto 16) => q_nflags,
         src_data_i(31 downto 24) => q_nscnt,
         src_data_i(39 downto 32) => q_nlba0,
         src_data_i(47 downto 40) => q_nlba1,
         src_data_i(55 downto 48) => q_nlba2,
         src_data_i(63 downto 56) => q_ndevh,
         src_data_i(64)           => q_ctrl(0),
         src_data_i(65)           => q_ctrl(1),
         src_data_i(66)           => q_commit,
         src_data_i(67)           => q_ctrl(2),
         src_data_i(75 downto 68) => q_mult0,
         src_data_i(83 downto 76) => q_mult1,
         dst_clk_i                => clk_i,
         dst_data_o( 7 downto  0) => m_nstat,
         dst_data_o(15 downto  8) => m_nerr,
         dst_data_o(23 downto 16) => m_nflags,
         dst_data_o(31 downto 24) => m_nscnt,
         dst_data_o(39 downto 32) => m_nlba0,
         dst_data_o(47 downto 40) => m_nlba1,
         dst_data_o(55 downto 48) => m_nlba2,
         dst_data_o(63 downto 56) => m_ndevh,
         dst_data_o(64)           => m_present,
         dst_data_o(65)           => m_board_ena,
         dst_data_o(66)           => m_commit_tgl,
         dst_data_o(67)           => m_present1,
         dst_data_o(75 downto 68) => m_mult0,
         dst_data_o(83 downto 76) => m_mult1
      ); -- i_cdc_to_core

   i_cdc_to_qnice : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => 60,
         G_REGISTER_SRC => true
      )
      port map (
         src_clk_i                => clk_i,
         src_data_i( 7 downto  0) => tf_cmd,
         src_data_i(15 downto  8) => tf_feat,
         src_data_i(23 downto 16) => tf_scnt,
         src_data_i(31 downto 24) => tf_lba0,
         src_data_i(39 downto 32) => tf_lba1,
         src_data_i(47 downto 40) => tf_lba2,
         src_data_i(55 downto 48) => tf_devh,
         src_data_i(56)           => evt_cmd,
         src_data_i(57)           => evt_buf,
         src_data_i(58)           => evt_rst,
         src_data_i(59)           => evt_ack,
         dst_clk_i                => qnice_clk_i,
         dst_data_o(55 downto  0) => q_tf,
         dst_data_o(59 downto 56) => q_events
      ); -- i_cdc_to_qnice

   -- diagnostics snapshot (changes only on a request: cdc_stable passes it)
   dsnap_gen : for i in 0 to 13 generate
      dsnap_v(32 * i + 31 downto 32 * i) <= std_logic_vector(dsnap(i));
   end generate dsnap_gen;

   i_cdc_diag : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => 448,
         G_REGISTER_SRC => false
      )
      port map (
         src_clk_i  => clk_i,
         src_data_i => dsnap_v,
         dst_clk_i  => qnice_clk_i,
         dst_data_o => q_dsnap_v
      ); -- i_cdc_diag

   ---------------------------------------------------------------------------------------
   -- Sector engine (QNICE clock) and its rings
   ---------------------------------------------------------------------------------------

   -- read ring: the engine writes (QNICE clock), the CPU reads (core clock)
   --rr_addr <= std_logic_vector(e_slot) & std_logic_vector(ptr);
   -- Megamiga 0.7: the IDE data stream reads ahead while ids_rdy_i; a bus cycle of the board
   -- comes at least two clocks after ids_rdy_i went low, so it reads the word at ptr
   rr_addr <= std_logic_vector(e_slot) & std_logic_vector(ptr + pf_off(7 downto 0)) when ids_rdy_i = '1' and dm_st = DM_IDLE else
              std_logic_vector(e_slot) & std_logic_vector(ptr);
   ids_we_o   <= ids_we;
   ids_data_o <= rr_q;
   ids_last_o <= ids_last;

   q_mult0_nz <= '1' when q_mult0 /= x"00" else '0';
   q_mult1_nz <= '1' when q_mult1 /= x"00" else '0';

   i_rring : entity work.tdp_ram
      generic map (
         ADDR_WIDTH => C_RING_LOG2 + 8,
         DATA_WIDTH => 16
      )
      port map (
         clock_a   => qnice_clk_i,
         address_a => q_rr_addr,
         data_a    => q_rr_data,
         wren_a    => q_rr_we,
         q_a       => open,
         clock_b   => clk_i,
         address_b => rr_addr,
         data_b    => (others => '0'),
         wren_b    => '0',
         q_b       => rr_q
      ); -- i_rring

   -- write ring: the CPU writes (core clock), the engine reads (QNICE clock)
   i_wring : entity work.tdp_ram
      generic map (
         ADDR_WIDTH => C_RING_LOG2 + 8,
         DATA_WIDTH => 16
      )
      port map (
         clock_a   => clk_i,
         address_a => wr_addr,
         data_a    => wb_data,
         wren_a    => wr_we,
         q_a       => open,
         clock_b   => qnice_clk_i,
         address_b => q_wr_addr,
         data_b    => (others => '0'),
         wren_b    => '0',
         q_b       => q_wr_q
      ); -- i_wring

   -- the extent maps: the firmware writes (window 1), the engine reads
   i_map : entity work.tdp_ram
      generic map (
         ADDR_WIDTH => 12,
         DATA_WIDTH => 16
      )
      port map (
         clock_a   => qnice_clk_i,
         address_a => q_map_wa,
         data_a    => q_map_wd,
         wren_a    => q_map_we,
         q_a       => open,
         clock_b   => qnice_clk_i,
         address_b => q_map_addr,
         data_b    => (others => '0'),
         wren_b    => '0',
         q_b       => q_map_q
      ); -- i_map

   -- the core side's free toggle into the QNICE domain
   q_sync_proc : process (qnice_clk_i)
   begin
      if rising_edge(qnice_clk_i) then
         q_free_d <= m_free_tgl;
         q_free_s <= q_free_d;
         -- writes captured on the falling edge, applied on the rising one
         q_map_we <= q_map_we_f;
         q_cfg_wr <= q_cfg_wr_f;
      end if;
   end process q_sync_proc;

   i_engine : entity work.ide_engine
      generic map (
         G_RING_LOG2 => C_RING_LOG2
      )
      port map (
         clk_i        => qnice_clk_i,
         rst_i        => qnice_rst_i,
         tf_i         => q_tf,
         cmd_tgl_i    => q_events(0),
         rst_tgl_i    => q_events(2),
         fw_cmd_tgl_o => q_fw_cmd,
         cfg_mode0_i  => q_mode0(1 downto 0),
         cfg_mode1_i  => q_mode1(1 downto 0),
         cfg_slot0_i  => q_mode0(2),
         cfg_slot1_i  => q_mode1(2),
         cfg_mult0_i  => q_mult0_nz,
         cfg_mult1_i  => q_mult1_nz,
         cfg_geom0_i  => q_geom0,
         cfg_geom1_i  => q_geom1,
         cfg_skip0_i  => q_skip0,
         cfg_skip1_i  => q_skip1,
         cfg_sects0_i => q_sects0,
         cfg_sects1_i => q_sects1,
         cfg_base0_i  => q_base0,
         cfg_base1_i  => q_base1,
         cfg_shift0_i => q_shift0,
         cfg_shift1_i => q_shift1,
         cfg_wr_i     => q_cfg_wr,
         map_addr_o   => q_map_addr,
         map_data_i   => q_map_q,
         acc_tgl_o    => q_acc,
         acc_wr_o     => q_acc_wr,
         rdy_tgl_o    => q_rdy,
         fin_tgl_o    => q_fin,
         fin_err_o    => q_fin_err,
         free_tgl_i   => q_free_s,
         rring_we_o   => q_rr_we,
         rring_addr_o => q_rr_addr,
         rring_data_o => q_rr_data,
         wring_addr_o => q_wr_addr,
         wring_data_i => q_wr_q,
         st_acc_o     => q_st_acc,
         st_fwd_o     => q_st_fwd,
         st_err_o     => q_st_err,
         fwd_last_o   => q_fwd_last,
         busy_o       => q_eng_busy,
         sd_slot_o    => sd_slot_o,
         sd_ready_i   => sd_ready_i,
         sd_gnt_i     => sd_gnt_i,
         sd_start_o   => sd_start_o,
         sd_write_o   => sd_write_o,
         sd_addr_o    => sd_addr_o,
         sd_count_o   => sd_count_o,
         sd_limit_o   => sd_limit_o,
         sd_abort_o   => sd_abort_o,
         sd_busy_i    => sd_busy_i,
         sd_done_i    => sd_done_i,
         sd_error_i   => sd_error_i,
         sd_blk_i     => sd_blk_i,
         sd_rd_we_i   => sd_rd_we_i,
         sd_rd_blk_i  => sd_rd_blk_i,
         sd_rd_idx_i  => sd_rd_idx_i,
         sd_rd_data_i => sd_rd_data_i,
         sd_wr_blk_i  => sd_wr_blk_i,
         sd_wr_idx_i  => sd_wr_idx_i,
         sd_wr_data_o => sd_wr_data_o
      ); -- i_engine

   ---------------------------------------------------------------------------------------
   -- Firmware interface (QNICE clock)
   ---------------------------------------------------------------------------------------

   q_bufaddr    <= unsigned(qnice_addr_i(7 downto 0));
   q_win0       <= '1' when qnice_addr_i(27 downto 12) = x"0000" else '0';
   q_win1       <= '1' when qnice_addr_i(27 downto 12) = x"0001" else '0';
   q_reg_ce     <= qnice_ce_i and q_win0;

   -- the M2M CSR in window 0xFFFF: answers READY as soon as the Shell reports the file
   i_qnice_csr : entity work.qnice_csr
      generic map (
         G_ERROR_STRINGS => C_ERROR_STRINGS
      )
      port map (
         qnice_clk_i          => qnice_clk_i,
         qnice_rst_i          => qnice_rst_i,
         qnice_addr_i         => qnice_addr_i,
         qnice_data_i         => qnice_data_i,
         qnice_ce_i           => qnice_ce_i,
         qnice_we_i           => qnice_we_i,
         qnice_data_o         => q_csr_data,
         qnice_wait_o         => q_csr_wait,
         qnice_csr_o          => q_csr,
         qnice_req_status_o   => q_req_status,
         qnice_req_length_o   => open,
         qnice_resp_status_i  => q_resp_status,
         qnice_resp_error_i   => x"0",
         qnice_resp_address_i => (others => '0')
      ); -- i_qnice_csr

   q_resp_status <= C_CSR_RESP_READY when q_req_status = C_CSR_REQ_OK else C_CSR_RESP_IDLE;

   q_csr_st     <= '1' when q_csr = '1' and unsigned(qnice_addr_i(11 downto 0)) = C_LST_STATUS else '0';
   qnice_data_o <= x"000" & q_lst(to_integer(unsigned(qnice_line_i))) when q_csr_st = '1' else
                   q_csr_data when q_csr = '1' else q_rd;
   qnice_wait_o <= q_csr_wait when q_csr = '1' else '0';

   p_lst : process (qnice_clk_i)
   begin
      if falling_edge(qnice_clk_i) then
         if qnice_ce_i = '1' and qnice_we_i = '1' and q_csr_st = '1' then
            q_lst(to_integer(unsigned(qnice_line_i))) <= qnice_data_i(3 downto 0);
         end if;
      end if;
   end process p_lst;

   qnice_write_proc : process (qnice_clk_i)
   begin
      if falling_edge(qnice_clk_i) then
         q_map_we_f <= '0';
         q_cfg_wr_f <= '0';
         if qnice_ce_i = '1' and qnice_we_i = '1' and q_win1 = '1' then
            q_map_we_f <= '1';
            q_map_wa   <= qnice_addr_i(11 downto 0);
            q_map_wd   <= qnice_data_i;
         end if;
         if q_reg_ce = '1' and qnice_we_i = '1' then
            if qnice_addr_i(8) = '0' then
               rd_buf(to_integer(q_bufaddr)) <= qnice_data_i;
            else
               case qnice_addr_i(7 downto 0) is
                  when x"10" => q_nstat  <= qnice_data_i(7 downto 0);
                  when x"11" => q_nerr   <= qnice_data_i(7 downto 0);
                  when x"12" => q_nflags <= qnice_data_i(7 downto 0);
                  when x"13" => q_nscnt  <= qnice_data_i(7 downto 0);
                  when x"14" => q_nlba0  <= qnice_data_i(7 downto 0);
                  when x"15" => q_nlba1  <= qnice_data_i(7 downto 0);
                  when x"16" => q_nlba2  <= qnice_data_i(7 downto 0);
                  when x"17" => q_ndevh  <= qnice_data_i(7 downto 0);
                  when x"18" => q_ctrl   <= qnice_data_i(2 downto 0);
                  when x"1F" => q_commit <= not q_commit;
                  when x"34" => q_dreq   <= not q_dreq;   -- diagnostics snapshot
                  when x"20" => q_mode0  <= qnice_data_i(2 downto 0);
                  when x"21" => q_sects0(15 downto 0)  <= qnice_data_i;
                  when x"22" => q_sects0(31 downto 16) <= qnice_data_i;
                  when x"23" => q_base0(15 downto 0)   <= qnice_data_i;
                  when x"24" => q_base0(31 downto 16)  <= qnice_data_i;
                  when x"25" => q_shift0 <= qnice_data_i(2 downto 0);
                  when x"26" => q_mult0  <= qnice_data_i(7 downto 0);
                  when x"27" => q_geom0  <= qnice_data_i;
                  when x"28" => q_mode1  <= qnice_data_i(2 downto 0);
                  when x"29" => q_sects1(15 downto 0)  <= qnice_data_i;
                  when x"2A" => q_sects1(31 downto 16) <= qnice_data_i;
                  when x"2B" => q_base1(15 downto 0)   <= qnice_data_i;
                  when x"2C" => q_base1(31 downto 16)  <= qnice_data_i;
                  when x"2D" => q_shift1 <= qnice_data_i(2 downto 0);
                  when x"2E" => q_mult1  <= qnice_data_i(7 downto 0);
                  when x"2F" => q_geom1  <= qnice_data_i;
                  -- Megamiga 0.7: the blocks in front of the image (the firmware's virtual
                  -- RDB); the firmware reads them back to know the engine has them
                  when x"38" => q_skip0  <= qnice_data_i;
                  when x"39" => q_skip1  <= qnice_data_i;
                  when others => null;
               end case;
               if qnice_addr_i(7 downto 4) = x"2" or qnice_addr_i(7 downto 1) = "0011100" then
                  q_cfg_wr_f <= '1';
               end if;
            end if;
         end if;
         if qnice_rst_i = '1' then
            q_ctrl  <= "000";
            q_mode0 <= "000";
            q_mode1 <= "000";
            q_mult0 <= (others => '0');
            q_mult1 <= (others => '0');
            q_geom0 <= (others => '0');
            q_geom1 <= (others => '0');
            q_skip0 <= (others => '0');
            q_skip1 <= (others => '0');
         end if;
      end if;
   end process qnice_write_proc;

   -- Read data is registered on the falling edge (address stable then, data consumed at
   -- the following rising edge, no wait states): the QNICE device data path into the
   -- CPU only sees one flip-flop - the pattern of physical_fdd_diag (WIP-V2-A5), which
   -- keeps the half-period qnice_dev_data_o cone short.
   -- gayle_i is static (a profile change cold-boots the Amiga): two flip-flops suffice
   q_gayle_proc : process (qnice_clk_i)
   begin
      if rising_edge(qnice_clk_i) then
         q_gayle_s0 <= gayle_i;
         q_gayle    <= q_gayle_s0;
      end if;
   end process q_gayle_proc;

   qnice_read_proc : process (qnice_clk_i)
      variable d : std_logic_vector(15 downto 0);
   begin
      if falling_edge(qnice_clk_i) then
         d := (others => '0');
         if qnice_addr_i(8) = '0' then
            d := wr_buf(to_integer(q_bufaddr));
         else
            case qnice_addr_i(7 downto 0) is
               when x"00" => d(3 downto 0) := q_events(3 downto 1) & q_fw_cmd;
               when x"01" => d(7 downto 0) := q_tf( 7 downto  0);
               when x"02" => d(7 downto 0) := q_tf(15 downto  8);
               when x"03" => d(7 downto 0) := q_tf(23 downto 16);
               when x"04" => d(7 downto 0) := q_tf(31 downto 24);
               when x"05" => d(7 downto 0) := q_tf(39 downto 32);
               when x"06" => d(7 downto 0) := q_tf(47 downto 40);
               when x"07" => d(7 downto 0) := q_tf(55 downto 48);
               when x"10" => d(7 downto 0) := q_nstat;
               when x"11" => d(7 downto 0) := q_nerr;
               when x"12" => d(7 downto 0) := q_nflags;
               when x"13" => d(7 downto 0) := q_nscnt;
               when x"14" => d(7 downto 0) := q_nlba0;
               when x"15" => d(7 downto 0) := q_nlba1;
               when x"16" => d(7 downto 0) := q_nlba2;
               when x"17" => d(7 downto 0) := q_ndevh;
               when x"18" => d(2 downto 0) := q_ctrl;
               when x"19" => d(0) := q_gayle;
               when x"20" => d(2 downto 0) := q_mode0;
               when x"21" => d := q_sects0(15 downto 0);
               when x"22" => d := q_sects0(31 downto 16);
               when x"23" => d := q_base0(15 downto 0);
               when x"24" => d := q_base0(31 downto 16);
               when x"25" => d(2 downto 0) := q_shift0;
               when x"26" => d(7 downto 0) := q_mult0;
               when x"27" => d := q_geom0;
               when x"28" => d(2 downto 0) := q_mode1;
               when x"29" => d := q_sects1(15 downto 0);
               when x"2A" => d := q_sects1(31 downto 16);
               when x"2B" => d := q_base1(15 downto 0);
               when x"2C" => d := q_base1(31 downto 16);
               when x"2D" => d(2 downto 0) := q_shift1;
               when x"2E" => d(7 downto 0) := q_mult1;
               when x"2F" => d := q_geom1;
               when x"30" => d(1 downto 0) := q_eng_busy & sd_ready_i;
               when x"31" => d := q_st_acc;
               when x"32" => d := q_st_fwd;
               when x"33" => d := q_st_err;
               -- fwd-last (MegaMac 2026-12-16): the last command the engine forwarded to the firmware and why
               -- (ide_engine.vhd fwd_last_o): 0x135 the verdicts, 0x136 features & command, 0x137 LBA 7:0 &
               -- sector count, 0x13A LBA 23:16 & 15:8, 0x13B the forward count's low byte & device/head
               when x"35" => d := q_fwd_last(15 downto 0);
               when x"36" => d := q_fwd_last(31 downto 16);
               when x"37" => d := q_fwd_last(47 downto 32);
               when x"3A" => d := q_fwd_last(63 downto 48);
               when x"3B" => d := q_fwd_last(79 downto 64);
               when x"38" => d := q_skip0;
               when x"39" => d := q_skip1;
               when x"40" | x"41" | x"42" | x"43" | x"44" | x"45" | x"46" | x"47" |
                    x"48" | x"49" | x"4A" | x"4B" | x"4C" | x"4D" | x"4E" | x"4F" |
                    x"50" | x"51" | x"52" | x"53" | x"54" | x"55" | x"56" | x"57" |
                    x"58" | x"59" | x"5A" | x"5B" =>
                  d := q_dsnap_v(16 * to_integer(unsigned(qnice_addr_i(4 downto 0))) + 15 downto
                                 16 * to_integer(unsigned(qnice_addr_i(4 downto 0))));
               when others => null;
            end case;
         end if;
         q_rd <= d;
      end if;
   end process qnice_read_proc;

end architecture synthesis;
