----------------------------------------------------------------------------------
-- MegaMac: the Macintosh real-time clock and parameter RAM (increment M2, 2026-10-22)
--
-- The Quadra 800 (like every "MAC_ADB_II" machine) talks to its RTC chip over
-- three bits of VIA1 port B: PB0 rTCData (bidirectional), PB1 rTCClk, PB2 rTCEnb
-- (0 = selected). The protocol, after QEMU's hw/misc/mac_via.c (GPL-2.0-or-later,
-- Laurent Vivier / Mark Cave-Ayland), which boots this very ROM:
--
--   host -> chip: a bit is taken on the RISING clock edge while the host drives
--                 the data line (VIA DDRB bit 0 = 1), MSB first, 8 bits a byte
--   chip -> host: after a read command the chip puts the next bit (MSB first) on
--                 the data line at every FALLING clock edge while the host has
--                 the data line as an input
--
--   command byte (z = 1 read, 0 write):
--     z00x0001  seconds register 0 (low byte) .. z00x1101 register 3 (high byte)
--     00110001  test register (write only, ignored)
--     00110101  write-protect register (write only; bit 7 of the parameter)
--     z010aa01  PRAM byte $10+aa, z1aaaa01 PRAM byte aaaa (the classic 20 bytes)
--     z0111sss  extended PRAM: sector sss, followed by a byte whose bits 6..2 are
--               the address in the sector (byte = sector * 32 + address); a read
--               answers that byte, a write takes it as a third byte
--
-- The 256 bytes of PRAM start as zeros: the ROM finds them invalid (byte $10 is
-- not $A8) and writes its defaults. Byte $8A is the one that matters at boot: the
-- ROM copies it to $1EFC and bits 2/4 move its boot heap to $38000000, bit 7
-- switches the caches off - with no RTC the line read 1 and the ROM died on a
-- stack at $1CFFFC00. The seconds count from 1904.
--
-- The host port (M4, 2026-10-25): the firmware's way in through mac_pram_bridge.vhd,
-- in the core clock: h_req_i with h_op_i 0 = read the PRAM byte h_addr_i into
-- h_rdata_o, 1 = write h_wdata_i there, 2 = set the seconds to h_secs_i, 3 = clear
-- dirty_o; h_ack_o one clock later. dirty_o rises on every PRAM write the Macintosh
-- makes (not the seconds, which tick anyway), so the firmware knows when to save the
-- 256 bytes to the SD card; it loads them back at start and seeds the seconds from
-- the MEGA65's clock.
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mac_rtc is
   generic (
      G_SECONDS_1904 : unsigned(31 downto 0) := x"E6FF0280"   -- 2026-10-22 00:00
   );
   port (
      clk_i          : in  std_logic;
      rst_i          : in  std_logic;
      sec_tick_i     : in  std_logic;        -- one pulse per second

      -- VIA1 port B as driven by the host
      enb_n_i        : in  std_logic;        -- PB2 rTCEnb, 0 = chip selected
      sclk_i         : in  std_logic;        -- PB1 rTCClk
      data_i         : in  std_logic;        -- PB0 as the host drives it
      data_host_i    : in  std_logic;        -- DDRB bit 0: 1 = the host drives PB0
      data_o         : out std_logic;        -- PB0 as the chip drives it
      -- the host port (the firmware through the bridge), core clock
      h_req_i        : in  std_logic := '0';
      h_op_i         : in  std_logic_vector(1 downto 0) := "00";
      h_addr_i       : in  std_logic_vector(7 downto 0) := (others => '0');
      h_wdata_i      : in  std_logic_vector(7 downto 0) := (others => '0');
      h_secs_i       : in  std_logic_vector(31 downto 0) := (others => '0');
      h_rdata_o      : out std_logic_vector(7 downto 0);
      h_ack_o        : out std_logic;
      secs_o         : out std_logic_vector(31 downto 0);
      dirty_o        : out std_logic
   );
end entity mac_rtc;

architecture synthesis of mac_rtc is

   -- the 256 PRAM bytes: M2M's tdp_ram as block RAM (2026-10-25: as an array here they
   -- synthesised to 7,757 LUTs - a 256-way multiplexer per read path). Port A is the serial
   -- protocol's (a read takes two clocks, nothing against a serial bit time of microseconds),
   -- port B the host port's (the address is the bridge's, stable while a request is pending).
   signal p_we       : std_logic := '0';
   signal p_addr     : unsigned(7 downto 0) := (others => '0');
   signal p_din      : std_logic_vector(7 downto 0) := (others => '0');
   signal p_q        : std_logic_vector(7 downto 0);
   signal p_rd       : natural range 0 to 2 := 0;               -- a protocol read in progress
   signal hb_we      : std_logic := '0';
   signal hb_q       : std_logic_vector(7 downto 0);

   signal seconds    : unsigned(31 downto 0) := G_SECONDS_1904;

   -- the serial side
   signal sclk_q     : std_logic := '0';
   signal enb_n_q    : std_logic := '1';
   signal sh_out     : std_logic_vector(7 downto 0) := (others => '0');   -- host -> chip
   signal sh_out_cnt : unsigned(3 downto 0) := (others => '0');
   signal sh_in      : std_logic_vector(7 downto 0) := (others => '0');   -- chip -> host
   signal sh_in_cnt  : unsigned(3 downto 0) := (others => '0');
   signal data_r     : std_logic := '1';

   -- the transaction: a decoded command waiting for its parameter(s)
   signal cmd_valid  : std_logic := '0';
   signal cmd_read   : std_logic := '0';
   signal cmd_ext    : std_logic := '0';                      -- extended PRAM
   signal cmd_sect   : unsigned(2 downto 0) := (others => '0');
   signal cmd_reg    : unsigned(4 downto 0) := (others => '0'); -- 0..3 seconds, 4 test, 5 wprot, 8+n PRAM n
   signal alt_valid  : std_logic := '0';                      -- extended write: address taken
   signal alt_addr   : unsigned(4 downto 0) := (others => '0');
   signal wprotect   : std_logic := '0';

   constant C_REG_TEST  : unsigned(4 downto 0) := to_unsigned(4, 5);
   constant C_REG_WPROT : unsigned(4 downto 0) := to_unsigned(5, 5);

   signal h_rdata    : std_logic_vector(7 downto 0) := (others => '0');
   signal h_ack      : std_logic := '0';
   signal dirty      : std_logic := '0';

begin

   i_pram : entity work.tdp_ram
      generic map (ADDR_WIDTH => 8, DATA_WIDTH => 8, RAM_STYLE_SELECT => "block")
      port map (clock_a => clk_i, address_a => std_logic_vector(p_addr), data_a => p_din, wren_a => p_we, q_a => p_q,
                clock_b => clk_i, address_b => h_addr_i, data_b => h_wdata_i, wren_b => hb_we, q_b => hb_q);

   data_o    <= data_r;
   h_rdata_o <= h_rdata;
   h_ack_o   <= h_ack;
   secs_o    <= std_logic_vector(seconds);
   dirty_o   <= dirty;

   p_rtc : process (clk_i)
      variable v        : std_logic_vector(7 downto 0);
      variable v7       : unsigned(6 downto 0);
      variable v_rd     : std_logic;
      variable v_byte   : unsigned(7 downto 0);
      variable v_idx    : integer range 0 to 255;
      variable v_sel    : unsigned(1 downto 0);
   begin
      if rising_edge(clk_i) then
         if sec_tick_i = '1' then
            seconds <= seconds + 1;
         end if;

         sclk_q  <= sclk_i;
         enb_n_q <= enb_n_i;
         p_we    <= '0';
         hb_we   <= '0';

         -- a protocol read: the RAM answers a clock after the address, then the reply byte
         if p_rd = 1 then
            p_rd <= 2;
         elsif p_rd = 2 then
            sh_in     <= p_q;
            sh_in_cnt <= to_unsigned(8, 4);
            p_rd      <= 0;
         end if;

         if enb_n_i = '1' then
            -- deselected: a transaction frame ends, the bit counters start over
            sh_out_cnt <= (others => '0');
            sh_in_cnt  <= (others => '0');
         else
            if data_host_i = '1' then
               -- host -> chip, MSB first on the rising clock edge
               if sclk_i = '1' and sclk_q = '0' then
                  sh_out     <= sh_out(6 downto 0) & data_i;
                  sh_out_cnt <= sh_out_cnt + 1;
               end if;
            else
               -- chip -> host: the next bit on the falling clock edge
               if sclk_i = '0' and sclk_q = '1' and sh_in_cnt /= 0 then
                  data_r    <= sh_in(7);
                  sh_in     <= sh_in(6 downto 0) & '0';
                  sh_in_cnt <= sh_in_cnt - 1;
               end if;
            end if;

            if sh_out_cnt = 8 then
               sh_out_cnt <= (others => '0');
               v    := sh_out;
               v_rd := v(7);
               v7   := unsigned(v(6 downto 0));

               if cmd_valid = '0' then
                  -- first byte: the command
                  if v7(6 downto 3) = "0111" then
                     -- extended PRAM designator: sector in bits 2..0, address follows
                     cmd_valid <= '1';
                     cmd_read  <= v_rd;
                     cmd_ext   <= '1';
                     cmd_sect  <= v7(2 downto 0);
                  elsif v7(1 downto 0) = "01" then
                     v_sel := v7(3 downto 2);
                     if v7(6 downto 5) = "00" then
                        -- seconds register 0..3
                        if v_rd = '1' then
                           case v_sel is
                              when "00"   => sh_in <= std_logic_vector(seconds(7 downto 0));
                              when "01"   => sh_in <= std_logic_vector(seconds(15 downto 8));
                              when "10"   => sh_in <= std_logic_vector(seconds(23 downto 16));
                              when others => sh_in <= std_logic_vector(seconds(31 downto 24));
                           end case;
                           sh_in_cnt <= to_unsigned(8, 4);
                        else
                           cmd_valid <= '1'; cmd_read <= '0'; cmd_ext <= '0';
                           cmd_reg   <= "000" & v_sel;
                        end if;
                     elsif v7(6 downto 2) = "01100" and v_rd = '0' then
                        cmd_valid <= '1'; cmd_read <= '0'; cmd_ext <= '0';
                        cmd_reg   <= C_REG_TEST;
                     elsif v7(6 downto 2) = "01101" and v_rd = '0' then
                        cmd_valid <= '1'; cmd_read <= '0'; cmd_ext <= '0';
                        cmd_reg   <= C_REG_WPROT;
                     elsif v7(6 downto 4) = "010" then
                        -- PRAM $10..$13
                        if v_rd = '1' then
                           p_addr <= to_unsigned(16, 8) + resize(v_sel, 8);
                           p_rd   <= 1;
                        else
                           cmd_valid <= '1'; cmd_read <= '0'; cmd_ext <= '0';
                           cmd_reg   <= to_unsigned(8 + 16, 5) + resize(v_sel, 5);
                        end if;
                     elsif v7(6) = '1' then
                        -- PRAM $00..$0F
                        if v_rd = '1' then
                           p_addr <= resize(v7(5 downto 2), 8);
                           p_rd   <= 1;
                        else
                           cmd_valid <= '1'; cmd_read <= '0'; cmd_ext <= '0';
                           cmd_reg   <= to_unsigned(8, 5) + resize(v7(5 downto 2), 5);
                        end if;
                     end if;
                     -- anything else: an invalid command, ignored
                  end if;

               elsif cmd_ext = '1' and alt_valid = '0' then
                  -- second byte of an extended command: the address in the sector
                  v_idx := to_integer(cmd_sect & unsigned(v(6 downto 2)));
                  if cmd_read = '1' then
                     p_addr    <= to_unsigned(v_idx, 8);
                     p_rd      <= 1;
                     cmd_valid <= '0';
                  else
                     alt_valid <= '1';
                     alt_addr  <= unsigned(v(6 downto 2));
                  end if;

               elsif cmd_ext = '1' then
                  -- third byte: the data of an extended write
                  if wprotect = '0' then
                     p_we   <= '1'; p_addr <= cmd_sect & alt_addr; p_din <= v;
                     dirty  <= '1';
                  end if;
                  alt_valid <= '0';
                  cmd_valid <= '0';

               else
                  -- second byte: the parameter of a classic write
                  if cmd_reg = C_REG_WPROT then
                     wprotect <= v(7);
                  elsif cmd_reg = C_REG_TEST then
                     null;
                  elsif wprotect = '0' then
                     if cmd_reg(4 downto 3) = "00" then
                        case cmd_reg(1 downto 0) is
                           when "00"   => seconds(7 downto 0)   <= unsigned(v);
                           when "01"   => seconds(15 downto 8)  <= unsigned(v);
                           when "10"   => seconds(23 downto 16) <= unsigned(v);
                           when others => seconds(31 downto 24) <= unsigned(v);
                        end case;
                     else
                        p_we   <= '1'; p_addr <= resize(cmd_reg - 8, 8); p_din <= v;
                        dirty  <= '1';
                     end if;
                  end if;
                  cmd_valid <= '0';
               end if;
            end if;
         end if;

         -- the host port
         h_ack <= '0';
         if h_req_i = '1' then
            h_ack <= '1';
            case h_op_i is
               when "00"   => h_rdata <= hb_q;                     -- (h_addr_i stable for clocks already)
               when "01"   => hb_we   <= '1';
               when "10"   => seconds <= unsigned(h_secs_i);
               when others => dirty <= '0';
            end case;
         end if;

         if rst_i = '1' then
            sh_out_cnt <= (others => '0');
            sh_in_cnt  <= (others => '0');
            cmd_valid  <= '0';
            alt_valid  <= '0';
            data_r     <= '1';
            -- the PRAM, the seconds and the write protection survive a reset
         end if;
      end if;
   end process p_rtc;

end architecture synthesis;
