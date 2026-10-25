-- MegaMac: the pixel expander - a 1-bit word write becomes the packed write plus 8 shadow
-- words, a byte write 4, 2/4 bit fewer, writes outside the screen and reads pass through
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_vexp is end;
architecture sim of tb_vexp is
   constant T : time := 35.24 ns;
   signal clk  : std_logic := '0';
   signal rst  : std_logic := '1';
   signal done : boolean := false;
   signal depth : std_logic_vector(1 downto 0) := "01";
   signal base  : std_logic_vector(21 downto 0) := std_logic_vector(to_unsigned(16#1000#, 22));
   signal lines : std_logic_vector(11 downto 0) := std_logic_vector(to_unsigned(480, 12));
   signal stride : std_logic_vector(13 downto 0) := std_logic_vector(to_unsigned(1024, 14));
   signal size   : std_logic_vector(21 downto 0) := std_logic_vector(to_unsigned(480 * 1024, 22));
   signal pitch  : std_logic_vector(13 downto 0) := std_logic_vector(to_unsigned(1024, 14));
   signal c_sel, c_we, c_lds_n, c_uds_n, c_ready : std_logic := '0';
   signal c_addr : std_logic_vector(21 downto 1) := (others => '0');
   signal c_din, c_dout : std_logic_vector(15 downto 0) := (others => '0');
   signal v_sel, v_we, v_lds_n, v_uds_n, v_ready : std_logic := '0';
   signal v_addr : std_logic_vector(21 downto 1);
   signal v_din, v_dout : std_logic_vector(15 downto 0) := x"BEEF";
   -- the writes rtg_vram saw
   type t_rec is record addr : natural; data : std_logic_vector(15 downto 0); lds, uds : std_logic; end record;
   type t_log is array (0 to 63) of t_rec;
   signal wlog  : t_log;
   signal nlog  : natural := 0;
   signal vr_state : natural := 0;
begin
   clk <= not clk after T/2 when not done;
   uut : entity work.mac_vexp
      port map (clk_i => clk, rst_i => rst, depth_i => depth, base_i => base, stride_i => stride, size_i => size, pitch_i => pitch,
                c_sel_i => c_sel, c_we_i => c_we, c_addr_i => c_addr, c_lds_n_i => c_lds_n, c_uds_n_i => c_uds_n,
                c_data_i => c_din, c_data_o => c_dout, c_ready_o => c_ready,
                v_sel_o => v_sel, v_we_o => v_we, v_addr_o => v_addr, v_lds_n_o => v_lds_n, v_uds_n_o => v_uds_n,
                v_data_o => v_din, v_data_i => v_dout, v_ready_i => v_ready);

   -- a stand-in for rtg_vram: sel -> ready two clocks later, one clock of gap, writes logged
   process (clk)
   begin
      if rising_edge(clk) then
         v_ready <= '0';
         case vr_state is
            when 0 => if v_sel = '1' then vr_state <= 1; end if;
            when 1 => vr_state <= 2;
            when 2 =>
               v_ready <= '1';
               if v_we = '1' then
                  wlog(nlog) <= (to_integer(unsigned(v_addr)), v_din, v_lds_n, v_uds_n);
                  nlog <= nlog + 1;
               end if;
               vr_state <= 3;
            when others => vr_state <= 0;
         end case;
      end if;
   end process;

   process
      variable errs : integer := 0;
      procedure cyc(a : natural; we : std_logic; d : std_logic_vector(15 downto 0); l, u : std_logic) is
      begin
         c_addr <= std_logic_vector(to_unsigned(a, 22)(21 downto 1)); c_we <= we; c_din <= d;
         c_lds_n <= l; c_uds_n <= u; c_sel <= '1';
         wait until rising_edge(clk) and c_ready = '1';
         wait for T/4;
         c_sel <= '0'; c_we <= '0';
         wait for 3*T;
      end;
      procedure check(cond : boolean; what : string) is
      begin
         if cond then report "ok   " & what;
         else report "FAIL " & what severity error; errs := errs + 1; end if;
      end;
      variable n0 : natural;
   begin
      wait for 3*T; rst <= '0'; wait for 3*T;
      -- 1 bit: the word at screen row 2, bytes 4/5 (pixels 32..47): $A5 $3C
      n0 := nlog;
      cyc(16#1000# + 2 * 1024 + 4, '1', x"3CA5", '0', '0');      -- bits 7..0 = even byte $A5, 15..8 = odd $3C
      wait for 2*T;
      check(nlog - n0 = 9, "1 bit word: 1 + 8 writes (" & integer'image(nlog - n0) & ")");
      check(wlog(n0).addr = (16#1000# + 2048 + 4) / 2 and wlog(n0).data = x"3CA5", "the packed write first");
      check(wlog(n0 + 1).addr = (16#200000# + 2048 + 32) / 2, "shadow word 0 at shadow + row*1024 + 32");
      -- $A5 = 1010 0101: pixels 1,0,1,0,0,1,0,1 -> words (even pixel low): 0001, 0001, 0100, 0100
      check(wlog(n0 + 1).data = x"0001" and wlog(n0 + 2).data = x"0001" and wlog(n0 + 3).data = x"0100" and wlog(n0 + 4).data = x"0100", "pixels of $A5");
      -- $3C = 0011 1100 -> 0,0,1,1,1,1,0,0 -> 0000, 0101, 0101, 0000
      check(wlog(n0 + 5).addr = (16#200000# + 2048 + 40) / 2, "the odd byte's pixels follow at +8");
      check(wlog(n0 + 5).data = x"0000" and wlog(n0 + 6).data = x"0101" and wlog(n0 + 7).data = x"0101" and wlog(n0 + 8).data = x"0000", "pixels of $3C");
      -- a byte write of the odd byte only: 1 + 4
      n0 := nlog;
      cyc(16#1000# + 4, '1', x"FF00", '1', '0');
      wait for 2*T;
      check(nlog - n0 = 5, "1 bit odd byte: 1 + 4 writes (" & integer'image(nlog - n0) & ")");
      check(wlog(n0 + 1).addr = (16#200000# + 40) / 2 and wlog(n0 + 1).data = x"0101", "its pixels at +8, all 1");
      -- outside the screen: pass only
      n0 := nlog;
      cyc(16#1000# + 480 * 1024, '1', x"1234", '0', '0');
      wait for 2*T;
      check(nlog - n0 = 1, "below the screen: the write alone");
      n0 := nlog;
      cyc(16#0800#, '1', x"1234", '0', '0');
      wait for 2*T;
      check(nlog - n0 = 1, "before the screen: the write alone");
      -- another stride: 800x600's 832 bytes (the row from the divider), row 3, bytes 6/7
      stride <= std_logic_vector(to_unsigned(832, 14)); size <= std_logic_vector(to_unsigned(600 * 832, 22));
      wait for 2*T;
      n0 := nlog;
      cyc(16#1000# + 3 * 832 + 6, '1', x"00FF", '0', '0');
      wait for 2*T;
      check(nlog - n0 = 9, "stride 832: 1 + 8 writes (" & integer'image(nlog - n0) & ")");
      check(wlog(n0 + 1).addr = (16#200000# + 3 * 1024 + 48) / 2, "stride 832: shadow word 0 at shadow + 3*pitch + 48 (" & integer'image(wlog(n0 + 1).addr * 2 - 16#200000#) & ")");
      check(wlog(n0 + 1).data = x"0101" and wlog(n0 + 5).data = x"0000", "stride 832: the pixels");
      n0 := nlog;
      cyc(16#1000# + 600 * 832, '1', x"1234", '0', '0');
      wait for 2*T;
      check(nlog - n0 = 1, "stride 832: below the screen, the write alone");
      -- 1024x768 at 4 bit: the ROM packs the rows at 512 bytes; row 5, byte 2 -> shadow row 5 at the 1024 pitch
      depth <= "11";
      stride <= std_logic_vector(to_unsigned(512, 14)); size <= std_logic_vector(to_unsigned(768 * 512, 22));
      wait for 2*T;
      n0 := nlog;
      cyc(16#1000# + 5 * 512 + 2, '1', x"0012", '0', '1');
      wait for 2*T;
      check(nlog - n0 = 2, "1024x768 4 bit: 1 + 1 writes (" & integer'image(nlog - n0) & ")");
      check(wlog(n0 + 1).addr = (16#200000# + 5 * 1024 + 4) / 2 and wlog(n0 + 1).data = x"0201", "its pixels at shadow + 5*1024 + 4 (" & integer'image(wlog(n0 + 1).addr * 2 - 16#200000#) & ")");
      -- 1152x870 at 1 bit: stride 576, the shadow pitch 2048; row 1, byte 144 (pixels 1152.. - beyond the row: not expanded)
      depth <= "01";
      stride <= std_logic_vector(to_unsigned(576, 14)); size <= std_logic_vector(to_unsigned(870 * 576, 22));
      pitch <= std_logic_vector(to_unsigned(2048, 14));
      wait for 2*T;
      n0 := nlog;
      cyc(16#1000# + 576 + 142, '1', x"FFFF", '0', '0');
      wait for 2*T;
      check(nlog - n0 = 9 and wlog(n0 + 1).addr = (16#200000# + 2048 + 1136) / 2, "1152x870 1 bit: byte 142 -> shadow + 2048 + 1136 (" & integer'image(wlog(n0 + 1).addr * 2 - 16#200000#) & ")");
      n0 := nlog;
      cyc(16#1000# + 576 + 256, '1', x"FFFF", '0', '0');
      wait for 2*T;
      check(nlog - n0 = 1, "1152x870 1 bit: byte 256 is beyond the shadow row - the write alone (" & integer'image(nlog - n0) & ")");
      depth <= "01";
      stride <= std_logic_vector(to_unsigned(1024, 14)); size <= std_logic_vector(to_unsigned(480 * 1024, 22));
      pitch <= std_logic_vector(to_unsigned(1024, 14));
      wait for 2*T;
      -- a read passes through with the data
      n0 := nlog;
      cyc(16#1000#, '0', x"0000", '0', '0');
      check(c_dout = x"BEEF" and nlog = n0, "a read passes through");
      -- 2 bit: $1B = 00 01 10 11 -> pixels 0,1,2,3 -> words 0100, 0302
      depth <= "10";
      n0 := nlog;
      cyc(16#1000# + 2, '1', x"001B", '0', '1');
      wait for 2*T;
      check(nlog - n0 = 3, "2 bit even byte: 1 + 2 writes (" & integer'image(nlog - n0) & ")");
      check(wlog(n0 + 1).addr = (16#200000# + 8) / 2 and wlog(n0 + 1).data = x"0100" and wlog(n0 + 2).data = x"0302", "2-bit pixels of $1B at +8");
      -- 4 bit: $7E -> pixels 7, 14 -> word 0E07
      depth <= "11";
      n0 := nlog;
      cyc(16#1000# + 6, '1', x"007E", '0', '1');
      wait for 2*T;
      check(nlog - n0 = 2, "4 bit even byte: 1 + 1 writes");
      check(wlog(n0 + 1).addr = (16#200000# + 12) / 2 and wlog(n0 + 1).data = x"0E07", "4-bit pixels of $7E at +12");
      -- depth 0: nothing expanded
      depth <= "00";
      n0 := nlog;
      cyc(16#1000#, '1', x"1234", '0', '0');
      wait for 2*T;
      check(nlog - n0 = 1, "8 bit: the write alone");
      if errs = 0 then report "PASS mac_vexp"; else report "FAILED mac_vexp" severity failure; end if;
      done <= true; wait;
   end process;
end;
