---------------------------------------------------------------------------------------------------------
-- MegaMac (a 68040 colour Macintosh on the MEGA65)
--
-- mac_ramblit: the RAM side of the blitter's "copy from RAM" command (rtg_blitter.vhd CMD 4,
-- 2026-11-16, ram-copy). It watches the blitter's register writes on the bus clock - RSRC ($28/$2A,
-- the 32-bit Macintosh byte address of the first source line), SSTRIDE, WIDTH (bytes), HEIGHT -
-- and starts with CMD 4. For every source line it reads the 16-byte SDRAM lines the line's bytes
-- lie in, each behind the island's coherency handshake (dc_*: the CPU's data cache pushes the line
-- if it holds it dirty, the store queue drains; the handshake of the NEXT line runs while this
-- line's SDRAM read is pending), and hands each line to the engine: rl_data_o held, rl_req_o
-- toggled, rl_ack_i toggled back once the engine has taken it) through a four-line FIFO, so the
-- SDRAM reads run back to back while a hand-over's two-way synchroniser is on its way (the first
-- board run had them in sequence: 0.8 us a line, the read itself half of it). The engine derives the number of
-- lines of a row from RSRC, SSTRIDE and WIDTH the same way (a row's base b: lines from b/16 to
-- (b + width - 1)/16). A line outside the RAM (the bank map, mac_rammap.v as in mac_sonic.vhd)
-- reads as zeros. The SDRAM and the island ports are shared with the SONIC's DMA (main.vhd's
-- arbiters). RCTRL bit 0 ("pushed"): the driver has pushed the CPU's data cache before the
-- command, so only the first line gets the handshake (which also drains the island's store
-- queue) and the rest stream.
--
-- Done in 2026 (MegaMac) and licensed under GPL v3.
---------------------------------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mac_ramblit is
   port (
      clk_i          : in  std_logic;                     -- the Macintosh bus clock
      rst_i          : in  std_logic;

      -- the blitter's register bus (main.vhd: blt_sel, the write strobe, rs = offset / 2, data)
      blt_sel_i      : in  std_logic;
      blt_wr_i       : in  std_logic;
      blt_rs_i       : in  std_logic_vector(7 downto 1);
      blt_din_i      : in  std_logic_vector(15 downto 0);

      djmemc_bases_i : in  std_logic_vector(31 downto 0); -- the RAM banks' bases (mac_io.vhd)

      -- the SDRAM's DMA port (mac_sdram dm_*): toggle handshake, line reads
      dm_req_o       : out std_logic;
      dm_addr_o      : out std_logic_vector(25 downto 2);
      dm_rdata_i     : in  std_logic_vector(127 downto 0);
      dm_ack_i       : in  std_logic;

      -- the island's coherency handshake (ap040_island.v dc_*): reads only
      dc_req_o       : out std_logic;
      dc_addr_o      : out std_logic_vector(31 downto 0);
      dc_ack_i       : in  std_logic;

      -- the lines to the engine (rtg_blitter.vhd, HyperRAM clock)
      rl_data_o      : out std_logic_vector(127 downto 0);
      rl_req_o       : out std_logic;
      rl_ack_i       : in  std_logic;

      busy_o         : out std_logic                      -- (for tests)
   );
end entity mac_ramblit;

architecture synthesis of mac_ramblit is

   -- the Macintosh RAM map (mac_rammap.v, as in mac_sonic.vhd): bank n's base in 4 MB units;
   -- banks of 32/16/8/4 MB at the SDRAM units 0.., 8.., 12.., 14; returns hit & unit
   function f_map(a : std_logic_vector(31 downto 22); bases : std_logic_vector(31 downto 0)) return std_logic_vector is
      variable p : std_logic_vector(7 downto 0);
   begin
      p := a(29 downto 22);
      if a(31 downto 30) /= "00" then return "00000"; end if;
      if p(7 downto 3) = bases(7 downto 3)   then return '1' & '0' & p(2 downto 0); end if;
      if p(7 downto 2) = bases(15 downto 10) then return '1' & "10" & p(1 downto 0); end if;
      if p(7 downto 1) = bases(23 downto 17) then return '1' & "110" & p(0); end if;
      if p = bases(31 downto 24)             then return '1' & "1110"; end if;
      return "00000";
   end function;

   -- the lines of a row whose first byte is at b: from b/16 to (b + width - 1)/16
   function f_lines(b : unsigned(31 downto 0); w : unsigned(12 downto 0)) return unsigned is
      variable e : unsigned(31 downto 0);
   begin
      e := b + resize(w, 32) - 1;
      return resize(e(31 downto 4) - b(31 downto 4) + 1, 13);
   end function;

   -- the registers, as the blitter latches them
   signal r_rsrc    : std_logic_vector(31 downto 0) := (others => '0');
   signal r_sstr    : std_logic_vector(15 downto 0) := (others => '0');
   signal r_width   : std_logic_vector(12 downto 0) := (others => '0');
   signal r_height  : std_logic_vector(15 downto 0) := (others => '0');
   signal start     : std_logic := '0';
   signal r_pushed  : std_logic := '0';
   signal pushed    : std_logic := '0';

   type t_state is (S_IDLE, S_ROW, S_COH0, S_RD, S_RDW);
   signal state     : t_state := S_IDLE;

   -- the line FIFO between the fetch and the offer: four lines, 3-bit pointers
   type t_fifo is array (0 to 3) of std_logic_vector(127 downto 0);
   signal fifo      : t_fifo := (others => (others => '0'));
   signal wp, rp    : unsigned(2 downto 0) := (others => '0');

   -- the copy
   signal width     : unsigned(12 downto 0) := (others => '0');
   signal sstr      : signed(15 downto 0) := (others => '0');
   signal rows      : unsigned(15 downto 0) := (others => '0');   -- rows left after this one
   signal base      : unsigned(31 downto 0) := (others => '0');   -- this row's first byte
   signal addr      : unsigned(31 downto 0) := (others => '0');   -- this line (16-byte aligned)
   signal left      : unsigned(12 downto 0) := (others => '0');   -- lines of this row after this one
   -- the next line (computed when this one's read is issued)
   signal n_addr    : unsigned(31 downto 0) := (others => '0');
   signal n_base    : unsigned(31 downto 0) := (others => '0');
   signal n_left    : unsigned(12 downto 0) := (others => '0');
   signal n_rows    : unsigned(15 downto 0) := (others => '0');
   signal n_any     : std_logic := '0';                           -- there is a next line

   -- the SDRAM and the island
   signal dm_req    : std_logic := '0';
   signal dm_addr   : std_logic_vector(25 downto 2) := (others => '0');
   signal dm_wait   : std_logic := '0';                           -- a read is pending
   signal dm_zero   : std_logic := '0';                           -- the line is not RAM: zeros
   signal dc_req    : std_logic := '0';
   signal dc_addr   : std_logic_vector(31 downto 0) := (others => '0');
   signal dc_wait   : std_logic := '0';                           -- a handshake is pending (for the next line)

   -- the engine
   signal data      : std_logic_vector(127 downto 0) := (others => '0');
   signal rl_data   : std_logic_vector(127 downto 0) := (others => '0');
   signal rl_req    : std_logic := '0';
   signal rl_ack_meta : std_logic := '0';
   signal rl_ack_s  : std_logic := '0';
   attribute ASYNC_REG : string;
   attribute ASYNC_REG of rl_ack_meta, rl_ack_s : signal is "TRUE";

begin

   dm_req_o  <= dm_req;
   dm_addr_o <= dm_addr;
   dc_req_o  <= dc_req;
   dc_addr_o <= dc_addr;
   rl_data_o <= rl_data;
   rl_req_o  <= rl_req;
   busy_o    <= '0' when state = S_IDLE and wp = rp else '1';

   -- the registers: the same decode as rtg_blitter.vhd's (rs = offset / 2)
   p_regs : process (clk_i)
   begin
      if rising_edge(clk_i) then
         start <= '0';
         if blt_sel_i = '1' and blt_wr_i = '1' then
            case to_integer(unsigned(blt_rs_i)) is
               when 4  => r_sstr   <= blt_din_i;
               when 6  => r_width  <= blt_din_i(12 downto 0);
               when 7  => r_height <= blt_din_i;
               when 11 => if blt_din_i(2 downto 0) = "100" then start <= '1'; end if;
               when 22 => r_pushed <= blt_din_i(0);
               when 20 => r_rsrc(31 downto 16) <= blt_din_i;
               when 21 => r_rsrc(15 downto 0)  <= blt_din_i;
               when others => null;
            end case;
         end if;
      end if;
   end process p_regs;

   p_read : process (clk_i)
      variable v_map  : std_logic_vector(4 downto 0);
      variable v_base : unsigned(31 downto 0);
   begin
      if rising_edge(clk_i) then
         rl_ack_meta <= rl_ack_i;
         rl_ack_s    <= rl_ack_meta;

         -- the island's answer for the next line
         if dc_wait = '1' and dc_ack_i = dc_req then
            dc_wait <= '0';
         end if;
         -- the SDRAM's answer
         if dm_wait = '1' and dm_ack_i = dm_req then
            dm_wait <= '0';
            data    <= dm_rdata_i;
         end if;

         case state is
            when S_IDLE =>
               if start = '1' then
                  width <= unsigned(r_width);
                  sstr  <= signed(r_sstr);
                  rows  <= unsigned(r_height);
                  base  <= unsigned(r_rsrc);
                  pushed <= r_pushed;
                  state <= S_ROW;
               end if;

            when S_ROW =>                                -- the first row's first line
               if rows = 0 or width = 0 then
                  state <= S_IDLE;
               else
                  rows    <= rows - 1;
                  addr    <= base(31 downto 4) & "0000";
                  left    <= f_lines(base, width) - 1;
                  dc_req  <= not dc_req;                 -- its handshake first
                  dc_addr <= std_logic_vector(base(31 downto 4) & "0000");
                  dc_wait <= '1';
                  state   <= S_COH0;
               end if;

            when S_COH0 =>
               if dc_wait = '0' then
                  state <= S_RD;
               end if;

            when S_RD =>                                 -- read this line; the next line's handshake meanwhile
               v_map := f_map(std_logic_vector(addr(31 downto 22)), djmemc_bases_i);
               if v_map(4) = '1' then
                  dm_req  <= not dm_req;
                  dm_addr <= std_logic_vector(unsigned(std_logic_vector'(v_map(3 downto 0) & std_logic_vector(addr(21 downto 2)))) + to_unsigned(16#040000#, 24));
                  dm_wait <= '1';
                  dm_zero <= '0';
               else
                  dm_zero <= '1';
               end if;
               if left /= 0 then                         -- the next line of this row: its handshake now
                  n_addr  <= addr + 16;
                  n_base  <= base;
                  n_left  <= left - 1;
                  n_rows  <= rows;
                  n_any   <= '1';
                  if pushed = '0' then
                     dc_req  <= not dc_req;
                     dc_addr <= std_logic_vector(addr + 16);
                     dc_wait <= '1';
                  end if;
               elsif rows /= 0 then                      -- the next row's first line
                  v_base  := unsigned(signed(base) + resize(sstr, 32));
                  n_addr  <= v_base(31 downto 4) & "0000";
                  n_base  <= v_base;
                  n_left  <= f_lines(v_base, width) - 1;
                  n_rows  <= rows - 1;
                  n_any   <= '1';
                  if pushed = '0' then
                     dc_req  <= not dc_req;
                     dc_addr <= std_logic_vector(v_base(31 downto 4) & "0000");
                     dc_wait <= '1';
                  end if;
               else
                  n_any   <= '0';
               end if;
               state <= S_RDW;

            when S_RDW =>                                -- this line's data and the next line's handshake, then
               if (dm_wait = '0' or dm_zero = '1') and dc_wait = '0' and (wp - rp) /= 4 then   -- into the FIFO when it has room
                  if dm_zero = '1' then
                     fifo(to_integer(wp(1 downto 0))) <= (others => '0');
                  else
                     fifo(to_integer(wp(1 downto 0))) <= data;
                  end if;
                  wp <= wp + 1;
                  if n_any = '1' then
                     addr  <= n_addr;
                     base  <= n_base;
                     left  <= n_left;
                     rows  <= n_rows;
                     state <= S_RD;
                  else
                     state <= S_IDLE;
                  end if;
               end if;
         end case;

         -- the offer: the FIFO's oldest line to the engine once it has taken the last one
         if wp /= rp and rl_req = rl_ack_s then
            rl_data <= fifo(to_integer(rp(1 downto 0)));
            rl_req  <= not rl_req;
            rp      <= rp + 1;
         end if;

         if rst_i = '1' then
            state   <= S_IDLE;
            dm_wait <= '0';
            dc_wait <= '0';
            n_any   <= '0';
            wp      <= (others => '0');
            rp      <= (others => '0');
         end if;
      end if;
   end process p_read;

end architecture synthesis;
