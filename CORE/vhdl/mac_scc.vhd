----------------------------------------------------------------------------------
-- MegaMac: the Z8530 SCC (increment M4, 2026-10-24)
--
-- The Quadra 800's serial controller at $50F0C020: channel B (the printer port,
-- LocalTalk) control at +0 and data at +4, channel A (the modem port) control at
-- +2 and data at +6, bytes on D15..8; one address for reads and writes. Nothing
-- is connected to either port: the model is the chip with idle lines, after
-- QEMU's hw/char/escc.c (GPL-2.0-or-later) plus the SDLC status bits the
-- LocalTalk driver ('ltlk' 0 of System 7.5.3) polls - without them it never
-- gets AppleTalk started and the boot stops at "Starting up" (the stub before
-- this answered $04 to everything, so SYNC/HUNT read 0 = "carrier, line busy" and
-- the driver deferred its first frame for ever).
--
-- Per channel: the write registers WR0..WR15 (the pointer in WR0 bits 2..0 plus
-- the point-high command), the read registers RR0 (live status), RR1 (all sent),
-- RR2 (channel A: the vector; channel B: the vector modified by the highest
-- interrupt pending, as WR9 VIS/status-high ask), RR3 (channel A: the pending
-- bits of both channels), RR8 (nothing received), RR10 (0), RR12/13 (the baud
-- rate time constant), RR15 (WR15). WR2 (the vector) and WR9 are one register
-- for both channels.
--
-- The lines: DCD, CTS and SYNC read 1 (a channel with nothing attached; in SDLC
-- hunt mode SYNC/HUNT = 1 is "hunting, no frame"), break/abort 0, nothing is ever
-- received (RR0 bit 0 = 0). The transmitter takes a byte at once (TBE stays 1 as
-- QEMU does), is busy for G_TX_CLOCKS (a byte at LocalTalk's 230.4 kbit/s), then
-- "all sent" (RR1 bit 0) returns, the Tx underrun/EOM latch (RR0 bit 6) sets if
-- the Reset Tx Underrun/EOM command ($C0) armed it, and a Tx interrupt is pending
-- if WR1 bit 1 allows. Interrupts: Tx and external/status (EOM, when WR15 bit 6
-- and WR1 bit 0 allow) per channel, the pending bits in RR3, cleared by the WR0
-- commands (Reset Tx Int Pending, Reset Ext/Status) and a data write; irq_o while
-- WR9 MIE is set and something is pending. The level-4 autovector is the glue's
-- (mac_io.vhd); RR2 is for software that asks.
----------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mac_scc is
   generic (
      G_TX_CLOCKS : natural := 1230                   -- one byte at 230.4 kbit/s on 28.375 MHz
   );
   port (
      clk_i          : in  std_logic;
      rst_i          : in  std_logic;
      stb_i          : in  std_logic;                 -- one access (the clock the bus answers)
      addr_i         : in  std_logic_vector(2 downto 1);  -- 00 B control, 01 A control, 10 B data, 11 A data
      rw_i           : in  std_logic;                 -- '1' = read
      wdata_i        : in  std_logic_vector(7 downto 0);
      rdata_o        : out std_logic_vector(7 downto 0);
      irq_o          : out std_logic
   );
end entity mac_scc;

architecture synthesis of mac_scc is

   type t_regs is array (0 to 15) of std_logic_vector(7 downto 0);
   type t_chan is record
      wr       : t_regs;
      ptr      : natural range 0 to 15;
      tx_busy  : natural range 0 to G_TX_CLOCKS;      -- clocks until the byte is out
      eom      : std_logic;                           -- RR0 bit 6: Tx underrun / EOM latch
      eom_arm  : std_logic;                           -- the latch was reset: set it when the byte is out
      tx_pend  : std_logic;                           -- Tx interrupt pending
      ext_pend : std_logic;                           -- external/status interrupt pending
   end record;
   constant C_CHAN_RESET : t_chan := (wr => (others => (others => '0')), ptr => 0, tx_busy => 0,
                                      eom => '1', eom_arm => '0', tx_pend => '0', ext_pend => '0');

   signal ch   : t_chan;                              -- channel A
   signal cb   : t_chan;                              -- channel B
   signal wr9  : std_logic_vector(7 downto 0) := (others => '0');   -- shared
   signal wr2  : std_logic_vector(7 downto 0) := (others => '0');   -- the interrupt vector, shared

   -- RR0 of a channel
   function f_rr0(c : t_chan) return std_logic_vector is
      variable v : std_logic_vector(7 downto 0);
   begin
      v := (others => '0');
      v(2) := '1';                                    -- Tx buffer empty
      v(3) := '1';                                    -- DCD
      v(4) := '1';                                    -- SYNC/HUNT: hunting / the SYNC pin
      v(5) := '1';                                    -- CTS
      v(6) := c.eom;
      return v;
   end function;

   function f_rr1(c : t_chan) return std_logic_vector is
      variable v : std_logic_vector(7 downto 0);
   begin
      v := (others => '0');
      if c.tx_busy = 0 then v(0) := '1'; end if;     -- all sent
      return v;
   end function;

   -- the pending bits as RR3 of channel A shows them
   function f_rr3(a, b : t_chan) return std_logic_vector is
   begin
      return "00" & '0' & a.tx_pend & a.ext_pend & '0' & b.tx_pend & b.ext_pend;
   end function;

   -- the highest interrupt pending as the 3-bit status of the modified vector
   -- (000 B Tx, 001 B ext, 010 B Rx, 011 B special / nothing, 100 A Tx, 101 A ext ...)
   function f_status(a, b : t_chan) return std_logic_vector is
   begin
      if    a.tx_pend  = '1' then return "100";
      elsif a.ext_pend = '1' then return "101";
      elsif b.tx_pend  = '1' then return "000";
      elsif b.ext_pend = '1' then return "001";
      else return "011"; end if;
   end function;

   function f_rr2b(a, b : t_chan; w2, w9 : std_logic_vector(7 downto 0)) return std_logic_vector is
      variable v : std_logic_vector(7 downto 0);
      variable s : std_logic_vector(2 downto 0);
   begin
      v := w2;
      s := f_status(a, b);
      if w9(4) = '1' then                             -- status high: bits 6..4, reversed
         v(6) := s(0); v(5) := s(1); v(4) := s(2);
      else
         v(3 downto 1) := s;
      end if;
      return v;
   end function;

   function f_read(c : t_chan; is_a : boolean; a, b : t_chan; w2, w9 : std_logic_vector(7 downto 0)) return std_logic_vector is
   begin
      case c.ptr is
         when 0  => return f_rr0(c);
         when 1  => return f_rr1(c);
         when 2  => if is_a then return w2; else return f_rr2b(a, b, w2, w9); end if;
         when 3  => if is_a then return f_rr3(a, b); else return x"00"; end if;
         when 8  => return x"00";                     -- nothing received
         when 9  => return w9;
         when 10 => return x"00";
         when 12 => return c.wr(12);
         when 13 => return c.wr(13);
         when 15 => return c.wr(15);
         when others => return x"00";
      end case;
   end function;

   signal rdata : std_logic_vector(7 downto 0);

begin

   -- the read data: live, for the access the bus answers in this clock
   rdata <= f_read(ch, true,  ch, cb, wr2, wr9) when addr_i = "01" else
            f_read(cb, false, ch, cb, wr2, wr9) when addr_i = "00" else
            x"00";                                    -- the data ports: nothing received
   rdata_o <= rdata;

   irq_o <= wr9(3) and (ch.tx_pend or ch.ext_pend or cb.tx_pend or cb.ext_pend);

   p_scc : process (clk_i)
      -- one channel's control-port write
      procedure ctl_write(signal c : inout t_chan; v : std_logic_vector(7 downto 0)) is
         variable p : natural range 0 to 15;
      begin
         if c.ptr = 0 then
            -- WR0: the pointer and a command
            p := to_integer(unsigned(v(2 downto 0)));
            case v(5 downto 3) is
               when "001" => p := p + 8;                             -- point high
               when "010" => c.ext_pend <= '0';                      -- reset ext/status interrupts
               when "101" => c.tx_pend  <= '0';                      -- reset Tx interrupt pending
               when others => null;                                  -- send abort, enable int on next Rx,
            end case;                                                -- error reset, reset highest IUS
            if v(7 downto 6) = "11" then                             -- reset Tx underrun / EOM latch
               c.eom     <= '0';
               c.eom_arm <= '1';
            end if;
            c.ptr <= p;
         else
            if c.ptr = 8 then
               -- the data register through the pointer: a byte to send
               c.tx_busy <= G_TX_CLOCKS;
               c.tx_pend <= '0';
            elsif c.ptr /= 9 and c.ptr /= 2 then
               c.wr(c.ptr) <= v;
            end if;
            c.ptr <= 0;
         end if;
      end procedure;

      -- the byte time of a channel: when it is out, "all sent", the EOM latch, the Tx interrupt
      procedure tick(signal c : inout t_chan) is
      begin
         if c.tx_busy = 1 then
            if c.eom_arm = '1' then c.eom <= '1'; c.eom_arm <= '0';
               if c.wr(15)(6) = '1' and c.wr(1)(0) = '1' then c.ext_pend <= '1'; end if;
            end if;
            if c.wr(1)(1) = '1' then c.tx_pend <= '1'; end if;
         end if;
         if c.tx_busy /= 0 then c.tx_busy <= c.tx_busy - 1; end if;
      end procedure;

      variable v_wr9 : std_logic_vector(7 downto 0);
   begin
      if rising_edge(clk_i) then
         tick(ch);
         tick(cb);

         if stb_i = '1' then
            if rw_i = '1' then
               -- a control read returns the pointed register and resets the pointer
               if addr_i = "01" then ch.ptr <= 0; end if;
               if addr_i = "00" then cb.ptr <= 0; end if;
            else
               case addr_i is
                  when "01" | "00" =>
                     -- WR2 and WR9 are shared: catch them here, the rest per channel
                     if (addr_i = "01" and ch.ptr = 2) or (addr_i = "00" and cb.ptr = 2) then
                        wr2 <= wdata_i;
                        if addr_i = "01" then ch.ptr <= 0; else cb.ptr <= 0; end if;
                     elsif (addr_i = "01" and ch.ptr = 9) or (addr_i = "00" and cb.ptr = 9) then
                        v_wr9 := wdata_i;
                        wr9 <= v_wr9;
                        case v_wr9(7 downto 6) is
                           when "01" => cb <= C_CHAN_RESET;                  -- channel B reset
                           when "10" => ch <= C_CHAN_RESET;                  -- channel A reset
                           when "11" => ch <= C_CHAN_RESET; cb <= C_CHAN_RESET;   -- hardware reset
                                        wr9 <= (others => '0'); wr2 <= (others => '0');
                           when others =>
                              if addr_i = "01" then ch.ptr <= 0; else cb.ptr <= 0; end if;
                        end case;
                     elsif addr_i = "01" then
                        ctl_write(ch, wdata_i);
                     else
                        ctl_write(cb, wdata_i);
                     end if;
                  when "11" =>                                   -- channel A data
                     ch.tx_busy <= G_TX_CLOCKS;
                     ch.tx_pend <= '0';
                  when others =>                                 -- channel B data
                     cb.tx_busy <= G_TX_CLOCKS;
                     cb.tx_pend <= '0';
               end case;
            end if;
         end if;

         if rst_i = '1' then
            ch  <= C_CHAN_RESET;
            cb  <= C_CHAN_RESET;
            wr9 <= (others => '0');
            wr2 <= (others => '0');
         end if;
      end if;
   end process p_scc;

end architecture synthesis;
