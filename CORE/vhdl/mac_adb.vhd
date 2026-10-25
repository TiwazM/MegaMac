----------------------------------------------------------------------------------
-- MegaMac: the ADB transceiver on VIA1, with the keyboard and the mouse
-- (increment M3, 2026-10-22)
--
-- On the Quadra 800 (and every "MAC_ADB_II" machine) the Apple Desktop Bus is
-- run by a transceiver microcontroller that talks to the CPU through VIA1: the
-- host sets a bus state on port B bits 5..4 (NEW = 0: a command byte, EVEN = 1 /
-- ODD = 2: data bytes, IDLE = 3), moves bytes through the VIA's shift register
-- (ACR bit 4 = shift out, else shift in; the transceiver clocks the shifts) and
-- reads the transceiver's attention line on port B bit 3 (vADBInt, low = bus
-- timeout, service request or end of a reply). The ROM's ADB manager is
-- interrupt driven: it writes the shift register, changes the state, and the
-- shift-register interrupt carries the transaction on.
--
-- The host side is QEMU's model (hw/misc/mac_via.c: via1_adb_update,
-- adb_via_send, adb_via_receive, adb_via_poll; GPL-2.0-or-later, Laurent Vivier /
-- Mark Cave-Ayland), which boots this ROM: a transfer completes at once. Every
-- state change (and a shift-register write while the state stays NEW with the
-- previous byte 0, QEMU's NetBSD case) is one transfer: shift out = the byte in
-- the VIA's register is taken (a command in NEW, data in EVEN/ODD), shift in =
-- the next reply byte is put into the register; the VIA's shift-register flag is
-- set where QEMU raises adb_data_ready. The VIA got three ports for this (sr_o,
-- sr_load, sr_done). A first version clocked the real shift register bit by bit
-- on CB1/CB2 and lost state changes the ROM makes 2 us apart.
--
-- The bus side (QEMU's adb-kbd / adb-mouse, MacPlus_MiSTer's adb.sv): a keyboard
-- at address 2 (handler 2, the Apple Extended Keyboard; Talk 0 = one key
-- transition + $FF from mac_keyboard.vhd's FIFO, Talk 2 = $FF $FF, Talk 3 =
-- $6x handler, Listen 3 = address and handler changes as the ADB Manager moves
-- devices) and a mouse at address 3 (handler 1; Talk 0 = button + dy, 1 + dx,
-- seven bits each, from mac_mouse.vhd, only when something moved or the button
-- changed). A command for anybody else gets a bus timeout ($FF $FF, vADBInt low
-- on the first byte, the end marked with $FF and vADBInt low). A Talk arms the
-- autopoll, which polls that device in IDLE every 11 ms: data with the Talk
-- command byte in the shift register, or the timeout pair, as QEMU does. A
-- device with data that is not the polled one raises a service request
-- (vADBInt low on the second reply byte).
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mac_adb is
   generic (
      G_POLL_PERIOD : natural := 312_125       -- autopoll: 11 ms at 28.375 MHz
   );
   port (
      clk_i          : in  std_logic;
      rst_i          : in  std_logic;

      -- VIA1 port B as driven by the host, its shift register writes and direction
      state_i        : in  std_logic_vector(1 downto 0);   -- PB5..4
      sr_wr_i        : in  std_logic;                      -- the host wrote the shift register
      sr_wdata_i     : in  std_logic_vector(7 downto 0);   -- what it wrote
      via_shift_out_i: in  std_logic;                      -- ACR bit 4 (the VIA's cb2_t): shift out

      -- the VIA's shift register
      sr_i           : in  std_logic_vector(7 downto 0);
      sr_load_o      : out std_logic;
      sr_data_o      : out std_logic_vector(7 downto 0);
      sr_done_o      : out std_logic;                      -- sets the VIA's shift-register flag

      int_n_o        : out std_logic;                      -- vADBInt (PB3)

      -- the keyboard's events (mac_keyboard.vhd)
      kbd_valid_i    : in  std_logic := '0';
      kbd_up_i       : in  std_logic := '0';
      kbd_code_i     : in  std_logic_vector(6 downto 0) := (others => '0');
      kbd2_valid_i   : in  std_logic := '0';               -- a second transition (2026-10-25)
      kbd2_up_i      : in  std_logic := '0';
      kbd2_code_i    : in  std_logic_vector(6 downto 0) := (others => '0');
      kbd_pop_o      : out std_logic;
      kbd_pop2_o     : out std_logic;                      -- both were taken
      kbd_mods_i     : in  std_logic_vector(5 downto 0) := (others => '0');   -- Command, Option, Shift, Control, Caps Lock, Delete held
      -- the mouse (mac_mouse.vhd)
      mouse_dx_i     : in  signed(7 downto 0) := (others => '0');
      mouse_dy_i     : in  signed(7 downto 0) := (others => '0');
      mouse_btn_i    : in  std_logic := '0';
      mouse_take_o   : out std_logic
   );
end entity mac_adb;

architecture synthesis of mac_adb is

   constant C_NEW  : std_logic_vector(1 downto 0) := "00";
   constant C_EVEN : std_logic_vector(1 downto 0) := "01";
   constant C_ODD  : std_logic_vector(1 downto 0) := "10";
   constant C_IDLE : std_logic_vector(1 downto 0) := "11";

   signal state_q    : std_logic_vector(1 downto 0) := C_IDLE;
   signal sr_last    : std_logic_vector(7 downto 0) := (others => '0');   -- the previous SR write (NetBSD case)
   signal int_r      : std_logic := '1';
   signal load_r     : std_logic := '0';
   signal done_r     : std_logic := '0';
   signal data_r     : std_logic_vector(7 downto 0) := (others => '0');
   signal kbd_pop_r  : std_logic := '0';
   signal kbd_pop2_r : std_logic := '0';
   -- the reply bytes that carry a key event still in the queue (2026-10-25): the event is
   -- taken out of the queue only when the Mac READS its byte - a request that starts
   -- before the previous reply was read (the Mac's own Talk crossing an autopoll)
   -- used to wipe the taken event: the Command key of a shortcut, mostly
   signal take0, take1 : std_logic := '0';
   signal take_r     : std_logic := '0';

   -- the transaction (QEMU's adb_data_out / adb_data_in)
   signal cmd        : std_logic_vector(7 downto 0) := (others => '0');
   signal out1, out2 : std_logic_vector(7 downto 0) := (others => '0');   -- a Listen's data
   signal out_idx    : natural range 0 to 3 := 0;
   signal in0, in1   : std_logic_vector(7 downto 0) := (others => '1');   -- the reply
   signal in_size    : natural range 0 to 2 := 2;
   signal in_idx     : natural range 0 to 7 := 0;
   signal timeout    : std_logic := '1';                   -- the bus answered with a timeout
   signal autopoll   : std_logic := '0';                   -- a Talk was seen
   signal poll_block : std_logic := '0';
   signal poll_cmd   : std_logic_vector(7 downto 0) := (others => '0');
   signal poll_cnt   : natural range 0 to G_POLL_PERIOD - 1 := 0;

   -- the devices
   signal kbd_addr   : std_logic_vector(3 downto 0) := x"2";
   signal kbd_hand   : std_logic_vector(7 downto 0) := x"02";
   signal mou_addr   : std_logic_vector(3 downto 0) := x"3";
   signal mou_hand   : std_logic_vector(7 downto 0) := x"01";
   signal mou_btn_q  : std_logic := '0';                   -- the button as last reported
   signal kbd_pend, mou_pend : std_logic;

   -- how many bytes a command carries (QEMU adb_via_send_len)
   function send_len(c : std_logic_vector(7 downto 0)) return natural is
   begin
      if c(3 downto 2) = "10" and c(1) = '1' then     -- Listen register 2 or 3
         return 3;
      else
         return 1;
      end if;
   end function;

begin

   int_n_o      <= int_r;
   sr_load_o    <= load_r;
   sr_data_o    <= data_r;
   sr_done_o    <= done_r;
   kbd_pop_o    <= kbd_pop_r;
   kbd_pop2_o   <= kbd_pop2_r;
   mouse_take_o <= take_r;

   kbd_pend <= kbd_valid_i;
   mou_pend <= '1' when mouse_dx_i /= 0 or mouse_dy_i /= 0 or mouse_btn_i /= mou_btn_q else '0';

   p_adb : process (clk_i)
      variable v_state  : std_logic_vector(1 downto 0);
      variable v_go     : std_logic;
      variable v_byte   : std_logic_vector(7 downto 0);
      variable v_nidx   : natural range 0 to 3;
      variable v_cmd    : std_logic_vector(7 downto 0);
      variable v_b1, v_b2 : std_logic_vector(7 downto 0);
      variable v_req    : std_logic;
      variable v_srq    : std_logic;
      variable v_talk0  : std_logic;                       -- the request is the autopoll's Talk 0
   begin
      if rising_edge(clk_i) then
         load_r    <= '0';
         done_r    <= '0';
         kbd_pop_r  <= '0';
         kbd_pop2_r <= '0';
         take_r    <= '0';
         state_q   <= state_i;
         if sr_wr_i = '1' then
            sr_last <= sr_wdata_i;
         end if;

         if poll_cnt = G_POLL_PERIOD - 1 then
            poll_cnt <= 0;
         else
            poll_cnt <= poll_cnt + 1;
         end if;

         v_state := state_i;
         v_go    := '0';
         v_req   := '0';
         v_talk0 := '0';
         v_cmd   := cmd;
         v_b1    := out1;
         v_b2    := out2;
         if state_i /= state_q then
            v_go := '1';                                   -- QEMU via1_adb_update
         elsif sr_wr_i = '1' and state_i = C_NEW and via_shift_out_i = '1' and sr_last = x"00" then
            v_go := '1';                                   -- NetBSD: bus reset, then the command, state kept
         end if;

         if v_go = '1' then
            if via_shift_out_i = '1' then
               ------------------------------------------------------------
               -- adb_via_send: the byte in the VIA's register
               ------------------------------------------------------------
               v_byte := sr_i;
               if sr_wr_i = '1' then
                  v_byte := sr_wdata_i;                    -- the NetBSD case: the byte being written
               end if;
               case v_state is
                  when C_IDLE =>
                     int_r      <= '1';
                     poll_block <= '0';
                  when others =>
                     int_r <= '1';
                     if v_state = C_NEW then
                        poll_block <= '1';
                        v_cmd  := v_byte;
                        cmd    <= v_byte;
                        v_nidx := 1;
                     else
                        v_nidx := out_idx;
                        if v_nidx = 1 then v_b1 := v_byte; out1 <= v_byte; end if;
                        if v_nidx = 2 then v_b2 := v_byte; out2 <= v_byte; end if;
                        if v_nidx < 3 then
                           v_nidx := v_nidx + 1;
                        end if;
                     end if;
                     out_idx <= v_nidx;
                     done_r  <= '1';                       -- adb_data_ready
                     -- the command complete: the request to the bus
                     if (v_state = C_NEW and send_len(v_byte) = 1) or
                        (v_state /= C_NEW and v_nidx = send_len(v_cmd)) then
                        v_req := '1';
                        if v_state = C_NEW and v_byte(3 downto 2) = "11" then   -- a Talk arms the autopoll
                           poll_cmd <= v_byte;
                           autopoll <= '1';
                        end if;
                     end if;
               end case;
            else
               ------------------------------------------------------------
               -- adb_via_receive: the next reply byte into the register
               ------------------------------------------------------------
               case v_state is
                  when C_NEW =>
                     int_r <= '1';
                  when C_IDLE =>
                     int_r      <= '1';
                     poll_block <= '0';
                  when others =>
                     load_r <= '1';
                     done_r <= '1';                        -- adb_data_ready
                     data_r <= x"FF";
                     -- a service request: a device with data that the autopoll does not ask
                     v_srq := '0';
                     if kbd_pend = '1' and poll_cmd(7 downto 4) /= kbd_addr then v_srq := '1'; end if;
                     if mou_pend = '1' and poll_cmd(7 downto 4) /= mou_addr then v_srq := '1'; end if;
                     if in_idx = 0 then
                        data_r <= in0;
                        int_r  <= not timeout;             -- low = bus timeout
                        in_idx <= 1;
                        if take0 = '1' then kbd_pop_r <= '1'; take0 <= '0'; end if;   -- read: out of the queue
                     elsif in_idx = 1 then
                        data_r <= in1;
                        int_r  <= not v_srq;               -- low = service request
                        in_idx <= 2;
                        if take1 = '1' then kbd_pop_r <= '1'; take1 <= '0'; end if;
                     elsif in_idx = in_size then
                        if timeout = '1' then data_r <= x"FF"; else data_r <= x"00"; end if;
                        int_r  <= '0';                     -- end of the reply
                        in_idx <= in_idx + 1;
                     else
                        int_r      <= '0';
                        poll_block <= '0';
                     end if;
               end case;
            end if;

         elsif state_i = C_IDLE and autopoll = '1' and poll_block = '0' and poll_cnt = 0 then
            ------------------------------------------------------------------
            -- adb_via_poll: Talk 0 of the device the last Talk addressed; its
            -- data with the command byte in the register, else the timeout pair
            ------------------------------------------------------------------
            poll_block <= '1';
            load_r  <= '1';
            data_r  <= poll_cmd;
            done_r  <= '1';
            int_r   <= '0';
            v_cmd   := poll_cmd(7 downto 4) & "1100";      -- Talk 0 there
            v_req   := '1';
            v_talk0 := '1';
         end if;

         ------------------------------------------------------------------
         -- the bus: the request to the device at the address
         ------------------------------------------------------------------
         if v_req = '1' then
            timeout <= '1';
            in0     <= x"FF";
            in1     <= x"FF";
            take0   <= '0';
            take1   <= '0';
            in_size <= 2;
            in_idx  <= 0;
            if v_cmd = x"00" then
               -- bus reset: the devices to their defaults
               kbd_addr <= x"2"; kbd_hand <= x"02";
               mou_addr <= x"3"; mou_hand <= x"01";
            elsif v_cmd(7 downto 4) = kbd_addr then
               case v_cmd(3 downto 0) is
                  when "1100" =>                                   -- Talk 0: up to two key transitions
                     if kbd_valid_i = '1' then                        -- offered, not yet taken
                        in0   <= kbd_up_i & kbd_code_i;
                        take0 <= '1';
                        if kbd2_valid_i = '1' then
                           in1   <= kbd2_up_i & kbd2_code_i;
                           take1 <= '1';
                        else
                           in1 <= x"FF";
                        end if;
                        timeout <= '0';
                     end if;
                  when "1110" =>                                   -- Talk 2: the modifiers (0 = down) and the LEDs (1 = off)
                     in0 <= '1' & not kbd_mods_i(5) & not kbd_mods_i(4) & '1' &
                            not kbd_mods_i(3) & not kbd_mods_i(2) & not kbd_mods_i(1) & not kbd_mods_i(0);
                     in1 <= "111111" & not kbd_mods_i(4) & '1';   -- Num Lock, Scroll Lock up; Caps Lock LED with the key
                     timeout <= '0';
                  when "1111" =>                                   -- Talk 3: the address and the handler
                     in0 <= "0110" & kbd_addr; in1 <= kbd_hand; timeout <= '0';
                  when "1011" =>                                   -- Listen 3: a new address and/or handler
                     timeout <= '0'; in_size <= 0;
                     if v_b2 = x"FE" or v_b2 = x"FD" or v_b2 = x"00" or v_b2 = x"FF" then
                        if v_b2 /= x"FF" then kbd_addr <= v_b1(3 downto 0); end if;
                     else
                        kbd_addr <= v_b1(3 downto 0);
                        if v_b2 = x"01" or v_b2 = x"02" or v_b2 = x"03" then kbd_hand <= v_b2; end if;
                     end if;
                  when "1010" =>                                   -- Listen 2: the LEDs
                     timeout <= '0'; in_size <= 0;
                  when others => null;
               end case;
            elsif v_cmd(7 downto 4) = mou_addr then
               case v_cmd(3 downto 0) is
                  when "1100" =>                                   -- Talk 0: the movement
                     if mou_pend = '1' then
                        in0 <= (not mouse_btn_i) & std_logic_vector(mouse_dy_i(6 downto 0));
                        in1 <= '1' & std_logic_vector(mouse_dx_i(6 downto 0));
                        timeout <= '0';
                        take_r <= '1';
                        mou_btn_q <= mouse_btn_i;
                     end if;
                  when "1111" =>
                     in0 <= "0110" & mou_addr; in1 <= mou_hand; timeout <= '0';
                  when "1011" =>
                     timeout <= '0'; in_size <= 0;
                     if v_b2 = x"FE" or v_b2 = x"FD" or v_b2 = x"00" or v_b2 = x"FF" then
                        if v_b2 /= x"FF" then mou_addr <= v_b1(3 downto 0); end if;
                     else
                        mou_addr <= v_b1(3 downto 0);
                        if v_b2 = x"01" or v_b2 = x"02" then mou_hand <= v_b2; end if;
                     end if;
                  when "1010" =>
                     timeout <= '0'; in_size <= 0;
                  when others => null;
               end case;
            end if;
            -- the autopoll with nothing to say: the timeout pair (set above)
         end if;

         if rst_i = '1' then
            int_r      <= '1';
            load_r     <= '0';
            done_r     <= '0';
            state_q    <= C_IDLE;
            autopoll   <= '0';
            poll_block <= '0';
            in_idx     <= 0;
            out_idx    <= 0;
            timeout    <= '1';
            in_size    <= 2;
            kbd_addr <= x"2"; kbd_hand <= x"02";
            mou_addr <= x"3"; mou_hand <= x"01";
            mou_btn_q  <= '0';
         end if;
      end if;
   end process p_adb;

end architecture synthesis;
