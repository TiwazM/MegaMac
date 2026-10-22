library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_rtc is end;
architecture sim of tb_rtc is
   signal clk : std_logic := '0';
   signal rst : std_logic := '1';
   signal tick : std_logic := '0';
   signal enb_n, sclk, din, host, dout : std_logic := '1';
   signal done : boolean := false;
   constant T : time := 35 ns;
begin
   clk <= not clk after T/2 when not done;
   uut : entity work.mac_rtc
      generic map (G_SECONDS_1904 => x"12345678")
      port map (clk_i => clk, rst_i => rst, sec_tick_i => tick, enb_n_i => enb_n, sclk_i => sclk,
                data_i => din, data_host_i => host, data_o => dout);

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
      if errs = 0 then report "PASS mac_rtc"; else report "FAILED mac_rtc" severity failure; end if;
      done <= true; wait;
   end process;
end;
