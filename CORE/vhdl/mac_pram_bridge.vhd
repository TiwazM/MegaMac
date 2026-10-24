----------------------------------------------------------------------------------
-- MegaMac: the firmware's window into the Macintosh PRAM and clock (M4, 2026-10-25)
--
-- QNICE device C_DEV_MAC_PRAM, window 0, word addresses:
--   0  write: bits 7..0 the PRAM address, bits 10..8 the operation; the write starts
--      it. Read: bit 0 = busy.
--      Operations: 0 read the byte (into word 1), 1 write the byte (word 1),
--      2 set the seconds (words 3/4), 3 clear the dirty flag, 4 seed the seconds
--      from the MEGA65's clock (the framework's rtc vector: the internal timer the
--      framework filled from the battery RTC at power-up, BCD), nothing when that
--      clock is not valid.
--   1  write: the byte to write. Read: the byte read.
--   2  read: bit 0 = dirty (the Macintosh wrote PRAM since the last clear)
--   3  write: seconds 15..0 to set. Read: the Macintosh seconds 15..0 as sampled
--      at the last operation.
--   4  the same for 31..16
--   5  read: bit 0 = the MEGA65 clock is valid; 6..8 read: its bytes (hours+minutes,
--      month+day, weekday+year) for the log
--
-- The framework's rtc vector (main_rtc_i, as seen on the board 2026-10-25): bit 64
-- valid, 7..0 seconds, 15..8 minutes, 23..16 hours, 31..24 day, 39..32 month, 47..40
-- year since 2000, 55..48 weekday, 63..56 $40; everything BCD.
--
-- The request crosses into the core clock as a toggle, the answer comes back as
-- one; the registers are stable meanwhile. The seed computes the seconds since
-- 1904-01-01 00:00 (the Macintosh epoch, local time as the MEGA65 keeps it): a
-- year loop from 1904 (every 4th year a leap year, right until 2100), the months,
-- the day, then days * 86400 + h * 3600 + m * 60 + s (32 bits: good until 2040).
----------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mac_pram_bridge is
   port (
      clk_i          : in  std_logic;                     -- core clock
      rst_i          : in  std_logic;
      rtc_i          : in  std_logic_vector(64 downto 0); -- the framework's clock (core clock)
      -- to mac_rtc (core clock)
      h_req_o        : out std_logic;
      h_op_o         : out std_logic_vector(1 downto 0);
      h_addr_o       : out std_logic_vector(7 downto 0);
      h_wdata_o      : out std_logic_vector(7 downto 0);
      h_secs_o       : out std_logic_vector(31 downto 0);
      h_rdata_i      : in  std_logic_vector(7 downto 0);
      h_ack_i        : in  std_logic;
      secs_i         : in  std_logic_vector(31 downto 0);
      dirty_i        : in  std_logic;
      -- QNICE
      qnice_clk_i    : in  std_logic;
      qnice_rst_i    : in  std_logic;
      qnice_addr_i   : in  std_logic_vector(27 downto 0);
      qnice_data_i   : in  std_logic_vector(15 downto 0);
      qnice_ce_i     : in  std_logic;
      qnice_we_i     : in  std_logic;
      qnice_data_o   : out std_logic_vector(15 downto 0)
   );
end entity mac_pram_bridge;

architecture synthesis of mac_pram_bridge is

   -- QNICE domain
   signal q_addr     : std_logic_vector(7 downto 0) := (others => '0');
   signal q_op       : std_logic_vector(2 downto 0) := (others => '0');
   signal q_wdata    : std_logic_vector(7 downto 0) := (others => '0');
   signal q_secs     : std_logic_vector(31 downto 0) := (others => '0');
   signal q_req_tgl  : std_logic := '0';
   signal q_ack_s    : std_logic_vector(1 downto 0) := (others => '0');   -- ack toggle synced
   signal q_dirty_s  : std_logic_vector(1 downto 0) := (others => '0');
   signal q_valid_s  : std_logic_vector(1 downto 0) := (others => '0');
   signal q_busy     : std_logic;
   signal q_dout     : std_logic_vector(15 downto 0);

   -- core domain
   signal c_req_s    : std_logic_vector(2 downto 0) := (others => '0');
   signal c_ack_tgl  : std_logic := '0';
   signal c_rdata    : std_logic_vector(7 downto 0) := (others => '0');   -- read back, stable while idle
   signal c_secs     : std_logic_vector(31 downto 0) := (others => '0');
   signal c_rtc      : std_logic_vector(63 downto 0) := (others => '0');  -- the clock bytes, sampled
   signal h_req      : std_logic := '0';
   signal h_op       : std_logic_vector(1 downto 0) := "00";
   signal h_secs     : std_logic_vector(31 downto 0) := (others => '0');

   type t_state is (S_IDLE, S_SEED_Y, S_SEED_M, S_SEED_D, S_SEED_T, S_REQ, S_WAIT, S_DONE);
   signal state      : t_state := S_IDLE;
   signal year       : unsigned(11 downto 0);          -- the loop year
   signal tgt_year   : unsigned(11 downto 0);
   signal month      : unsigned(3 downto 0);
   signal tgt_month  : unsigned(3 downto 0);
   signal days       : unsigned(16 downto 0);
   signal day_secs   : unsigned(31 downto 0);
   signal leap_tgt   : std_logic;

   function f_bcd(b : std_logic_vector(7 downto 0)) return unsigned is
   begin
      return resize(unsigned(b(7 downto 4)) * 10 + unsigned(b(3 downto 0)), 8);
   end function;

   function f_mdays(m : unsigned(3 downto 0); leap : std_logic) return unsigned is
   begin
      case to_integer(m) is
         when 2 => if leap = '1' then return to_unsigned(29, 6); else return to_unsigned(28, 6); end if;
         when 4 | 6 | 9 | 11 => return to_unsigned(30, 6);
         when others => return to_unsigned(31, 6);
      end case;
   end function;

begin

   h_req_o   <= h_req;
   h_op_o    <= h_op;
   h_addr_o  <= q_addr;                                  -- stable while a request is pending
   h_wdata_o <= q_wdata;
   h_secs_o  <= h_secs;

   ---------------------------------------------------------------------------
   -- QNICE side
   ---------------------------------------------------------------------------
   q_busy <= q_req_tgl xor q_ack_s(1);

   p_qnice : process (qnice_clk_i)
      variable v_w : natural range 0 to 15;
   begin
      if falling_edge(qnice_clk_i) then
         q_ack_s   <= q_ack_s(0) & c_ack_tgl;
         q_dirty_s <= q_dirty_s(0) & dirty_i;
         q_valid_s <= q_valid_s(0) & rtc_i(64);
         v_w := to_integer(unsigned(qnice_addr_i(3 downto 0)));
         if qnice_addr_i(27 downto 12) = x"0000" and qnice_ce_i = '1' and qnice_we_i = '1' and q_busy = '0' then
            case v_w is
               when 0 =>
                  q_addr    <= qnice_data_i(7 downto 0);
                  q_op      <= qnice_data_i(10 downto 8);
                  q_req_tgl <= not q_req_tgl;
               when 1 => q_wdata <= qnice_data_i(7 downto 0);
               when 3 => q_secs(15 downto 0)  <= qnice_data_i;
               when 4 => q_secs(31 downto 16) <= qnice_data_i;
               when others => null;
            end case;
         end if;
         if qnice_rst_i = '1' then
            q_req_tgl <= '0';
         end if;
      end if;
   end process p_qnice;

   p_qread : process (all)
      variable v_w : natural range 0 to 15;
   begin
      v_w := to_integer(unsigned(qnice_addr_i(3 downto 0)));
      q_dout <= (others => '0');
      case v_w is
         when 0 => q_dout(0) <= q_busy;
         when 1 => q_dout(7 downto 0) <= c_rdata;
         when 2 => q_dout(0) <= q_dirty_s(1);
         when 3 => q_dout <= c_secs(15 downto 0);
         when 4 => q_dout <= c_secs(31 downto 16);
         when 5 => q_dout(0) <= q_valid_s(1);
         when 6 => q_dout <= c_rtc(23 downto 8);                 -- hours, minutes
         when 7 => q_dout <= c_rtc(39 downto 24);                -- month, day
         when 8 => q_dout <= c_rtc(55 downto 40);                -- weekday, year
         when 9 => q_dout <= x"00" & c_rtc(7 downto 0);          -- seconds
         when others => null;
      end case;
   end process p_qread;

   qnice_data_o <= q_dout when qnice_addr_i(27 downto 12) = x"0000" else (others => '0');

   ---------------------------------------------------------------------------
   -- core side: the request, the seed computation, the handshake with mac_rtc
   ---------------------------------------------------------------------------
   p_core : process (clk_i)
      variable v_y    : unsigned(11 downto 0);
      variable v_h, v_m, v_s : unsigned(7 downto 0);
   begin
      if rising_edge(clk_i) then
         c_req_s <= c_req_s(1 downto 0) & q_req_tgl;
         h_req   <= '0';

         case state is
            when S_IDLE =>
               if c_req_s(2) /= c_req_s(1) then
                  -- a request: the registers are stable now
                  c_rtc <= rtc_i(63 downto 0);
                  case q_op is
                     when "000" => h_op <= "00"; state <= S_REQ;
                     when "001" => h_op <= "01"; state <= S_REQ;
                     when "010" => h_op <= "10"; h_secs <= q_secs; state <= S_REQ;
                     when "011" => h_op <= "11"; state <= S_REQ;
                     when "100" =>
                        if rtc_i(64) = '1' then
                           v_y := to_unsigned(2000, 12) + resize(f_bcd(rtc_i(47 downto 40)), 12);
                           tgt_year  <= v_y;
                           tgt_month <= resize(f_bcd(rtc_i(39 downto 32)), 4);
                           year      <= to_unsigned(1904, 12);
                           month     <= to_unsigned(1, 4);
                           days      <= (others => '0');
                           if v_y(1 downto 0) = "00" then leap_tgt <= '1'; else leap_tgt <= '0'; end if;
                           state     <= S_SEED_Y;
                        else
                           state <= S_DONE;                      -- no clock: leave the seconds
                        end if;
                     when others => state <= S_DONE;
                  end case;
               end if;

            when S_SEED_Y =>
               -- the whole years from 1904
               if year = tgt_year then
                  state <= S_SEED_M;
               else
                  if year(1 downto 0) = "00" then days <= days + 366; else days <= days + 365; end if;
                  year <= year + 1;
               end if;

            when S_SEED_M =>
               -- the whole months of the year
               if month = tgt_month or month = 0 then
                  state <= S_SEED_D;
               else
                  days  <= days + resize(f_mdays(month, leap_tgt), 17);
                  month <= month + 1;
               end if;

            when S_SEED_D =>
               -- the days of the month (day 1 = none), then the time
               if f_bcd(c_rtc(31 downto 24)) /= 0 then
                  days <= days + resize(f_bcd(c_rtc(31 downto 24)), 17) - 1;
               end if;
               state <= S_SEED_T;

            when S_SEED_T =>
               v_h := f_bcd(c_rtc(23 downto 16));
               v_m := f_bcd(c_rtc(15 downto 8));
               v_s := f_bcd(c_rtc(7 downto 0));
               day_secs <= resize(days * to_unsigned(86400, 17), 32)
                         + resize(v_h * to_unsigned(3600, 12), 32)
                         + resize(v_m * to_unsigned(60, 6), 32)
                         + resize(v_s, 32);
               h_op  <= "10";
               state <= S_REQ;

            when S_REQ =>
               if h_op = "10" and q_op = "100" then h_secs <= std_logic_vector(day_secs); end if;
               h_req <= '1';
               state <= S_WAIT;

            when S_WAIT =>
               if h_ack_i = '1' then
                  c_rdata <= h_rdata_i;
                  state   <= S_DONE;
               end if;

            when S_DONE =>
               c_secs    <= secs_i;
               c_ack_tgl <= not c_ack_tgl;
               state     <= S_IDLE;
         end case;

         if rst_i = '1' then
            state     <= S_IDLE;
            c_ack_tgl <= '0';
            c_req_s   <= (others => '0');
         end if;
      end if;
   end process p_core;

end architecture synthesis;
