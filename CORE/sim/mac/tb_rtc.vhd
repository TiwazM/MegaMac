library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_rtc is end;
architecture sim of tb_rtc is
   signal clk : std_logic := '0';
   signal rst : std_logic := '1';
   signal tick : std_logic := '0';
   signal enb_n, sclk, din, host, dout : std_logic := '1';
   signal h_req, h_ack, dirty : std_logic := '0';
   signal h_op : std_logic_vector(1 downto 0) := "00";
   signal h_addr, h_wdata, h_rdata : std_logic_vector(7 downto 0) := (others => '0');
   signal h_secs, secs : std_logic_vector(31 downto 0) := (others => '0');
   signal done : boolean := false;
   constant T : time := 35 ns;
begin
   clk <= not clk after T/2 when not done;
   uut : entity work.mac_rtc
      generic map (G_SECONDS_1904 => x"12345678")
      port map (clk_i => clk, rst_i => rst, sec_tick_i => tick, enb_n_i => enb_n, sclk_i => sclk,
                data_i => din, data_host_i => host, data_o => dout,
                h_req_i => h_req, h_op_i => h_op, h_addr_i => h_addr, h_wdata_i => h_wdata,
                h_secs_i => h_secs, h_rdata_o => h_rdata, h_ack_o => h_ack, secs_o => secs, dirty_o => dirty);

   process
      procedure send_byte(b : std_logic_vector(7 downto 0)) is
      begin
         host <= '1';
         for i in 7 downto 0 loop
            din <= b(i); wait for 5*T;
            sclk <= '1'; wait for 5*T;
            sclk <= '0'; wait for 5*T;
         end loop;
      end;
      procedure recv_byte(b : out std_logic_vector(7 downto 0)) is
      begin
         host <= '0'; wait for 5*T;
         for i in 7 downto 0 loop
            sclk <= '1'; wait for 5*T;
            sclk <= '0'; wait for 5*T;
            b(i) := dout;
         end loop;
      end;
      procedure start_cmd is begin enb_n <= '0'; sclk <= '0'; wait for 5*T; end;
      procedure end_cmd   is begin enb_n <= '1'; host <= '1'; wait for 10*T; end;
      variable b : std_logic_vector(7 downto 0);
      variable errs : integer := 0;
      -- the host port: one operation, wait for the acknowledge
      procedure host_op(op : std_logic_vector(1 downto 0); a, d : std_logic_vector(7 downto 0)) is
      begin
         h_op <= op; h_addr <= a; h_wdata <= d;
         wait until rising_edge(clk); h_req <= '1';
         wait until rising_edge(clk); h_req <= '0';
         wait until rising_edge(clk);
         assert h_ack = '1' report "FAIL host ack missing" severity error;
         wait until rising_edge(clk);
      end;
      procedure check(got, want : std_logic_vector(7 downto 0); what : string) is
      begin
         if got /= want then
            report "FAIL " & what & " got " & to_hstring(got) & " want " & to_hstring(want) severity error;
            errs := errs + 1;
         else
            report "ok   " & what & " = " & to_hstring(got);
         end if;
      end;
   begin
      wait for 10*T; rst <= '0'; wait for 10*T;
      -- seconds register 0..3 (read: z=1): 1 00 x 0001 -> $81, $85, $89, $8D
      start_cmd; send_byte(x"81"); recv_byte(b); end_cmd; check(b, x"78", "seconds 0");
      start_cmd; send_byte(x"8D"); recv_byte(b); end_cmd; check(b, x"12", "seconds 3");
      -- classic PRAM: write $A8 to byte $10 (0 010 00 01 = $21), read back ($A1)
      start_cmd; send_byte(x"21"); send_byte(x"A8"); end_cmd;
      start_cmd; send_byte(x"A1"); recv_byte(b); end_cmd; check(b, x"A8", "pram $10");
      -- classic PRAM byte $0B: write (0 1 1011 01 = $6D) $5C, read ($ED)
      start_cmd; send_byte(x"6D"); send_byte(x"5C"); end_cmd;
      start_cmd; send_byte(x"ED"); recv_byte(b); end_cmd; check(b, x"5C", "pram $0B");
      -- extended PRAM: byte $8A = sector 4 ($8A = 4*32 + 10), address 10 -> second byte 10<<2 = $28
      -- read ($B8 $28) must be 0 first
      start_cmd; send_byte(x"B8" or x"04"); send_byte(x"28"); recv_byte(b); end_cmd; check(b, x"00", "xpram $8A initial");
      -- write ($3C $28 $42), read back
      start_cmd; send_byte(x"3C"); send_byte(x"28"); send_byte(x"42"); end_cmd;
      start_cmd; send_byte(x"BC"); send_byte(x"28"); recv_byte(b); end_cmd; check(b, x"42", "xpram $8A written");
      -- the classic byte $10 is xpram sector 0 address $10 ($40): read ($B8 $40)
      start_cmd; send_byte(x"B8"); send_byte(x"40"); recv_byte(b); end_cmd; check(b, x"A8", "xpram $10 = classic $10");
      -- write protect on ($35, $80): a write must be ignored
      start_cmd; send_byte(x"35"); send_byte(x"80"); end_cmd;
      start_cmd; send_byte(x"3C"); send_byte(x"28"); send_byte(x"99"); end_cmd;
      start_cmd; send_byte(x"BC"); send_byte(x"28"); recv_byte(b); end_cmd; check(b, x"42", "xpram $8A protected");
      -- and off again
      start_cmd; send_byte(x"35"); send_byte(x"00"); end_cmd;
      start_cmd; send_byte(x"3C"); send_byte(x"28"); send_byte(x"99"); end_cmd;
      start_cmd; send_byte(x"BC"); send_byte(x"28"); recv_byte(b); end_cmd; check(b, x"99", "xpram $8A unprotected");
      -- seconds tick
      tick <= '1'; wait for T; tick <= '0'; wait for T;
      start_cmd; send_byte(x"81"); recv_byte(b); end_cmd; check(b, x"79", "seconds 0 after tick");
      -- seconds write: register 1 (0 00 x 0101 = $05) := $AB
      start_cmd; send_byte(x"05"); send_byte(x"AB"); end_cmd;
      start_cmd; send_byte(x"85"); recv_byte(b); end_cmd; check(b, x"AB", "seconds 1 written");
      -- the host port (M4): the Macintosh's writes left the PRAM dirty
      check("0000000" & dirty, x"01", "dirty after the Macintosh wrote");
      host_op("11", x"00", x"00");                     -- clear
      check("0000000" & dirty, x"00", "dirty cleared");
      host_op("00", x"8A", x"00");                     -- read $8A: the $99 from above
      check(h_rdata, x"99", "host read $8A");
      host_op("00", x"10", x"00");
      check(h_rdata, x"A8", "host read $10");
      check("0000000" & dirty, x"00", "host reads keep it clean");
      host_op("01", x"8A", x"77");                     -- host write: not dirty (it is the file)
      check("0000000" & dirty, x"00", "host writes keep it clean");
      start_cmd; send_byte(x"BC"); send_byte(x"28"); recv_byte(b); end_cmd; check(b, x"77", "Macintosh reads the host's $8A");
      start_cmd; send_byte(x"3C"); send_byte(x"28"); send_byte(x"55"); end_cmd;   -- a Macintosh write
      check("0000000" & dirty, x"01", "dirty after an extended write");
      host_op("11", x"00", x"00");
      start_cmd; send_byte(x"21"); send_byte(x"A9"); end_cmd;                      -- a classic write
      check("0000000" & dirty, x"01", "dirty after a classic write");
      host_op("11", x"00", x"00");
      start_cmd; send_byte(x"05"); send_byte(x"00"); end_cmd;                      -- the seconds: not PRAM
      check("0000000" & dirty, x"00", "the seconds do not dirty");
      h_secs <= x"E703C315";
      host_op("10", x"00", x"00");
      check(secs(7 downto 0), x"15", "secs_o low after the host set them");
      start_cmd; send_byte(x"8D"); recv_byte(b); end_cmd; check(b, x"E7", "seconds 3 set by the host");
      if errs = 0 then report "PASS mac_rtc"; else report "FAILED mac_rtc" severity failure; end if;
      done <= true; wait;
   end process;
end;
