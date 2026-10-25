----------------------------------------------------------------------------------
-- MegaMac: the MEGA65 keyboard as an ADB keyboard's key events (increment M3, 2026-10-22)
--
-- The framework scans the 80 MEGA65 keys (kb_key_num_i runs 0..79 at 1 kHz with
-- kb_key_pressed_n_i, M2M's convention, the numbering of keyboard.vhd / m2m_keyb.vhd).
-- Every change of a key becomes one ADB key transition (bit 7 = released, bits 6..0
-- = the Apple Extended Keyboard's RAW key code: the same as the Mac's virtual key code
-- for every key but the arrows ($3B..$3E on the wire, $7B..$7E in the Mac) and Control
-- ($36 on the wire, $3B in the Mac); the Mac's KMAP translates - 2026-10-25) in a
-- 64-entry FIFO that the ADB keyboard device (mac_adb.vhd) drains with Talk register
-- 0, two transitions per Talk. A full FIFO drops a press, never a release: a lost
-- release is a key the Macintosh holds down for good (Steve, 2026-10-25: a size typed
-- into HD SC Setup kept repeating); then the release overwrites the newest entry. Caps Lock comes as the latched state (key 72): its changes press and release the
-- Mac's locking Caps Lock. MEGA = Command, ALT = Option, CTRL = Control, both shifts
-- = Shift, HELP is the framework's menu key and sends nothing.
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mac_keyboard is
   port (
      clk_i          : in  std_logic;
      rst_i          : in  std_logic;
      key_num_i      : in  integer range 0 to 79;
      key_pressed_n_i: in  std_logic;
      ev_valid_o     : out std_logic;                      -- an event waits
      ev_up_o        : out std_logic;                      -- '1' = released
      ev_code_o      : out std_logic_vector(6 downto 0);
      ev2_valid_o    : out std_logic;                      -- a second one behind it
      ev2_up_o       : out std_logic;
      ev2_code_o     : out std_logic_vector(6 downto 0);
      ev_pop_i       : in  std_logic;                      -- take one
      ev_pop2_i      : in  std_logic := '0';               -- take two
      -- the modifiers as they are held now, for the keyboard's register 2 (2026-10-25:
      -- the Mac's driver reads it, a constant "none" cancelled Shift and Command):
      -- 0 Command, 1 Option, 2 Shift, 3 Control, 4 Caps Lock, 5 Delete ('1' = down)
      mods_o         : out std_logic_vector(5 downto 0)
   );
end entity mac_keyboard;

architecture synthesis of mac_keyboard is
   type t_map is array (0 to 79) of std_logic_vector(6 downto 0);
   constant C_NONE : std_logic_vector(6 downto 0) := "1111111";
   -- MEGA65 key number -> Apple key code
   constant C_MAP : t_map := (
       0 => "0110011",   -- INS/DEL    -> Backspace $33
       1 => "0100100",   -- RETURN     -> Return $24
       2 => "0111100",   -- cursor right: raw ADB $3C (the Mac maps it to $7C)
       3 => "1100010",   -- F7  $62
       4 => "1111010",   -- F1  $7A
       5 => "1100011",   -- F3  $63
       6 => "1100000",   -- F5  $60
       7 => "0111101",   -- cursor down: raw $3D (-> $7D)
       8 => "0010100",   -- 3 $14
       9 => "0001101",   -- W $0D
      10 => "0000000",   -- A $00
      11 => "0010101",   -- 4 $15
      12 => "0000110",   -- Z $06
      13 => "0000001",   -- S $01
      14 => "0001110",   -- E $0E
      15 => "0111000",   -- left shift $38
      16 => "0010111",   -- 5 $17
      17 => "0001111",   -- R $0F
      18 => "0000010",   -- D $02
      19 => "0010110",   -- 6 $16
      20 => "0001000",   -- C $08
      21 => "0000011",   -- F $03
      22 => "0010001",   -- T $11
      23 => "0000111",   -- X $07
      24 => "0011010",   -- 7 $1A
      25 => "0010000",   -- Y $10
      26 => "0000101",   -- G $05
      27 => "0011100",   -- 8 $1C
      28 => "0001011",   -- B $0B
      29 => "0000100",   -- H $04
      30 => "0100000",   -- U $20
      31 => "0001001",   -- V $09
      32 => "0011001",   -- 9 $19
      33 => "0100010",   -- I $22
      34 => "0100110",   -- J $26
      35 => "0011101",   -- 0 $1D
      36 => "0101110",   -- M $2E
      37 => "0101000",   -- K $28
      38 => "0011111",   -- O $1F
      39 => "0101101",   -- N $2D
      40 => "0011000",   -- +  -> = $18
      41 => "0100011",   -- P $23
      42 => "0100101",   -- L $25
      43 => "0011011",   -- -  $1B
      44 => "0101111",   -- .  $2F
      45 => "0101001",   -- :  -> ; $29
      46 => "0100001",   -- @  -> [ $21
      47 => "0101011",   -- ,  $2B
      48 => "0101010",   -- GBP -> \ $2A
      49 => "0011110",   -- *  -> ] $1E
      50 => "0100111",   -- ;  -> ' $27
      51 => "1110011",   -- CLR/HOME -> Home $73
      52 => "0111000",   -- right shift -> Shift $38
      53 => "0011000",   -- =  $18
      54 => "0110010",   -- arrow up symbol -> ` $32
      55 => "0101100",   -- /  $2C
      56 => "0010010",   -- 1 $12
      57 => "0110010",   -- arrow left symbol -> ` $32
      58 => "0110110",   -- CTRL -> Control: raw $36 (-> $3B; raw $3B is the left arrow)
      59 => "0010011",   -- 2 $13
      60 => "0110001",   -- SPACE $31
      61 => "0110111",   -- MEGA -> Command $37
      62 => "0001100",   -- Q $0C
      63 => "0110101",   -- RUN/STOP -> Escape $35
      64 => "1110001",   -- NO SCROLL -> F15 $71
      65 => "0110000",   -- TAB $30
      66 => "0111010",   -- ALT -> Option $3A
      67 => C_NONE,      -- HELP: the menu
      68 => "1100101",   -- F9  $65
      69 => "1100111",   -- F11 $67
      70 => "1101001",   -- F13 $69
      71 => "0110101",   -- ESC $35
      72 => "0111001",   -- CAPS LOCK (latched) $39
      73 => "0111110",   -- cursor up: raw $3E (-> $7E; raw $7E sat next to the Power key: Up opened the Shut Down dialog, 2026-10-25)
      74 => "0111011",   -- cursor left: raw $3B (-> $7B)
      75 => "1110101",   -- RESTORE -> Forward Delete $75
      others => C_NONE);

   signal state      : std_logic_vector(79 downto 0) := (others => '0');   -- '1' = pressed
   type t_fifo is array (0 to 63) of std_logic_vector(7 downto 0);
   signal fifo       : t_fifo := (others => (others => '0'));
   signal f_wr, f_rd : unsigned(5 downto 0) := (others => '0');
   signal f_cnt      : unsigned(6 downto 0) := (others => '0');
   signal num_q      : integer range 0 to 79 := 0;
   signal pressed_q  : std_logic := '0';
begin
   ev_valid_o  <= '1' when f_cnt /= 0 else '0';
   ev_up_o     <= fifo(to_integer(f_rd))(7);
   ev_code_o   <= fifo(to_integer(f_rd))(6 downto 0);
   ev2_valid_o <= '1' when f_cnt > 1 else '0';
   mods_o(0)   <= state(61);                               -- MEGA = Command
   mods_o(1)   <= state(66);                               -- ALT = Option
   mods_o(2)   <= state(15) or state(52);                  -- both shifts
   mods_o(3)   <= state(58);                               -- CTRL
   mods_o(4)   <= state(72);                               -- Caps Lock (latched)
   mods_o(5)   <= state(0);                                -- INS/DEL = Delete
   ev2_up_o    <= fifo(to_integer(f_rd + 1))(7);
   ev2_code_o  <= fifo(to_integer(f_rd + 1))(6 downto 0);

   p_scan : process (clk_i)
      variable v_push : std_logic;
      variable v_pop  : unsigned(1 downto 0);
      variable v_code : std_logic_vector(6 downto 0);
   begin
      if rising_edge(clk_i) then
         v_push := '0';
         v_pop  := "00";
         num_q     <= key_num_i;
         pressed_q <= not key_pressed_n_i;
         v_code := C_MAP(num_q);
         if pressed_q /= state(num_q) and v_code /= C_NONE then
            if f_cnt /= 64 then
               fifo(to_integer(f_wr)) <= (not pressed_q) & v_code;
               v_push := '1';
            elsif pressed_q = '0' then
               fifo(to_integer(f_wr - 1)) <= '1' & v_code;   -- full: a release replaces the newest entry
            end if;
         end if;
         state(num_q) <= pressed_q;
         if ev_pop2_i = '1' and f_cnt > 1 then
            v_pop := "10";
         elsif (ev_pop_i = '1' or ev_pop2_i = '1') and f_cnt /= 0 then
            v_pop := "01";
         end if;
         if v_push = '1' then f_wr <= f_wr + 1; end if;
         f_rd  <= f_rd + v_pop;
         f_cnt <= f_cnt + ("" & v_push) - v_pop;
         if rst_i = '1' then
            f_wr <= (others => '0'); f_rd <= (others => '0'); f_cnt <= (others => '0');
            state <= (others => '0');
         end if;
      end if;
   end process p_scan;
end architecture synthesis;
