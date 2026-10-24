----------------------------------------------------------------------------------
-- MegaMac: the DAFB, the Quadra 800's built-in video controller (increment M3, 2026-10-22)
--
-- The ROM's video driver (copied into RAM at boot, in ROM at $408F8xxx..) runs the
-- DAFB through its registers at $F9800000 and draws into the VRAM at $F9000000.
-- This is the register model of QEMU's hw/display/macfb.c (GPL-2.0-or-later,
-- Laurent Vivier), which boots this ROM, with a VGA monitor on the sense lines; the
-- picture itself is the framework's framebuffer (ascal reads the VRAM in the HyperRAM
-- with the size, depth, base, stride and palette this block hands out, where
-- Megamiga's RTG register block used to).
--
-- Registers (byte offsets; the ROM accesses them as 16-bit words at either half of
-- the long, and QEMU's device answers every access with the register's low bits, so
-- here a register is 16 bits wide and both word addresses alias it; bytes by the
-- strobes - the ROM waits for the VBL with a word read at $108 and sets the LUT
-- index with a word write at $200, 2026-10-22):
--   $000 VADDR1, $004 VADDR2, $008 CTRL1, $00C CTRL2 (a non-zero write of a CTRL
--        register looks the mode up: QEMU's table, VGA rows - the low bytes of CTRL1 and
--        CTRL2 pick 640x480 or 800x600 at 1/2/4/8/24 bit; 8 bit is what we show today,
--        the others keep the picture off), $01C SENSE (read: the VGA monitor's answer
--        to the lines the host drives, QEMU's extended sense with code 7 / ext 5)
--   $104 INTR MASK, $108 INTR STATUS (bit 2 = VBL, 60.15 Hz), $10C INTR CLEAR (any write)
--   $200 LUT INDEX (write: entry * 3), $210..$213 LUT (one byte per access, R, G, B,
--        the index advances; a complete triplet goes to the framebuffer's palette)
--   the rest of $000..$1FF reads back what was written (the timing registers at
--   $120..$16B and all the others the ROM uses); $300..$3FF (the ROM's CLUT test
--   writes) is ignored and reads 0, like QEMU.
-- The interrupt goes to VIA2 as the slot 9 interrupt (CA1 + port A bit 0, low).
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mac_dafb is
   generic (
      G_VRAM_BASE   : unsigned(31 downto 0) := x"00400000";   -- the VRAM in the HyperRAM (byte address)
      G_SHADOW      : unsigned(21 downto 0) := to_unsigned(16#200000#, 22);   -- the expander's 8-bit shadow screen
      G_VBL_PERIOD  : natural := 471_738;                      -- 28.375 MHz / 60.15 Hz
      G_WR_GATE     : boolean := true                          -- the picture waits for 4096 VRAM writes (false: a bench)
   );
   port (
      clk_i          : in  std_logic;
      rst_i          : in  std_logic;

      -- the register bus (mac_bus.v: aen until ready)
      aen_i          : in  std_logic;
      rd_i           : in  std_logic;
      wr_i           : in  std_logic;
      uds_n_i        : in  std_logic;
      lds_n_i        : in  std_logic;
      rs_i           : in  std_logic_vector(11 downto 1);
      din_i          : in  std_logic_vector(15 downto 0);
      dout_o         : out std_logic_vector(15 downto 0);
      ready_o        : out std_logic;

      vram_wr_i      : in  std_logic := '1';               -- the CPU writes the board memory (M4: ena_o waits for the first)
      irq_o          : out std_logic;                      -- the slot interrupt (high = active)
      dbg_o          : out std_logic_vector(5 downto 0);   -- INTR STATUS 2..0 & INTR MASK 2..0 (the firmware's 'd')

      -- the framebuffer (ascal through the framework)
      ena_o          : out std_logic;
      hsize_o        : out std_logic_vector(11 downto 0);
      vsize_o        : out std_logic_vector(11 downto 0);
      format_o       : out std_logic_vector(4 downto 0);
      base_o         : out std_logic_vector(31 downto 0);
      stride_o       : out std_logic_vector(13 downto 0);
      pal_a_o        : out std_logic_vector(7 downto 0);
      pal_dw_o       : out std_logic_vector(23 downto 0);
      pal_wr_o       : out std_logic;

      -- the pixel expander (mac_vexp.vhd): the depth (0 = none, 1/2/3 = 1/2/4 bit), the
      -- packed screen's byte offset in the VRAM and its height
      exp_depth_o    : out std_logic_vector(1 downto 0);
      exp_base_o     : out std_logic_vector(21 downto 0);
      exp_lines_o    : out std_logic_vector(11 downto 0)
   );
end entity mac_dafb;

architecture synthesis of mac_dafb is

   -- the 128 longs of $000..$1FF
   type t_regs is array (0 to 127) of std_logic_vector(31 downto 0);
   signal regs       : t_regs := (others => (others => '0'));

   constant C_R_CTRL1  : natural := 2;
   constant C_R_CTRL2  : natural := 3;
   constant C_R_SENSE  : natural := 7;
   constant C_R_IMASK  : natural := 65;     -- $104
   constant C_R_ISTAT  : natural := 66;     -- $108

   -- the palette: 768 bytes, the index advances per access
   type t_lut is array (0 to 767) of std_logic_vector(7 downto 0);
   signal lut        : t_lut := (others => (others => '0'));
   signal lut_idx    : natural range 0 to 767 := 0;
   signal lut_ent    : unsigned(7 downto 0) := (others => '0');      -- lut_idx / 3
   signal lut_ch     : natural range 0 to 2 := 0;                    -- lut_idx mod 3
   signal lut_r, lut_g : std_logic_vector(7 downto 0) := (others => '0');

   -- the mode
   signal m_ena      : std_logic := '0';
   -- M4 (2026-10-25): the framebuffer reaches the HDMI output only once the CPU has written the
   -- board memory 4096 times since the reset - before that it holds whatever the HyperRAM had,
   -- which showed as static between the ROM's video init and its screen clear (Steve). The
   -- ROM's first writes are its VRAM size probes (one signature per 512 KB, seconds before the
   -- clear), so one write was too early; the clear is tens of thousands. The register lives
   -- HERE because CORE.xdc's false path to the scaler's clocks covers i_dafb's registers only
   -- (a vram_written in main.vhd failed the build by 7.8 ns on that crossing).
   signal vram_cnt   : unsigned(12 downto 0) := (others => '0');
   signal vram_seen  : std_logic := '0';
   signal m_w, m_h   : unsigned(11 downto 0) := (others => '0');
   signal m_depth    : natural range 0 to 24 := 0;
   signal m_stride   : unsigned(13 downto 0) := (others => '0');
   signal m_off      : unsigned(15 downto 0) := (others => '0');

   -- the VBL
   signal vbl_cnt    : natural range 0 to G_VBL_PERIOD - 1 := 0;

   -- the access
   signal busy       : std_logic := '0';
   signal ready_r    : std_logic := '0';
   signal dout_r     : std_logic_vector(15 downto 0) := (others => '0');
   signal pal_wr_r   : std_logic := '0';
   signal pal_a_r    : std_logic_vector(7 downto 0) := (others => '0');
   signal pal_dw_r   : std_logic_vector(23 downto 0) := (others => '0');

   -- the VGA monitor's sense (QEMU macfb_sense_read, sense code 7, ext_sense 5)
   function sense_read(w : std_logic_vector(2 downto 0)) return std_logic_vector is
      variable nw : std_logic_vector(2 downto 0);
   begin
      nw := not w;
      -- ext_sense bit 1 clear: pins 10-7 together
      if (nw and "110") /= "000" then
         return nw or "110";
      end if;
      return "000";
   end function;

begin

   dout_o   <= dout_r;
   ready_o  <= ready_r;
   irq_o    <= '1' when (regs(C_R_ISTAT)(2 downto 0) and regs(C_R_IMASK)(2 downto 0)) /= "000" else '0';
   dbg_o    <= regs(C_R_ISTAT)(2 downto 0) & regs(C_R_IMASK)(2 downto 0);

   ena_o    <= m_ena and vram_seen;
   hsize_o  <= std_logic_vector(m_w);
   vsize_o  <= std_logic_vector(m_h);
   format_o <= "00011";                                    -- ascal: 8 bpp with the palette
   -- 8 bit: the packed screen itself; 1/2/4 bit: the expander's shadow (row 0 at its start)
   base_o   <= std_logic_vector(G_VRAM_BASE + resize(m_off, 32)) when m_depth = 8 else
               std_logic_vector(G_VRAM_BASE + resize(G_SHADOW, 32));
   stride_o <= std_logic_vector(m_stride);
   exp_depth_o <= "01" when m_depth = 1 else "10" when m_depth = 2 else "11" when m_depth = 4 else "00";
   exp_base_o  <= std_logic_vector(resize(m_off, 22));
   exp_lines_o <= std_logic_vector(m_h);
   pal_a_o  <= pal_a_r;
   pal_dw_o <= pal_dw_r;
   pal_wr_o <= pal_wr_r;

   p_dafb : process (clk_i)
      variable v_reg   : natural range 0 to 127;
      variable v_hi    : boolean;                           -- the high word of the long
      variable v_val   : std_logic_vector(31 downto 0);
      variable v_word  : std_logic_vector(15 downto 0);
      variable v_byte  : std_logic_vector(7 downto 0);
      variable v_c1, v_c2 : std_logic_vector(7 downto 0);
      variable v_next  : natural range 0 to 768;
   begin
      if rising_edge(clk_i) then
         ready_r  <= '0';
         pal_wr_r <= '0';

         if vram_wr_i = '1' and vram_cnt(12) = '0' then vram_cnt <= vram_cnt + 1; end if;
         if G_WR_GATE then vram_seen <= vram_cnt(12); else vram_seen <= '1'; end if;
         if rst_i = '1' then vram_cnt <= (others => '0'); vram_seen <= '0'; end if;

         -- the VBL: 60.15 Hz into the status register
         if vbl_cnt = G_VBL_PERIOD - 1 then
            vbl_cnt <= 0;
            regs(C_R_ISTAT)(2) <= '1';
         else
            vbl_cnt <= vbl_cnt + 1;
         end if;

         v_reg := to_integer(unsigned(rs_i(8 downto 2)));
         v_hi  := false;                                  -- both halves are the register's 16 bits

         if aen_i = '0' then
            busy <= '0';
         elsif busy = '0' then
            ---------------------------------------------------------------
            -- the first clock of an access: do it, answer the next clock
            ---------------------------------------------------------------
            busy    <= '1';
            ready_r <= '1';
            dout_r  <= (others => '0');

            if rs_i(11 downto 9) = "000" then
               ------------------------------------------------------------
               -- $000..$1FF: the register longs
               ------------------------------------------------------------
               v_val := regs(v_reg);
               if v_hi then v_word := v_val(31 downto 16); else v_word := v_val(15 downto 0); end if;

               if rd_i = '1' then
                  if v_reg = C_R_SENSE then
                     dout_r <= x"00" & "00000" & sense_read(v_val(2 downto 0));
                  else
                     dout_r <= v_word;
                  end if;
               elsif wr_i = '1' then
                  -- a word, or one byte of it
                  if uds_n_i = '0' then v_word(15 downto 8) := din_i(15 downto 8); end if;
                  if lds_n_i = '0' then v_word(7 downto 0)  := din_i(7 downto 0);  end if;
                  if v_hi then v_val(31 downto 16) := v_word; else v_val(15 downto 0) := v_word; end if;

                  if v_reg = 67 then
                     -- INTR CLEAR: any write clears the VBL (QEMU; the ROM's driver writes 0 with
                     -- clr.l and then waits for the bit to go, 2026-10-22)
                     regs(C_R_ISTAT)(2) <= '0';
                  else
                     regs(v_reg) <= v_val;
                  end if;

                  -- a CTRL register: the mode (QEMU's VGA table, the low bytes)
                  if (v_reg = C_R_CTRL1 or v_reg = C_R_CTRL2) and v_val /= x"00000000" then
                     if v_reg = C_R_CTRL1 then
                        v_c1 := v_val(7 downto 0);  v_c2 := regs(C_R_CTRL2)(7 downto 0);
                     else
                        v_c1 := regs(C_R_CTRL1)(7 downto 0);  v_c2 := v_val(7 downto 0);
                     end if;
                     if v_c1 = x"00" then                              -- 640x480 (CTRL1 $100)
                        m_w <= to_unsigned(640, 12); m_h <= to_unsigned(480, 12);
                        m_stride <= to_unsigned(16#400#, 14); m_off <= x"1000";
                        case v_c2 is
                           when x"1E"  => m_depth <= 1;  m_ena <= '1';
                           when x"0E"  => m_depth <= 2;  m_ena <= '1';
                           when x"06"  => m_depth <= 4;  m_ena <= '1';
                           when x"02"  => m_depth <= 8;  m_ena <= '1';
                           when x"FF"  => m_depth <= 24; m_ena <= '0'; m_stride <= to_unsigned(16#1000#, 14);
                           when others => null;
                        end case;
                     elsif v_c1 = x"D0" then                           -- 800x600 (CTRL1 $0D0)
                        m_w <= to_unsigned(800, 12); m_h <= to_unsigned(600, 12);
                        m_stride <= to_unsigned(16#340#, 14); m_off <= x"0E00";
                        case v_c2 is
                           when x"0E"  => m_depth <= 1;  m_ena <= '1';
                           when x"06"  => m_depth <= 2;  m_ena <= '1';
                           when x"02"  => m_depth <= 4;  m_ena <= '1';
                           when x"00"  => m_depth <= 8;  m_ena <= '1';
                           when others => null;
                        end case;
                     elsif v_c1 = x"40" and v_c2 = x"00" then          -- 800x600 24 bit (CTRL1 $340, CTRL2 $100)
                        m_w <= to_unsigned(800, 12); m_h <= to_unsigned(600, 12);
                        m_stride <= to_unsigned(16#D00#, 14); m_off <= x"0E00";
                        m_depth <= 24; m_ena <= '0';
                     end if;
                  end if;
               end if;

            elsif rs_i(11 downto 4) = x"20" then
               ------------------------------------------------------------
               -- $200: the LUT index
               ------------------------------------------------------------
               if wr_i = '1' and lds_n_i = '0' then
                  lut_idx <= to_integer(unsigned(din_i(7 downto 0))) * 3;
                  lut_ent <= unsigned(din_i(7 downto 0));
                  lut_ch  <= 0;
               elsif rd_i = '1' then
                  dout_r <= (others => '0');
               end if;

            elsif rs_i(11 downto 4) = x"21" then
               ------------------------------------------------------------
               -- $210..$213: one palette byte per access, the index advances
               ------------------------------------------------------------
               if lut_idx = 767 then v_next := 0; else v_next := lut_idx + 1; end if;
               if rd_i = '1' or wr_i = '1' then
                  -- the index advances: byte, channel, entry
                  lut_idx <= v_next;
                  if lut_ch = 2 then
                     lut_ch  <= 0;
                     lut_ent <= lut_ent + 1;                     -- wraps with the index
                  else
                     lut_ch  <= lut_ch + 1;
                  end if;
               end if;
               if rd_i = '1' then
                  dout_r  <= lut(lut_idx) & lut(lut_idx);
               elsif wr_i = '1' then
                  if lds_n_i = '0' then v_byte := din_i(7 downto 0); else v_byte := din_i(15 downto 8); end if;
                  lut(lut_idx) <= v_byte;
                  case lut_ch is
                     when 0 => lut_r <= v_byte;
                     when 1 => lut_g <= v_byte;
                     when others =>
                        -- the triplet is complete: the entry to the framebuffer's palette
                        pal_a_r  <= std_logic_vector(lut_ent);
                        pal_dw_r <= lut_r & lut_g & v_byte;
                        pal_wr_r <= '1';
                  end case;
               end if;
            end if;
            -- $300..$7FF: ignored, reads 0
         end if;

         if rst_i = '1' then
            busy     <= '0';
            ready_r  <= '0';
            lut_idx  <= 0;
            lut_ent  <= (others => '0');
            lut_ch   <= 0;
            regs(C_R_IMASK) <= (others => '0');
            regs(C_R_ISTAT) <= (others => '0');
            regs(C_R_SENSE) <= (others => '0');
            m_ena    <= '0';
         end if;
      end if;
   end process p_dafb;

end architecture synthesis;
