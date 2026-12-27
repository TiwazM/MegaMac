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
--   $400 SCAN (MegaMac, 2026-12-08, the drawing round; no DAFB has it): the DOUBLED
--        SCAN-OUT for the games - bit 0 set = the scaler is handed HALF the width and
--        height of the Mac's mode (320x240 for 640x480, 400x300, 512x384, ...), so the
--        frame's top-left quarter fills the screen with every pixel doubled (the
--        framework shows an exact half size 2:1; 832x624 and 1152x870 halves are scaled
--        to the mode instead), bit 1 set = the rows are PACKED, the stride halved too
--        (a 320x240 frame contiguous at 320 bytes a row at 8 bit); the base stays the
--        mode's. Only at 8/16/32 bit (ignored below 8), cleared by a reset. Reads back
--        $4D (an 'M') in the high byte and the bits in the low one: a real DAFB and QEMU
--        read 0 at $400, so the high byte tells a program the register exists. Quake
--        doubled its 320x200 frame with the blitter, 7 ms a frame at the VRAM port's pace.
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
      -- M5: the monitor on the sense lines (the menu; the ROM senses it at its start, one
      -- resolution each): 0 VGA 640x480, 1 16-inch 832x624, 2 19-inch 1024x768,
      -- 3 21-inch 1152x870, 4 12-inch 512x384, 5 Hi-Res 640x480
      mon_i          : in  std_logic_vector(2 downto 0) := "000";
      -- M5 (2026-10-26): the boot picture - while spl_on_i is set and the CPU has not
      -- drawn yet (vram_seen), the framebuffer is the 16-bit picture at the VRAM's start
      -- (behind a 256-byte header; the firmware loads /megamac/splash.bin there), 1:1 in
      -- the HDMI mode of the monitor; the first screen the CPU draws ends it for good,
      -- until spl_on_i drops (the firmware re-arms it with a new picture)
      spl_on_i       : in  std_logic := '0';
      spl_w_i        : in  std_logic_vector(11 downto 0) := (others => '0');
      spl_h_i        : in  std_logic_vector(11 downto 0) := (others => '0');
      spl_act_o      : out std_logic;
      irq_o          : out std_logic;                      -- the slot interrupt (high = active)
      dbg_o          : out std_logic_vector(5 downto 0);   -- INTR STATUS 2..0 & INTR MASK 2..0 (the firmware's 'd')

      -- the framebuffer (ascal through the framework)
      ena_o          : out std_logic;
      hsize_o        : out std_logic_vector(11 downto 0);
      vsize_o        : out std_logic_vector(11 downto 0);
      format_o       : out std_logic_vector(5 downto 0);   -- ascal's: 8 bpp palette, or 16 bpp 1:5:5:5 byte-swapped
      base_o         : out std_logic_vector(31 downto 0);
      stride_o       : out std_logic_vector(13 downto 0);
      pal_a_o        : out std_logic_vector(7 downto 0);
      pal_dw_o       : out std_logic_vector(23 downto 0);
      pal_wr_o       : out std_logic;

      -- the pixel expander (mac_vexp.vhd): the depth (0 = none, 1/2/3 = 1/2/4 bit), the
      -- packed screen's byte offset in the VRAM and its height
      exp_depth_o    : out std_logic_vector(1 downto 0);
      exp_base_o     : out std_logic_vector(21 downto 0);
      exp_lines_o    : out std_logic_vector(11 downto 0);
      exp_stride_o   : out std_logic_vector(13 downto 0);  -- the row stride (the ROM's, packed below 8 bit on the big monitors)
      exp_size_o     : out std_logic_vector(21 downto 0);  -- lines x stride
      exp_pitch_o    : out std_logic_vector(13 downto 0)   -- the pitch of the shadow's rows: 1024, 2048 for 1152x870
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
   signal m_w, m_h   : unsigned(11 downto 0) := (others => '0');   -- from m_mon
   -- (2026-12-27) the monitor type the ROM SENSED: mon_i latched at the ROM's read of SENSE. The
   -- mode lookup takes this, not the live menu choice - the help menu's Monitor line changes what
   -- the next sense returns (the restart), and until then the ROM's driver keeps the registers of
   -- the type it sensed; on 0.5 a menu change followed by a depth switch read the Mac's 800x600
   -- frame with the 1024x768 geometry (Steve, 8.1: every row shown with the next row's start, the
   -- bottom fifth unwritten) until the restart.
   signal m_mon      : std_logic_vector(2 downto 0) := "000";
   signal m_depth    : natural range 0 to 32 := 0;
   -- the boot picture (registered here: the outputs start at i_dafb's registers, see above)
   signal spl_on_r   : std_logic := '0';
   signal spl_w_r, spl_h_r : unsigned(11 downto 0) := (others => '0');
   signal spl_done   : std_logic := '0';                           -- the CPU has drawn: over
   signal spl_act    : std_logic;
   -- the RAMDAC's command register: two indexed bytes at $220, the index from $200 (bit 0);
   -- the ROM probes index 0 (write 6, read 6 = the AC842a with the 16-bit set) and reads
   -- index 1 as 0 (the simpler variant)
   signal dac_idx    : std_logic := '0';
   signal dac_cmd0   : std_logic_vector(7 downto 0) := (others => '0');
   signal dac_cmd1   : std_logic_vector(7 downto 0) := (others => '0');
   signal m_stride   : unsigned(13 downto 0) := (others => '0');
   signal m_size     : unsigned(21 downto 0) := (others => '0');   -- lines x stride, one clock after a mode
   signal m_pitch    : unsigned(13 downto 0);
   signal m_off      : unsigned(20 downto 0) := (others => '0');   -- the frame buffer's byte offset in the VRAM
   -- $400 SCAN: the doubled scan-out (bit 0) with packed rows (bit 1), 8 bit and up
   signal scan_dbl   : std_logic := '0';
   signal scan_pack  : std_logic := '0';
   signal dbl_act    : std_logic;
   signal d_w, d_h   : unsigned(11 downto 0);                      -- the sizes handed to the scaler
   signal d_stride   : unsigned(13 downto 0);

   -- the VBL
   signal vbl_cnt    : natural range 0 to G_VBL_PERIOD - 1 := 0;

   -- the access
   signal busy       : std_logic := '0';
   signal ready_r    : std_logic := '0';
   signal dout_r     : std_logic_vector(15 downto 0) := (others => '0');
   signal pal_wr_r   : std_logic := '0';
   signal pal_a_r    : std_logic_vector(7 downto 0) := (others => '0');
   signal pal_dw_r   : std_logic_vector(23 downto 0) := (others => '0');

   -- the monitor's sense lines (QEMU macfb_sense_read): a sense code (the lines tied to
   -- ground) or, for code 7, the extended sense (ext bit clear = two pins tied: bit 0 pins
   -- 7-4, bit 1 pins 10-7, bit 2 pins 4-10) read back against the lines the host drives.
   -- The ROM's extended codes: VGA $17 = ext 5, 16-inch $2D = ext 3, 19-inch $3A = ext 6;
   -- the 21-inch is code 0, the 12-inch RGB 2, the Hi-Res 6 (the ROM analysis, 2026-10-25).
   function sense_read(w : std_logic_vector(2 downto 0); mon : std_logic_vector(2 downto 0)) return std_logic_vector is
      variable nw    : std_logic_vector(2 downto 0);
      variable code  : std_logic_vector(2 downto 0);
      variable ext   : std_logic_vector(2 downto 0);
      variable v     : std_logic_vector(2 downto 0);
   begin
      nw := not w;
      case mon is
         when "001"  => code := "111"; ext := "011";    -- 16-inch 832x624
         when "010"  => code := "111"; ext := "110";    -- 19-inch 1024x768
         when "011"  => code := "000"; ext := "000";    -- 21-inch 1152x870
         when "100"  => code := "010"; ext := "000";    -- 12-inch RGB 512x384
         when "101"  => code := "110"; ext := "000";    -- Hi-Res 640x480
         when others => code := "111"; ext := "101";    -- VGA 640x480
      end case;
      if code = "111" then
         v := "000";
         if ext(0) = '0' and (nw and "011") /= "000" then v := nw or "011"; end if;
         if ext(1) = '0' and (nw and "110") /= "000" then v := nw or "110"; end if;
         if ext(2) = '0' and (nw and "101") /= "000" then v := nw or "101"; end if;
         return v;
      end if;
      return (not code) or nw;
   end function;

   -- the depth from the RAMDAC's command byte (index 0 of $220: the ROM's per-depth values
   -- $80/$88/$90/$98/$9E/$9C for 1/2/4/8/16/32 bits at 640x480, $A0.., $C0.. on the others)
   function f_depth(cmd : std_logic_vector(7 downto 0)) return natural is
   begin
      if cmd(2 downto 1) = "11" then return 16; end if;
      if cmd(2 downto 1) = "10" then return 32; end if;
      case cmd(4 downto 3) is
         when "00"   => return 1;
         when "01"   => return 2;
         when "10"   => return 4;
         when others => return 8;
      end case;
   end function;

begin

   dout_o   <= dout_r;
   ready_o  <= ready_r;
   irq_o    <= '1' when (regs(C_R_ISTAT)(2 downto 0) and regs(C_R_IMASK)(2 downto 0)) /= "000" else '0';
   dbg_o    <= regs(C_R_ISTAT)(2 downto 0) & regs(C_R_IMASK)(2 downto 0);

   spl_act   <= spl_on_r and not vram_seen and not spl_done;
   spl_act_o <= spl_act;
   ena_o    <= '1' when spl_act = '1' else m_ena and vram_seen;
   -- the doubled scan-out ($400): half the mode's size, the rows packed on request
   dbl_act  <= scan_dbl when m_depth >= 8 else '0';
   d_w      <= '0' & m_w(11 downto 1) when dbl_act = '1' else m_w;
   d_h      <= '0' & m_h(11 downto 1) when dbl_act = '1' else m_h;
   d_stride <= '0' & m_stride(13 downto 1) when dbl_act = '1' and scan_pack = '1' else m_stride;
   hsize_o  <= std_logic_vector(spl_w_r) when spl_act = '1' else std_logic_vector(d_w);
   vsize_o  <= std_logic_vector(spl_h_r) when spl_act = '1' else std_logic_vector(d_h);
   -- ascal: 8 bpp with the palette, 16 bpp 1:5:5:5 and 32 bpp xRGB, both BIG-ENDIAN as
   -- the Mac writes them (format bit 5, M2M exception fb-bigendian, 2026-10-25: ascal's own
   -- 16-bit pixel is the word little-endian, its 32-bit one the bytes R, G, B, x - the
   -- Amiga driver's "swap bytes" bit 5 was never implemented, and with it ignored a grey Mac
   -- desktop showed dark red, white pink)
   format_o <= "101100" when spl_act = '1' or m_depth = 16 else "100110" when m_depth = 32 else "000011";
   -- 8/16/32 bit: the packed screen itself; 1/2/4 bit: the expander's shadow (row 0 at its start)
   base_o   <= std_logic_vector(G_VRAM_BASE + 256) when spl_act = '1' else
               std_logic_vector(G_VRAM_BASE + resize(m_off, 32)) when m_depth >= 8 else
               std_logic_vector(G_VRAM_BASE + resize(G_SHADOW, 32));
   -- the scaler's stride: the packed screen's, or the shadow's pitch (1024 bytes, 2048 at
   -- 1152x870: the ROM packs the 1/2/4-bit rows of the big monitors, 512 bytes at 1024x768,
   -- so the shadow has its own pitch, a power of two - 2026-10-25)
   m_pitch  <= to_unsigned(2048, 14) when m_w > 1024 else to_unsigned(1024, 14);
   stride_o <= std_logic_vector(resize(spl_w_r & '0', 14)) when spl_act = '1' else
               std_logic_vector(d_stride) when m_depth >= 8 else std_logic_vector(m_pitch);
   exp_pitch_o <= std_logic_vector(m_pitch);
   exp_depth_o <= "00" when spl_act = '1' else "01" when m_depth = 1 else "10" when m_depth = 2 else "11" when m_depth = 4 else "00";
   exp_base_o  <= std_logic_vector(resize(m_off, 22));
   exp_lines_o <= std_logic_vector(m_h);
   exp_stride_o <= std_logic_vector(m_stride);
   exp_size_o   <= std_logic_vector(m_size);
   pal_a_o  <= pal_a_r;
   pal_dw_o <= pal_dw_r;
   pal_wr_o <= pal_wr_r;

   p_dafb : process (clk_i)
      variable v_reg   : natural range 0 to 127;
      variable v_hi    : boolean;                           -- the high word of the long
      variable v_val   : std_logic_vector(31 downto 0);
      variable v_word  : std_logic_vector(15 downto 0);
      variable v_byte  : std_logic_vector(7 downto 0);
      variable v_c1    : std_logic_vector(11 downto 0);     -- CTRL1's row stride in longwords
      variable v_next  : natural range 0 to 768;
   begin
      if rising_edge(clk_i) then
         ready_r  <= '0';
         pal_wr_r <= '0';

         if vram_wr_i = '1' and vram_cnt(12) = '0' then vram_cnt <= vram_cnt + 1; end if;
         if G_WR_GATE then vram_seen <= vram_cnt(12); else vram_seen <= '1'; end if;
         if rst_i = '1' then vram_cnt <= (others => '0'); vram_seen <= '0'; end if;
         spl_on_r <= spl_on_i;
         spl_w_r  <= unsigned(spl_w_i);
         spl_h_r  <= unsigned(spl_h_i);
         if spl_on_r = '0' then spl_done <= '0'; elsif vram_seen = '1' then spl_done <= '1'; end if;

         -- the mode, from the registers as the ROM's driver programs them (the ROM analysis,
         -- 2026-10-25): width and height from the monitor; the row stride = CTRL1's low word
         -- in longwords; the frame-buffer base from VADDR1 (bits 20..9) and VADDR2 (8..5);
         -- the depth from the RAMDAC command byte
         -- (the width and height are taken when the ROM sets a mode, below: a menu change
         -- must not move the picture before the Mac restarts, 2026-10-25)
         m_stride <= unsigned(regs(C_R_CTRL1)(11 downto 0)) & "00";
         m_off    <= unsigned(regs(0)(11 downto 0)) & unsigned(regs(1)(3 downto 0)) & "00000";
         m_depth  <= f_depth(dac_cmd0);
         m_size   <= resize(m_h * m_stride, 22);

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
                     dout_r <= x"00" & "00000" & sense_read(v_val(2 downto 0), mon_i);
                     m_mon  <= mon_i;                          -- the type the ROM is reading now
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

                  -- a CTRL register written: the ROM has set a mode for the monitor it sensed,
                  -- the picture may come
                  if (v_reg = C_R_CTRL1 or v_reg = C_R_CTRL2) and v_val /= x"00000000" then
                     m_ena <= '1';
                     if v_reg = C_R_CTRL1 then v_c1 := v_val(11 downto 0); else v_c1 := regs(C_R_CTRL1)(11 downto 0); end if;
                     case m_mon is
                        when "001"  => m_w <= to_unsigned(832, 12);  m_h <= to_unsigned(624, 12);
                        when "010"  => m_w <= to_unsigned(1024, 12); m_h <= to_unsigned(768, 12);
                        when "011"  => m_w <= to_unsigned(1152, 12); m_h <= to_unsigned(870, 12);
                        when "100"  => m_w <= to_unsigned(512, 12);  m_h <= to_unsigned(384, 12);
                        when others =>
                           -- the VGA monitor is the one type with TWO timings (the ROM driver's
                           -- Monitors > Options: 640x480 or 800x600, the choice in PRAM $49),
                           -- told apart by the row stride: 640x480 rows are $100/$200/$400
                           -- longwords (8/16/32 bit; 1..4 bit packed at 1024 bytes too), 800x600
                           -- rows 832 bytes = $0D0, $1A0, $340 (QEMU's VGA table, the lookup
                           -- M4-video's generic decode lost on 2026-10-25: since then the core
                           -- showed the top-left 640x480 of an 800x600 desktop; back 2026-11-15)
                           if v_c1 = x"0D0" or v_c1 = x"1A0" or v_c1 = x"340" then
                              m_w <= to_unsigned(800, 12);  m_h <= to_unsigned(600, 12);
                           else
                              m_w <= to_unsigned(640, 12);  m_h <= to_unsigned(480, 12);
                           end if;
                     end case;
                  end if;
               end if;

            elsif rs_i(11 downto 4) = x"40" then
               ------------------------------------------------------------
               -- $400: SCAN, the doubled scan-out (MegaMac): bit 0 doubled, bit 1 packed
               -- rows; reads back $4D in the high byte
               ------------------------------------------------------------
               if wr_i = '1' and lds_n_i = '0' then
                  scan_dbl  <= din_i(0);
                  scan_pack <= din_i(1);
               elsif rd_i = '1' then
                  dout_r <= x"4D" & "000000" & scan_pack & scan_dbl;
               end if;

            elsif rs_i(11 downto 4) = x"20" then
               ------------------------------------------------------------
               -- $200: the LUT index
               ------------------------------------------------------------
               if wr_i = '1' and lds_n_i = '0' then
                  lut_idx <= to_integer(unsigned(din_i(7 downto 0))) * 3;
                  lut_ent <= unsigned(din_i(7 downto 0));
                  lut_ch  <= 0;
                  dac_idx <= din_i(0);
               elsif rd_i = '1' then
                  dout_r <= (others => '0');
               end if;

            elsif rs_i(11 downto 4) = x"22" then
               ------------------------------------------------------------
               -- $220..$223: the RAMDAC command register, indexed by the last $200 write
               ------------------------------------------------------------
               if wr_i = '1' then
                  if lds_n_i = '0' then v_byte := din_i(7 downto 0); else v_byte := din_i(15 downto 8); end if;
                  if dac_idx = '0' then dac_cmd0 <= v_byte; else dac_cmd1 <= v_byte; end if;
               elsif rd_i = '1' then
                  if dac_idx = '0' then dout_r <= dac_cmd0 & dac_cmd0; else dout_r <= (others => '0'); end if;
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
            -- the rest of $300..$7FF: ignored, reads 0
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
            m_mon    <= mon_i;                                 -- (a reset: the ROM senses next)
            m_ena    <= '0';
            scan_dbl <= '0';
            scan_pack <= '0';
            dac_idx  <= '0';
            dac_cmd0 <= (others => '0');
            dac_cmd1 <= (others => '0');
         end if;
      end if;
   end process p_dafb;

end architecture synthesis;
