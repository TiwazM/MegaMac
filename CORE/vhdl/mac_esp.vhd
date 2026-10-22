----------------------------------------------------------------------------------
-- MegaMac: the NCR 53C96 SCSI controller, register model (increment M3, 2026-10-22)
--
-- The Quadra 800's SCSI chip at slice offset $10000, registers at a 16-byte stride
-- (the register number is address bits 7..4), the pseudo-DMA window at $10100. This
-- is the host-visible model of QEMU's hw/scsi/esp.c (GPL-2.0-or-later, Fabrice
-- Bellard / Mark Cave-Ayland and others), which boots this ROM, with NO targets on
-- the bus: every selection ends in a disconnect interrupt, as on a Mac with nothing
-- on the SCSI chain. The disk itself comes with M4 (behind this model, or by the
-- Basilisk-style driver patch).
--
-- Read registers: 0 TCLO, 1 TCMID, 2 FIFO (pops), 3 CMD, 4 STATUS, 5 INTERRUPT (read
-- clears it, lowers the interrupt and clears the status bits but TC and the phase),
-- 6 SEQ STEP, 7 FIFO FLAGS (the FIFO count), 8 CFG1, 9/10 = 0, 11 CFG2, 12 CFG3,
-- 13 RES3, 14 TCHI = 4 (the chip id, until written), 15 RES4.
-- Write registers: 0..1 TC (clears STATUS.TC), 2 FIFO (pushes), 3 CMD, 4 BUS ID,
-- 5 SEL TIMEOUT, 6 SYNC PERIOD, 7 SYNC OFFSET, 8 CFG1, 9 CLK CONV, 10 TEST, 11 CFG2,
-- 12 CFG3, 13, 14 TCHI, 15.
-- Commands (bit 7 = DMA, ignored): 00 NOP, 01 FLUSH FIFO, 02 RESET CHIP (registers
-- to 0, CFG1 = 7, interrupt down), 03 RESET SCSI BUS (interrupt RST unless CFG1 bit 6
-- RESREPT), 41/42/43 SELECT (no target: STATUS = 0, interrupt DC, seq step 0),
-- 44 ENABLE SELECTION (interrupt register cleared), 45 DISABLE SELECTION (cleared and
-- the interrupt raised), 12 MESSAGE ACCEPTED (disconnected: interrupt DC); every
-- initiator/target command in the disconnected state is illegal: STATUS bit 6 and
-- the interrupt. The interrupt line is STATUS bit 7; the Quadra's glue inverts it
-- into VIA2 CB2 (negative edge), DRQ into VIA2 CA2 (never raised here: no DMA).
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mac_esp is
   port (
      clk_i          : in  std_logic;
      rst_i          : in  std_logic;

      -- one-clock accesses: stb_i with the register number (address bits 7..4),
      -- pdma_i for the pseudo-DMA window; rdata_o is valid in the same clock
      stb_i          : in  std_logic;
      pdma_i         : in  std_logic;
      reg_i          : in  std_logic_vector(3 downto 0);
      rw_i           : in  std_logic;                      -- '1' = read
      wdata_i        : in  std_logic_vector(7 downto 0);
      rdata_o        : out std_logic_vector(7 downto 0);

      irq_o          : out std_logic;                      -- STATUS bit 7
      drq_o          : out std_logic
   );
end entity mac_esp;

architecture synthesis of mac_esp is

   constant C_STAT_TC   : natural := 4;
   constant C_STAT_INT  : natural := 7;

   signal tclo, tcmid, tchi : std_logic_vector(7 downto 0) := (others => '0');
   signal tchi_written : std_logic := '0';
   signal cmd        : std_logic_vector(7 downto 0) := (others => '0');
   signal stat       : std_logic_vector(7 downto 0) := (others => '0');
   signal intr       : std_logic_vector(7 downto 0) := (others => '0');
   signal seq        : std_logic_vector(7 downto 0) := (others => '0');
   signal cfg1       : std_logic_vector(7 downto 0) := x"07";
   signal cfg2, cfg3, res3, res4 : std_logic_vector(7 downto 0) := (others => '0');
   signal busid, seltimo, syncp, synco, clkconv, test : std_logic_vector(7 downto 0) := (others => '0');

   -- the FIFO: 16 bytes
   type t_fifo is array (0 to 15) of std_logic_vector(7 downto 0);
   signal fifo       : t_fifo := (others => (others => '0'));
   signal f_rd, f_wr : unsigned(3 downto 0) := (others => '0');
   signal f_cnt      : unsigned(4 downto 0) := (others => '0');

   signal rdata      : std_logic_vector(7 downto 0);

begin

   irq_o <= stat(C_STAT_INT);
   drq_o <= '0';

   -- the read value, from the current state
   p_rd : process (all)
   begin
      if pdma_i = '1' then
         rdata <= fifo(to_integer(f_rd));
      else
         case reg_i is
            when x"0"   => rdata <= tclo;
            when x"1"   => rdata <= tcmid;
            when x"2"   => rdata <= fifo(to_integer(f_rd));
            when x"3"   => rdata <= cmd;
            when x"4"   => rdata <= stat;
            when x"5"   => rdata <= intr;
            when x"6"   => rdata <= seq;
            when x"7"   => rdata <= "000" & std_logic_vector(f_cnt);
            when x"8"   => rdata <= cfg1;
            when x"B"   => rdata <= cfg2;
            when x"C"   => rdata <= cfg3;
            when x"D"   => rdata <= res3;
            when x"E"   => if tchi_written = '1' then rdata <= tchi; else rdata <= x"04"; end if;
            when x"F"   => rdata <= res4;
            when others => rdata <= (others => '0');
         end case;
      end if;
   end process p_rd;
   rdata_o <= rdata;

   p_esp : process (clk_i)
      variable v_pop, v_push : std_logic;
      variable v_c   : std_logic_vector(6 downto 0);
   begin
      if rising_edge(clk_i) then
         v_pop  := '0';
         v_push := '0';

         if stb_i = '1' then
            if rw_i = '1' then
               ------------------------------------------------------------
               -- reads with side effects
               ------------------------------------------------------------
               if pdma_i = '1' or reg_i = x"2" then
                  v_pop := '1';
               elsif reg_i = x"5" then
                  -- the interrupt register: cleared, the interrupt lowered, the status
                  -- keeps TC and the phase
                  intr <= (others => '0');
                  stat <= "000" & stat(4) & '0' & stat(2 downto 0);
               end if;
            else
               ------------------------------------------------------------
               -- writes
               ------------------------------------------------------------
               if pdma_i = '1' then
                  v_push := '1';
               else
                  case reg_i is
                     when x"0" => tclo  <= wdata_i; stat(C_STAT_TC) <= '0';
                     when x"1" => tcmid <= wdata_i; stat(C_STAT_TC) <= '0';
                     when x"2" => v_push := '1';
                     when x"3" =>
                        cmd <= wdata_i;
                        v_c := wdata_i(6 downto 0);
                        case v_c is
                           when "0000000" => null;                                   -- NOP
                           when "0000001" => f_rd <= (others => '0'); f_wr <= (others => '0'); f_cnt <= (others => '0');  -- FLUSH
                           when "0000010" =>                                         -- RESET CHIP
                              tclo <= x"00"; tcmid <= x"00"; tchi <= x"00"; tchi_written <= '0';
                              stat <= x"00"; intr <= x"00"; seq <= x"00";
                              cfg1 <= x"07"; cfg2 <= x"00"; cfg3 <= x"00"; res3 <= x"00"; res4 <= x"00";
                              busid <= x"00"; seltimo <= x"00"; syncp <= x"00"; synco <= x"00";
                              clkconv <= x"00"; test <= x"00";
                              f_rd <= (others => '0'); f_wr <= (others => '0'); f_cnt <= (others => '0');
                           when "0000011" =>                                         -- RESET SCSI BUS
                              if cfg1(6) = '0' then
                                 intr(7) <= '1';
                                 stat(C_STAT_INT) <= '1';
                              end if;
                           when "0010010" =>                                         -- MESSAGE ACCEPTED
                              intr(5) <= '1';
                              seq  <= x"00";
                              stat(C_STAT_INT) <= '1';
                           when "1000001" | "1000010" | "1000011" =>                 -- SELECT (no target)
                              seq  <= x"00";
                              stat <= x"80";                                         -- cleared, then the interrupt
                              intr <= x"20";                                         -- DC
                           when "1000100" => intr <= x"00";                          -- ENABLE SELECTION
                           when "1000101" => intr <= x"00"; stat(C_STAT_INT) <= '1'; -- DISABLE SELECTION
                           when others =>
                              -- initiator/target group while disconnected, and unknown ones: illegal
                              stat(6) <= '1';
                              stat(C_STAT_INT) <= '1';
                        end case;
                     when x"4" => busid   <= wdata_i;
                     when x"5" => seltimo <= wdata_i;
                     when x"6" => syncp   <= wdata_i;
                     when x"7" => synco   <= wdata_i;
                     when x"8" => cfg1    <= wdata_i;
                     when x"9" => clkconv <= wdata_i;
                     when x"A" => test    <= wdata_i;
                     when x"B" => cfg2    <= wdata_i;
                     when x"C" => cfg3    <= wdata_i;
                     when x"D" => res3    <= wdata_i;
                     when x"E" => tchi    <= wdata_i; tchi_written <= '1'; stat(C_STAT_TC) <= '0';
                     when others => res4  <= wdata_i;
                  end case;
               end if;
            end if;
         end if;

         if v_pop = '1' and f_cnt /= 0 then
            f_rd  <= f_rd + 1;
            f_cnt <= f_cnt - 1;
         end if;
         if v_push = '1' and f_cnt /= 16 then
            fifo(to_integer(f_wr)) <= wdata_i;
            f_wr  <= f_wr + 1;
            f_cnt <= f_cnt + 1;
         end if;

         if rst_i = '1' then
            tclo <= x"00"; tcmid <= x"00"; tchi <= x"00"; tchi_written <= '0';
            cmd  <= x"00"; stat <= x"00"; intr <= x"00"; seq <= x"00";
            cfg1 <= x"07"; cfg2 <= x"00"; cfg3 <= x"00"; res3 <= x"00"; res4 <= x"00";
            f_rd <= (others => '0'); f_wr <= (others => '0'); f_cnt <= (others => '0');
         end if;
      end if;
   end process p_esp;

end architecture synthesis;
