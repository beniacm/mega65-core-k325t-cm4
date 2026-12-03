--------------------------------------------------------------------------------
-- k325t_sd_pmod.vhdl -- the J12 SD Pmod as the MEGA65's SECOND SD bus (QMTech K325T CM4)
--
-- The MEGA65 has one SD controller (sdcardio / SdCardCtrl) and two SD buses; iomapper
-- switches it with $D680 <- $C0 (bus 0) / $C1 (bus 1) and holds SCLK and MOSI of the bus
-- not selected at '1' (no clock edges: a command for one card never reaches the other).
-- HYPPO tries bus 1 first and falls back to bus 0 when no card answers there.
--
-- On this board: bus 0 = sd_emu (the Linux card image, served over rk_bridge), bus 1 = a real
-- microSD card in the J12 Pmod (Digilent order).  This entity sits between bus 1 and the pads:
--   hide = '1' (bridge ctrl bit 6, `m65ctl sd image`): the card is cut off: CS high, SCLK and
--               MOSI idle, MISO reads '1' -> HYPPO, FDISK and programs see no card on bus 1
--               and the machine uses the Linux image.
--   card_present: the Pmod's card-detect switch (pin 9, low = card), for status only.
-- The pad path is combinational on purpose: SdCardCtrl samples MISO at the end of the SCLK
-- high phase, a full SCLK period after the card's launching edge; a register here would
-- halve that.
--
-- diag (bridge STATUS 25..36, a small logic analyser of bus 1, all in clk = cpuclock, the
-- domain SdCardCtrl generates SCLK in):
--   edges   (16): SCLK rising edges while CS is low
--   lows    (16): of those, the edges where MISO was 0 (sampled as SdCardCtrl does: at the end
--                 of the SCLK high phase)
--   miso_at (32): the last 32 MISO bits, frozen at the most recent edge with MISO = 0
--   mosi_at (32): the last 32 MOSI bits at that moment
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity k325t_sd_pmod is
  port (
    clk          : in  std_logic := '0';
    hide         : in  std_logic;
    -- bus 1 of the MEGA65 SD controller
    cs2_bo       : in  std_logic;
    sclk2_o      : in  std_logic;
    mosi2_o      : in  std_logic;
    miso2_i      : out std_logic;
    -- J12 pads
    pad_cs       : out std_logic;
    pad_sclk     : out std_logic;
    pad_mosi     : out std_logic;
    pad_miso     : in  std_logic;
    pad_cd_n     : in  std_logic;
    card_present : out std_logic;
    diag         : out std_logic_vector(95 downto 0)
  );
end entity;

architecture rtl of k325t_sd_pmod is
  signal sclk_d  : std_logic := '1';
  signal mosi_d  : std_logic := '1';
  signal edges, lows : unsigned(15 downto 0) := (others => '0');
  signal miso_sr, mosi_sr, miso_at, mosi_at : std_logic_vector(31 downto 0) := (others => '1');
  signal miso_c  : std_logic;
begin
  pad_cs   <= '1' when hide = '1' else cs2_bo;
  pad_sclk <= '1' when hide = '1' else sclk2_o;
  pad_mosi <= '1' when hide = '1' else mosi2_o;
  miso_c   <= '1' when hide = '1' else pad_miso;
  miso2_i  <= miso_c;
  card_present <= not pad_cd_n;

  -- logic analyser: MOSI is taken at the rising edge (the card's sampling edge), MISO at the
  -- falling edge (the cpuclock edge on which SdCardCtrl samples it and drops SCLK)
  process (clk)
  begin
    if rising_edge(clk) then
      sclk_d <= sclk2_o;
      if hide = '0' and cs2_bo = '0' then
        if sclk_d = '0' and sclk2_o = '1' then
          mosi_d <= mosi2_o;
        end if;
        if sclk_d = '1' and sclk2_o = '0' then
          edges   <= edges + 1;
          miso_sr <= miso_sr(30 downto 0) & miso_c;
          mosi_sr <= mosi_sr(30 downto 0) & mosi_d;
          if miso_c = '0' then
            lows    <= lows + 1;
            miso_at <= miso_sr(30 downto 0) & miso_c;
            mosi_at <= mosi_sr(30 downto 0) & mosi_d;
          end if;
        end if;
      end if;
    end if;
  end process;
  diag <= std_logic_vector(edges) & std_logic_vector(lows) & miso_at & mosi_at;
end architecture;
