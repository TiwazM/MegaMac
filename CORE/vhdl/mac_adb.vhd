----------------------------------------------------------------------------------
-- MegaMac: the ADB transceiver on VIA1 (increment M3, 2026-10-22)
--
-- On the Quadra 800 (and every "MAC_ADB_II" machine) the Apple Desktop Bus is
-- run by a transceiver microcontroller that talks to the CPU through VIA1: the
-- host sets a bus state on port B bits 5..4 (NEW = 0: a command byte, EVEN = 1 /
-- ODD = 2: data bytes, IDLE = 3), moves bytes through the VIA's shift register
-- (ACR bit 4 = shift out, else shift in; the transceiver clocks the shifts) and
-- reads the transceiver's attention line on port B bit 3 (vADBInt, low = bus
-- timeout, service request or end of a reply). The ROM's ADB manager is
-- interrupt driven: it writes the shift register, changes the state, and the
-- shift-register interrupt carries the transaction on. Without a transceiver
-- nothing completes a shift and the boot spins on the ADB busy flag (fourth and
-- fifth M2 runs).
--
-- This is QEMU's model (hw/misc/mac_via.c: via1_adb_update, adb_via_send,
-- adb_via_receive, adb_via_poll; GPL-2.0-or-later, Laurent Vivier / Mark
-- Cave-Ayland), which boots this ROM: a transfer completes at once. Every state
-- change (and a shift-register write while the state stays NEW with the previous
-- byte 0, QEMU's NetBSD case) is one transfer: shift out = the byte in the VIA's
-- register is taken (a command in NEW, data in EVEN/ODD), shift in = the next
-- reply byte is put into the register; the VIA's shift-register flag is set
-- where QEMU raises adb_data_ready. The VIA got three ports for this (sr_o,
-- sr_load, sr_done); its own CB1/CB2 shifting is left alone. A first version
-- clocked the real shift register bit by bit on CB1/CB2 and lost state changes
-- the ROM makes 2 us apart (QEMU is instantaneous and the ROM was written for
-- a transceiver that keeps up), so the direct model it is.
--
-- Bus side, for now: no devices. Every command gets a bus timeout (the reply
-- bytes $FF $FF, vADBInt low on the first, the end marked with $FF and vADBInt
-- low), a Talk arms the autopoll, which answers in IDLE every 20 ms with the
-- Talk command byte and the timeout pair, as QEMU does with an empty bus.
-- Keyboard and mouse come next (M3).
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mac_adb is
   generic (
      G_POLL_PERIOD : natural := 567_500       -- autopoll: 20 ms at 28.375 MHz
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

      int_n_o        : out std_logic                       -- vADBInt (PB3)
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

   -- the transaction (QEMU's adb_data_out / adb_data_in)
   signal cmd        : std_logic_vector(7 downto 0) := (others => '0');
   signal out_idx    : natural range 0 to 3 := 0;
   signal in_idx     : natural range 0 to 7 := 0;
   constant C_IN_SIZE : natural := 2;                      -- the timeout pair
   signal timeout    : std_logic := '1';                   -- the bus answered with a timeout
   signal autopoll   : std_logic := '0';                   -- a Talk was seen
   signal poll_block : std_logic := '0';
   signal poll_cmd   : std_logic_vector(7 downto 0) := (others => '0');
   signal poll_cnt   : natural range 0 to G_POLL_PERIOD - 1 := 0;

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

   int_n_o   <= int_r;
   sr_load_o <= load_r;
   sr_data_o <= data_r;
   sr_done_o <= done_r;

   p_adb : process (clk_i)
      variable v_state  : std_logic_vector(1 downto 0);
      variable v_go     : std_logic;
      variable v_byte   : std_logic_vector(7 downto 0);
      variable v_nidx   : natural range 0 to 3;
   begin
      if rising_edge(clk_i) then
         load_r  <= '0';
         done_r  <= '0';
         state_q <= state_i;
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
                        cmd    <= v_byte;
                        v_nidx := 1;
                     else
                        v_nidx := out_idx;
                        if v_nidx < 3 then
                           v_nidx := v_nidx + 1;
                        end if;
                     end if;
                     out_idx <= v_nidx;
                     done_r  <= '1';                       -- adb_data_ready
                     -- the command complete: the request; nothing on the bus -> timeout
                     if (v_state = C_NEW and send_len(v_byte) = 1) or
                        (v_state /= C_NEW and v_nidx = send_len(cmd)) then
                        timeout <= '1';
                        in_idx  <= 0;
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
                     if in_idx = 0 then
                        int_r  <= not timeout;             -- low = bus timeout
                        in_idx <= 1;
                     elsif in_idx = 1 then
                        int_r  <= '1';                     -- nothing else pending: no SRQ
                        in_idx <= 2;
                     elsif in_idx = C_IN_SIZE then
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
            -- adb_via_poll with nothing on the bus: the Talk command byte,
            -- then the timeout pair
            ------------------------------------------------------------------
            poll_block <= '1';
            load_r  <= '1';
            data_r  <= poll_cmd;
            done_r  <= '1';
            int_r   <= '0';
            in_idx  <= 0;
            timeout <= '1';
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
         end if;
      end if;
   end process p_adb;

end architecture synthesis;
