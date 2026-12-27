----------------------------------------------------------------------------------
-- Amiga 500 for MEGA65 (AExp)
--
-- Configuration data for the Shell
--
-- Based on the MiSTer2MEGA65 framework template, done by sy2002 and MJoergen
-- in 2023 and licensed under GPL v3.
-- Amiga 500 port (AExp) done by sy2002 in 2026.
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity config is
port (
   clk_i       : in std_logic;

   -- bits 27 .. 12:    select configuration data block; called "Selector" hereafter
   -- bits 11 downto 0: address the up to 4k the configuration data
   address_i   : in std_logic_vector(27 downto 0);

   -- config data
   data_o      : out std_logic_vector(15 downto 0)
);
end entity config;

architecture beh of config is

--------------------------------------------------------------------------------------------------------------------
-- String and character constants (specific for the Anikki-16x16 font)
--------------------------------------------------------------------------------------------------------------------

-- !!! DO NOT TOUCH !!!
constant CHR_LINE_1  : character := character'val(196);
constant CHR_LINE_5  : string := CHR_LINE_1 & CHR_LINE_1 & CHR_LINE_1 & CHR_LINE_1 & CHR_LINE_1;
constant CHR_LINE_10 : string := CHR_LINE_5 & CHR_LINE_5;
constant CHR_LINE_50 : string := CHR_LINE_10 & CHR_LINE_10 & CHR_LINE_10 & CHR_LINE_10 & CHR_LINE_10;

--------------------------------------------------------------------------------------------------------------------
-- Welcome and Help Screens (Selectors 0x1000 .. 0x1FFF)
--------------------------------------------------------------------------------------------------------------------

-- define the amount of WHS array elements: between 1 and 16
constant WHS_RECORDS   : natural := 2;

-- define the maximum amount of pages per WHS array element: between 1 and 256
-- (this is necessary because Vivado does not support unconstrained arrays in a record)
constant WHS_MAX_PAGES : natural := 7;

 -- !!! DO NOT TOUCH !!!
constant SEL_WHS           : std_logic_vector(15 downto 0) := x"1000";
type WHS_INDEX_TYPE is array (0 to WHS_MAX_PAGES - 1) of natural;
type WHS_RECORD_TYPE is record
   page_count  : natural;
   page_start  : WHS_INDEX_TYPE;
   page_length : WHS_INDEX_TYPE;
end record;
type WHS_RECORD_ARRAY_TYPE is array (0 to WHS_RECORDS - 1) of WHS_RECORD_TYPE;

-- START YOUR CONFIGURATION BELOW THIS LINE (MegaMac M1, 2026-10-21; framework parts verbatim from Megamiga)
-- The core's version string: single source for the welcome/help screens, CORENAME and CFG_FILE
constant CORE_VERSION : string := "0.5.1";      -- the 0.5.1 candidate (2026-12-27: icoh, the native-bus SD fix); "0.5" = the release of 2026-12-25, "0.4-pre1" = the preview of 2026-12-16, "M1" until then

constant SCR_WELCOME : string :=
   "MegaMac " & CORE_VERSION & "\n" &
   "A Macintosh Apple never built,\n" &
   "for the MEGA65\n\n" &
   "Press Space to continue.\n";

-- (2026-12-27) the help screen's lines fit the OSM canvas: 45 cells (VGA_DX / FONT_DX) minus the frame's
-- two = 43 columns; the 48-column lines of 0.5 were clipped at the right edge on the board
constant HELP_1 : string :=
   "\n MegaMac " & CORE_VERSION & "\n\n" &
   " A 68040 colour Macintosh for the MEGA65\n" &
   " R6: the AP68040 CPU, 60 MB RAM, a Quadra\n" &
   " 800 ROM, SCSI disk and CD-ROM images on\n" &
   " the SD card, sound, PRAM and the clock.\n" &
   " Built on Megamiga and M2M.\n\n" &
   " Monitor: the display the ROM senses at\n" &
   " the next restart. The depth is set in\n" &
   " the Mac's Monitors control panel;\n" &
   " 800x600 is under its Options button\n" &
   " (the VGA monitor's second timing).\n" &
   " HDMI: 640x480, 800x600, 1024x768 and\n" &
   " 512x384 are shown 1:1; 832x624 inside\n" &
   " 1024x768 and 1152x870 inside 1080p at\n" &
   " 30 Hz, with a border. Millions is for\n" &
   " 640x480: above that it starves the\n" &
   " memory and the picture breaks up.\n\n" &
   " Help opens this menu.\n\n" &
   " Press Space to close the help screen.";

constant WHS_DATA : string := SCR_WELCOME & HELP_1;
constant SCR_WELCOME_START : natural := 0;
constant HELP_1_START      : natural := SCR_WELCOME'length;

constant WHS : WHS_RECORD_ARRAY_TYPE := (
   (page_count    => 1,
    page_start    => (SCR_WELCOME_START,  0, 0, 0, 0, 0, 0),
    page_length   => (SCR_WELCOME'length, 0, 0, 0, 0, 0, 0)),
   (page_count    => 1,
    page_start    => (HELP_1_START,  0, 0, 0, 0, 0, 0),
    page_length   => (HELP_1'length, 0, 0, 0, 0, 0, 0))
);

--------------------------------------------------------------------------------------------------------------
-- Set start folder for file browser and configuration file (Selectors 0x0100 .. 0x01FF)
--------------------------------------------------------------------------------------------------------------

constant SEL_DIR_START     : std_logic_vector(15 downto 0) := x"0100";
constant SEL_CFG_FILE      : std_logic_vector(15 downto 0) := x"0101";
constant DIR_START         : string := "/megamac";
constant CFG_FILE          : string := "/megamac/megamac-" & CORE_VERSION & ".cfg";

--------------------------------------------------------------------------------------------------------------
-- General configuration settings (Selectors 0x0110 .. 0x01FF)
--------------------------------------------------------------------------------------------------------------

constant SEL_GENERAL       : std_logic_vector(15 downto 0) := x"0110";  -- !!! DO NOT TOUCH !!!
constant RESET_COUNTER     : natural := 100;
constant OPTM_PAUSE        : boolean := false;
constant WELCOME_ACTIVE    : boolean := false;
constant WELCOME_AT_RESET  : boolean := false;
constant KEYBOARD_AT_RESET : boolean := false;
constant JOY_1_AT_RESET    : boolean := false;
constant JOY_2_AT_RESET    : boolean := false;
constant KEYBOARD_AT_OSD   : boolean := false;
constant JOY_1_AT_OSD      : boolean := false;
constant JOY_2_AT_OSD      : boolean := false;
constant ASCAL_USAGE       : natural := 2;   -- the framework drives ascal (no HDMI Filter menu)
constant ASCAL_MODE        : natural := 0;
constant SAVE_SETTINGS     : boolean := true;
constant VD_ANTI_THRASHING_DELAY : natural := 2000;
constant VD_ITERATION_SIZE       : natural := 100;

--------------------------------------------------------------------------------------------------------------
-- Name and version of the core (Selector 0x0200): shown on the serial terminal
--------------------------------------------------------------------------------------------------------------

constant SEL_CORENAME      : std_logic_vector(15 downto 0) := x"0200";
constant CORENAME          : string := "MegaMac " & CORE_VERSION;

--------------------------------------------------------------------------------------------------------------------
-- "Help" menu / Options menu  (Selectors 0x0300 .. 0x0312): DO NOT TOUCH
--------------------------------------------------------------------------------------------------------------------

-- !!! DO NOT TOUCH !!! Selectors for accessing the menu configuration data
constant SEL_OPTM_ITEMS       : std_logic_vector(15 downto 0) := x"0300";
constant SEL_OPTM_GROUPS      : std_logic_vector(15 downto 0) := x"0301";
constant SEL_OPTM_STDSEL      : std_logic_vector(15 downto 0) := x"0302";
constant SEL_OPTM_LINES       : std_logic_vector(15 downto 0) := x"0303";
constant SEL_OPTM_START       : std_logic_vector(15 downto 0) := x"0304";
constant SEL_OPTM_ICOUNT      : std_logic_vector(15 downto 0) := x"0305";
constant SEL_OPTM_MOUNT_DRV   : std_logic_vector(15 downto 0) := x"0306";
constant SEL_OPTM_SINGLESEL   : std_logic_vector(15 downto 0) := x"0307";
constant SEL_OPTM_MOUNT_STR   : std_logic_vector(15 downto 0) := x"0308";
constant SEL_OPTM_DIMENSIONS  : std_logic_vector(15 downto 0) := x"0309";
constant SEL_OPTM_SAVING_STR  : std_logic_vector(15 downto 0) := x"030A";
constant SEL_OPTM_HELP        : std_logic_vector(15 downto 0) := x"0310";
constant SEL_OPTM_CRTROM      : std_logic_vector(15 downto 0) := x"0311";
constant SEL_OPTM_CRTROM_STR  : std_logic_vector(15 downto 0) := x"0312";
constant SEL_OPTM_DEPS        : std_logic_vector(15 downto 0) := x"0313";   -- M2M-UPSTREAM osm-deps
constant SEL_OPTM_ROWS        : std_logic_vector(15 downto 0) := x"0314";   -- M2M-UPSTREAM menu-rows

-- !!! DO NOT TOUCH !!! Configuration constants for OPTM_GROUPS (shell.asm and menu.asm expect them to be like this)
constant OPTM_G_TEXT       : integer := 16#00000#;         -- text that cannot be selected
constant OPTM_G_CLOSE      : integer := 16#000FF#;        -- menu items that closes menu
constant OPTM_G_STDSEL     : integer := 16#00100#;        -- item within a group that is selected by default
constant OPTM_G_LINE       : integer := 16#00200#;        -- draw a line at this position
constant OPTM_G_START      : integer := 16#00400#;        -- selector / cursor position after startup (only use once!)
                                                          -- 16#00800# is used in OPTM_G_MOUNT_DRV (OPTM_G_SINGLESEL)
constant OPTM_G_HEADLINE   : integer := 16#01000#;        -- like OPTM_G_TEXT but will be shown in a brigher color
                                                          -- 16#02000# is used in OPTM_G_HELP (plus OPTM_G_SINGLESEL)
                                                          -- 16#04000# is used in OPTM_G_SUBMENU
constant OPTM_G_SINGLESEL  : integer := 16#08000#;        -- single select item
constant OPTM_G_MOUNT_DRV  : integer := 16#08800#;        -- line item means: mount drive; first occurance = drive 0, second = drive 1, ...
constant OPTM_G_HELP       : integer := 16#0A000#;        -- line item means: help screen; first occurance = WHS(1), second = WHS(2), ...
constant OPTM_G_SUBMENU    : integer := 16#0C000#;        -- starts/ends a section that is treated as submenu
constant OPTM_G_LOAD_ROM   : integer := 16#18000#;        -- line item means: load ROM; first occurance = rom 0, second = rom 1, ...
constant OPTM_G_DEPENDENT  : integer := 16#20000000#;     -- dependent line (smart dependencies, see OPTM_DEP below): visible only
                                                          -- while one of the mother-group items in a 4-bit item mask is selected (bit 29)

constant OPTM_GTC          : natural := 30;                -- Amount of significant bits in OPTM_G_* constants (max 30: 2**31 overflows
                                                           -- the integer range expression below); was 17 before the smart-dependencies
                                                           -- feature. Raising it is bit-transparent: every existing decoder arm above
                                                           -- indexes bits 0..16 of the widened vector unchanged.

--------------------------------------------------------------------------------------------------------------------
-- "Help" menu / Options menu: START YOUR CONFIGURATION BELOW THIS LINE

-- Strings with which %s will be replaced in case the menu item is of type OPTM_G_MOUNT_DRV
constant OPTM_S_MOUNT      : string := "<Mount Drive>";     -- no disk image mounted, yet
constant OPTM_S_CRTROM     : string := "<Load>";            -- no ROM loaded, yet
constant OPTM_S_SAVING     : string := "<Saving>";          -- the internal write cache is dirty and not yet written back to the SD card

-- Size of menu and menu items: one line per item, the index = M2M$CFM_DATA bit = settings-file
-- byte = C_MENU_* constant in mega65.vhd (keep both in step). Headlines get their separator
-- line drawn automatically (OPTM_HEADLINE_LINE).
constant OPTM_SIZE         : natural := 45;
constant OPTM_DX           : natural := 23;
constant OPTM_DY           : natural := 17;   -- the main page's rows + the headline's separator (OPTM_HEADLINE_LINE): 15 items + 1 since the Mouse line (2026-12-25; Close Menu sat on the bottom border on M9-mouse-R6)

constant OPTM_ITEMS        : string :=
   " MegaMac\n"             &  --  0: Headline
   " ROM:%s\n"              &  --  1: load the Macintosh ROM (manual CRT/ROM load 0); cursor start
   " Disk:%s\n"             &  --  2: the SCSI hard disk image (manual load 1, device C_DEV_MAC_IDE; M4)
   " CD:%s\n"               &  --  3: the SCSI CD-ROM image (manual load 2, device C_DEV_MAC_IDE1; M4)
   " Floppy:%s\n"           &  --  4: a floppy image as a small SCSI disk (manual load 3, device C_DEV_MAC_IDE2; 2026-11-07)
   "\n"                     &  --  5: Line
   " HDMI: %s\n"            &  --  6: HDMI submenu
   " HDMI Settings\n"       &  --  7: Headline
   " 720p 60 Hz 16:9\n"     &  --  8: C_MENU_HDMI_720_60 (default)
   " 720p 50 Hz 16:9\n"     &  --  9: C_MENU_HDMI_720_50
   " 640x480 60 Hz\n"       &  -- 10: C_MENU_HDMI_640_60
   " 800x600 60 Hz\n"       &  -- 11: C_MENU_HDMI_800_60
   " 1024x768 60 Hz\n"      &  -- 12: C_MENU_HDMI_1024_60 (the fallback for 1152x870 on a monitor without 1080p, 2026-10-25)
   "\n"                     &  -- 13: Line
   " DVI (no sound)\n"      &  -- 14: C_MENU_HDMI_DVI
   " Native resolution\n"   &  -- 15: C_MENU_RTG_NATIVE: HDMI shows the framebuffer 1:1
   "\n"                     &  -- 16: Line
   " Back to main menu\n"   &  -- 17: close the submenu
   " Monitor: %s\n"         &  -- 18: Monitor submenu (M5: the monitor the ROM senses, one resolution each)
   " Monitor\n"             &  -- 19: Headline
   " 640x480 VGA\n"         &  -- 20: C_MENU_MON_VGA (default)
   " 800x600: Mac Options\n" & -- 21: text: the VGA monitor's second timing is chosen in the Mac's Monitors > Options (and kept in PRAM; a menu entry for it fought the ROM for the same byte - taken out again 2026-11-15)
   " 832x624\n"             &  -- 22: C_MENU_MON_16IN (the 16-inch colour display)
   " 1024x768\n"            &  -- 23: C_MENU_MON_19IN (the 19-inch display)
   " 1152x870\n"            &  -- 24: C_MENU_MON_21IN (the 21-inch colour display)
   " 512x384\n"             &  -- 25: C_MENU_MON_12IN (the 12-inch RGB display)
   " 640x480 66Hz\n"        &  -- 26: C_MENU_MON_HIRES (the Hi-Res display)
   "\n"                     &  -- 27: Line
   " Back to main menu\n"   &  -- 28: close the submenu
   "\n"                     &  -- 29: Line
   " Ethernet\n"            &  -- 30: C_MENU_ETHERNET: the PHY (M5 sonic; off = no link, the chip stays)
   " Mouse: %s\n"           &  -- 31: Mouse submenu (2026-12-25; the %s shows the speed radio's choice)
   " Mouse\n"               &  -- 32: Headline
   " 1x\n"                  &  -- 33: C_MENU_MOUSE_1X: the speed (every count of either mouse times this; from z486)
   " 1.5x\n"                &  -- 34: C_MENU_MOUSE_15X: every other count doubled
   " 2x\n"                  &  -- 35: C_MENU_MOUSE_2X
   " 3x\n"                  &  -- 36: C_MENU_MOUSE_3X
   "\n"                     &  -- 37: Line
   " Smoothing\n"           &  -- 38: C_MENU_MOUSE_SMOOTH: a 1351 mouse's readings spread out
   "\n"                     &  -- 39: Line
   " Back to main menu\n"   &  -- 40: close the submenu
   " Debug: CPU trace\n"    &  -- 41: the access trace page (m2m-rom.asm TRACE_PAGE)
   " Reset PRAM (zap)\n"    &  -- 42: the ROM's PRAM zap: Command+Option+P+R held through a restart (B3_ZAP)
   " About & Help\n"        &  -- 43: help screen
   " Close Menu\n";            -- 44

-- menu groups (monotonic increasing; single-select items need unique identifiers)
constant OPTM_G_ROM        : integer := 1;   -- the Macintosh ROM (manual CRT/ROM load 0)
constant OPTM_G_DISK       : integer := 2;   -- the SCSI hard disk image (manual load 1)
constant OPTM_G_CD         : integer := 3;   -- the SCSI CD-ROM image (manual load 2)
constant OPTM_G_HDMI       : integer := 4;   -- HDMI mode radio
constant OPTM_G_HDMIDVI    : integer := 5;   -- DVI (no sound)
constant OPTM_G_RTGNATIVE  : integer := 6;   -- native resolution
constant OPTM_G_TRACE      : integer := 7;   -- Debug: CPU trace (momentary)
constant OPTM_G_About      : integer := 8;   -- help screen
constant OPTM_G_MON        : integer := 9;   -- Monitor radio (takes effect at the Macintosh's next restart)
constant OPTM_G_ETH        : integer := 10;  -- Ethernet on/off (the PHY)
constant OPTM_G_FLP        : integer := 11;  -- the floppy image as a SCSI disk (manual load 3; 2026-11-07)
constant OPTM_G_MSMOOTH    : integer := 12;  -- Mouse smoothing on/off (a 1351's readings; 2026-12-25)
constant OPTM_G_ZAP        : integer := 13;  -- Reset PRAM (momentary): the ROM's zap through the remote-control keys (2026-12-27)
constant OPTM_G_MSPEED     : integer := 13;  -- Mouse speed radio (1x / 1.5x / 2x / 3x; from z486, 2026-12-25)

-- Smart dependencies (M2M-UPSTREAM osm-deps): tag a line so that it is only visible
-- while one of the items of a "mother" group is selected. This is a pure VISIBILITY
-- layer - a dependent line keeps its own osm_control bit, its own saved config-file
-- byte and its own default state, so nothing about the C_MENU_* mapping in mega65.vhd
-- or about osm_const.asm changes.
--
-- OPTM_DEP(m, i)         visible while item i of mother group m is selected
-- OPTM_DEP2(m, i, j)     visible while item i OR item j of mother group m is selected
--
-- Items 0..3 ONLY: the item selector is a 4-bit mask (bits 28..25) and item 4 would
-- collide with OPTM_G_DEPENDENT itself and overflow the integer range below. For a
-- single-select mother, item 0 means "while it is off" and item 1 "while it is on".
--
-- The drive block below uses two constructs that C64MEGA65 does not, and both are
-- covered by the boot validator in M2M/rom/optm_deps.asm (its class 2 and class 3
-- were relaxed accordingly, see the M2M-UPSTREAM note there):
--   * a PARTIALLY VISIBLE radio group - the members of OPTM_G_DF1MODE / DF2MODE
--     carry different masks, so the count radio swaps "Disk Image + Hardware
--     Floppy" against "Off". The masks of one group must reference the same
--     mother and must together cover every mother item, so exactly one variant
--     is on screen in every state.
--   * a two-level CHAIN - those mode radios are dependent themselves AND are the
--     mothers of the main-menu twins. That is sound because visibility is derived
--     from the SELECTED item only, never from another line's visibility, and the
--     firmware keeps the selected mode item inside the visible variant.
function OPTM_DEP(mother : natural; item : natural) return natural is
begin
   return OPTM_G_DEPENDENT + ((2 ** item) * 16#02000000#) + (mother * 16#00020000#);
end function OPTM_DEP;
function OPTM_DEP2(mother : natural; item_a : natural; item_b : natural) return natural is
begin
   return OPTM_G_DEPENDENT + ((2 ** item_a + 2 ** item_b) * 16#02000000#) + (mother * 16#00020000#);
end function OPTM_DEP2;

-- Rows (M2M-UPSTREAM menu-rows, M2M/rom/menu_rows.asm): the radio groups listed here
-- are drawn side by side on one line, under a label line of their own:
--
--    CPU
--     *68000  68020  68040
--
-- The label is the text before ": " in the group's FIRST item ("CPU: 68000"), the
-- other items only carry their option (" 68020"); a first item without ": " gives a
-- row without a label line (the Drives row under its headline). Left/right move the
-- cursor between the options, Return/Space select. Every option stays its own menu
-- item. The items of a row group must be consecutive, a row group is a radio group (no
-- OPTM_G_SINGLESEL), and the row must fit inside the frame (OPTM_DX - 2 columns).
type OPTM_RTYPE is array (natural range <>) of natural;
constant OPTM_ROWS : OPTM_RTYPE := (0 => 254);        -- MegaMac: no rows (254 is no group; 255 was wrong:
                                                      -- OPTM_G_CLOSE is 255, so Close Menu was drawn as a row
                                                      -- option, one column in - Steve, 2026-12-24)

type OPTM_AREC is record
   grp, items, mother, mask : natural;
end record;
type OPTM_ATYPE is array (natural range <>) of OPTM_AREC;
constant OPTM_AVAIL : OPTM_ATYPE := (0 => (254, 0, 254, 0));   -- MegaMac: no greyed-out rules (254 is no group)

-- A headline gets a separator line drawn below it (M2M-UPSTREAM menu-rows): the
-- separator is no menu item of its own, which saves an item per headline.
constant OPTM_HEADLINE_LINE : boolean := true;

-- !!! DO NOT TOUCH !!!
type OPTM_GTYPE is array (0 to OPTM_SIZE - 1) of integer range 0 to 2**OPTM_GTC- 1;

constant OPTM_GROUPS       : OPTM_GTYPE := ( OPTM_G_TEXT + OPTM_G_HEADLINE,                       --  0: Headline "MegaMac"
                                             OPTM_G_ROM + OPTM_G_LOAD_ROM + OPTM_G_START,          --  1: ROM:%s
                                             OPTM_G_DISK + OPTM_G_LOAD_ROM,                        --  2: Disk:%s
                                             OPTM_G_CD + OPTM_G_LOAD_ROM,                          --  3: CD:%s
                                             OPTM_G_FLP + OPTM_G_LOAD_ROM,                         --  4: Floppy:%s
                                             OPTM_G_LINE,                                          --  5
                                             OPTM_G_SUBMENU,                                       --  6: HDMI: %s
                                             OPTM_G_TEXT + OPTM_G_HEADLINE,                        --  7: Headline "HDMI Settings"
                                             OPTM_G_HDMI + OPTM_G_STDSEL,                          --  8: 720p 60 Hz
                                             OPTM_G_HDMI,                                          --  9: 720p 50 Hz
                                             OPTM_G_HDMI,                                          -- 10: 640x480 60 Hz
                                             OPTM_G_HDMI,                                          -- 11: 800x600 60 Hz
                                             OPTM_G_HDMI,                                          -- 12: 1024x768 60 Hz
                                             OPTM_G_LINE,                                          -- 13
                                             OPTM_G_HDMIDVI + OPTM_G_SINGLESEL,                    -- 14: DVI (no sound)
                                             OPTM_G_RTGNATIVE + OPTM_G_SINGLESEL + OPTM_G_STDSEL,  -- 15: Native resolution
                                             OPTM_G_LINE,                                          -- 16
                                             OPTM_G_CLOSE + OPTM_G_SUBMENU,                        -- 17: Back to main menu
                                             OPTM_G_SUBMENU,                                       -- 18: Monitor: %s
                                             OPTM_G_TEXT + OPTM_G_HEADLINE,                        -- 19: Headline "Monitor"
                                             OPTM_G_MON + OPTM_G_STDSEL,                           -- 20: 640x480 VGA
                                             OPTM_G_TEXT,                                          -- 21: "800x600: Mac Options" (not selectable)
                                             OPTM_G_MON,                                           -- 22: 832x624
                                             OPTM_G_MON,                                           -- 23: 1024x768
                                             OPTM_G_MON,                                           -- 24: 1152x870
                                             OPTM_G_MON,                                           -- 25: 512x384
                                             OPTM_G_MON,                                           -- 26: 640x480 66Hz
                                             OPTM_G_LINE,                                          -- 27
                                             OPTM_G_CLOSE + OPTM_G_SUBMENU,                        -- 28: Back to main menu
                                             OPTM_G_LINE,                                          -- 29
                                             OPTM_G_ETH + OPTM_G_SINGLESEL + OPTM_G_STDSEL,        -- 30: Ethernet (on by default)
                                             OPTM_G_SUBMENU,                                       -- 31: Mouse: %s
                                             OPTM_G_TEXT + OPTM_G_HEADLINE,                        -- 32: Headline "Mouse"
                                             OPTM_G_MSPEED + OPTM_G_STDSEL,                        -- 33: 1x
                                             OPTM_G_MSPEED,                                        -- 34: 1.5x
                                             OPTM_G_MSPEED,                                        -- 35: 2x
                                             OPTM_G_MSPEED,                                        -- 36: 3x
                                             OPTM_G_LINE,                                          -- 37
                                             OPTM_G_MSMOOTH + OPTM_G_SINGLESEL + OPTM_G_STDSEL,    -- 38: Smoothing (on by default)
                                             OPTM_G_LINE,                                          -- 39
                                             OPTM_G_CLOSE + OPTM_G_SUBMENU,                        -- 40: Back to main menu
                                             OPTM_G_TRACE + OPTM_G_SINGLESEL,                      -- 41: Debug: CPU trace
                                             OPTM_G_ZAP + OPTM_G_SINGLESEL,                        -- 42: Reset PRAM (zap)
                                             OPTM_G_About + OPTM_G_HELP,                           -- 43: About & Help
                                             OPTM_G_CLOSE                                          -- 44: Close Menu
                                           );

-- M2M-UPSTREAM menu-rows: the layout word of every item (SEL_OPTM_ROWS):
-- bit 0 = option of a row (OPTM_ROWS), bit 1 = greyed-out rule (OPTM_AVAIL) with
-- bits 5..2 = mother item mask and bits 13..6 = mother group, bit 14 = separator line
-- below the item (a headline, OPTM_HEADLINE_LINE)
type OPTM_LTYPE is array (0 to OPTM_SIZE - 1) of natural;
function optmLayout return OPTM_LTYPE is
   type cnt_t is array (0 to 255) of natural;
   variable cnt : cnt_t := (others => 0);
   variable r   : OPTM_LTYPE := (others => 0);
   variable g   : natural;
begin
   for i in 0 to OPTM_SIZE - 1 loop
      g := OPTM_GROUPS(i) mod 256;
      for k in OPTM_ROWS'range loop
         if g = OPTM_ROWS(k) then
            r(i) := r(i) + 1;
         end if;
      end loop;
      for k in OPTM_AVAIL'range loop
         if g = OPTM_AVAIL(k).grp and (OPTM_AVAIL(k).items / 2 ** cnt(g)) mod 2 = 1 then
            r(i) := r(i) + 2 + OPTM_AVAIL(k).mask * 4 + OPTM_AVAIL(k).mother * 64;
         end if;
      end loop;
      if OPTM_HEADLINE_LINE and (OPTM_GROUPS(i) / 16#1000#) mod 2 = 1 and g = 0 and
         (OPTM_GROUPS(i) / 16#4000#) mod 2 = 0 then
         r(i) := r(i) + 16#4000#;
      end if;
      cnt(g) := cnt(g) + 1;
   end loop;
   return r;
end function optmLayout;
constant OPTM_LAYOUT : OPTM_LTYPE := optmLayout;

--------------------------------------------------------------------------------------------------------------------
-- !!! CAUTION: M2M FRAMEWORK CODE !!! DO NOT TOUCH ANYTHING BELOW THIS LINE !!!
--------------------------------------------------------------------------------------------------------------------

--------------------------------------------------------------------------------------------------------------------
-- Address Decoding
--------------------------------------------------------------------------------------------------------------------

begin

addr_decode : process(clk_i)
   -- return ASCII value of given string at the position defined by index (zero-based)
   pure function str2data(str : string; index : integer) return std_logic_vector is
   variable strpos : integer;
   begin
      strpos := index + 1;
      if strpos <= str'length then
         return std_logic_vector(to_unsigned(character'pos(str(strpos)), 16));
      else
         return X"0000"; -- zero terminated strings
      end if;
   end function str2data;

   -- return the dimensions of the Options menu
   pure function getDXDY(dx, dy, index: natural) return std_logic_vector is
   begin
      case index is
         when 0 => return std_logic_vector(to_unsigned(dx + 2, 16));
         when 1 => return std_logic_vector(to_unsigned(dy + 2, 16));
         when others => return X"0000";
      end case;
   end function getDXDY;

   -- convert bool to std_logic_vector
   pure function bool2slv(b: boolean) return std_logic_vector is
   begin
      if b then
         return x"0001";
      else
         return x"0000";
      end if;
   end function bool2slv;

   -- return the General Configuration settings
   function getGenConf(index: natural) return std_logic_vector is
   begin
      case index is
         when 1      => return std_logic_vector(to_unsigned(RESET_COUNTER, 16));
         when 2      => return bool2slv(OPTM_PAUSE);
         when 3      => return bool2slv(WELCOME_ACTIVE);
         when 4      => return bool2slv(WELCOME_AT_RESET);
         when 5      => return bool2slv(KEYBOARD_AT_RESET);
         when 6      => return bool2slv(JOY_1_AT_RESET);
         when 7      => return bool2slv(JOY_2_AT_RESET);
         when 8      => return bool2slv(KEYBOARD_AT_OSD);
         when 9      => return bool2slv(JOY_1_AT_OSD);
         when 10     => return bool2slv(JOY_2_AT_OSD);
         when 11     => return std_logic_vector(to_unsigned(ASCAL_USAGE, 16));
         when 12     => return std_logic_vector(to_unsigned(ASCAL_MODE, 16));
         when 13     => return std_logic_vector(to_unsigned(VD_ANTI_THRASHING_DELAY, 16));
         when 14     => return std_logic_vector(to_unsigned(VD_ITERATION_SIZE, 16));
         when 15     => return bool2slv(SAVE_SETTINGS);
         when others => return x"0000";
      end case;
   end function getGenConf;


   variable index           : integer;
   variable whs_page_index  : integer;
   variable whs_array_index : integer;

begin

   if falling_edge(clk_i) then

      index := to_integer(unsigned(address_i(11 downto 0)));
      whs_page_index  := to_integer(unsigned(address_i(19 downto 12)));
      whs_array_index := to_integer(unsigned(address_i(23 downto 20)));

      data_o <= x"EEEE";

      -----------------------------------------------------------------------------------
      -- Welcome & Help System: upper 4 bits of address equal SEL_WHS' upper 4 bits
      -----------------------------------------------------------------------------------

      if address_i(27 downto 24) = SEL_WHS(15 downto 12) then

         if  whs_array_index < WHS_RECORDS then
            if index = 4095 then
               data_o <= std_logic_vector(to_unsigned(WHS(whs_array_index).page_count, 16));
            else
               if index < WHS(whs_array_index).page_length(whs_page_index) then
                  data_o <= str2data(WHS_DATA, WHS(whs_array_index).page_start(whs_page_index) + index);
               else
                  data_o <= (others => '0'); -- zero-terminated strings
               end if;
            end if;
         end if;

      -----------------------------------------------------------------------------------
      -- All other selectors, which are 16-bit values
      -----------------------------------------------------------------------------------

      else

         case address_i(27 downto 12) is
            when SEL_GENERAL           => data_o <= getGenConf(index);
            when SEL_DIR_START         => data_o <= str2data(DIR_START, index);
            when SEL_CFG_FILE          => data_o <= str2data(CFG_FILE, index);
            when SEL_CORENAME          => data_o <= str2data(CORENAME, index);
            when SEL_OPTM_ITEMS        => data_o <= str2data(OPTM_ITEMS, index);
            when SEL_OPTM_MOUNT_STR    => data_o <= str2data(OPTM_S_MOUNT, index);
            when SEL_OPTM_CRTROM_STR   => data_o <= str2data(OPTM_S_CRTROM, index);
            when SEL_OPTM_SAVING_STR   => data_o <= str2data(OPTM_S_SAVING, index);
            when SEL_OPTM_GROUPS       => data_o <= std_logic(to_unsigned(OPTM_GROUPS(index), OPTM_GTC)(15)) &
                                                    std_logic(to_unsigned(OPTM_GROUPS(index), OPTM_GTC)(14)) & "0" &
                                                    std_logic(to_unsigned(OPTM_GROUPS(index), OPTM_GTC)(12)) & "0000" &
                                                    std_logic_vector(to_unsigned(OPTM_GROUPS(index), OPTM_GTC)(7 downto 0));
            when SEL_OPTM_STDSEL       => data_o <= x"000" & "000" & std_logic(to_unsigned(OPTM_GROUPS(index), OPTM_GTC)(8));
            when SEL_OPTM_LINES        => data_o <= x"000" & "000" & std_logic(to_unsigned(OPTM_GROUPS(index), OPTM_GTC)(9));
            when SEL_OPTM_START        => data_o <= x"000" & "000" & std_logic(to_unsigned(OPTM_GROUPS(index), OPTM_GTC)(10));
            when SEL_OPTM_MOUNT_DRV    => data_o <= x"000" & "000" & std_logic(to_unsigned(OPTM_GROUPS(index), OPTM_GTC)(11));
            when SEL_OPTM_HELP         => data_o <= x"000" & "000" & std_logic(to_unsigned(OPTM_GROUPS(index), OPTM_GTC)(13));
            when SEL_OPTM_SINGLESEL    => data_o <= x"000" & "000" & std_logic(to_unsigned(OPTM_GROUPS(index), OPTM_GTC)(15));
            when SEL_OPTM_CRTROM       => data_o <= x"000" & "000" & std_logic(to_unsigned(OPTM_GROUPS(index), OPTM_GTC)(16));
            when SEL_OPTM_ICOUNT       => data_o <= x"00" & std_logic_vector(to_unsigned(OPTM_SIZE, 8));
            when SEL_OPTM_DIMENSIONS   => data_o <= getDXDY(OPTM_DX, OPTM_DY, index);

            -- Smart dependencies (M2M-UPSTREAM osm-deps). Index 4095 is the feature
            -- probe: a config.vhd without this arm falls through to "when others =>
            -- null" and keeps the x"EEEE" pre-assignment, which OPTM_DEPS_PROBE reads
            -- as "feature not available" - so the firmware stays compatible with an
            -- older core. x"2DEF" selects dependency format 2 (4-bit item mask).
            -- Served word: bit 12 = dependent flag, bits 11-8 = mother item mask,
            -- bits 7-0 = mother group id.
            when SEL_OPTM_DEPS         => if index = 4095 then
                                             data_o <= x"2DEF";
                                          else
                                             data_o <= "000" &
                                                std_logic(to_unsigned(OPTM_GROUPS(index), OPTM_GTC)(29)) &
                                                std_logic_vector(to_unsigned(OPTM_GROUPS(index), OPTM_GTC)(28 downto 25)) &
                                                std_logic_vector(to_unsigned(OPTM_GROUPS(index), OPTM_GTC)(24 downto 17));
                                          end if;

            -- Rows (M2M-UPSTREAM menu-rows): the layout word of the item (OPTM_LAYOUT). Index
            -- 4095 is the feature probe (x"2D52"); without this arm the firmware reads the
            -- x"EEEE" pre-assignment and draws the classic menu.
            when SEL_OPTM_ROWS         => if index = 4095 then
                                             data_o <= x"2D52";
                                          elsif index < OPTM_SIZE then
                                             data_o <= std_logic_vector(to_unsigned(OPTM_LAYOUT(index), 16));
                                          else
                                             data_o <= x"0000";
                                          end if;

            when others                => null;
         end case;
      end if;
   end if;
end process;

end architecture beh;
