----------------------------------------------------------------------------------
-- MegaMac: the pixel expander for the 1/2/4-bit screens (increment M3, 2026-10-22)
--
-- The ROM boots in 1-bit mode (a two-entry palette, white and black, and the gray
-- desktop as rows of $AAAA/$5555 at a 1024-byte stride) and System 7 offers 2 and
-- 4 bits too, while the framework's scaler reads only 8, 16 and 32-bit framebuffers.
-- So every CPU write into the packed screen is mirrored here: the pixels of the
-- written byte(s) go, expanded to one byte each (the value = the palette index), into
-- a shadow screen in the upper VRAM (G_SHADOW; its rows at their own pitch, a power
-- of two from the DAFB: the ROM packs the rows of 1024x768 at 512 bytes, so the
-- packed stride cannot hold an expanded row - M5, 2026-10-25), which the DAFB block
-- hands the scaler as the framebuffer in those depths. Reads and all
-- other writes pass through; the packed screen stays what the CPU wrote, so what
-- QuickDraw reads back is its own data. One 16-bit write costs 1 + 8 / 4 / 2
-- writes (1 / 2 / 4 bit); the CPU waits for the last. A byte write expands its byte.
--
-- Between main.vhd's VRAM port (bytes already swapped into the HyperRAM's order:
-- bits 7..0 = the even Macintosh byte, 15..8 = the odd one) and rtg_vram.vhd, whose
-- handshake it keeps: sel until a one-clock ready, posted writes.
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mac_vexp is
   generic (
      G_SHADOW      : unsigned(21 downto 0) := to_unsigned(16#200000#, 22)   -- byte offset of the shadow screen in the VRAM
   );
   port (
      clk_i          : in  std_logic;
      rst_i          : in  std_logic;

      -- the mode (mac_dafb.vhd): depth 0 = off (8 bit and more), 1/2/3 = 1/2/4 bit;
      -- the packed screen's byte offset in the VRAM, its row stride (the ROM's: 1024 for
      -- 640x480, 832 for 800x600, 512 for 1024x768 below 8 bit, ... - M5, 2026-10-25), its
      -- size in bytes (lines x stride) and the pitch of the shadow's rows (1024 or 2048
      -- bytes, the scaler's stride in these depths)
      depth_i        : in  std_logic_vector(1 downto 0);
      base_i         : in  std_logic_vector(21 downto 0);
      stride_i       : in  std_logic_vector(13 downto 0) := std_logic_vector(to_unsigned(1024, 14));
      size_i         : in  std_logic_vector(21 downto 0) := std_logic_vector(to_unsigned(480 * 1024, 22));
      pitch_i        : in  std_logic_vector(13 downto 0) := std_logic_vector(to_unsigned(1024, 14));

      -- from the CPU (main.vhd's VRAM port)
      c_sel_i        : in  std_logic;
      c_we_i         : in  std_logic;
      c_addr_i       : in  std_logic_vector(21 downto 1);
      c_lds_n_i      : in  std_logic;
      c_uds_n_i      : in  std_logic;
      c_data_i       : in  std_logic_vector(15 downto 0);
      c_data_o       : out std_logic_vector(15 downto 0);
      c_ready_o      : out std_logic;
      c_strm_i       : in  std_logic := '0';               -- the client streams (rtg_vram strm_i, passed through)
      c_ready_c_o    : out std_logic;
      idle_o         : out std_logic;                      -- passing through, no expansion running (blit-drain)

      -- to rtg_vram
      v_sel_o        : out std_logic;
      v_we_o         : out std_logic;
      v_addr_o       : out std_logic_vector(21 downto 1);
      v_lds_n_o      : out std_logic;
      v_uds_n_o      : out std_logic;
      v_data_o       : out std_logic_vector(15 downto 0);
      v_data_i       : in  std_logic_vector(15 downto 0);
      v_ready_i      : in  std_logic;
      v_strm_o       : out std_logic;
      v_ready_c_i    : in  std_logic := '0'
   );
end entity mac_vexp;

architecture synthesis of mac_vexp is
   type t_state is (S_PASS, S_WAIT, S_ROW, S_EXP, S_DONE);
   signal off_q      : unsigned(21 downto 0);              -- the offset of the write in progress
   signal state      : t_state := S_PASS;
   signal exp_on     : std_logic;                          -- this write is in the packed screen
   signal pix        : std_logic_vector(15 downto 0);      -- the packed bytes: 15..8 = the odd Macintosh byte
   signal lo_en, hi_en : std_logic;                        -- which bytes were written
   signal rowoff     : unsigned(21 downto 0);              -- row x pitch = the offset of the shadow row
   signal colx       : unsigned(13 downto 0);              -- col x pixels per byte = the byte within the shadow row
   -- the row and the byte within it: off / stride, a restoring divider (13 quotient bits,
   -- one per clock; it runs while the packed write waits for the HyperRAM anyway)
   signal div_rem    : unsigned(26 downto 0);
   signal div_q      : unsigned(12 downto 0);
   signal div_i      : natural range 0 to 12;
   signal div_busy   : std_logic := '0';
   signal v_seen     : std_logic := '0';
   signal skip_rdy   : std_logic := '0';                   -- a streamed accept was taken in the previous clock
   signal n_last     : natural range 0 to 8;               -- the last shadow word to write
   signal n_idx      : natural range 0 to 8;
   signal sh_word    : unsigned(21 downto 1);              -- the first shadow word
   signal ready_r    : std_logic := '0';
   signal depth_q    : std_logic_vector(1 downto 0);
   signal ppb        : natural range 0 to 8;               -- pixels per packed byte

   -- the offset of the write within the packed screen, if any
   signal off        : unsigned(21 downto 0);
   signal in_screen  : std_logic;

   -- the two expanded pixels of shadow word k of the current write
   function two_pixels(p : std_logic_vector(15 downto 0); d : std_logic_vector(1 downto 0); k : natural)
      return std_logic_vector is
      variable b    : std_logic_vector(7 downto 0);
      variable p0, p1 : std_logic_vector(7 downto 0);
      variable i    : natural;
   begin
      p0 := (others => '0'); p1 := (others => '0');
      case d is
         when "01" =>                                        -- 1 bit: word k = pixels 2k, 2k+1 of the 16
            if k < 4 then b := p(7 downto 0); i := 2 * k; else b := p(15 downto 8); i := 2 * (k - 4); end if;
            p0(0) := b(7 - i);
            p1(0) := b(6 - i);
         when "10" =>                                        -- 2 bit: word k = pixels 2k, 2k+1 of the 8
            if k < 2 then b := p(7 downto 0); i := 2 * k; else b := p(15 downto 8); i := 2 * (k - 2); end if;
            p0(1 downto 0) := b(7 - 2 * i downto 6 - 2 * i);
            p1(1 downto 0) := b(5 - 2 * i downto 4 - 2 * i);
         when others =>                                      -- 4 bit: word k = the two pixels of byte k
            if k = 0 then b := p(7 downto 0); else b := p(15 downto 8); end if;
            p0(3 downto 0) := b(7 downto 4);
            p1(3 downto 0) := b(3 downto 0);
      end case;
      return p1 & p0;                                        -- bits 7..0 = the even (left) pixel
   end function;

begin
   c_data_o  <= v_data_i;
   c_ready_o <= ready_r when state = S_DONE else (v_ready_i and not exp_on);
   -- MegaMac 2026-10-27: the shadow words stream (two clocks a word instead of four); a
   -- streaming client's own accesses pass through with their combinational "taken"
   -- (a packed-screen word never streams: the adapter takes a streamed word in the clock it
   -- sees it - one clock a word since vstrm1 - and this block must own that word's completion
   -- to mirror it, so it goes the registered way, which the client waits for through exp_on)
   v_strm_o    <= '1' when state = S_EXP else (c_strm_i and not in_screen) when state = S_PASS else '0';
   c_ready_c_o <= (v_ready_c_i and not in_screen) when state = S_PASS else '0';
   idle_o      <= '1' when state = S_PASS else '0';

   -- pass-through (also while the packed write waits for its ready - but not once it has
   -- it, while the divider still runs: the memory would take the write again), the shadow
   -- words after it
   v_sel_o   <= c_sel_i   when state = S_PASS or (state = S_WAIT and v_seen = '0') else '1' when state = S_EXP else '0';
   v_we_o    <= c_we_i    when state = S_PASS or state = S_WAIT else '1';
   v_addr_o  <= c_addr_i  when state = S_PASS or state = S_WAIT else std_logic_vector(sh_word + to_unsigned(n_idx, 21));
   v_lds_n_o <= c_lds_n_i when state = S_PASS or state = S_WAIT else '0';
   v_uds_n_o <= c_uds_n_i when state = S_PASS or state = S_WAIT else '0';
   v_data_o  <= c_data_i  when state /= S_EXP else two_pixels(pix, depth_q, n_idx);   -- (n_idx is set for S_EXP only)

   off       <= unsigned(c_addr_i & '0') - unsigned(base_i);
   in_screen <= '1' when depth_i /= "00" and c_we_i = '1' and unsigned(c_addr_i & '0') >= unsigned(base_i)
                         and off < unsigned(size_i) else '0';

   p_exp : process (clk_i)
      variable v_bytes : natural range 0 to 2;
      variable v_n     : natural range 0 to 8;
   begin
      if rising_edge(clk_i) then
         skip_rdy <= v_ready_c_i;
         ready_r <= '0';

         -- the divider: off = row * stride + col
         if div_busy = '1' then
            if div_rem >= shift_left(resize(unsigned(stride_i), 27), div_i) then
               div_rem <= div_rem - shift_left(resize(unsigned(stride_i), 27), div_i);
               div_q(div_i) <= '1';
            end if;
            if div_i = 0 then div_busy <= '0'; else div_i <= div_i - 1; end if;
         end if;

         case state is
            when S_PASS =>
               exp_on <= '0';
               if c_sel_i = '1' and in_screen = '1' then
                  exp_on   <= '1';
                  depth_q  <= depth_i;
                  pix      <= c_data_i;
                  lo_en    <= not c_lds_n_i;
                  hi_en    <= not c_uds_n_i;
                  div_rem  <= resize(off, 27);
                  div_q    <= (others => '0');
                  off_q    <= off;
                  div_i    <= 12;
                  div_busy <= '1';
                  v_seen   <= '0';
                  state    <= S_WAIT;
               end if;

            when S_WAIT =>
               -- the packed write itself goes through; when rtg_vram took it and the row is
               -- known, the shadow follows
               if v_ready_i = '1' then v_seen <= '1'; end if;
               if (v_ready_i = '1' or v_seen = '1') and div_busy = '0' then
                  rowoff <= resize(div_q * unsigned(pitch_i), 22);
                  case depth_q is
                     when "01"   => colx <= resize(div_rem(10 downto 0) & "000", 14);
                     when "10"   => colx <= resize(div_rem(10 downto 0) & "00", 14);
                     when others => colx <= resize(div_rem(10 downto 0) & "0", 14);
                  end case;
                  state  <= S_ROW;
               end if;

            when S_ROW =>
               -- the first shadow word: shadow + row * pitch + the pixel of the even byte, as a
               -- word address; a byte write expands only its byte (the even byte's words come
               -- first, the odd byte's after them). A byte beyond the shadow row (the ROM
               -- clearing the stride's unused part) is not expanded.
               case depth_q is
                  when "01"   => v_n := 4;
                  when "10"   => v_n := 2;
                  when others => v_n := 1;
               end case;
               sh_word <= resize((G_SHADOW + rowoff + colx) srl 1, 21);
               if lo_en = '1' then n_idx <= 0; else n_idx <= v_n; end if;
               if hi_en = '1' then n_last <= 2 * v_n - 1; else n_last <= v_n - 1; end if;
               if colx >= unsigned(pitch_i) then
                  state   <= S_DONE;
                  ready_r <= '1';
               else
                  state <= S_EXP;
               end if;

            when S_EXP =>
               -- taken this clock (streaming), or the registered ready of an adapter that does
               -- not stream (a streamed accept's registered ready follows a clock later: skipped)
               if v_ready_c_i = '1' or (v_ready_i = '1' and skip_rdy = '0') then
                  if n_idx = n_last then
                     state   <= S_DONE;
                     ready_r <= '1';
                  else
                     n_idx <= n_idx + 1;
                  end if;
               end if;

            when S_DONE =>
               -- the CPU's ready, then back to pass-through (rtg_vram wants a gap after a ready)
               if c_sel_i = '0' then
                  state <= S_PASS;
               end if;
         end case;

         if rst_i = '1' then
            state    <= S_PASS;
            exp_on   <= '0';
            div_busy <= '0';
         end if;
      end if;
   end process p_exp;

end architecture synthesis;
