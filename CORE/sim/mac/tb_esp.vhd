-- MegaMac: the 53C96 register model, the sequences the ROM's SCSI Manager uses
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_esp is end;
architecture sim of tb_esp is
   constant T : time := 35.24 ns;
   signal clk  : std_logic := '0';
   signal rst  : std_logic := '1';
   signal done : boolean := false;
   signal stb, pdma, rw : std_logic := '0';
   signal reg  : std_logic_vector(3 downto 0) := x"0";
   signal wd, rd : std_logic_vector(15 downto 0) := x"0000";
   signal irq, drq, wait_s : std_logic;
begin
   clk <= not clk after T/2 when not done;
   uut : entity work.mac_esp
      port map (clk_i => clk, rst_i => rst, stb_i => stb, pdma_i => pdma, reg_i => reg, rw_i => rw,
                uds_n_i => '0', lds_n_i => '1', wdata_i => wd, rdata_o => rd, wait_o => wait_s, irq_o => irq, drq_o => drq,
                sel_ok_i => '0', bsy_i => '0', phase_i => "000", tx_rdy_i => '0', rx_valid_i => '0', rx_data_i => x"00");
   process
      variable errs : integer := 0;
      variable v : std_logic_vector(7 downto 0);
      procedure wr(r : std_logic_vector(3 downto 0); d : std_logic_vector(7 downto 0)) is
      begin
         reg <= r; wd <= d & x"00"; rw <= '0'; stb <= '1'; wait for T; stb <= '0'; wait for T;
      end;
      procedure rdr(r : std_logic_vector(3 downto 0); d : out std_logic_vector(7 downto 0)) is
      begin
         reg <= r; rw <= '1'; stb <= '1'; wait for T/4; d := rd(15 downto 8); wait for 3*T/4; stb <= '0'; wait for T;
      end;
      procedure check(cond : boolean; what : string) is
      begin
         if cond then report "ok   " & what;
         else report "FAIL " & what severity error; errs := errs + 1; end if;
      end;
   begin
      wait for 3*T; rst <= '0'; wait for 2*T;
      rdr(x"8", v); check(v = x"07", "CFG1 reset value 7");
      rdr(x"E", v); check(v = x"04", "TCHI = chip id 4");
      rdr(x"4", v); check(v = x"00" and irq = '0', "STATUS 0, no interrupt");
      -- the ROM: CFG1 <- $47 (own id 7, RESREPT), reset chip, reset bus
      wr(x"8", x"47");
      wr(x"3", x"02");                                   -- RESET CHIP
      rdr(x"8", v); check(v = x"07", "RESET CHIP: CFG1 back to 7");
      wr(x"8", x"47");
      wr(x"3", x"03");                                   -- RESET SCSI BUS with RESREPT
      rdr(x"4", v); check(v(7) = '0' and irq = '0', "bus reset with RESREPT: no interrupt");
      wr(x"8", x"07");
      wr(x"3", x"03");                                   -- RESET SCSI BUS, reported
      rdr(x"4", v); check(v(7) = '1' and irq = '1', "bus reset: STATUS.INT and the line");
      rdr(x"5", v); check(v = x"80", "interrupt register: RST");
      rdr(x"4", v); check(v(7) = '0' and irq = '0', "reading it lowers the interrupt");
      rdr(x"5", v); check(v = x"00", "and clears it");
      -- a selection with nobody there
      wr(x"4", x"00");                                   -- target 0
      wr(x"2", x"12"); wr(x"2", x"00");                  -- a command in the FIFO
      rdr(x"7", v); check(v = x"02", "FIFO flags: 2 bytes");
      wr(x"3", x"42");                                   -- SELECT WITH ATN
      rdr(x"4", v); check(v = x"80", "select: STATUS = INT only");
      rdr(x"6", v); check(v = x"00", "select: seq step 0");
      check(irq = '1', "select: the interrupt line");
      rdr(x"5", v); check(v = x"20", "select: DC");
      check(irq = '0', "interrupt down after the read");
      wr(x"3", x"01");                                   -- FLUSH
      rdr(x"7", v); check(v = x"00", "FLUSH: FIFO empty");
      wr(x"3", x"10");                                   -- TRANSFER INFO while disconnected
      rdr(x"4", v); check(v(7) = '1', "illegal command: STATUS bit 7");
      rdr(x"5", v); check(v = x"40", "illegal command: interrupt register ILLEGAL");
      rdr(x"4", v); check(v = x"00", "cleared by the interrupt read");
      wr(x"3", x"45");                                   -- DISABLE SELECTION
      check(irq = '1', "DISSEL raises the interrupt");
      rdr(x"5", v); check(v = x"00", "DISSEL: interrupt register 0");
      -- pseudo-DMA: bytes through the FIFO
      pdma <= '1'; wr(x"0", x"AA"); wr(x"0", x"55"); pdma <= '0';
      rdr(x"7", v); check(v = x"02", "PDMA writes land in the FIFO");
      rdr(x"2", v); check(v = x"AA", "FIFO pops the first byte");
      rdr(x"2", v); check(v = x"55", "and the second");
      rdr(x"7", v); check(v = x"00", "FIFO empty again");
      if errs = 0 then report "PASS mac_esp"; else report "FAILED mac_esp" severity failure; end if;
      done <= true; wait;
   end process;
end;
