----------------------------------------------------------------------------------
-- MegaMac: core video timing for the M2M framework
--
-- The Macintosh picture reaches HDMI through the ascal framebuffer (RTG VRAM in
-- HyperRAM, M2M exception 12/19). The framework still needs a video signal from
-- the core on video_clk for the analog VGA output, its OSM overlay and ascal's
-- input syncs (digital_pipeline.vhd gates only i_ce with fb_ena). This block
-- makes one: PAL-like, 50.08 Hz, frame-locked 7.09 MHz pixel enable on the
-- 28.375 MHz core clock (454 pixels x 312 lines, like the Amiga chipset it
-- replaces, so the framework's line buffers and the analog line doubler see
-- what they were built for). Syncs are ACTIVE HIGH, blanks cover the syncs.
--
-- Picture: the classic Macintosh desktop grey (1-pixel checkerboard) so that a
-- running core is visible on the analog output even before the Mac boots; a
-- future increment replaces it with the real Macintosh video (60 Hz).
----------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mac_video_timing is
   port (
      clk_i       : in  std_logic;                     -- 28.375 MHz
      rst_i       : in  std_logic;
      ce_o        : out std_logic;                     -- 7.09 MHz pixel enable, frame-locked
      ce_ovl_o    : out std_logic;                     -- overlay enable: every clock
      hs_o        : out std_logic;
      vs_o        : out std_logic;
      hblank_o    : out std_logic;
      vblank_o    : out std_logic;
      red_o       : out std_logic_vector(7 downto 0);
      green_o     : out std_logic_vector(7 downto 0);
      blue_o      : out std_logic_vector(7 downto 0)
   );
end entity mac_video_timing;

architecture synthesis of mac_video_timing is
   constant C_H_TOTAL   : natural := 454;   -- pixels per line at 7.09 MHz = 64.0 us
   constant C_H_SYNC_ON : natural := 8;
   constant C_H_SYNC_OFF: natural := 41;    -- 33 px = 4.65 us
   constant C_H_ACT_ON  : natural := 96;    -- 352 active pixels
   constant C_H_ACT_OFF : natural := 448;
   constant C_V_TOTAL   : natural := 312;   -- lines per frame = 50.08 Hz
   constant C_V_SYNC_ON : natural := 2;
   constant C_V_SYNC_OFF: natural := 5;
   constant C_V_ACT_ON  : natural := 29;    -- 280 active lines
   constant C_V_ACT_OFF : natural := 309;

   signal ce_cnt  : unsigned(1 downto 0) := (others => '0');
   signal ce      : std_logic;
   signal hpos    : natural range 0 to C_H_TOTAL - 1 := 0;
   signal vpos    : natural range 0 to C_V_TOTAL - 1 := 0;
   signal hs, vs, hbl, vbl : std_logic := '0';
   signal pix     : std_logic := '0';
begin
   ce       <= '1' when ce_cnt = "11" else '0';
   ce_o     <= ce;
   ce_ovl_o <= '1';

   p_timing : process (clk_i)
   begin
      if rising_edge(clk_i) then
         ce_cnt <= ce_cnt + 1;
         if ce = '1' then
            if hpos = C_H_TOTAL - 1 then
               hpos <= 0;
               if vpos = C_V_TOTAL - 1 then
                  vpos <= 0;
               else
                  vpos <= vpos + 1;
               end if;
            else
               hpos <= hpos + 1;
            end if;
            -- registered outputs, one pixel late like the real chipset's
            hs  <= '1' when hpos >= C_H_SYNC_ON and hpos < C_H_SYNC_OFF else '0';
            vs  <= '1' when vpos >= C_V_SYNC_ON and vpos < C_V_SYNC_OFF else '0';
            hbl <= '0' when hpos >= C_H_ACT_ON  and hpos < C_H_ACT_OFF  else '1';
            vbl <= '0' when vpos >= C_V_ACT_ON  and vpos < C_V_ACT_OFF  else '1';
            pix <= to_unsigned(hpos, 1)(0) xor to_unsigned(vpos, 1)(0);
         end if;
         if rst_i = '1' then
            ce_cnt <= (others => '0');
            hpos   <= 0;
            vpos   <= 0;
         end if;
      end if;
   end process p_timing;

   hs_o     <= hs;
   vs_o     <= vs;
   hblank_o <= hbl;
   vblank_o <= vbl;
   -- M4 (2026-10-25): black, not the checkerboard - scaled to the HDMI mode the 1-pixel
   -- pattern looked like static during the ROM load (Steve); the checkerboard stays
   -- available as `pix` for a bench.
   red_o    <= (others => '0');
   green_o  <= (others => '0');
   blue_o   <= (others => '0');
end architecture synthesis;
