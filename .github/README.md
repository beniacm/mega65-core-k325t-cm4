# mega65-core — QMTech XC7K325T CM4 carrier port (`qmtech-k325t-cm4`)

A fork of [MEGA65/mega65-core](https://github.com/MEGA65/mega65-core) that adds the
**`qmtech-k325t-cm4`** target: the MEGA65 on a QMTech XC7K325T development board with a CM4
carrier, whose Luckfox Core3566 (Rockchip) module serves the SD card, keyboard, joysticks,
mouse, serial monitor, Ethernet and RTC over one SPI link.  Not an official MEGA65 product.

**Branch `qmtech-k325t-cm4`** (default here) = upstream `development` + this port.  Upstream's
own README is [`README.md`](../README.md); this file only describes the port.

The board harness — build and test scripts, the Rockchip daemons, the Rockchip boot image,
simulation testbenches and the full write-up — is
**[beniacm/mega65-k325t-cm4](https://github.com/beniacm/mega65-k325t-cm4)**.  The C64 core for
the same board is [beniacm/c64mega65-k325t-cm4](https://github.com/beniacm/c64mega65-k325t-cm4).

## What the port adds

| file | role |
|---|---|
| `src/vhdl/qmtech-k325t-cm4.vhdl`, `.xdc` | top level (derived from `wukong.vhdl`): clocks, HDMI on J11 (Sipeed DVI Pmod), QSPI, MIG, bridge |
| `src/vhdl/rk_bridge.vhdl` | SPI slave to the Rockchip: SD sectors (with a 16-slot read cache), keyboard matrix, joysticks/pots, monitor UART, Ethernet frames, flash pass-through, reconfiguration |
| `src/vhdl/sd_emu.vhdl` | SPI SDHC card emulator on the MEGA65's SD bus 0 (the module serves a card image) |
| `src/vhdl/k325t_sd_pmod.vhdl` | SD bus 1 = a microSD card in a Pmod on J12 (cut-off control, card detect, a small bus logic analyser) |
| `src/vhdl/ddr3_attic.vhdl`, `qmtech-k325t-cm4_mig_ddr3.prj` | attic RAM on the board's DDR3 (8 MB after reset, 64 MB via `$BFFFFFC`) |
| `src/vhdl/eth_vphy.vhdl` | virtual RMII PHY: the MEGA65 Ethernet MAC through the Rockchip |
| `src/vhdl/soft_rtc.vhdl` | battery-less RTC at `$FFD7110` (set from the Rockchip's NTP time) + the XCTL register |
| `src/vhdl/chipram_k325t.vhdl`, `colourram_k325t.vhdl` | 1 MB chip RAM, 64 KB colour RAM (K325T extensions) |
| `src/vhdl/rk_iprog.vhdl` | warm boot into another flash slot (core switching) |
| `src/verilog/controller_ds2.v`, `dualshock_controller.v` | optional DualShock2 pads on J13 (Sipeed DS2x2 Pmod) |
| `vivado/qmtech-k325t-cm4_gen.tcl`, `_impl.tcl` | Vivado project |

**K325T extensions** — off after every reset, so the machine is a real MEGA65 until a program
asks; XCTL **`$FFD71F0`** (cleared by reset): bit 0 = **1 MB chip RAM** for the CPU/DMA (the
CPU and VIC-IV already had `chipram_size` generics), bit 1 = **raster DMA list** (`$FFD71F4-7`
= list address, started every frame; the new DMA job options `$D0 lo` / `$D1 hi` wait until
that raster line and give the CPU back meanwhile), bit 2 = **64 KB colour RAM**.  Details in
the harness README, section "K325T extensions".

**Changes to shared upstream files** are small and gated (target `qmtechk325t` or generics whose
defaults keep every other board unchanged): `gs4510.vhdl` (chip RAM size gate, raster DMA list,
`raster_line` input), `viciv.vhdl` (optional 64 KB colour RAM), `machine.vhdl` / `iomapper.vhdl`
(generics, XCTL wiring), `Makefile` (target + generated `shadowram-k325t-lo.vhdl`).  Two general
fixes: `cia6526.vhdl` powers up the timer latches/counters as `$FFFF` like a MOS 6526 (the ROM's
RTC-less clock calibration hung on `$0001`), and `megaflash/mf_utility.c` reads board ids
>= `$20` as whole bytes (it split `$62` into model 2 / minor 6, i.e. "R2", 4 MB slots).

## Two SD cards: the module's card image (bus 0) and a microSD card on J12 (bus 1)

The MEGA65 has one SD controller and two SD buses, switched with `$D680` <- `$C0` / `$C1`
(the bus in use reads back in `$D680` bit 7).  Here **bus 0** is the card image the Rockchip
module serves (`sd_emu` + `rk_bridge`), **bus 1** is a microSD card in a Sipeed TF-card Pmod on
**J12** (Digilent order: pin 1 CS = E21, 2 MOSI = D23, 3 MISO = D25, 4 SCLK = F23, 7/8 DAT1/DAT2
held high, 9 card detect = E25).  The bus not selected gets no clock edge, so a command meant for
one card never reaches the other.  (Before 2026-12 the J12 pins were wired in parallel to the
image's bus with only MISO switched; a card there heard every command for the image, writes
included.  Do not use older bitstreams with a card in J12.)

- **Selection, automatic by presence:** HYPPO tries bus 1 first (upstream behaviour); a J12 card
  that initialises is booted and used by the DOS, the freezer and the tools; otherwise bus 0, the
  card image, is used, as before.  A bus-1 card without a usable MEGA65 system (no FAT32 disk,
  no `MEGA65.ROM`) makes this target's HYPPO fall back to bus 0 instead of retrying for ever.
- **Forcing the image:** bridge INPUT ctrl bit 6 cuts the J12 card off (CS high, SCLK/MOSI idle,
  MISO reads 1), from the module: `m65ctl sd image`, back with `m65ctl sd auto`.  Programs can
  switch with `$D680` <- `$C0` / `$C1` as on any MEGA65 (FDISK lists both buses).
- Bridge STATUS byte 24: b0 card detect, b1 card cut off; 25..36: bus-1 logic analyser (SCLK
  edges, MISO-low edges, last 32 MISO / MOSI bits).  Ctrl bit 7 = the MEGA65's DIP switch 2
  (Ethernet remote control, off unless the module sets it); ctrl bit 3 has no function now.

**State (2026-12-03):** tested on the board: the image path (boot, DOS, freezer, the tools over
the network) and the fallback to the image when the J12 card does not initialise; the bus
isolation in simulation.  **A real card has NOT yet worked on J12**: card bring-up is open (tried
with one 32 GB UHS card, which answers CMD0 / CMD8 and ~280 ACMD41 polls with "idle" and then
falls silent ~120 ms after CMD0).

## Build

```
make bin/qmtech-k325t-cm4.bit          # or the harness's scripts/build.sh (handles host quirks)
```
Vivado 2025.2 was used.  Load with JTAG for testing, or write it to the configuration flash
from the Rockchip (`m65flash.py write 0 …` in the harness).

**Radxa CM3 instead of the Luckfox Core3566** (same branch since 2026-12; the old `radxacm3`
branch is merged): the Radxa CM3 puts other RK3566 pads on the 28 CM4 lines, so it has its own
target:
```
make bin/qmtech-k325t-cm4-radxacm3.bit
```
Same design; the Makefile generates the project from the default one, replacing the CM bus
section of the pin file (between the `## >>> CM bus` / `## <<< CM bus` markers) with
`src/vhdl/qmtech-k325t-cm4-radxacm3-bus.xdc` and setting the top generic `bt656`.  The bridge
SPI moves to BCM8-11 (CS A12, MISO D14, MOSI C13, SCK D13 = the module's spi3 M0, still
`/dev/spidev3.0`), and the module's Linux picture arrives as 8-bit BT.656 (`src/verilog/bt656_video.v`,
`linux_fb` generic `BT656`; clock C12, D0..D7 = A13 B15 B9 A8 A9 B14 A14 E18) instead of 16-bit
BT1120.  Bridge VIDEO bit 2 swaps Cb/Cr (BT.656 only).  Do not load one module's bitstream with
the other module fitted: each drives its SPI MISO on a line that is a module output on the other.
Built and verified on the Radxa CM3 board 2026-11-10 (details in the harness README, section
"Radxa CM3 variant").

## Following upstream

```
git remote add upstream https://github.com/MEGA65/mega65-core.git   # fetch only
git fetch upstream && git merge upstream/development
```
Nothing here is pushed to upstream.

## Licences

As upstream: VHDL under the LGPL-3.0 unless marked otherwise (`LICENSE.txt`).  The port's own
files are under the same terms.  `src/verilog/dualshock_controller.v` (Katsumi Degawa) is
"freeware for non-commercial use" per its header, as in the other open FPGA projects that ship
it; it is only used by the optional J13 pad interface.
