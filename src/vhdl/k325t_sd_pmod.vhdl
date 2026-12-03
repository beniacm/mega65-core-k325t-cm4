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
-- Purely combinational on purpose: SdCardCtrl samples MISO at the end of the SCLK high phase,
-- a full SCLK period after the card's launching edge; a register here would halve that.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

entity k325t_sd_pmod is
  port (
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
    card_present : out std_logic
  );
end entity;

architecture rtl of k325t_sd_pmod is
begin
  pad_cs   <= '1' when hide = '1' else cs2_bo;
  pad_sclk <= '1' when hide = '1' else sclk2_o;
  pad_mosi <= '1' when hide = '1' else mosi2_o;
  miso2_i  <= '1' when hide = '1' else pad_miso;
  card_present <= not pad_cd_n;
end architecture;
