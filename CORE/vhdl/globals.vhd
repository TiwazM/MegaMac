----------------------------------------------------------------------------------
-- MegaMac: global constants (M2M framework contract + the core's own)
--
-- Derived from Megamiga's globals.vhd (Johan Smolinski, AExp by sy2002; GPL v3).
----------------------------------------------------------------------------------

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

library work;
use work.qnice_tools.all;
use work.video_modes_pkg.all;

package globals is

----------------------------------------------------------------------------------------------------------
-- QNICE firmware (paths are relative to the Vivado synthesis run directory)
----------------------------------------------------------------------------------------------------------

constant QNICE_FIRMWARE_MONITOR   : string  := "../../../M2M/QNICE/monitor/monitor.rom";    -- debug/development
constant QNICE_FIRMWARE_M2M       : string  := "../../../CORE/m2m-rom/m2m-rom.rom";         -- release
constant QNICE_FIRMWARE           : string  := QNICE_FIRMWARE_M2M;
-- firmware code banks (M2M exception 16): the FAT32 write layer the fork's framework needs
constant QNICE_CODE_BANKS         : string  := "../../../CORE/m2m-rom/m2m-banks.rom";

----------------------------------------------------------------------------------------------------------
-- Clock speeds
----------------------------------------------------------------------------------------------------------

constant CORE_CLK_SPEED       : natural := 28_375_000;   -- the Macintosh bus clock (clk.vhd)
constant BOARD_CLK_SPEED      : natural := 100_000_000;
constant QNICE_CLK_SPEED      : natural := 50_000_000;   -- a change here has dependencies in qnice_globals.vhd

----------------------------------------------------------------------------------------------------------
-- Video and audio (the framework's OSM canvas and pipeline)
----------------------------------------------------------------------------------------------------------

constant VGA_DX               : natural := 720;
constant VGA_DY               : natural := 576;
constant VGA_LINEDOUBLER      : boolean := true;          -- M2M exception 20: plain line doubler on analog
constant HDMI_OSM_CORNER      : boolean := true;          -- M2M exception 25: the HDMI menu scales around its top right corner
constant FONT_FILE            : string  := "../font/Anikki-8x8-m2m.rom";
constant FONT_DX              : natural := 16;
constant FONT_DY              : natural := 16;
constant CHARS_DX             : natural := VGA_DX / FONT_DX;
constant CHARS_DY             : natural := VGA_DY / FONT_DY;
constant CHAR_MEM_SIZE        : natural := CHARS_DX * CHARS_DY;
constant VRAM_ADDR_WIDTH      : natural := f_log2(CHAR_MEM_SIZE);

----------------------------------------------------------------------------------------------------------
-- HyperRAM map (4 kW = 8 kB windows): the framework's own 4 MB, then the RTG board memory
-- (4 MB at byte $400000, rtg_vram.vhd G_BASE_WORD) - nothing else is in the HyperRAM
----------------------------------------------------------------------------------------------------------

constant C_HMAP_M2M           : std_logic_vector(15 downto 0) := x"0000";     -- M2M framework, 512 windows = 4 MB
constant C_HMAP_SIZE          : std_logic_vector(15 downto 0) := x"0400";     -- total HyperRAM = 1024 windows = 8 MB

----------------------------------------------------------------------------------------------------------
-- QNICE devices (qnice_dev_id_i >= 0x0100; make_rom.sh exports them as MAC_DEV_*)
----------------------------------------------------------------------------------------------------------

constant C_DEV_MAC_ROM        : std_logic_vector(15 downto 0) := x"0100";     -- the Macintosh ROM loader (mac_sdram.vhd) + CSR
constant C_DEV_MAC_IDE        : std_logic_vector(15 downto 0) := x"0107";     -- the IDE board's firmware interface (ide_board.vhd)
constant C_DEV_MAC_TRACE      : std_logic_vector(15 downto 0) := x"0108";     -- the CPU access trace (mac_trace.vhd)
constant C_DEV_MAC_SCSI       : std_logic_vector(15 downto 0) := x"0109";     -- the SCSI targets' configuration (mac_scsi.vhd via mega65.vhd)
constant C_DEV_MAC_IDE1       : std_logic_vector(15 downto 0) := x"010A";     -- the IDE board again: the device of the "CD:" menu line
constant C_DEV_MAC_PRAM       : std_logic_vector(15 downto 0) := x"010B";     -- the PRAM and clock window (mac_pram_bridge.vhd)
constant C_DEV_MAC_SHARE      : std_logic_vector(15 downto 0) := x"010C";     -- the shared memory of the SD card folder (share_buf.vhd)
constant C_DEV_MAC_SPLASH     : std_logic_vector(15 downto 0) := x"010D";     -- the boot picture's register (mega65.vhd -> mac_dafb.vhd)
constant C_DEV_MAC_IDE2       : std_logic_vector(15 downto 0) := x"010E";     -- the IDE board a third time: the device of the "Floppy:" menu line (2026-11-07)
constant C_DEV_MAC_RC         : std_logic_vector(15 downto 0) := x"010F";     -- the remote control: keys and the mouse from the serial monitor (mega65.vhd, 2026-12-11)

----------------------------------------------------------------------------------------------------------
-- Virtual drives: none (disks are IDE images handled by the firmware's ATA server)
----------------------------------------------------------------------------------------------------------

type vd_buf_array is array(natural range <>) of std_logic_vector;
constant C_VDNUM              : natural := 0;                                 -- amount of virtual drives; maximum is 15
constant C_VD_DEVICE          : std_logic_vector(15 downto 0) := x"EEEE";     -- device number of vdrives.vhd device
constant C_VD_BUFFER          : vd_buf_array := (x"EEEE", x"EEEE");

----------------------------------------------------------------------------------------------------------
-- ROMs: one manual (the "ROM:" menu line, device C_DEV_MAC_ROM) and the same file loaded at
-- start when it is on the SD card
----------------------------------------------------------------------------------------------------------

type crtrom_buf_array is array(natural range<>) of std_logic_vector;
constant ENDSTR : character := character'val(0);

constant C_CRTROMTYPE_DEVICE     : std_logic_vector(15 downto 0) := x"0000";
constant C_CRTROMTYPE_HYPERRAM   : std_logic_vector(15 downto 0) := x"0001";
constant C_CRTROMTYPE_SDRAM      : std_logic_vector(15 downto 0) := x"0002";           -- @TODO/RESERVED for future R4 boards
constant C_CRTROMTYPE_MANDATORY  : std_logic_vector(15 downto 0) := x"0003";
constant C_CRTROMTYPE_OPTIONAL   : std_logic_vector(15 downto 0) := x"0004";

-- M4: loads 1 and 2 are the "Disk:" and "CD:" lines: the IDE board's device (twice, so the
-- shell tells them apart); the firmware mounts the image and streams nothing (PREP_LOAD_IMAGE)
constant C_CRTROMS_MAN_NUM       : natural := 4;                                       -- amount of manually loadable ROMs and carts; maximum is 16
constant C_CRTROMS_MAN           : crtrom_buf_array := ( C_CRTROMTYPE_DEVICE, C_DEV_MAC_ROM,
                                                         C_CRTROMTYPE_DEVICE, C_DEV_MAC_IDE,
                                                         C_CRTROMTYPE_DEVICE, C_DEV_MAC_IDE1,
                                                         C_CRTROMTYPE_DEVICE, C_DEV_MAC_IDE2,
                                                         x"EEEE");                     -- Always finish the array using x"EEEE"

constant MAC_ROM_NAME            : string := "/megamac/quadra800.rom" & ENDSTR;
constant MAC_ROM_NAME_START      : std_logic_vector(15 downto 0) := x"0000";

-- 2026-12-11: no framework auto-load any more - the firmware's PREP_START loads the ROM file by
-- hardware (mac_romload.vhd: the IDE board's sector engine straight into the SDRAM, a third of a
-- second instead of the byte-wise ~11 s); the "ROM:" line's manual load goes the same way
constant C_CRTROMS_AUTO_NUM      : natural := 0;                                       -- Amount of automatically loadable ROMs and carts, maximum is 16
constant C_CRTROMS_AUTO_NAMES    : string  := "" & ENDSTR;                            -- (an empty string indexes null in qnice_wrapper: MegaPPC's form)
constant C_CRTROMS_AUTO          : crtrom_buf_array := ( x"EEEE", x"EEEE", x"EEEE", x"EEEE",
                                                         x"EEEE");                     -- Always finish the array using x"EEEE"

----------------------------------------------------------------------------------------------------------
-- Audio filters (MiSTer sys_top defaults), used by the framework's audio pipeline
----------------------------------------------------------------------------------------------------------

constant audio_flt_rate : std_logic_vector(31 downto 0) := std_logic_vector(to_signed(7056000, 32));
constant audio_cx       : std_logic_vector(39 downto 0) := std_logic_vector(to_signed(4258969, 40));
constant audio_cx0      : std_logic_vector( 7 downto 0) := std_logic_vector(to_signed(3, 8));
constant audio_cx1      : std_logic_vector( 7 downto 0) := std_logic_vector(to_signed(3, 8));
constant audio_cx2      : std_logic_vector( 7 downto 0) := std_logic_vector(to_signed(1, 8));
constant audio_cy0      : std_logic_vector(23 downto 0) := std_logic_vector(to_signed(-6216759, 24));
constant audio_cy1      : std_logic_vector(23 downto 0) := std_logic_vector(to_signed( 6143386, 24));
constant audio_cy2      : std_logic_vector(23 downto 0) := std_logic_vector(to_signed(-2023767, 24));
constant audio_att      : std_logic_vector( 4 downto 0) := "00000";
constant audio_mix      : std_logic_vector( 1 downto 0) := "00"; -- 0 - no mix, 1 - 25%, 2 - 50%, 3 - 100% (mono)

end package globals;
