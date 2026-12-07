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
--
-- 2026-12-07: the keys BY THEIR LABELS (until then by their position on a US keyboard: the
-- key marked ":" typed ";", "@" typed "[" - MegaPPC's megappc_keys.vhd had the labels since
-- 2026-12-06, this never). Each key has an entry for the shift keys up and one for them
-- held: the Apple key code and what the Mac's Shift must be while the key is down (as the
-- shift keys are, pressed, released). ":" = Shift+";" ($29 with Shift down), Shift+":" = "["
-- ($21, Shift up), ";" = ";", Shift+";" = "]", "@" = Shift+2, Shift+"@" = "{", "*" = Shift+8,
-- Shift+"*" = "}", "+" = Shift+"=", "-"/"_" and "="/"+" as the Mac has them, Shift+2 = the
-- double quote (Shift+'), Shift+6 = "&", Shift+7 = "'", Shift+8 = "(", Shift+9 = ")"; without
-- a keycap: GBP = "\" (Shift "|"), arrow up = "^" (Shift "~"), arrow left = "`" (Shift "~"),
-- Shift+INST/DEL = Help, Shift+CLR/HOME = End. When a key needs the Mac's Shift the other way
-- than the shift keys are held, the Mac sees Shift change before the key's press (sh_sent,
-- the Shift the Mac has; sh_key, the key that holds it there) and change back after the
-- key's release; the shift keys' own changes wait while a key holds it. The code a key was
-- pressed with is kept (kcode) so its release matches whatever the shift keys do meanwhile.
-- The modifier register's Shift bit is the Shift the Mac has been told.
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
   -- an entry: bits 8..7 = what the Mac's Shift must be while the key is down (M_AS: as the
   -- shift keys are, M_DN: pressed, M_UP: released), bits 6..0 = the Apple key code
   subtype t_ent is std_logic_vector(8 downto 0);
   type t_map is array (0 to 79) of t_ent;
   constant M_AS   : std_logic_vector(1 downto 0) := "00";
   constant M_DN   : std_logic_vector(1 downto 0) := "01";
   constant M_UP   : std_logic_vector(1 downto 0) := "10";
   constant C_NONE : t_ent := "001111111";
   function E(m : std_logic_vector(1 downto 0); c : integer) return t_ent is
   begin
      return m & std_logic_vector(to_unsigned(c, 7));
   end function;
   -- MEGA65 key number -> the Mac's key, the shift keys up
   constant C_MAP : t_map := (
       0 => E(M_AS, 16#33#),   -- INS/DEL    -> Backspace
       1 => E(M_AS, 16#24#),   -- RETURN     -> Return
       2 => E(M_AS, 16#3C#),   -- cursor right: raw ADB $3C (the Mac maps it to $7C)
       3 => E(M_AS, 16#62#),   -- F7
       4 => E(M_AS, 16#7A#),   -- F1
       5 => E(M_AS, 16#63#),   -- F3
       6 => E(M_AS, 16#60#),   -- F5
       7 => E(M_AS, 16#3D#),   -- cursor down: raw $3D (-> $7D)
       8 => E(M_AS, 16#14#),   -- 3
       9 => E(M_AS, 16#0D#),   -- W
      10 => E(M_AS, 16#00#),   -- A
      11 => E(M_AS, 16#15#),   -- 4
      12 => E(M_AS, 16#06#),   -- Z
      13 => E(M_AS, 16#01#),   -- S
      14 => E(M_AS, 16#0E#),   -- E
      15 => E(M_AS, 16#38#),   -- left shift
      16 => E(M_AS, 16#17#),   -- 5
      17 => E(M_AS, 16#0F#),   -- R
      18 => E(M_AS, 16#02#),   -- D
      19 => E(M_UP, 16#16#),   -- 6 (Shift+6 is "&": the held table)
      20 => E(M_AS, 16#08#),   -- C
      21 => E(M_AS, 16#03#),   -- F
      22 => E(M_AS, 16#11#),   -- T
      23 => E(M_AS, 16#07#),   -- X
      24 => E(M_UP, 16#1A#),   -- 7 (Shift+7 is "'")
      25 => E(M_AS, 16#10#),   -- Y
      26 => E(M_AS, 16#05#),   -- G
      27 => E(M_UP, 16#1C#),   -- 8 (Shift+8 is "(")
      28 => E(M_AS, 16#0B#),   -- B
      29 => E(M_AS, 16#04#),   -- H
      30 => E(M_AS, 16#20#),   -- U
      31 => E(M_AS, 16#09#),   -- V
      32 => E(M_UP, 16#19#),   -- 9 (Shift+9 is ")")
      33 => E(M_AS, 16#22#),   -- I
      34 => E(M_AS, 16#26#),   -- J
      35 => E(M_AS, 16#1D#),   -- 0
      36 => E(M_AS, 16#2E#),   -- M
      37 => E(M_AS, 16#28#),   -- K
      38 => E(M_AS, 16#1F#),   -- O
      39 => E(M_AS, 16#2D#),   -- N
      40 => E(M_DN, 16#18#),   -- +  = Shift+"="
      41 => E(M_AS, 16#23#),   -- P
      42 => E(M_AS, 16#25#),   -- L
      43 => E(M_AS, 16#1B#),   -- -  (Shift: "_", as the Mac)
      44 => E(M_AS, 16#2F#),   -- .  (Shift: ">")
      45 => E(M_DN, 16#29#),   -- :  = Shift+";"
      46 => E(M_DN, 16#13#),   -- @  = Shift+2
      47 => E(M_AS, 16#2B#),   -- ,  (Shift: "<")
      48 => E(M_AS, 16#2A#),   -- GBP -> "\" (Shift: "|")
      49 => E(M_DN, 16#1C#),   -- *  = Shift+8
      50 => E(M_UP, 16#29#),   -- ;
      51 => E(M_AS, 16#73#),   -- CLR/HOME -> Home
      52 => E(M_AS, 16#38#),   -- right shift
      53 => E(M_AS, 16#18#),   -- =  (Shift: "+", as the Mac)
      54 => E(M_DN, 16#16#),   -- arrow up -> "^" = Shift+6
      55 => E(M_AS, 16#2C#),   -- /  (Shift: "?")
      56 => E(M_AS, 16#12#),   -- 1  (Shift: "!")
      57 => E(M_AS, 16#32#),   -- arrow left -> "`" (Shift: "~")
      58 => E(M_AS, 16#36#),   -- CTRL -> Control: raw $36 (-> $3B; raw $3B is the left arrow)
      59 => E(M_UP, 16#13#),   -- 2 (Shift+2 is the double quote)
      60 => E(M_AS, 16#31#),   -- SPACE
      61 => E(M_AS, 16#37#),   -- MEGA -> Command
      62 => E(M_AS, 16#0C#),   -- Q
      63 => E(M_AS, 16#35#),   -- RUN/STOP -> Escape
      64 => E(M_AS, 16#71#),   -- NO SCROLL -> F15
      65 => E(M_AS, 16#30#),   -- TAB
      66 => E(M_AS, 16#3A#),   -- ALT -> Option
      67 => C_NONE,            -- HELP: the menu
      68 => E(M_AS, 16#65#),   -- F9
      69 => E(M_AS, 16#67#),   -- F11
      70 => E(M_AS, 16#69#),   -- F13
      71 => E(M_AS, 16#35#),   -- ESC
      72 => E(M_AS, 16#39#),   -- CAPS LOCK (latched)
      73 => E(M_AS, 16#3E#),   -- cursor up: raw $3E (-> $7E)
      74 => E(M_AS, 16#3B#),   -- cursor left: raw $3B (-> $7B)
      75 => E(M_AS, 16#75#),   -- RESTORE -> Forward Delete
      others => C_NONE);
   -- the same key with a shift key held, where the keycap's shifted label is not the Mac's
   -- (the rest: as the table above, the Mac's own Shift+key)
   function shifted(n : integer) return t_ent is
   begin
      case n is
         when  0 => return E(M_UP, 16#72#);   -- Shift+INST/DEL -> Help
         when 19 => return E(M_DN, 16#1A#);   -- Shift+6 -> "&" = Shift+7
         when 24 => return E(M_UP, 16#27#);   -- Shift+7 -> "'"
         when 27 => return E(M_DN, 16#19#);   -- Shift+8 -> "(" = Shift+9
         when 32 => return E(M_DN, 16#1D#);   -- Shift+9 -> ")" = Shift+0
         when 40 => return E(M_DN, 16#18#);   -- Shift+"+" -> "+" still
         when 45 => return E(M_UP, 16#21#);   -- Shift+":" -> "["
         when 46 => return E(M_DN, 16#21#);   -- Shift+"@" -> "{"
         when 49 => return E(M_DN, 16#1E#);   -- Shift+"*" -> "}"
         when 50 => return E(M_UP, 16#1E#);   -- Shift+";" -> "]"
         when 51 => return E(M_UP, 16#77#);   -- Shift+CLR/HOME -> End
         when 54 => return E(M_DN, 16#32#);   -- Shift+arrow up -> "~" = Shift+"`"
         when 59 => return E(M_DN, 16#27#);   -- Shift+2 -> the double quote = Shift+"'"
         when others => return C_MAP(n);
      end case;
   end function;
   constant K_SHIFT  : std_logic_vector(6 downto 0) := "0111000";   -- the Mac's Shift $38
   constant K_NONE   : integer := 80;
   type t_fifo is array (0 to 63) of std_logic_vector(7 downto 0);   -- bit 7 = released
   type t_kcode is array (0 to 79) of std_logic_vector(6 downto 0);
   signal state      : std_logic_vector(79 downto 0) := (others => '0');   -- '1' = pressed
   signal kcode      : t_kcode := (others => (others => '0'));            -- the code a key went down with
   signal fifo       : t_fifo := (others => (others => '0'));
   signal f_wr, f_rd : unsigned(5 downto 0) := (others => '0');
   signal f_cnt      : unsigned(6 downto 0) := (others => '0');
   signal num_q      : integer range 0 to 79 := 0;
   signal pressed_q  : std_logic := '0';
   signal sh_sent    : std_logic := '0';                   -- the Shift the Mac has
   signal sh_key     : integer range 0 to 80 := K_NONE;    -- the key holding it there (80: none)
   signal sh_phys    : std_logic;                          -- the shift keys as the matrix has them
begin
   ev_valid_o  <= '1' when f_cnt /= 0 else '0';
   ev_up_o     <= fifo(to_integer(f_rd))(7);
   ev_code_o   <= fifo(to_integer(f_rd))(6 downto 0);
   ev2_valid_o <= '1' when f_cnt > 1 else '0';
   ev2_up_o    <= fifo(to_integer(f_rd + 1))(7);
   ev2_code_o  <= fifo(to_integer(f_rd + 1))(6 downto 0);
   sh_phys     <= state(15) or state(52);
   mods_o(0)   <= state(61);                               -- MEGA = Command
   mods_o(1)   <= state(66);                               -- ALT = Option
   mods_o(2)   <= sh_sent;                                 -- Shift as the Mac has it
   mods_o(3)   <= state(58);                               -- CTRL
   mods_o(4)   <= state(72);                               -- Caps Lock (latched)
   mods_o(5)   <= state(0);                                -- INS/DEL = Delete

   p_scan : process (clk_i)
      variable v_n1, v_n2 : integer range 0 to 2;         -- entries to push (0..2)
      variable v_e1, v_e2 : std_logic_vector(7 downto 0);
      variable v_ent  : t_ent;
      variable v_req  : std_logic;                         -- the Shift the key needs
      variable v_phys : std_logic;                         -- the shift keys after this scan
      variable v_pop  : unsigned(1 downto 0);
      variable v_push : unsigned(1 downto 0);
   begin
      if rising_edge(clk_i) then
         v_push := "00";
         v_pop  := "00";
         v_e1 := (others => '0'); v_e2 := (others => '0');
         num_q     <= key_num_i;
         pressed_q <= not key_pressed_n_i;
         if pressed_q /= state(num_q) then
            if num_q = 15 or num_q = 52 then
               -- a shift key: the Mac follows the combined state, unless a key holds its Shift
               if num_q = 15 then v_phys := pressed_q or state(52); else v_phys := pressed_q or state(15); end if;
               if sh_key = K_NONE and v_phys /= sh_sent then
                  v_e1 := (not v_phys) & K_SHIFT; v_push := "01"; sh_sent <= v_phys;
               end if;
            elsif pressed_q = '1' then
               -- a press: the entry by the shift keys, the Mac's Shift as it needs
               if sh_phys = '1' then v_ent := shifted(num_q); else v_ent := C_MAP(num_q); end if;
               if v_ent /= C_NONE then
                  kcode(num_q) <= v_ent(6 downto 0);
                  case v_ent(8 downto 7) is
                     when M_DN   => v_req := '1';
                     when M_UP   => v_req := '0';
                     when others => v_req := sh_phys;
                  end case;
                  if v_req /= sh_sent then
                     v_e1 := (not v_req) & K_SHIFT; v_e2 := '0' & v_ent(6 downto 0); v_push := "10";
                     sh_sent <= v_req; sh_key <= num_q;
                  else
                     v_e1 := '0' & v_ent(6 downto 0); v_push := "01";
                     if v_ent(8 downto 7) /= M_AS then sh_key <= num_q; end if;
                  end if;
               end if;
            else
               -- a release: the code it went down with; the Shift back to the shift keys
               if C_MAP(num_q) /= C_NONE then
                  v_e1 := '1' & kcode(num_q); v_push := "01";
                  if sh_key = num_q then
                     sh_key <= K_NONE;
                     if sh_sent /= sh_phys then
                        v_e2 := (not sh_phys) & K_SHIFT; v_push := "10"; sh_sent <= sh_phys;
                     end if;
                  end if;
               end if;
            end if;
         end if;
         state(num_q) <= pressed_q;
         -- into the FIFO: a full FIFO drops a press, never a release (a lost release is a
         -- key the Mac holds for good); a release that does not fit replaces the newest entry
         if v_push /= "00" then
            if f_cnt + v_push <= 64 then
               fifo(to_integer(f_wr)) <= v_e1;
               if v_push = "10" then fifo(to_integer(f_wr + 1)) <= v_e2; end if;
            elsif v_e1(7) = '1' then
               fifo(to_integer(f_wr - 1)) <= v_e1; v_push := "00";
            else
               v_push := "00";
            end if;
         end if;
         if ev_pop2_i = '1' and f_cnt > 1 then
            v_pop := "10";
         elsif (ev_pop_i = '1' or ev_pop2_i = '1') and f_cnt /= 0 then
            v_pop := "01";
         end if;
         f_wr  <= f_wr + v_push;
         f_rd  <= f_rd + v_pop;
         f_cnt <= f_cnt + v_push - v_pop;
         if rst_i = '1' then
            f_wr <= (others => '0'); f_rd <= (others => '0'); f_cnt <= (others => '0');
            state <= (others => '0'); sh_sent <= '0'; sh_key <= K_NONE;
         end if;
      end if;
   end process p_scan;
end architecture synthesis;
