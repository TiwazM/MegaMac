---------------------------------------------------------------------------------------------------------
-- Megamiga (Amiga for MEGA65, fork of AExp)
--
-- rtg_blitter: a fill, copy and template engine for the RTG board memory, used by the Picasso96
-- driver (CORE/rtg/MiSTer.card.asm: FillRect, BlitRect, BlitRectNoMaskComplete, BlitTemplate,
-- WaitBlitter).
--
-- Registers (68020, cpu_wrapper's fastchip port at $B80800, 16 bit, core clock):
--
--   $00/$02  SRC     source byte address of the FIRST line to do ($02xxxxxx; bits 21:0 are used)
--   $04/$06  DST     destination byte address of the first line to do
--   $08      SSTRIDE signed byte distance from one source line to the next (negative: bottom-up)
--   $0A      DSTRIDE signed byte distance from one destination line to the next
--   $0C      WIDTH   bytes per line, 1..8190
--   $0E      HEIGHT  lines, 1..65535 (0 = nothing)
--   $10/$12  PAT     fill pattern, in memory order: byte 0 = bits 31:24 (what a move.l writes)
--   $14      BPP     bytes per pixel of the fill pattern: 1, 2 or 4
--   $16      CMD     write 1 = fill, 2 = copy, 3 = template (starts); read: bit 0 = busy
--   $18      TBYTES  template: source bytes per line, 1..8190
--   $1A      TCTRL   template: bits 2:0 = bit offset of the first pixel in the first source byte,
--                    bit 3 = JAM2 (clear bits get the background pattern; else they are not
--                    written), bit 4 = INVERSVID (the template bits are inverted first)
--   $1E      ID      read: $B11B
--   $20/$22  BGPAT   template: background pattern, like PAT
--   $24      MASK    bits 7:0: plane mask for every byte written (CLUT screens); $FF = none
--   $26      ROP     (MegaMac 2026-11-14) bits 2:0: how a new byte meets the old one: 0 = it
--                    replaces it, 1 = OR, 2 = XOR, 3 = old AND NOT new; every command, the
--                    plane mask on top. Reads back (a core without it reads 0).
--
-- Nibble template (MegaMac 2026-11-15, 16-colour text): a template with BPP = 0 paints a NIBBLE
-- per template bit - two pixels a destination byte, the first pixel in the high nibble - with the
-- high nibble of PAT (BGPAT) as the pixel; every byte goes through the read-modify-write path and
-- only the nibbles that are drawn change (JAM1: those whose bit is set; JAM2: every nibble inside
-- the span). TCTRL bit 5 = the first byte's high nibble is OUTSIDE the span (the first pixel is
-- odd), bit 6 = the last byte's low nibble is outside (the end pixel is odd); those nibbles are
-- never written and consume no template bit. WIDTH counts the destination's bytes as always; the
-- bit offset in TCTRL is that of the first pixel INSIDE the span. TCTRL reads back on a core
-- with this mode (bits 6:0; an older core reads 0). The ROP and the plane mask apply as usual.
--
-- The shadow pass (MegaMac 2026-11-16, dst2): a nibble template with TCTRL bit 7 set writes
-- each line a second time as a BYTE template - one byte a pixel, the high nibble of PAT (BGPAT)
-- as the byte's value, the same template bits, JAM2, inversion, ROP and plane mask - to DST2
-- ($2E/$30), DSTRIDE2 ($32) apart a line, as many bytes as the packed line has pixels (two a
-- byte less the nibbles outside the span). That is the expander's 8-bit shadow of a 16-colour
-- screen (mac_vexp.vhd, VRAM + $200000), which the CPU's writes fill and a blitter write must
-- fill itself: one command a glyph instead of two. The source line is read once (the line
-- buffer holds it for both passes). TCTRL bit 7 reads back on a core with the pass.
--
-- Copy from RAM (MegaMac 2026-11-16, ram-copy): CMD 4 copies from the Macintosh RAM into the board
-- memory - a game's frame copy (CopyBits from an offscreen buffer), the one copy the blitter could
-- not take. The source is the 32-bit Macintosh byte address RSRC ($28/$2A), SSTRIDE apart a line,
-- WIDTH bytes, HEIGHT lines; the destination, the ROP and the plane mask as in a copy. The source
-- lines come from mac_ramblit.vhd on the bus clock, which reads the SDRAM one 16-byte line at a
-- time behind the island's coherency handshake and hands each line over (rl_data_i held, rl_req_i
-- toggled, rl_ack_o toggled back): the engine takes from the first line of a row the words from
-- the one holding RSRC's byte on, and from the row's lines as many words as the copy needs. Both
-- sides derive the lines of a row from the same arithmetic. RSRC's high word reads back (a core
-- without the command reads 0). RCTRL ($2C) bit 0 = "pushed": the driver has pushed the CPU's
-- data cache (cpusha dc) before the command, so the reader runs the island's coherency
-- handshake for the first line only (the store queue drains) instead of one a line; reads back.
--
-- The driver sets the parameters, then CMD, and waits for busy = 0 before it touches any of them
-- again and before the CPU accesses the board memory (Picasso96 calls WaitBlitter for that).
-- A CPU reset does not stop a command: it runs to its end (busy then clears by itself).
--
-- Copy: each source line is first read completely into a line buffer (BRAM) and then written, so
-- an overlap WITHIN a line needs no care; for an overlap between lines the driver starts at the
-- last line with negative strides when the destination lies behind the source in memory.
-- Source and destination may have different byte alignment (odd x in 8-bit modes).
--
-- Template: a 1-bit-per-pixel bitmap (text; Picasso96's struct Template), most significant bit
-- first, that the driver has copied into the board memory, SRC/SSTRIDE/TBYTES. Each source line is
-- read into the line buffer like a copy source; a set bit becomes a pixel of PAT, a clear one a
-- pixel of BGPAT (JAM2) or stays untouched (byte enables off). WIDTH, DST, DSTRIDE and BPP as in a
-- fill.
--
-- Plane mask: with MASK /= $FF each destination block is read before it is written, and only the
-- bits set in MASK change: written byte = (old and not MASK) or (new and MASK). The AmigaOS console
-- draws with a mask on 256-colour screens. A raster operation (ROP /= 0) takes the same path: the
-- new byte is combined with the old one first (QuickDraw's patXor inverts, srcOr adds).
--
-- m_hold_i (MegaMac): while it is set the CMD register reads busy although the engine is done -
-- the CPU's data cache is dropping the lines the command overwrote (main.vhd's sweep).
--
-- Ordering with the CPU's own writes: they travel rtg_vram -> avm_fifo -> rtg_wcomb. A start waits
-- until that path has been quiet (quiet_i: FIFO output empty and the combiner holding nothing) for
-- C_QUIET clocks, and asks the combiner to send what it holds (h_flush_o) meanwhile; the CPU's
-- start write is issued after its last board write was accepted by the FIFO, and the start toggle
-- needs longer to cross than the FIFO. MegaMac 2026-12-08 (blit-drain): that no longer held - the
-- CPU's VRAM writes are fire-and-forget through mac_vramfp's queue and stream and the expander, so
-- quiet_i also takes the core side's "no write pending" (mega65.vhd), synchronised; the Finder's
-- marquee left frame pieces where a cursor restore was still queued when the XOR read the bytes.
--
-- Board memory layout as in rtg_vram: byte A at HyperRAM word G_BASE_WORD + A/2, the even byte in
-- bits 7:0.
--
-- Done in 2026 (Megamiga, fork of AExp) and licensed under GPL v3.
---------------------------------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity rtg_blitter is
   generic (
      G_BASE_WORD : natural := 16#200000#
   );
   port (
      -- registers (core clock)
      m_clk_i               : in  std_logic;
      m_sel_i               : in  std_logic;     -- an access to $B808xx
      m_wr_i                : in  std_logic;
      m_rs_i                : in  std_logic_vector(7 downto 1);
      m_data_i              : in  std_logic_vector(15 downto 0);
      m_data_o              : out std_logic_vector(15 downto 0);   -- valid the clock after m_sel_i
      m_busy_o              : out std_logic;     -- a command is pending or running (core clock)
      m_hold_i              : in  std_logic := '0';   -- CMD reads busy while set too (MegaMac)

      -- the RAM source's lines (mac_ramblit.vhd, bus clock; a toggle handshake)
      rl_data_i             : in  std_logic_vector(127 downto 0) := (others => '0');
      rl_req_i              : in  std_logic := '0';
      rl_ack_o              : out std_logic;

      -- engine (HyperRAM clock)
      h_clk_i               : in  std_logic;
      h_rst_i               : in  std_logic;
      h_quiet_i             : in  std_logic;     -- no CPU access on its way to the HyperRAM
      h_flush_o             : out std_logic;     -- to rtg_wcomb: send what you gathered
      h_busy_o              : out std_logic;     -- (for tests)
      avm_write_o           : out std_logic;
      avm_read_o            : out std_logic;
      avm_address_o         : out std_logic_vector(31 downto 0);
      avm_writedata_o       : out std_logic_vector(15 downto 0);
      avm_byteenable_o      : out std_logic_vector( 1 downto 0);
      avm_burstcount_o      : out std_logic_vector( 7 downto 0);
      avm_readdata_i        : in  std_logic_vector(15 downto 0);
      avm_readdatavalid_i   : in  std_logic;
      avm_waitrequest_i     : in  std_logic
   );
end entity rtg_blitter;

architecture synthesis of rtg_blitter is

   constant C_QUIET : natural := 16;

   -- register side (core clock); m_par_* are read by the engine only while a command runs
   signal m_par_src    : std_logic_vector(21 downto 0) := (others => '0');
   signal m_par_dst    : std_logic_vector(21 downto 0) := (others => '0');
   signal m_par_sstr   : std_logic_vector(15 downto 0) := (others => '0');
   signal m_par_dstr   : std_logic_vector(15 downto 0) := (others => '0');
   signal m_par_width  : std_logic_vector(12 downto 0) := (others => '0');
   signal m_par_height : std_logic_vector(15 downto 0) := (others => '0');
   signal m_par_pat    : std_logic_vector(31 downto 0) := (others => '0');
   signal m_par_bpp    : std_logic_vector( 2 downto 0) := "001";
   signal m_par_cmd    : std_logic_vector( 2 downto 0) := "001";
   signal m_par_rsrc   : std_logic_vector(31 downto 0) := (others => '0');   -- ram-copy: the Macintosh source address
   signal m_par_rctrl  : std_logic := '0';                                    -- ram-copy: bit 0 = the cache is pushed
   signal m_par_tbytes : std_logic_vector(12 downto 0) := (others => '0');
   signal m_par_tctrl  : std_logic_vector( 7 downto 0) := (others => '0');   -- bit 7 (dst2): the shadow pass
   signal m_par_dst2   : std_logic_vector(21 downto 0) := (others => '0');   -- dst2: the shadow's address and stride
   signal m_par_dstr2  : std_logic_vector(15 downto 0) := (others => '0');
   signal m_par_bgpat  : std_logic_vector(31 downto 0) := (others => '0');
   signal m_par_mask   : std_logic_vector( 7 downto 0) := (others => '1');
   signal m_par_rop    : std_logic_vector( 2 downto 0) := (others => '0');
   signal m_req        : std_logic := '0';  -- toggles on every command
   signal m_ack_meta   : std_logic := '0';
   signal m_ack        : std_logic := '0';
   signal m_dout       : std_logic_vector(15 downto 0) := (others => '0');

   attribute ASYNC_REG : string;
   attribute ASYNC_REG of m_ack_meta, m_ack : signal is "TRUE";

   -- engine (HyperRAM clock)
   type t_state is (E_IDLE, E_QUIET, E_LINE, E_RD_REQ, E_RD_DATA, E_RL_WAIT, E_RL_TAKE, E_TPRE, E_WR_CHUNK, E_DRD_REQ,
                    E_DRD_DATA, E_STAGE, E_WR_BURST, E_NEXT, E_DONE);
   signal state        : t_state := E_IDLE;
   signal h_req_meta   : std_logic := '0';
   signal h_req        : std_logic := '0';
   signal h_ack        : std_logic := '0';  -- = h_req once a command is done
   attribute ASYNC_REG of h_req_meta, h_req : signal is "TRUE";
   signal quiet_cnt    : natural range 0 to C_QUIET := 0;

   -- latched parameters
   signal copy         : std_logic := '0';
   signal expd         : std_logic := '0';                          -- template
   signal ramsrc       : std_logic := '0';                          -- ram-copy: the source is the Macintosh RAM
   signal rline        : unsigned(31 downto 0) := (others => '0');  -- ram-copy: the source line's byte address
   signal rl_req_meta  : std_logic := '0';
   signal rl_req_s     : std_logic := '0';
   signal rl_ack       : std_logic := '0';
   signal rl_lines     : unsigned(12 downto 0) := (others => '0');  -- ram-copy: lines of the row still to take
   signal rl_skip      : unsigned(2 downto 0) := (others => '0');   -- ram-copy: words of the first line before the source
   signal rl_first     : std_logic := '0';
   signal rl_j         : unsigned(2 downto 0) := (others => '0');   -- ram-copy: the word of the line being taken
   signal rl_take      : std_logic := '0';                          -- ram-copy: this clock's word goes into the buffer
   attribute ASYNC_REG of rl_req_meta, rl_req_s : signal is "TRUE";
   signal sline        : unsigned(21 downto 0) := (others => '0');  -- byte address of this line
   signal dline        : unsigned(21 downto 0) := (others => '0');
   signal sstr         : signed(15 downto 0) := (others => '0');
   signal dstr         : signed(15 downto 0) := (others => '0');
   signal width        : unsigned(12 downto 0) := (others => '0');
   signal lines        : unsigned(15 downto 0) := (others => '0');
   signal pat          : std_logic_vector(31 downto 0) := (others => '0');
   signal bpp          : unsigned(2 downto 0) := "001";
   signal tbytes       : unsigned(12 downto 0) := (others => '0');
   signal xoff         : unsigned(2 downto 0) := (others => '0');
   signal jam2         : std_logic := '0';
   signal inv          : std_logic := '0';
   signal nib          : std_logic := '0';                          -- nibble template (BPP 0)
   signal odds         : std_logic := '0';                          -- the first byte's high nibble is outside
   signal odde         : std_logic := '0';                          -- the last byte's low nibble is outside
   signal dst2en       : std_logic := '0';                          -- dst2: the nibble template's shadow pass is on
   signal pass2        : std_logic := '0';                          -- dst2: this line's shadow pass is running
   signal dline2       : unsigned(21 downto 0) := (others => '0');  -- dst2: the shadow line's byte address
   signal dstr2        : signed(15 downto 0) := (others => '0');
   signal spat         : std_logic_vector(7 downto 0) := (others => '0');   -- dst2: the shadow's bytes (PAT's, BGPAT's nibble)
   signal sbg          : std_logic_vector(7 downto 0) := (others => '0');
   signal rmw2         : std_logic := '0';                          -- dst2: the shadow pass reads the old block (ROP, mask)
   signal bgpat        : std_logic_vector(31 downto 0) := (others => '0');
   signal mask         : std_logic_vector(7 downto 0) := (others => '1');
   signal masked       : std_logic := '0';
   signal rop          : std_logic_vector(2 downto 0) := (others => '0');
   signal rmw          : std_logic := '0';                          -- the old block is read first (mask or ROP)

   -- template: a 32-bit window over the source line in the line buffer: tcur = buffer word tw,
   -- the next word is buf_rdata (buf_raddr = tw + 1); tofs = template bit of the lane 0 pixel of
   -- the next staging word, counted from the first bit of tcur (-1: before it, masked)
   signal tcur         : std_logic_vector(15 downto 0) := (others => '0');
   signal tw           : unsigned(11 downto 0) := (others => '0');
   signal tofs         : integer range -3 to 15 := 0;              -- nibble: down to -3 (two nibbles of a missing lane 0 and an odd start)

   -- per line
   signal rd_word      : unsigned(20 downto 0) := (others => '0');  -- next source word to read
   signal rd_left      : unsigned(12 downto 0) := (others => '0');  -- source words left
   signal rd_n         : unsigned(4 downto 0) := (others => '0');   -- words of this read burst
   signal rd_got       : unsigned(4 downto 0) := (others => '0');
   signal buf_widx     : unsigned(11 downto 0) := (others => '0');
   signal wr_word      : unsigned(20 downto 0) := (others => '0');  -- next destination word
   signal wr_first     : unsigned(20 downto 0) := (others => '0');  -- first destination word
   signal wr_last      : unsigned(20 downto 0) := (others => '0');  -- last destination word
   signal last_lane1   : std_logic := '0';                          -- last word: odd byte inside
   signal first_lane0  : std_logic := '0';                          -- first word: even byte inside
   signal misal        : std_logic := '0';                          -- source/destination parity differ
   signal d1           : std_logic := '0';                          -- (S odd, D even)
   signal pidx         : unsigned(1 downto 0) := (others => '0');   -- pattern byte of lane 0

   -- staging of one burst
   type t_data is array (0 to 15) of std_logic_vector(15 downto 0);
   type t_be   is array (0 to 15) of std_logic_vector( 1 downto 0);
   signal st_d         : t_data;
   signal st_be        : t_be := (others => "00");
   signal st_n         : unsigned(4 downto 0) := (others => '0');   -- words in the burst
   signal st_t         : unsigned(4 downto 0) := (others => '0');   -- staging step
   signal st_k         : unsigned(11 downto 0) := (others => '0');  -- next buffer word to read
   signal st_prev      : std_logic_vector(15 downto 0) := (others => '0');
   signal st_dd        : t_data;                                    -- masked: the old block
   signal dd_got       : unsigned(4 downto 0) := (others => '0');
   signal fidx         : unsigned(3 downto 0) := (others => '0');

   -- line buffer (one source line, up to 4096 words)
   type t_buf is array (0 to 4095) of std_logic_vector(15 downto 0);
   signal linebuf      : t_buf;
   signal buf_rdata    : std_logic_vector(15 downto 0) := (others => '0');
   signal buf_raddr    : unsigned(11 downto 0) := (others => '0');
   signal bw_we        : std_logic := '0';                          -- the write stage (ram-copy)
   signal bw_addr      : unsigned(11 downto 0) := (others => '0');
   signal bw_data      : std_logic_vector(15 downto 0) := (others => '0');

   function pbyte(p : std_logic_vector(31 downto 0); i : unsigned(1 downto 0)) return std_logic_vector is
   begin
      case i is
         when "00"   => return p(31 downto 24);
         when "01"   => return p(23 downto 16);
         when "10"   => return p(15 downto 8);
         when others => return p(7 downto 0);
      end case;
   end function;

   -- (i + n) mod bpp for bpp 1, 2, 4
   -- template bit i of the window cur & nxt (byte order as in memory, bit 7 first)
   function tbit(cur, nxt : std_logic_vector(15 downto 0); i : integer) return std_logic is
      variable w : std_logic_vector(15 downto 0);
      variable j : natural range 0 to 15;
   begin
      if i < 0 then
         return '0';
      end if;
      if i < 16 then
         w := cur;
      else
         w := nxt;
      end if;
      j := i mod 16;
      return w((j / 8) * 8 + 7 - (j mod 8));
   end function;

   -- ram-copy: word j of a 16-byte SDRAM line (byte b at bits 127 - 8b downto 120 - 8b, as the
   -- island's fill channel takes it) in the board memory's order: the even byte in bits 7:0
   function lword(l : std_logic_vector(127 downto 0); j : natural) return std_logic_vector is
   begin
      return l(127 - 8 * (2 * j + 1) downto 120 - 8 * (2 * j + 1)) & l(127 - 16 * j downto 120 - 16 * j);
   end function;

   function pnext(i : unsigned(1 downto 0); n : natural; b : unsigned(2 downto 0)) return unsigned is
      variable r : unsigned(1 downto 0);
   begin
      r := i + to_unsigned(n mod 4, 2);
      case b is
         when "001"  => return "00";
         when "010"  => return '0' & r(0);
         when others => return r;
      end case;
   end function;

begin

   ---------------------------------------------------------------------------------------------
   -- Registers
   ---------------------------------------------------------------------------------------------

   m_data_o <= m_dout;
   m_busy_o <= m_req xor m_ack;

   p_regs : process (m_clk_i)
   begin
      if rising_edge(m_clk_i) then
         m_ack_meta <= h_ack;
         m_ack      <= m_ack_meta;

         if m_sel_i = '1' and m_wr_i = '1' then
            case to_integer(unsigned(m_rs_i)) is
               when 0  => m_par_src(21 downto 16)  <= m_data_i(5 downto 0);
               when 1  => m_par_src(15 downto 0)   <= m_data_i;
               when 2  => m_par_dst(21 downto 16)  <= m_data_i(5 downto 0);
               when 3  => m_par_dst(15 downto 0)   <= m_data_i;
               when 4  => m_par_sstr               <= m_data_i;
               when 5  => m_par_dstr               <= m_data_i;
               when 6  => m_par_width              <= m_data_i(12 downto 0);
               when 7  => m_par_height             <= m_data_i;
               when 8  => m_par_pat(31 downto 16)  <= m_data_i;
               when 9  => m_par_pat(15 downto 0)   <= m_data_i;
               when 10 => m_par_bpp                <= m_data_i(2 downto 0);
               when 11 =>
                  if m_req = m_ack and m_data_i(2 downto 0) /= "000" then   -- (ram-copy: CMD 4 too)
                     m_par_cmd <= m_data_i(2 downto 0);
                     m_req     <= not m_req;
                  end if;
               when 12 => m_par_tbytes             <= m_data_i(12 downto 0);
               when 13 => m_par_tctrl              <= m_data_i(7 downto 0);
               when 23 => m_par_dst2(21 downto 16) <= m_data_i(5 downto 0);     -- dst2
               when 24 => m_par_dst2(15 downto 0)  <= m_data_i;
               when 25 => m_par_dstr2              <= m_data_i;
               when 16 => m_par_bgpat(31 downto 16) <= m_data_i;
               when 17 => m_par_bgpat(15 downto 0)  <= m_data_i;
               when 18 => m_par_mask               <= m_data_i(7 downto 0);
               when 19 => m_par_rop                <= m_data_i(2 downto 0);
               when 20 => m_par_rsrc(31 downto 16) <= m_data_i;                -- ram-copy
               when 21 => m_par_rsrc(15 downto 0)  <= m_data_i;
               when 22 => m_par_rctrl              <= m_data_i(0);
               when others => null;
            end case;
         end if;

         m_dout <= (others => '0');
         case to_integer(unsigned(m_rs_i)) is
            when 11     => m_dout(0) <= (m_req xor m_ack) or m_hold_i;
            when 15     => m_dout    <= x"B11B";
            when 13     => m_dout(7 downto 0) <= m_par_tctrl;     -- nibble template: reads back (bit 7: the shadow pass)
            when 19     => m_dout(2 downto 0) <= m_par_rop;
            when 20     => m_dout             <= m_par_rsrc(31 downto 16);    -- ram-copy: reads back
            when 22     => m_dout(0)          <= m_par_rctrl;
            when others => null;
         end case;
      end if;
   end process p_regs;

   ---------------------------------------------------------------------------------------------
   -- Engine
   ---------------------------------------------------------------------------------------------

   h_busy_o  <= '0' when state = E_IDLE else '1';
   h_flush_o <= '1' when state = E_QUIET else '0';

   avm_write_o      <= '1' when state = E_WR_BURST else '0';
   avm_read_o       <= '1' when state = E_RD_REQ or state = E_DRD_REQ else '0';
   avm_address_o    <= std_logic_vector(to_unsigned(G_BASE_WORD, 32) + resize(rd_word, 32))
                       when state = E_RD_REQ else
                       std_logic_vector(to_unsigned(G_BASE_WORD, 32) + resize(wr_word, 32));
   avm_burstcount_o <= std_logic_vector(resize(rd_n, 8)) when state = E_RD_REQ else
                       std_logic_vector(resize(st_n, 8));   -- E_DRD_REQ and E_WR_BURST
   avm_writedata_o  <= st_d(to_integer(fidx));
   avm_byteenable_o <= st_be(to_integer(fidx));

   -- ram-copy: the word of the line being taken goes into the buffer unless it lies before the
   -- source's first byte (the first line of a row) or the row's words are all in
   rl_take  <= '1' when state = E_RL_TAKE and not (rl_first = '1' and rl_j < rl_skip) and rd_left /= 0 else '0';
   rl_ack_o <= rl_ack;

   -- line buffer: write from the read bursts (or, ram-copy, the reader's line) through one
   -- register stage - the BRAM's write port sees registers only, neither the HyperRAM's data nor
   -- the engine's state (the M6-ramcopy build failed by 1 ns on that path once the data input had
   -- become a mux); the word lands a clock later, which the staging's two-clock read latency and
   -- the states in between cover. Synchronous read for the staging.
   p_buf : process (h_clk_i)
   begin
      if rising_edge(h_clk_i) then
         bw_we <= '0';
         if state = E_RD_DATA and avm_readdatavalid_i = '1' then
            bw_we   <= '1';
            bw_addr <= buf_widx;
            bw_data <= avm_readdata_i;
         elsif rl_take = '1' then                             -- ram-copy: word rl_j of the line held by the reader
            bw_we   <= '1';
            bw_addr <= buf_widx;
            bw_data <= lword(rl_data_i, to_integer(rl_j));
         end if;
         if bw_we = '1' then
            linebuf(to_integer(bw_addr)) <= bw_data;
         end if;
         buf_rdata <= linebuf(to_integer(buf_raddr));
      end if;
   end process p_buf;

   p_engine : process (h_clk_i)
      variable v_send  : unsigned(21 downto 0);
      variable v_rend  : unsigned(31 downto 0);                 -- ram-copy
      variable v_n     : unsigned(4 downto 0);
      variable v_left  : unsigned(21 downto 0);
      variable v_i     : natural range 0 to 15;
      variable v_w     : std_logic_vector(15 downto 0);
      variable v_be    : std_logic_vector(1 downto 0);
      variable v_wa    : unsigned(20 downto 0);
      variable v_p1    : unsigned(1 downto 0);
      variable v_p2    : unsigned(1 downto 0);
      variable v_o     : integer range -3 to 19;
      variable v_bh    : std_logic;
      variable v_bl    : std_logic;
      variable v_nm    : std_logic_vector(7 downto 0);          -- nibble mask of the lane
      variable v_nw    : std_logic_vector(7 downto 0);          -- the lane's new byte
      variable v_nmask : std_logic_vector(15 downto 0);         -- both lanes' nibble masks
      variable v_first : std_logic;
      variable v_last  : std_logic;
      variable v_b0    : std_logic;
      variable v_b1    : std_logic;
      variable v_npix  : unsigned(13 downto 0);                 -- dst2: the pixels of a packed line
   begin
      if rising_edge(h_clk_i) then
         rl_req_meta <= rl_req_i;
         rl_req_s    <= rl_req_meta;
         h_req_meta <= m_req;
         h_req      <= h_req_meta;

         case state is
            when E_IDLE =>
               quiet_cnt <= 0;
               if h_req /= h_ack then
                  state <= E_QUIET;
               end if;

            when E_QUIET =>                              -- the CPU's own writes are through
               if h_quiet_i = '0' then
                  quiet_cnt <= 0;
               elsif quiet_cnt = C_QUIET then
                  copy  <= (m_par_cmd(1) and not m_par_cmd(0)) or m_par_cmd(2);
                  expd  <= m_par_cmd(1) and m_par_cmd(0) and not m_par_cmd(2);
                  ramsrc <= m_par_cmd(2);
                  rline <= unsigned(m_par_rsrc);
                  tbytes <= unsigned(m_par_tbytes);
                  xoff  <= unsigned(m_par_tctrl(2 downto 0));
                  jam2  <= m_par_tctrl(3);
                  inv   <= m_par_tctrl(4);
                  odds  <= m_par_tctrl(5);
                  odde  <= m_par_tctrl(6);
                  nib   <= m_par_cmd(1) and m_par_cmd(0) and not m_par_cmd(2) and not (m_par_bpp(2) or m_par_bpp(1) or m_par_bpp(0));
                  dst2en <= m_par_tctrl(7);
                  pass2  <= '0';
                  dline2 <= unsigned(m_par_dst2);
                  dstr2  <= signed(m_par_dstr2);
                  spat   <= "0000" & m_par_pat(31 downto 28);
                  sbg    <= "0000" & m_par_bgpat(31 downto 28);
                  if m_par_mask = x"FF" and m_par_rop = "000" then
                     rmw2 <= '0';
                  else
                     rmw2 <= '1';
                  end if;
                  bgpat <= m_par_bgpat;
                  mask  <= m_par_mask;
                  rop   <= m_par_rop;
                  if m_par_mask = x"FF" then
                     masked <= '0';
                  else
                     masked <= '1';
                  end if;
                  if m_par_mask = x"FF" and m_par_rop = "000" and
                     not (m_par_cmd = "011" and m_par_bpp = "000") then      -- the nibble template always reads the old block
                     rmw <= '0';
                  else
                     rmw <= '1';
                  end if;
                  sline <= unsigned(m_par_src);
                  dline <= unsigned(m_par_dst);
                  sstr  <= signed(m_par_sstr);
                  dstr  <= signed(m_par_dstr);
                  width <= unsigned(m_par_width);
                  lines <= unsigned(m_par_height);
                  pat   <= m_par_pat;
                  bpp   <= unsigned(m_par_bpp);
                  state <= E_LINE;
               else
                  quiet_cnt <= quiet_cnt + 1;
               end if;

            when E_LINE =>                               -- set up one line
               if lines = 0 or width = 0 then
                  state <= E_DONE;
               elsif pass2 = '1' then                    -- dst2: the shadow pass of this line - a byte template
                  v_npix := shift_left(resize(width, 14), 1);   -- from the line buffer, as many bytes as pixels
                  if odds = '1' then v_npix := v_npix - 1; end if;
                  if odde = '1' then v_npix := v_npix - 1; end if;
                  if v_npix = 0 then
                     state <= E_NEXT;
                  else
                     v_send      := dline2 + resize(v_npix, 22) - 1;
                     wr_first    <= dline2(21 downto 1);
                     wr_word     <= dline2(21 downto 1);
                     wr_last     <= v_send(21 downto 1);
                     first_lane0 <= not dline2(0);
                     last_lane1  <= v_send(0);
                     pidx        <= "00";
                     st_t        <= (others => '0');
                     state       <= E_TPRE;
                  end if;
               else
                  v_send      := dline + resize(width, 22) - 1;
                  wr_first    <= dline(21 downto 1);
                  wr_word     <= dline(21 downto 1);
                  wr_last     <= v_send(21 downto 1);
                  first_lane0 <= not dline(0);
                  last_lane1  <= v_send(0);
                  if ramsrc = '1' then
                     misal    <= rline(0) xor dline(0);
                     d1       <= rline(0) and not dline(0);
                  else
                     misal    <= sline(0) xor dline(0);
                     d1       <= sline(0) and not dline(0);
                  end if;
                  -- pattern byte of lane 0 of the first word: 0, or the last one (D odd)
                  if dline(0) = '0' or bpp = "001" then
                     pidx <= "00";
                  elsif bpp = "010" then
                     pidx <= "01";
                  else
                     pidx <= "11";
                  end if;
                  if expd = '1' then
                     v_send   := sline + resize(tbytes, 22) - 1;
                  else
                     v_send   := sline + resize(width, 22) - 1;
                  end if;
                  rd_word     <= sline(21 downto 1);
                  rd_left     <= resize(v_send(21 downto 1) - sline(21 downto 1) + 1, 13);
                  buf_widx    <= (others => '0');
                  if ramsrc = '1' then                   -- ram-copy: the row's lines from mac_ramblit
                     v_rend   := rline + resize(width, 32) - 1;
                     rd_left  <= resize(v_rend(31 downto 1) - rline(31 downto 1) + 1, 13);
                     rl_lines <= resize(v_rend(31 downto 4) - rline(31 downto 4) + 1, 13);
                     rl_skip  <= rline(3 downto 1);
                     rl_first <= '1';
                     state    <= E_RL_WAIT;
                  elsif copy = '1' or expd = '1' then
                     state <= E_RD_REQ;
                     v_left := resize(v_send(21 downto 1) - sline(21 downto 1) + 1, 22);
                     v_n    := to_unsigned(16 - to_integer(sline(4 downto 1)), 5);
                     if v_left < v_n then
                        v_n := v_left(4 downto 0);
                     end if;
                     rd_n <= v_n;
                  else
                     state <= E_WR_CHUNK;
                  end if;
               end if;

            when E_RD_REQ =>                             -- one read burst, inside a 16-word block
               rd_got <= (others => '0');
               if avm_waitrequest_i = '0' then
                  state <= E_RD_DATA;
               end if;

            when E_RD_DATA =>
               if avm_readdatavalid_i = '1' then
                  buf_widx <= buf_widx + 1;
                  rd_got   <= rd_got + 1;
                  if rd_got = rd_n - 1 then
                     rd_word <= rd_word + rd_n;
                     rd_left <= rd_left - rd_n;
                     if rd_left = rd_n then
                        st_t <= (others => '0');
                        if expd = '1' then
                           state <= E_TPRE;
                        else
                           state <= E_WR_CHUNK;
                        end if;
                     else
                        v_n := to_unsigned(16 - to_integer(rd_word(3 downto 0) + rd_n(3 downto 0)), 5);
                        if v_n = 0 then
                           v_n := to_unsigned(16, 5);
                        end if;
                        if resize(rd_left - rd_n, 13) < v_n then
                           v_n := resize(rd_left - rd_n, 5);
                        end if;
                        rd_n  <= v_n;
                        state <= E_RD_REQ;
                     end if;
                  end if;
               end if;

            when E_RL_WAIT =>                            -- ram-copy: a line of the row has arrived
               if rl_req_s /= rl_ack then
                  rl_j  <= (others => '0');
                  state <= E_RL_TAKE;
               end if;

            when E_RL_TAKE =>                            -- one word of the line a clock: into the buffer when it is
               if rl_take = '1' then                     -- the source's (rl_take is combinational, p_buf writes)
                  buf_widx <= buf_widx + 1;
                  rd_left  <= rd_left - 1;
               end if;
               rl_j <= rl_j + 1;
               if rl_j = 7 then                          -- the line is taken: back to the reader, the next or the row's end
                  rl_ack   <= not rl_ack;
                  rl_first <= '0';
                  if rl_lines = 1 then
                     st_t  <= (others => '0');
                     state <= E_WR_CHUNK;
                  else
                     rl_lines <= rl_lines - 1;
                     state    <= E_RL_WAIT;
                  end if;
               end if;

            when E_TPRE =>                               -- template: load the bit window
               st_t <= st_t + 1;
               if st_t = 0 then
                  buf_raddr <= (others => '0');
               elsif st_t = 1 then
                  buf_raddr <= to_unsigned(1, 12);
               else                                      -- word 0 is in buf_rdata now
                  tcur  <= buf_rdata;
                  tw    <= (others => '0');
                  if pass2 = '1' then                   -- dst2: a byte a pixel on the shadow
                     tofs  <= to_integer(sline(0) & xoff) - to_integer(dline2(0 downto 0));
                  elsif nib = '1' and odds = '1' then   -- two bits a byte: a missing lane 0 is two, an odd start one more
                     tofs  <= to_integer(sline(0) & xoff) - 2 * to_integer(dline(0 downto 0)) - 1;
                  elsif nib = '1' then
                     tofs  <= to_integer(sline(0) & xoff) - 2 * to_integer(dline(0 downto 0));
                  else
                     tofs  <= to_integer(sline(0) & xoff) - to_integer(dline(0 downto 0));
                  end if;
                  state <= E_WR_CHUNK;
               end if;

            when E_WR_CHUNK =>                           -- the next aligned destination block
               v_n := to_unsigned(16 - to_integer(wr_word(3 downto 0)), 5);
               if resize(wr_last - wr_word + 1, 21) < v_n then
                  v_n := resize(wr_last - wr_word + 1, 5);
               end if;
               st_n <= v_n;
               st_t <= (others => '0');
               dd_got <= (others => '0');
               -- buffer word of the first output word of this chunk, minus one (the "previous")
               if copy = '1' then
                  st_k      <= resize(wr_word - wr_first, 12) + ("00000000000" & d1) - 1;
                  buf_raddr <= resize(wr_word - wr_first, 12) + ("00000000000" & d1) - 1;
               end if;
               if (rmw = '1' and pass2 = '0') or (rmw2 = '1' and pass2 = '1') then
                  state  <= E_DRD_REQ;                   -- first the old contents of the block
               else
                  state  <= E_STAGE;
               end if;

            -- masked: read the destination block that the next burst writes (the line buffer
            -- read address stays put meanwhile, so the copy staging works unchanged)
            when E_DRD_REQ =>
               if avm_waitrequest_i = '0' then
                  state <= E_DRD_DATA;
               end if;

            when E_DRD_DATA =>
               if avm_readdatavalid_i = '1' then
                  st_dd(to_integer(dd_got(3 downto 0))) <= avm_readdata_i;
                  dd_got <= dd_got + 1;
                  if dd_got = st_n - 1 then
                     state <= E_STAGE;
                  end if;
               end if;

            when E_STAGE =>                              -- one staging word per clock
               -- copy: buf_rdata is buffer word st_k-1+... (read issued the clock before)
               if copy = '1' then
                  st_k      <= st_k + 1;
                  buf_raddr <= st_k + 1;
               end if;
               st_t      <= st_t + 1;
               if copy = '1' then
                  st_prev <= buf_rdata;
               end if;
               -- copy: the buffer read has two clocks of latency here (address register, BRAM
               -- output register), so word i is there at st_t = i + 2 and its predecessor in
               -- st_prev
               if st_t >= 2 or copy = '0' then
                  if copy = '1' then
                     v_i := to_integer(st_t - 2);
                     if misal = '1' then
                        v_w := buf_rdata(7 downto 0) & st_prev(15 downto 8);
                     else
                        v_w := buf_rdata;
                     end if;
                  elsif expd = '0' then
                     v_i := to_integer(st_t);
                     v_w := pbyte(pat, pnext(pidx, 1, bpp)) & pbyte(pat, pidx);
                     pidx <= pnext(pidx, 2, bpp);
                  elsif nib = '1' and pass2 = '0' then
                     -- nibble template: two bits a lane, the first in the high nibble; a nibble
                     -- outside the span (an odd start or end) or, JAM1, with its bit clear keeps
                     -- the old value through the nibble mask
                     v_i  := to_integer(st_t);
                     v_o  := tofs;
                     v_nmask := (others => '0');
                     for lane in 0 to 1 loop
                        v_wa := wr_word + v_i;
                        v_first := '0';
                        v_last  := '0';
                        if lane = 0 then
                           if v_wa = wr_first and first_lane0 = '1' then v_first := '1'; end if;
                           if v_wa = wr_last and last_lane1 = '0' then v_last := '1'; end if;
                        else
                           if v_wa = wr_first and first_lane0 = '0' then v_first := '1'; end if;
                           if v_wa = wr_last and last_lane1 = '1' then v_last := '1'; end if;
                        end if;
                        v_bh := tbit(tcur, buf_rdata, v_o) xor inv;
                        v_bl := tbit(tcur, buf_rdata, v_o + 1) xor inv;
                        v_o  := v_o + 2;
                        if v_bh = '1' then v_nw(7 downto 4) := pat(31 downto 28); else v_nw(7 downto 4) := bgpat(31 downto 28); end if;
                        if v_bl = '1' then v_nw(3 downto 0) := pat(27 downto 24); else v_nw(3 downto 0) := bgpat(27 downto 24); end if;
                        v_nm := (others => '0');
                        if (v_bh = '1' or jam2 = '1') and not (v_first = '1' and odds = '1') then v_nm(7 downto 4) := x"F"; end if;
                        if (v_bl = '1' or jam2 = '1') and not (v_last = '1' and odde = '1') then v_nm(3 downto 0) := x"F"; end if;
                        if lane = 0 then
                           v_w(7 downto 0)       := v_nw;
                           v_nmask(7 downto 0)   := v_nm;
                        else
                           v_w(15 downto 8)      := v_nw;
                           v_nmask(15 downto 8)  := v_nm;
                        end if;
                     end loop;
                     if v_o >= 16 then                   -- on to the next buffer word
                        tcur      <= buf_rdata;
                        tw        <= tw + 1;
                        buf_raddr <= tw + 2;
                        tofs      <= v_o - 16;
                     else
                        tofs      <= v_o;
                     end if;
                  else
                     -- template: the bit of the pixel in each lane; lane 1 is the next pixel if
                     -- its byte starts one
                     v_i  := to_integer(st_t);
                     if pass2 = '1' then                 -- dst2: one byte a pixel
                        v_p1 := "00";
                        v_p2 := "00";
                     else
                        v_p1 := pnext(pidx, 1, bpp);
                        v_p2 := pnext(pidx, 2, bpp);
                     end if;
                     v_o  := tofs;
                     v_b0 := tbit(tcur, buf_rdata, v_o) xor inv;
                     if v_p1 = "00" then
                        v_o := v_o + 1;
                     end if;
                     v_b1 := tbit(tcur, buf_rdata, v_o) xor inv;
                     if v_p2 = "00" then
                        v_o := v_o + 1;
                     end if;
                     if pass2 = '1' then
                        if v_b0 = '1' then v_w(7 downto 0)  := spat; else v_w(7 downto 0)  := sbg; end if;
                        if v_b1 = '1' then v_w(15 downto 8) := spat; else v_w(15 downto 8) := sbg; end if;
                     else
                        if v_b0 = '1' then
                           v_w(7 downto 0)  := pbyte(pat, pidx);
                        else
                           v_w(7 downto 0)  := pbyte(bgpat, pidx);
                        end if;
                        if v_b1 = '1' then
                           v_w(15 downto 8) := pbyte(pat, v_p1);
                        else
                           v_w(15 downto 8) := pbyte(bgpat, v_p1);
                        end if;
                     end if;
                     pidx <= v_p2;
                     if v_o >= 16 then                   -- on to the next buffer word
                        tcur      <= buf_rdata;
                        tw        <= tw + 1;
                        buf_raddr <= tw + 2;
                        tofs      <= v_o - 16;
                     else
                        tofs      <= v_o;
                     end if;
                  end if;
                  v_wa := wr_word + v_i;
                  v_be := "11";
                  if v_wa = wr_first and first_lane0 = '0' then
                     v_be(0) := '0';
                  end if;
                  if v_wa = wr_last and last_lane1 = '0' then
                     v_be(1) := '0';
                  end if;
                  if nib = '1' and pass2 = '0' then      -- nibble template: a byte with no nibble drawn is skipped
                     if v_nmask(7 downto 0) = x"00" then v_be(0) := '0'; end if;
                     if v_nmask(15 downto 8) = x"00" then v_be(1) := '0'; end if;
                  elsif expd = '1' and jam2 = '0' then   -- JAM1: clear bits are not written
                     v_be := v_be and (v_b1 & v_b0);
                  end if;
                  case rop is                            -- raster operation with the old block
                     when "001"  => v_w := st_dd(v_i) or v_w;
                     when "010"  => v_w := st_dd(v_i) xor v_w;
                     when "011"  => v_w := st_dd(v_i) and not v_w;
                     when others => null;
                  end case;
                  if nib = '1' and pass2 = '0' then      -- nibble template: the nibble mask, the plane mask on top
                     v_nmask := v_nmask and (mask & mask);
                     v_w := (st_dd(v_i) and not v_nmask) or (v_w and v_nmask);
                  elsif masked = '1' then                -- plane mask: keep the other bits
                     v_w := (st_dd(v_i) and not (mask & mask)) or (v_w and (mask & mask));
                  end if;
                  st_d(v_i)  <= v_w;
                  st_be(v_i) <= v_be;
                  if (copy = '1' and st_t = st_n + 1) or (copy = '0' and st_t = st_n - 1) then
                     fidx  <= (others => '0');
                     state <= E_WR_BURST;
                  end if;
               end if;

            when E_WR_BURST =>
               if avm_waitrequest_i = '0' then
                  fidx <= fidx + 1;
                  if fidx = st_n - 1 then
                     wr_word <= wr_word + st_n;
                     if resize(wr_word, 22) + st_n > resize(wr_last, 22) then
                        if nib = '1' and dst2en = '1' and pass2 = '0' then   -- dst2: the line again, on the shadow
                           pass2 <= '1';
                           state <= E_LINE;
                        else
                           state <= E_NEXT;
                        end if;
                     else
                        state <= E_WR_CHUNK;
                     end if;
                  end if;
               end if;

            when E_NEXT =>
               pass2  <= '0';
               dline2 <= unsigned(signed(dline2) + resize(dstr2, 22));
               sline <= unsigned(signed(sline) + resize(sstr, 22));
               rline <= unsigned(signed(rline) + resize(sstr, 32));
               dline <= unsigned(signed(dline) + resize(dstr, 22));
               lines <= lines - 1;
               state <= E_LINE;

            when E_DONE =>
               h_ack <= h_req;
               state <= E_IDLE;
         end case;

         if h_rst_i = '1' then
            state <= E_IDLE;
            h_ack <= h_req;
         end if;
      end if;
   end process p_engine;

end architecture synthesis;
