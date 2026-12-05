# mega65-core for the QMTech XC7K325T CM4 board

A fork of [MEGA65/mega65-core](https://github.com/MEGA65/mega65-core) that adds two build
targets for the QMTech XC7K325T development board (xc7k325tffg676-1) on its CM4 carrier. A
Linux module in the CM4 socket serves the SD card image, USB keyboard and pads, mouse, serial
monitor, Ethernet and RTC time to the FPGA over one SPI link. This is not an official MEGA65
product. Upstream's own README is [`README.md`](../README.md); this file covers only the fork.

- Base: upstream `development` at `289f1700f` (PR #985, 2026-11-27), merged into this branch.
- Branches: `qmtech-k325t-cm4` (default) and `radxacm3` point at the same commit; both targets
  build from it.
- Companion repositories: the board harness
  [beniacm/mega65-k325t-cm4](https://github.com/beniacm/mega65-k325t-cm4) (module daemons,
  flash and JTAG tools, ROM and card scripts, extension documentation) and the X16-compatible
  core `beniacm/x16-k325t` (flash slot 1).

## Known-good set

| part | repository | commit | where it goes |
|---|---|---|---|
| MEGA65 core, target `qmtech-k325t-cm4-radxacm3` | beniacm/mega65-core-k325t-cm4 | `c58ca80ab` (tag `rig-2026-12-05` = this commit plus documentation and comments) | flash slot 0 |
| module daemons and tools | beniacm/mega65-k325t-cm4 | tag `rig-2026-12-05` | Linux module, PC |
| X16-compatible core | beniacm/x16-k325t | tag `rig-2026-12-05` | flash slot 1 |

## Hardware

| item | detail |
|---|---|
| FPGA board | QMTech XC7K325T development board with CM4 socket, xc7k325tffg676-1, 256 MB DDR3 (MT41K128M16), 16 MB QSPI flash (S25FL128L) |
| module | Radxa CM3 (target `qmtech-k325t-cm4-radxacm3`) or Luckfox Core3566 (target `qmtech-k325t-cm4`), both RK3566 |
| J11 | Sipeed DVI Pmod: HDMI/DVI out, 27 MHz pixel clock |
| J12 | SD card Pmod (Digilent pin order): microSD on the MEGA65's SD bus 1 (optional) |
| J13 | Sipeed DS2x2 Pmod: two DualShock2 pads on joystick ports 2 and 1 (optional) |

This is not the board of upstream's `qmtech-k325t` target: that pin map drives the CM4 bus of
this carrier. Do not load upstream's bitstream on it.

### Pin map

Full constraints: `src/vhdl/qmtech-k325t-cm4.xdc`; the Radxa target replaces the section between
`## >>> CM bus` and `## <<< CM bus` with `src/vhdl/qmtech-k325t-cm4-radxacm3-bus.xdc`.

| signal | pin | note |
|---|---|---|
| 50 MHz clock | F22 | |
| CPU reset / RESTORE buttons | U26 / V26 | active low |
| LEDs | R26 P26 N26 | |
| J11 TMDS D2 P/N | C16 / B16 | |
| J11 TMDS D1 P/N | B17 / A17 | P and N swapped on the Pmod: inverted in RTL |
| J11 TMDS D0 P/N | A18 / A19 | |
| J11 TMDS clock P/N | B20 / A20 | P and N swapped on the Pmod: inverted in RTL |
| J12 CS, MOSI, MISO, SCLK | E21, D23, D25, F23 | Pmod pins 1-4 |
| J12 DAT1, DAT2, card detect | E22, D24, E25 | Pmod pins 7, 8, 9 (card detect low = card) |
| J13 pad 1 CS, MOSI, MISO, CLK | A24, B26, D26, F25 | |
| J13 pad 2 CS, MOSI, MISO, CLK | A23, B25, C26, E26 | |
| QSPI D0-D3, CS | B24 A25 B22 A22, C23 | clock through STARTUPE2 |

CM bus (module side), the only FPGA output on it is the SPI MISO:

| function | Luckfox Core3566 (`qmtech-k325t-cm4`) | Radxa CM3 (`qmtech-k325t-cm4-radxacm3`) |
|---|---|---|
| bridge SPI master | spi3 M1, `/dev/spidev3.0` | spi3 M0, `/dev/spidev3.0` |
| SCK | A8 (BCM21) | D13 (BCM11) |
| MOSI | A9 (BCM20) | C13 (BCM10) |
| MISO (FPGA output) | B9 (BCM19) | D14 (BCM9) |
| CS | B15 (BCM18) | A12 (BCM8) |
| module picture | BT1120, 16 bit: clock B10, D0-D15 = A14 B14 A13 A12 B12 C9 D16 E10 A10 D18 C18 B11 C12 C13 D14 D13 | BT.656, 8 bit: clock C12, D0-D7 = A13 B15 B9 A8 A9 B14 A14 E18 |

Each target drives MISO on a line that is a module output with the other module fitted: load
only the bitstream that matches the module.

## Building

### Prerequisites

| tool | version used | note |
|---|---|---|
| Linux, gcc, make, git, python3 | Ubuntu 25.10, gcc 15.2, make 4.4.1, python 3.15 | python uses the standard library only |
| libpng and pkg-config | libpng 1.6.59 | `pkg-config` must find libpng (the build compiles `pngprepare` with it) |
| Exomizer | 3.1.2 | on `PATH` as `exomizer` (see upstream `docs/build.md`) |
| AMD Vivado | 2025.2.1 | Kintex-7 device support; a licence that covers xc7k325t (see below) |

cc65, Ophis, acme, the freezer, FDISK and OpenROM come from the git submodules; the Makefile
builds what it needs from them. The `ghdl` and `iverilog` submodules are only used for
simulation.

Vivado: the build stops at synthesis with `A valid license was not found for feature
'Synthesis' and/or device 'xc7k325t'` when no licence for the device is installed (seen with
2025.2.1). Point `VIVADODIR` at the directory that holds `settings64.sh` when more than one
Vivado is installed (`vivado_wrapper` searches under `/opt/Xilinx` otherwise).

### Commands

```
git clone --branch qmtech-k325t-cm4 https://github.com/beniacm/mega65-core-k325t-cm4.git
cd mega65-core-k325t-cm4
git submodule update --init
export VIVADODIR=/opt/Xilinx/2025.2.1/Vivado    # your installation
make bin/qmtech-k325t-cm4-radxacm3.bit          # Radxa CM3
make bin/qmtech-k325t-cm4.bit                   # Luckfox Core3566
```

Use `make` without `-j`. The Makefile updates the submodules on every run unless `DO_SMU=0` is
set.

Results, Radxa target at `c58ca80ab`, two builds on the same PC (Vivado 2025.2.1):

| figure | flash slot 0 build (2026-12-04) | clean clone (2026-12-05) |
|---|---|---|
| Vivado threads | 8 | 4 |
| LUT / FF | 70,897 / not recorded | 70,902 / 51,774 |
| block RAM (RAMB36 of 445) | 425.5 | 425.5 |
| WNS / WHS | +0.061 ns / +0.019 ns | +0.372 ns / +0.043 ns |
| `.bit` file | 7,830,618 bytes | 7,942,858 bytes |
| configuration data (the `.bit` without its header: what `m65flash.py` writes; a slot holds 8,388,608) | 7,830,480 bytes | 7,942,720 bytes |
| wall time | 20 minutes | 24 minutes |

Builds of the same commit are not byte-identical: the version string from `src/version.sh`
(branch name, date and hour, commit) is part of the design. Placement and routing then differ
(the two builds above also ran with different thread counts), and with them the slack and the
compressed bitstream size. Sizes of different builds have
varied by several hundred KB; check the configuration data size against the 8 MB slot before
writing the flash.

The Luckfox target builds from the same sources; it has not been rebuilt or board-tested at
this commit (last board test: 2026-11).

Outputs: `bin/<target>.bit`, copies `bin/<target>-<version>.bit`, `.log` and `.timing.txt`,
and the timing summary `<target>.timing.txt` in the top directory.

Make variable `K325T_CHIPRAM_PRELOAD` (chip RAM contents in the bitstream):

| value | contents | use |
|---|---|---|
| `openrom` (default) | OpenROM at `$20000-$3FFFF` | the boot utility menu runs on it |
| `0` | nothing | HYPPO then offers no utility menu |
| `1` | upstream's full image (freezer, OpenROM, onboarding, flash menu, banner) | does not fit an 8 MB flash slot (8,390,228 bytes measured) |

## Not included: the ROM

No ROM image is in this repository. The machine boots `MEGA65.ROM` from the root of the SD card
(image or card); without it HYPPO shows `K325T: MEGA65.ROM NOT FOUND, RETRYING` and waits. The
ROM is your own: the harness's `scripts/make_rom.sh` builds it from a C65 ROM 910828 image and
the MEGA65 project's stable ROM diff (920413). That script also patches the ROM's RTC check so
it reads the RTC on this board id (`$62`); without the patch the clock reads `NO-RTC-2000`.

## Getting the bitstream onto the board

- Development: load over JTAG (volatile), e.g. the harness's `scripts/jtag/run_vivado.sh
  program_bit.tcl bin/qmtech-k325t-cm4-radxacm3.bit`.
- Flash: copy the `.bit` to the module and write slot 0 with the harness's
  `rockchip/m65flash.py write 0 <file.bit>` (erases, programs and verifies). Slot 0
  (`0x000000`) is configured at power-on; slot 1 (`0x800000`) holds the second core.

## What the fork adds

| file | role |
|---|---|
| `src/vhdl/qmtech-k325t-cm4.vhdl`, `.xdc` | top level (derived from `wukong.vhdl`): clocks, HDMI on J11, QSPI, DDR3, bridge |
| `src/vhdl/qmtech-k325t-cm4-radxacm3-bus.xdc` | CM bus pins for the Radxa CM3 (Makefile builds the Radxa project from it) |
| `src/vhdl/rk_bridge.vhdl` | SPI slave to the module: SD sectors with a 16-slot read cache, keyboard matrix, joysticks and pots, monitor UART, Ethernet frames, flash pass-through, picture select; the protocol is in the file header |
| `src/vhdl/sd_emu.vhdl` | SDHC card emulator (SPI mode) on SD bus 0; sectors come from the module |
| `src/vhdl/k325t_sd_pmod.vhdl` | SD bus 1 on J12: card cut-off, card detect, a small bus logic analyser |
| `src/vhdl/ddr3_attic.vhdl`, `qmtech-k325t-cm4_mig_ddr3.prj` | attic RAM on DDR3 through the MIG: 8 MB after reset, 64 MB after `POKE $BFFFFFC,64` |
| `src/vhdl/eth_vphy.vhdl` | virtual RMII PHY: the MEGA65 Ethernet MAC through the module |
| `src/vhdl/soft_rtc.vhdl` | battery-less RTC at `$FFD7110-$FFD7116` (set by the module), the extension registers; the register map is in the file header |
| `src/vhdl/linux_fb.vhdl`, `src/verilog/bt1120_*.v`, `bt656_video.v` | the module's Linux picture on the same HDMI output (bridge command `0x70`) |
| `src/vhdl/chipram_k325t.vhdl`, `colourram_k325t.vhdl`, `src/tools/k325t_chipram_lanes.py` | 1 MB chip RAM in four byte lanes, 64 KB colour RAM |
| `src/vhdl/rrb_list_expander.vhdl`, `rrb_list_frontend.vhdl` | RRB list mode (VIC-IV) |
| `src/verilog/controller_ds2.v`, `dualshock_controller.v` | DualShock2 pads on J13 |
| `vivado/qmtech-k325t-cm4_gen.tcl`, `_impl.tcl` | Vivado project and run script |

`src/vhdl/rk_iprog.vhdl` is not part of this build (this core reconfigures through upstream's
`$D6C8-$D6CF` registers).

Changes to upstream files, gated by target `qmtechk325t` (board id `$D629` = `$62`) or by
generics whose defaults leave the other boards unchanged:

- `gs4510.vhdl`, `viciv.vhdl`, `machine.vhdl`, `iomapper.vhdl`: the extensions below.
- `sdcard.vhdl`, `sdcardio.vhdl`, `fake_sdcard.vhdl`: generic `DESELECT_CS_G` (chip select high
  between commands), on for this target only.
- `src/hyppo/main.asm`, `syspart.asm`: boots from the SD card only (no flash menu, no
  onboarding); waits and retries while no card or no `MEGA65.ROM` is there; waits for the
  module's keyboard state before the boot key checks; ALT or both SHIFTs at reset open the
  utility menu, reloading slot 0 first if a ROM has run since configuration; falls back from
  an unusable J12 card to bus 0.
- `Makefile`, `.gitignore`: the two targets, the generated chip RAM image and Radxa project.
- Not gated: `cia6526.vhdl` powers up timer latches and counters as `$FFFF` like a MOS 6526
  (the ROM's clock calibration hung with `$0001`); `megaflash/mf_utility.c` reads board ids
  `>= $20` as whole bytes (it read `$62` as model 2, minor 6); `ghdl_screen_ram_buffer.vhdl`
  (simulation model) is 2 KB.

## K325T extensions

All extensions are off after every reset, so the machine behaves as a MEGA65 until a program
switches them on. Full register map: header of `src/vhdl/soft_rtc.vhdl`; RRB list mode:
`docs/rrb_list_mode.md` in the harness repository.

| register | function |
|---|---|
| `$FFD71F0` XCTL bit 0 | 1 MB chip RAM for CPU and DMA (off: 384 KB, as on a MEGA65) |
| XCTL bit 1 | raster DMA list: list address in `$FFD71F4-$FFD71F7`, started every frame; DMA options `$D0` / `$D1` wait for a raster line |
| XCTL bit 2 | 64 KB colour RAM |
| XCTL bit 3 | unpainted raster-buffer pixels show the background colour |
| XCTL bit 4 | RRB painting at 2 pixels per cycle |
| XCTL bit 5 | RRB list mode v1 (token `$FFFC` in CHR16 rows) |
| XCTL bit 6 | RRB list mode with a global object table (32-byte entries, up to 1023 objects): table address `$FFD71F8-$FFD71FA`, object count `$FFD71FB` / `$FFD728A-$FFD728B`, `$FFD71FC` bit 0 = keep the last snapshot |
| XCTL bit 7 | fast token path (with bit 4) |
| `$FFD71F1` XCTL2 bit 0 | 4 pixels per cycle painting (with XCTL bits 4 and 7) |
| `$FFD71FD`, `$FFD728C` | extension level, read only: 4 |
| `$FFD71FE` bit 0 | read only: the module has delivered the keyboard state since configuration |
| `$FFD71A0-$FFD71C3`, `$FFD7200-$FFD728B` | object collisions (objects 0-255 / 0-1023), status, interrupt |
| `$FFD71E0-$FFD71E3` | RRB list mode diagnostic counters |
| `$BFFFFFC` | attic size: write 64 for 64 MB, anything else 8 MB |

## SD buses

The MEGA65 has one SD controller with two buses, selected with `$D680` <- `$C0` / `$C1`
(bit 7 reads back the bus in use). Here bus 0 is what the module serves through `sd_emu`
(an image file or a card in the module's slot), bus 1 is the microSD card on J12. The bus not
selected gets no clock. HYPPO tries bus 1 first, as upstream; a J12 card without a FAT32 disk
or `MEGA65.ROM` makes it boot from bus 0. The module can cut the J12 card off (bridge INPUT
control bit 6).

Status: bus 0 is the tested path (boot, DOS, freezer, network tools). On bus 1 one 32 GB SDHC
card initialises and reads correctly (about 57 KB/s with single-block reads); writing to a J12
card and booting from one are not tested. Bitstreams built before 2026-12 wire J12 in parallel
with bus 0: do not use them with a card in J12.

## Known limits

- No flash menu, no onboarding and no OpenROM fallback: flash slots are written from the module.
- The utility menu needs OpenROM in chip RAM: after a ROM has run, opening it reloads slot 0
  from flash (a JTAG-loaded bitstream is replaced by the flash's slot 0).
- Synthesis runs with `-no_timing_driven` (`vivado/qmtech-k325t-cm4_impl.tcl`); timing slack at
  40.5 MHz is small (WNS above).

## Following upstream

```
git remote add upstream https://github.com/MEGA65/mega65-core.git
git fetch upstream
git merge upstream/development
```

## Licences

As upstream: VHDL under the LGPL-3.0 unless marked otherwise (`LICENSE.txt`); the fork's files
under the same terms. `src/verilog/dualshock_controller.v` (Katsumi Degawa) is "freeware for
non-commercial use" per its header; only the J13 pad interface uses it.
