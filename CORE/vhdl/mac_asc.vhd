----------------------------------------------------------------------------------
-- MegaMac: the Apple Sound Chip, EASC flavour (increment M4, 2026-10-24)
--
-- The Quadra 800's sound chip at $50F14000, after QEMU's hw/audio/asc.c
-- (GPL-2.0-or-later, Laurent Vivier / Mark Cave-Ayland): two 1 KB FIFOs (A at
-- $000-$3FF = the left channel, B at $400-$7FF = the right), the registers at
-- $800 (VERSION $B0 = EASC, MODE 0 off / 1 FIFO / 2 wavetable, CONTROL, FIFOMODE
-- bit 7 = clear the FIFOs, FIFOIRQ = the status - A half empty $01, A full or
-- empty $02, B half $04, B full or empty $08 - which a read clears, WAVECTRL,
-- VOLUME bits 7..5, CLOCK, the four wavetable voices at $810: phase and increment,
-- 32 bits big-endian, 9.15 fixed point) and the EASC's extended registers at $F00
-- (channel A) and $F20 (B): INTCTRL (+$09) bit 0 enables the half-empty interrupt
-- of the channel (0 after reset, as on the EASC).
--
-- FIFO mode: a write anywhere in a FIFO's window pushes the byte; the FIFO is
-- played at 22257 Hz (G_SAMPLE_DIV clocks per sample), the samples unsigned 8-bit
-- (silence $80), scaled by the volume into the 16-bit signed outputs. The
-- interrupt (level, to VIA2's CB1 through mac_io) rises at 512 bytes left (half,
-- if INTCTRL allows) on a put and on a get, at a full FIFO (1023) and at an empty
-- one, and - with both FIFOs empty for 1024 sample times - as the idle keep-alive
-- QEMU sends (both halves and empties set): the Sound Manager counts on it.
-- Reading FIFOIRQ clears the status and the interrupt; a mode change or FIFOMODE
-- bit 7 resets the FIFOs and lowers it. Outside FIFO mode the windows are plain
-- RAM (the wavetable): mode 2 plays four voices, voices 0/1 from A, 2/3 from the
-- upper half of B, phase += increment per sample, index = phase >> 15 (9 bits),
-- the sum >> 2 to both outputs, the phases written back to the registers so the
-- ROM's startup chime reads what it expects.
--
-- The host port: one byte per clock into the FIFO RAM (a word write to a FIFO
-- pushes two bytes over two clocks, busy_o holds the bus meanwhile), the read
-- data one clock after the strobe (block RAM).
----------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mac_asc is
   generic (
      G_SAMPLE_DIV : natural := 1275                  -- 28.375 MHz / 22257 Hz
   );
   port (
      clk_i          : in  std_logic;
      rst_i          : in  std_logic;
      stb_i          : in  std_logic;                 -- one access (the bus's strobe clock)
      addr_i         : in  std_logic_vector(11 downto 1);
      rw_i           : in  std_logic;                 -- '1' = read
      uds_n_i        : in  std_logic;
      lds_n_i        : in  std_logic;
      wdata_i        : in  std_logic_vector(15 downto 0);
      rdata_o        : out std_logic_vector(15 downto 0);   -- valid the clock after stb_i
      busy_o         : out std_logic;                 -- a second byte still going in
      irq_o          : out std_logic;
      audio_l_o      : out signed(15 downto 0);
      audio_r_o      : out signed(15 downto 0)
   );
end entity mac_asc;

architecture synthesis of mac_asc is

   -- the two 1 KB RAMs (FIFO or wavetable): M2M's tdp_ram as block RAM (2026-10-25: as an
   -- array in this process they synthesised to 14,700 LUTs of registers and multiplexers).
   -- Port A is the host's (writes, and the readback of a window), port B the sampler's.
   -- The write port is driven combinationally from the access, so a write lands in the
   -- clock of the FIFO count it belongs to (a registered write came one clock after the
   -- count, and the sampler read a byte the clock before it was there).
   signal ha_we_a, ha_we_b     : std_logic;
   signal ha_addr_a, ha_addr_b : std_logic_vector(9 downto 0);
   signal ha_din_a, ha_din_b   : std_logic_vector(7 downto 0);
   signal wr_win               : std_logic;                 -- a write into a FIFO window this clock
   type t_regs is array (0 to 95) of std_logic_vector(7 downto 0);
   signal regs     : t_regs := (others => (others => '0'));
   -- the EASC's extended registers, 32 per FIFO ($F00.. A, $F20.. B; QEMU asc.c): 4/5 the
   -- sample rate (kept, read back, not used: the sampler runs at 22257 Hz), 8 FIFOCTRL
   -- (bit 7 + bit 1 = CD-XA decompression), 9 INTCTRL (bit 0 = half-empty interrupt),
   -- 16..23 the four CD-XA filter pairs (f1, f0 as signed bytes)
   type t_ext is array (0 to 31) of std_logic_vector(7 downto 0);
   signal ext_a, ext_b : t_ext := (others => (others => '0'));

   -- CD-XA BRR decoding (M4, 2026-10-25, after QEMU's generate_fifo): a packet is a flags
   -- byte (bits 3..0 the shift, 7..4 the filter) and 14 bytes of nibbles = 28 samples, low
   -- nibble first; sample = (nibble << 12 >> shift) + ((last0 * f0 + last1 * f1 + 32) >> 6),
   -- clamped to 16 bits, played as its high byte. The Quadra 800 ROM plays its boot chime
   -- this way (compression 6 of its 'snd ' resource); the Sound Manager's sounds are raw.
   type t_xa is record
      in_pkt : std_logic;
      n      : natural range 0 to 27;
      flags  : std_logic_vector(7 downto 0);
      val    : std_logic_vector(7 downto 0);
      last0  : signed(15 downto 0);
      last1  : signed(15 downto 0);
   end record;
   constant C_XA_RESET : t_xa := ('0', 0, x"00", x"00", (others => '0'), (others => '0'));
   signal xa_a, xa_b : t_xa := C_XA_RESET;
   signal a_need, b_need : std_logic := '0';          -- the data byte after a flags byte is still to read

   -- one FIFO
   type t_fifo is record
      wptr   : unsigned(9 downto 0);
      rptr   : unsigned(9 downto 0);
      cnt    : unsigned(10 downto 0);
      half   : std_logic;                             -- status bit: half empty
      fe     : std_logic;                             -- status bit: full or empty
   end record;
   constant C_FIFO_RESET : t_fifo := ((others => '0'), (others => '0'), (others => '0'), '0', '0');
   signal fa, fb : t_fifo := C_FIFO_RESET;

   signal mode     : std_logic_vector(1 downto 0) := "00";
   signal volume   : unsigned(2 downto 0) := (others => '0');
   signal irq      : std_logic := '0';

   -- host port
   signal h_wr2    : std_logic := '0';                 -- the odd byte of a word write pending
   signal h_addr2  : std_logic_vector(10 downto 0);
   signal h_data2  : std_logic_vector(7 downto 0);
   signal h_rd_a, h_rd_b : std_logic_vector(7 downto 0);
   signal h_st     : natural range 0 to 3 := 0;        -- a window read in progress (two bytes)
   signal h_lane   : std_logic := '0';                 -- the byte the RAM is reading
   signal h_win    : std_logic := '0';                 -- which window
   signal h_rd_reg : std_logic_vector(15 downto 0) := (others => '0');

   -- the sampler
   signal sdiv     : natural range 0 to G_SAMPLE_DIV - 1 := 0;
   signal tick     : std_logic := '0';
   signal s_step   : natural range 0 to 7 := 0;        -- the clocks after a tick
   signal s_rd_a, s_rd_b : std_logic_vector(7 downto 0);
   signal s_addr_a, s_addr_b : unsigned(9 downto 0) := (others => '0');
   signal out_l, out_r : signed(15 downto 0) := (others => '0');
   signal idle_cnt : unsigned(10 downto 0) := (others => '0');   -- sample times with both FIFOs empty

   -- wavetable phases (the registers $810.. are the storage; these are the working copies)
   type t_phase is array (0 to 3) of unsigned(31 downto 0);
   signal ph_sum   : signed(11 downto 0);

   function f_reg32(r : t_regs; base : natural) return unsigned is
   begin
      return unsigned(std_logic_vector'(r(base) & r(base + 1) & r(base + 2) & r(base + 3)));
   end function;

   -- one CD-XA sample from a nibble: the new 16-bit value (also the next last0)
   function f_xa(nib : std_logic_vector(3 downto 0); shift : natural; last0, last1 : signed(15 downto 0);
                 f0, f1 : std_logic_vector(7 downto 0)) return signed is
      variable d : signed(15 downto 0);
      variable p : signed(31 downto 0);
      variable t : signed(31 downto 0);
   begin
      d := signed(std_logic_vector'(nib & x"000"));
      p := resize(last0 * signed(f0), 32) + resize(last1 * signed(f1), 32) + 32;
      t := resize(shift_right(d, shift), 32) + shift_right(p, 6);
      if t < -32768 then t := to_signed(-32768, 32); elsif t > 32767 then t := to_signed(32767, 32); end if;
      return resize(t, 16);
   end function;

   -- the 8-bit sample of a decoded value: t / 256 (towards zero, as QEMU's C does) xor $80
   function f_xa8(t : signed(15 downto 0)) return std_logic_vector is
      variable q : signed(15 downto 0);
   begin
      if t < 0 then q := -shift_right(-t, 8); else q := shift_right(t, 8); end if;
      return std_logic_vector(q(7 downto 0)) xor x"80";
   end function;

   -- an unsigned sample to the signed 16-bit output, scaled by the volume (0..7)
   function f_scale(b : std_logic_vector(7 downto 0); vol : unsigned(2 downto 0)) return signed is
      variable s : signed(15 downto 0);
      variable m : signed(19 downto 0);
   begin
      s := signed(std_logic_vector'((b(7) xor '1') & b(6 downto 0) & x"00"));   -- $80 = silence -> 0
      m := s * signed(std_logic_vector'('0' & std_logic_vector(vol)));   -- 0..7, 16 x 4 bits
      return resize(shift_right(m, 3), 16);
   end function;

begin

   rdata_o   <= h_rd_reg;
   busy_o    <= h_wr2 or '1' when h_st /= 0 else h_wr2;
   irq_o     <= irq;
   audio_l_o <= out_l;
   audio_r_o <= out_r;

   -- the RAMs' port A: a write this clock (the even byte of an access, or the pending odd
   -- one), else the readback address of the access in progress
   wr_win <= '1' when stb_i = '1' and rw_i = '0' and addr_i(11) = '0' and uds_n_i = '0' else '0';
   p_wr : process (all)
      variable v_fifo_a, v_fifo_b : std_logic;
   begin
      v_fifo_a := '0'; v_fifo_b := '0';
      if mode = "01" then
         if fa.cnt /= 1024 then v_fifo_a := '1'; end if;
         if fb.cnt /= 1024 then v_fifo_b := '1'; end if;
      end if;
      ha_we_a   <= '0';
      ha_we_b   <= '0';
      ha_addr_a <= addr_i(9 downto 1) & h_lane;
      ha_addr_b <= addr_i(9 downto 1) & h_lane;
      ha_din_a  <= h_data2;
      ha_din_b  <= h_data2;
      if h_wr2 = '1' then
         if h_addr2(10) = '0' then
            if mode = "01" then ha_we_a <= v_fifo_a; ha_addr_a <= std_logic_vector(fa.wptr);
            else ha_we_a <= '1'; ha_addr_a <= h_addr2(9 downto 0); end if;
         else
            if mode = "01" then ha_we_b <= v_fifo_b; ha_addr_b <= std_logic_vector(fb.wptr);
            else ha_we_b <= '1'; ha_addr_b <= h_addr2(9 downto 0); end if;
         end if;
      elsif wr_win = '1' then
         ha_din_a <= wdata_i(15 downto 8);
         ha_din_b <= wdata_i(15 downto 8);
         if addr_i(10) = '0' then
            if mode = "01" then ha_we_a <= v_fifo_a; ha_addr_a <= std_logic_vector(fa.wptr);
            else ha_we_a <= '1'; ha_addr_a <= addr_i(9 downto 1) & '0'; end if;
         else
            if mode = "01" then ha_we_b <= v_fifo_b; ha_addr_b <= std_logic_vector(fb.wptr);
            else ha_we_b <= '1'; ha_addr_b <= addr_i(9 downto 1) & '0'; end if;
         end if;
      end if;
   end process p_wr;

   i_ram_a : entity work.tdp_ram
      generic map (ADDR_WIDTH => 10, DATA_WIDTH => 8, RAM_STYLE_SELECT => "block")
      port map (clock_a => clk_i, address_a => ha_addr_a, data_a => ha_din_a, wren_a => ha_we_a, q_a => h_rd_a,
                clock_b => clk_i, address_b => std_logic_vector(s_addr_a), data_b => x"00", wren_b => '0', q_b => s_rd_a);
   i_ram_b : entity work.tdp_ram
      generic map (ADDR_WIDTH => 10, DATA_WIDTH => 8, RAM_STYLE_SELECT => "block")
      port map (clock_a => clk_i, address_a => ha_addr_b, data_a => ha_din_b, wren_a => ha_we_b, q_a => h_rd_b,
                clock_b => clk_i, address_b => std_logic_vector(s_addr_b), data_b => x"00", wren_b => '0', q_b => s_rd_b);

   p_asc : process (clk_i)
      variable v_off  : natural range 0 to 4095;
      variable v_hi   : std_logic_vector(7 downto 0);
      variable v_push : std_logic;                     -- a byte into a FIFO this clock
      variable v_pa, v_pb : t_fifo;
      variable v_tick : std_logic;
      variable v_reset_fifos : boolean;
      variable v_xa   : t_xa;
      variable v_t    : signed(15 downto 0);
      variable v_ph   : unsigned(31 downto 0);
      variable v_idx  : natural range 0 to 511;
      variable v_sum  : signed(11 downto 0);

      -- a byte into a FIFO (QEMU asc_fifo_put)
      -- a byte into a FIFO: the count and the pointer; the RAM write is the port's own
      -- (p_wr below, the same conditions), gated by the same "full"
      procedure put(variable f : inout t_fifo; intctrl : std_logic) is
      begin
         if f.cnt = 1024 then return; end if;                   -- full: the byte is lost
         f.wptr := f.wptr + 1;
         f.cnt  := f.cnt + 1;
         if f.cnt <= 16#1FF# then f.half := '1'; else f.half := '0'; end if;
         if f.cnt = 16#200# and intctrl = '1' then irq <= '1'; end if;
         if f.cnt = 16#3FF# then f.fe := '1'; irq <= '1'; end if;
      end procedure;

      -- a byte out of a FIFO (the sampler took ram(rptr))
      procedure got(variable f : inout t_fifo; intctrl : std_logic) is
      begin
         f.rptr := f.rptr + 1;
         f.cnt  := f.cnt - 1;
         if f.cnt <= 16#1FF# then f.half := '1'; else f.half := '0'; end if;
         if f.cnt = 16#1FF# and intctrl = '1' then irq <= '1'; end if;
         if f.cnt = 0 then f.fe := '1'; irq <= '1'; end if;
      end procedure;
   begin
      if rising_edge(clk_i) then
         v_pa := fa;
         v_pb := fb;
         v_reset_fifos := false;


         ------------------------------------------------------------------
         -- the host port
         ------------------------------------------------------------------
         if h_wr2 = '1' then
            -- the odd byte of a word write into a FIFO window
            h_wr2 <= '0';
            if mode = "01" then
               if h_addr2(10) = '0' then put(v_pa, ext_a(9)(0)); else put(v_pb, ext_b(9)(0)); end if;
            end if;
         elsif stb_i = '1' then
            v_off := to_integer(unsigned(addr_i & '0'));
            if rw_i = '1' then
               if addr_i(11) = '0' then
                  h_st  <= 1;                                       -- a FIFO window: two RAM bytes
                  h_win <= addr_i(10);
               else
                  case v_off is
                     when 16#800# => v_hi := x"B0";                -- VERSION: EASC
                     when 16#804# =>
                        -- FIFOIRQ: the status, then cleared, the interrupt lowered
                        v_hi := "0000" & fb.fe & fb.half & fa.fe & fa.half;
                        v_pa.half := '0'; v_pa.fe := '0';
                        v_pb.half := '0'; v_pb.fe := '0';
                        irq <= '0';
                     when others =>
                        if v_off >= 16#800# and v_off < 16#860# then
                           v_hi := regs(v_off - 16#800#);
                        else v_hi := x"00"; end if;
                  end case;
                  -- the even byte of the pair is the register; the odd one its neighbour
                  if v_off >= 16#F00# and v_off < 16#F20# then
                     h_rd_reg <= ext_a(v_off - 16#F00#) & ext_a(v_off - 16#F00# + 1);
                  elsif v_off >= 16#F20# and v_off < 16#F40# then
                     h_rd_reg <= ext_b(v_off - 16#F20#) & ext_b(v_off - 16#F20# + 1);
                  elsif v_off >= 16#800# and v_off < 16#85F# then
                     h_rd_reg <= v_hi & regs(v_off - 16#800# + 1);
                  else
                     h_rd_reg <= v_hi & x"00";
                  end if;
               end if;
            else
               if addr_i(11) = '0' then
                  -- a FIFO window: the even byte now, the odd one next clock
                  if uds_n_i = '0' then
                     if mode = "01" then
                        if addr_i(10) = '0' then put(v_pa, ext_a(9)(0)); else put(v_pb, ext_b(9)(0)); end if;
                     end if;
                  end if;
                  if lds_n_i = '0' then
                     h_wr2   <= '1';
                     h_addr2 <= addr_i(10 downto 1) & '1';
                     h_data2 <= wdata_i(7 downto 0);
                  end if;
               elsif v_off >= 16#800# and v_off < 16#860# then
                  -- the registers (bytes on both lanes)
                  if uds_n_i = '0' then
                     regs(v_off - 16#800#) <= wdata_i(15 downto 8);
                     case v_off is
                        when 16#800# => null;
                        when 16#806# => volume <= unsigned(wdata_i(15 downto 13));
                        when others => null;
                     end case;
                  end if;
                  if lds_n_i = '0' and v_off + 1 < 16#860# then
                     regs(v_off - 16#800# + 1) <= wdata_i(7 downto 0);
                     case v_off + 1 is
                        when 16#801# =>                                    -- MODE
                           if wdata_i(1 downto 0) /= mode then v_reset_fifos := true; end if;
                           mode <= wdata_i(1 downto 0);
                        when 16#803# =>                                    -- FIFOMODE
                           if wdata_i(7) = '1' then v_reset_fifos := true; end if;
                        when others => null;
                     end case;
                  end if;
               elsif v_off >= 16#F00# and v_off < 16#F20# then
                  if uds_n_i = '0' then ext_a(v_off - 16#F00#) <= wdata_i(15 downto 8); end if;
                  if lds_n_i = '0' then ext_a(v_off - 16#F00# + 1) <= wdata_i(7 downto 0); end if;
               elsif v_off >= 16#F20# and v_off < 16#F40# then
                  if uds_n_i = '0' then ext_b(v_off - 16#F20#) <= wdata_i(15 downto 8); end if;
                  if lds_n_i = '0' then ext_b(v_off - 16#F20# + 1) <= wdata_i(7 downto 0); end if;
               end if;
            end if;
         end if;

         -- a window read: the even byte is in the RAM output now, the odd one two clocks on
         case h_st is
            when 1 =>
               if h_win = '0' then h_rd_reg(15 downto 8) <= h_rd_a; else h_rd_reg(15 downto 8) <= h_rd_b; end if;
               h_lane <= '1';
               h_st   <= 2;
            when 2 =>
               h_st <= 3;
            when 3 =>
               if h_win = '0' then h_rd_reg(7 downto 0) <= h_rd_a; else h_rd_reg(7 downto 0) <= h_rd_b; end if;
               h_lane <= '0';
               h_st   <= 0;
            when others => null;
         end case;

         ------------------------------------------------------------------
         -- the sampler: a tick every G_SAMPLE_DIV clocks, then a few steps
         ------------------------------------------------------------------
         v_tick := '0';
         if sdiv = G_SAMPLE_DIV - 1 then sdiv <= 0; v_tick := '1'; else sdiv <= sdiv + 1; end if;

         if mode = "01" then
            -- FIFO mode: the next byte of each FIFO; in CD-XA mode (FIFOCTRL = $82) a
            -- packet's flags byte first, then one byte per two samples
            if v_tick = '1' then
               s_addr_a <= fa.rptr;
               s_addr_b <= fb.rptr;
               s_step   <= 1;
            elsif s_step = 1 then
               s_step <= 2;                                              -- the RAM answers
            elsif s_step = 2 then
               s_step  <= 3;
               a_need  <= '0';
               b_need  <= '0';
               -- FIFO A
               if ext_a(8)(7) = '1' and ext_a(8)(1 downto 0) = "10" then
                  v_xa := xa_a;
                  if v_pa.cnt = 0 then
                     out_l <= (others => '0');
                  elsif v_xa.in_pkt = '0' then
                     v_xa.flags  := s_rd_a; v_xa.n := 0; v_xa.in_pkt := '1';
                     got(v_pa, ext_a(9)(0));
                     s_addr_a <= v_pa.rptr;                               -- the data byte next
                     a_need   <= '1';
                  else
                     if v_xa.n mod 2 = 0 then
                        v_xa.val := s_rd_a; got(v_pa, ext_a(9)(0));
                        v_t := f_xa(v_xa.val(3 downto 0), to_integer(unsigned(v_xa.flags(3 downto 0))), v_xa.last0, v_xa.last1,
                                    ext_a(16 + 2 * to_integer(unsigned(v_xa.flags(7 downto 4))) + 1), ext_a(16 + 2 * to_integer(unsigned(v_xa.flags(7 downto 4)))));
                     else
                        v_t := f_xa(v_xa.val(7 downto 4), to_integer(unsigned(v_xa.flags(3 downto 0))), v_xa.last0, v_xa.last1,
                                    ext_a(16 + 2 * to_integer(unsigned(v_xa.flags(7 downto 4))) + 1), ext_a(16 + 2 * to_integer(unsigned(v_xa.flags(7 downto 4)))));
                     end if;
                     out_l <= f_scale(f_xa8(v_t), volume);
                     v_xa.last1 := v_xa.last0; v_xa.last0 := v_t;
                     if v_xa.n = 27 then v_xa.in_pkt := '0'; else v_xa.n := v_xa.n + 1; end if;
                  end if;
                  xa_a <= v_xa;
               else
                  if v_pa.cnt /= 0 then out_l <= f_scale(s_rd_a, volume); got(v_pa, ext_a(9)(0));
                  else out_l <= (others => '0'); end if;
               end if;
               -- FIFO B
               if ext_b(8)(7) = '1' and ext_b(8)(1 downto 0) = "10" then
                  v_xa := xa_b;
                  if v_pb.cnt = 0 then
                     out_r <= (others => '0');
                  elsif v_xa.in_pkt = '0' then
                     v_xa.flags  := s_rd_b; v_xa.n := 0; v_xa.in_pkt := '1';
                     got(v_pb, ext_b(9)(0));
                     s_addr_b <= v_pb.rptr;
                     b_need   <= '1';
                  else
                     if v_xa.n mod 2 = 0 then
                        v_xa.val := s_rd_b; got(v_pb, ext_b(9)(0));
                        v_t := f_xa(v_xa.val(3 downto 0), to_integer(unsigned(v_xa.flags(3 downto 0))), v_xa.last0, v_xa.last1,
                                    ext_b(16 + 2 * to_integer(unsigned(v_xa.flags(7 downto 4))) + 1), ext_b(16 + 2 * to_integer(unsigned(v_xa.flags(7 downto 4)))));
                     else
                        v_t := f_xa(v_xa.val(7 downto 4), to_integer(unsigned(v_xa.flags(3 downto 0))), v_xa.last0, v_xa.last1,
                                    ext_b(16 + 2 * to_integer(unsigned(v_xa.flags(7 downto 4))) + 1), ext_b(16 + 2 * to_integer(unsigned(v_xa.flags(7 downto 4)))));
                     end if;
                     out_r <= f_scale(f_xa8(v_t), volume);
                     v_xa.last1 := v_xa.last0; v_xa.last0 := v_t;
                     if v_xa.n = 27 then v_xa.in_pkt := '0'; else v_xa.n := v_xa.n + 1; end if;
                  end if;
                  xa_b <= v_xa;
               else
                  if v_pb.cnt /= 0 then out_r <= f_scale(s_rd_b, volume); got(v_pb, ext_b(9)(0));
                  else out_r <= (others => '0'); end if;
               end if;
            elsif s_step = 3 then
               s_step <= 4;                                              -- the RAM answers again
            elsif s_step = 4 then
               s_step <= 0;
               -- the data byte right after a packet's flags byte
               if a_need = '1' then
                  v_xa := xa_a;
                  if v_pa.cnt /= 0 then
                     v_xa.val := s_rd_a; got(v_pa, ext_a(9)(0));
                     v_t := f_xa(v_xa.val(3 downto 0), to_integer(unsigned(v_xa.flags(3 downto 0))), v_xa.last0, v_xa.last1,
                                 ext_a(16 + 2 * to_integer(unsigned(v_xa.flags(7 downto 4))) + 1), ext_a(16 + 2 * to_integer(unsigned(v_xa.flags(7 downto 4)))));
                     out_l <= f_scale(f_xa8(v_t), volume);
                     v_xa.last1 := v_xa.last0; v_xa.last0 := v_t;
                     v_xa.n := 1;
                  else
                     out_l <= (others => '0');
                  end if;
                  xa_a <= v_xa;
               end if;
               if b_need = '1' then
                  v_xa := xa_b;
                  if v_pb.cnt /= 0 then
                     v_xa.val := s_rd_b; got(v_pb, ext_b(9)(0));
                     v_t := f_xa(v_xa.val(3 downto 0), to_integer(unsigned(v_xa.flags(3 downto 0))), v_xa.last0, v_xa.last1,
                                 ext_b(16 + 2 * to_integer(unsigned(v_xa.flags(7 downto 4))) + 1), ext_b(16 + 2 * to_integer(unsigned(v_xa.flags(7 downto 4)))));
                     out_r <= f_scale(f_xa8(v_t), volume);
                     v_xa.last1 := v_xa.last0; v_xa.last0 := v_t;
                     v_xa.n := 1;
                  else
                     out_r <= (others => '0');
                  end if;
                  xa_b <= v_xa;
               end if;
               -- the idle keep-alive: both empty for 1024 sample times
               if v_pa.cnt = 0 and v_pb.cnt = 0 then
                  if idle_cnt = 1023 then
                     idle_cnt <= (others => '0');
                     v_pa.half := '1'; v_pa.fe := '1';
                     v_pb.half := '1'; v_pb.fe := '1';
                     irq <= '1';
                  else
                     idle_cnt <= idle_cnt + 1;
                  end if;
               else
                  idle_cnt <= (others => '0');
               end if;
            end if;
         elsif mode = "10" then
            -- wavetable: four voices, one per step, from the register phases
            if v_tick = '1' then
               s_step <= 1;
               ph_sum <= (others => '0');
            elsif s_step >= 1 and s_step <= 4 then
               -- step n: advance voice n-1's phase and address its sample; the sample of
               -- the previous voice is in s_rd_*
               v_ph  := f_reg32(regs, 16#10# + 8 * (s_step - 1)) + f_reg32(regs, 16#14# + 8 * (s_step - 1));
               regs(16#10# + 8 * (s_step - 1))     <= std_logic_vector(v_ph(31 downto 24));
               regs(16#10# + 8 * (s_step - 1) + 1) <= std_logic_vector(v_ph(23 downto 16));
               regs(16#10# + 8 * (s_step - 1) + 2) <= std_logic_vector(v_ph(15 downto 8));
               regs(16#10# + 8 * (s_step - 1) + 3) <= std_logic_vector(v_ph(7 downto 0));
               v_idx := to_integer(v_ph(23 downto 15));
               if s_step <= 2 then s_addr_a <= to_unsigned(v_idx, 10);
               else s_addr_b <= to_unsigned(16#200# + v_idx, 10); end if;
               s_step <= s_step + 1;
            elsif s_step = 5 then
               s_step <= 6;
            elsif s_step = 6 then
               s_step <= 0;
            end if;
            -- the samples arrive one clock after their address: collect them
            if s_step = 3 or s_step = 4 then                         -- voices 0 and 1 from A
               ph_sum <= ph_sum + resize(signed(std_logic_vector'((s_rd_a(7) xor '1') & s_rd_a(6 downto 0))), 12);
            elsif s_step = 5 or s_step = 6 then                      -- voices 2 and 3 from B
               ph_sum <= ph_sum + resize(signed(std_logic_vector'((s_rd_b(7) xor '1') & s_rd_b(6 downto 0))), 12);
            end if;
            if s_step = 6 then
               v_sum := ph_sum + resize(signed(std_logic_vector'((s_rd_b(7) xor '1') & s_rd_b(6 downto 0))), 12);
               -- four 8-bit voices summed (12 bits) >> 2, by the volume / 8, as 16-bit
               out_l <= resize(shift_right(resize(v_sum, 20) * signed(std_logic_vector'('0' & std_logic_vector(volume))), 5), 10) & "000000";
               out_r <= resize(shift_right(resize(v_sum, 20) * signed(std_logic_vector'('0' & std_logic_vector(volume))), 5), 10) & "000000";
            end if;
         else
            out_l  <= (others => '0');
            out_r  <= (others => '0');
            s_step <= 0;
         end if;

         if v_reset_fifos then
            v_pa := C_FIFO_RESET;
            v_pb := C_FIFO_RESET;
            xa_a <= C_XA_RESET;
            xa_b <= C_XA_RESET;
            irq  <= '0';
            idle_cnt <= (others => '0');
         end if;
         fa <= v_pa;
         fb <= v_pb;

         if rst_i = '1' then
            fa     <= C_FIFO_RESET;
            fb     <= C_FIFO_RESET;
            mode   <= "00";
            volume <= (others => '0');
            irq    <= '0';
            h_wr2  <= '0';
            h_st   <= 0;
            h_lane <= '0';
            ext_a  <= (others => (others => '0'));
            ext_b  <= (others => (others => '0'));
            xa_a   <= C_XA_RESET;
            xa_b   <= C_XA_RESET;
            a_need <= '0';
            b_need <= '0';
            regs   <= (others => (others => '0'));
            s_step <= 0;
            idle_cnt <= (others => '0');
         end if;
      end if;
   end process p_asc;

end architecture synthesis;
