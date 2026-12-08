----------------------------------------------------------------------------------
-- MegaMac bench stand-in for M2M's axi_fifo (xpm_fifo_axis, which nvc has not):
-- a two-clock AXI-stream FIFO, the pointers crossing through two register stages
-- each way like the XPM's CDC_SYNC_STAGES 2, so the latency through avm_fifo in
-- tb_vchain is about the real one's (2026-12-08).
----------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity axi_fifo is
   generic (
      G_DEPTH     : natural;
      G_FILL_SIZE : natural;
      G_DATA_SIZE : natural;
      G_USER_SIZE : natural
   );
   port (
      s_aclk_i        : in  std_logic;
      s_aresetn_i     : in  std_logic;
      s_axis_tready_o : out std_logic;
      s_axis_tvalid_i : in  std_logic;
      s_axis_tdata_i  : in  std_logic_vector(G_DATA_SIZE-1 downto 0);
      s_axis_tkeep_i  : in  std_logic_vector(G_DATA_SIZE/8-1 downto 0);
      s_axis_tlast_i  : in  std_logic;
      s_axis_tuser_i  : in  std_logic_vector(G_USER_SIZE-1 downto 0);
      s_fill_o        : out std_logic_vector(G_FILL_SIZE-1 downto 0);
      m_aclk_i        : in  std_logic;
      m_axis_tready_i : in  std_logic;
      m_axis_tvalid_o : out std_logic;
      m_axis_tdata_o  : out std_logic_vector(G_DATA_SIZE-1 downto 0);
      m_axis_tkeep_o  : out std_logic_vector(G_DATA_SIZE/8-1 downto 0);
      m_axis_tlast_o  : out std_logic;
      m_axis_tuser_o  : out std_logic_vector(G_USER_SIZE-1 downto 0);
      m_fill_o        : out std_logic_vector(G_FILL_SIZE-1 downto 0)
   );
end entity axi_fifo;

architecture sim of axi_fifo is
   constant C_W : natural := G_DATA_SIZE + G_USER_SIZE + 1;
   type t_mem is array (0 to G_DEPTH - 1) of std_logic_vector(C_W - 1 downto 0);
   signal mem    : t_mem;
   signal wp, rp : natural := 0;              -- counts modulo 2 * depth
   signal wp_m1, wp_m2 : natural := 0;        -- the write pointer seen on the m side (two stages)
   signal rp_s1, rp_s2 : natural := 0;        -- the read pointer seen on the s side
   signal m_valid : std_logic := '0';
   signal m_q     : std_logic_vector(C_W - 1 downto 0) := (others => '0');
   signal s_full  : std_logic;
begin
   s_full <= '1' when (wp mod G_DEPTH) = (rp_s2 mod G_DEPTH) and wp /= rp_s2 else '0';
   s_axis_tready_o <= not s_full;
   s_fill_o <= std_logic_vector(to_unsigned((wp - rp_s2 + 2 * G_DEPTH) mod (2 * G_DEPTH), G_FILL_SIZE)) when G_FILL_SIZE >= 6 else (others => '0');
   m_fill_o <= (others => '0');

   p_s : process (s_aclk_i)
   begin
      if rising_edge(s_aclk_i) then
         rp_s1 <= rp; rp_s2 <= rp_s1;
         if s_axis_tvalid_i = '1' and s_full = '0' then
            mem(wp mod G_DEPTH) <= s_axis_tlast_i & s_axis_tuser_i & s_axis_tdata_i;
            wp <= (wp + 1) mod (2 * G_DEPTH);
         end if;
         if s_aresetn_i = '0' then wp <= 0; end if;
      end if;
   end process;

   p_m : process (m_aclk_i)
   begin
      if rising_edge(m_aclk_i) then
         wp_m1 <= wp; wp_m2 <= wp_m1;
         if m_valid = '0' or m_axis_tready_i = '1' then
            if wp_m2 /= rp then
               m_q     <= mem(rp mod G_DEPTH);
               m_valid <= '1';
               rp      <= (rp + 1) mod (2 * G_DEPTH);
            else
               m_valid <= '0';
            end if;
         end if;
      end if;
   end process;
   m_axis_tvalid_o <= m_valid;
   m_axis_tdata_o  <= m_q(G_DATA_SIZE - 1 downto 0);
   m_axis_tuser_o  <= m_q(G_DATA_SIZE + G_USER_SIZE - 1 downto G_DATA_SIZE);
   m_axis_tlast_o  <= m_q(C_W - 1);
   m_axis_tkeep_o  <= (others => '1');
end architecture sim;
