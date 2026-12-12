# mega65-core for the QMTech XC7K325T CM4 board

A fork of [MEGA65/mega65-core](https://github.com/MEGA65/mega65-core) that adds two build
targets for the QMTech XC7K325T development board (xc7k325tffg676-1) on its CM4 carrier. A
Linux module in the CM4 socket serves the SD card image, USB keyboard and pads, mouse, serial
monitor, Ethernet and RTC time to the FPGA over one SPI link. This is not an official MEGA65
product. Upstream's own README is [`README.md`](../README.md); this file covers only the fork.

- Base: upstream `development` at `e60eea009` (2026-12-07), merged into this branch.
- Branches: `qmtech-k325t-cm4` (default) and `radxacm3` point at the same commit; both targets
  build from it.
- Companion repositories: the board harness
  [beniacm/mega65-k325t-cm4](https://github.com/beniacm/mega65-k325t-cm4) (module daemons,
  flash and JTAG tools, ROM and card scripts, extension documentation) and the X16-compatible
  core `beniacm/x16-k325t` (flash slot 1).

## Known-good set

| part | repository | commit | where it goes |
|---|---|---|---|
| MEGA65 core, target `qmtech-k325t-cm4-radxacm3`, 40.5 / 81 MHz clock switch (overclock, "81 MHz turbo" below), no module picture, VERA-compatible extension (off by default) | beniacm/mega65-core-k325t-cm4 | tag `rig-2026-12-12`; built at `191cac6d2`; configuration data 7,864,012 bytes, md5 `a1ce6ac65b0ef5f2c1c0c1e059e16559` | flash slot 0 |
| the same core with the 40.5 / 54 MHz clock switch (meets timing), the slot 0 build before | beniacm/mega65-core-k325t-cm4 | tag `rig-2026-12-11`; built at `5ba87f7cf`; configuration data 8,035,144 bytes, md5 `0321529f85efb33da51f398d729342ab` | flash slot 0 instead of the above |
| patched freezer `FREEZER.M65` (`54MHZ` / `81MHZ` entry, for both builds) | beniacm/mega65-k325t-cm4, `patches/freezer/` | md5 `ddcde5b73b564334cd6c93d1adf35ad2` | root of the SD card image |
| module daemons and tools | beniacm/mega65-k325t-cm4 | tag `rig-2026-12-12` (`rig-2026-12-11a` or later is needed with this slot 0 build: it fixes the switch to flash slot 1) | Linux module, PC |
| X16-compatible core | beniacm/x16-k325t | tag `rig-2026-12-09` | flash slot 1 |

The 54 MHz slot 0 bitstream is repeated bit for bit (same configuration data) by this command, in a
checkout of tag `rig-2026-12-11` (Vivado 2025.2.1). In a git worktree (where `.git` is a file) add
`--eval=".git/HEAD: ;"` to the `make` options. The 81 MHz build's command is under "81 MHz turbo".

```
VERSION_PIN="k325t-vera-turbo,20261210.20,5ba87f7c" make K325T_CPU_HZ=54000000 K325T_CLKSW=1 \
     K325T_IMPL=extratiming K325T_PLACE=ExtraPostPlacementOpt K325T_THREADS=4 \
     bin/qmtech-k325t-cm4-radxacm3.bit
```

Timing as routed: worst setup slack +0.230 ns (clock162), cpu54 +0.243 ns, hold +0.041 ns.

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
| module picture (inputs) | BT1120, 16 bit: clock B10, D0-D15 = A14 B14 A13 A12 B12 C9 D16 E10 A10 D18 C18 B11 C12 C13 D14 D13 | BT.656, 8 bit: clock C12, D0-D7 = A13 B15 B9 A8 A9 B14 A14 E18; used only with `K325T_LINUXFB=1` (module picture below) |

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
make K325T_CPU_HZ=54000000 K325T_CLKSW=1 K325T_IMPL=extratiming \
     K325T_PLACE=EarlyBlockPlacement K325T_THREADS=4 \
     bin/qmtech-k325t-cm4-radxacm3.bit          # Radxa CM3, 54 MHz mode, no module picture
make K325T_CPU_HZ=81000000 K325T_CLKSW=1 K325T_IMPL=extratiming \
     K325T_PLACE=ExtraPostPlacementOpt K325T_THREADS=4 \
     bin/qmtech-k325t-cm4-radxacm3.bit          # Radxa CM3, 81 MHz mode (overclock, see below)
make bin/qmtech-k325t-cm4-radxacm3.bit          # Radxa CM3, 40.5 MHz only
make bin/qmtech-k325t-cm4.bit                   # Luckfox Core3566 (40.5 MHz only, with the module picture)
```

Add `K325T_LINUXFB=1` to a Radxa build for the module's picture on the HDMI output (module
picture below); the slot 0 build of `rig-2026-12-06` had it.

Use `make` without `-j`. The Makefile updates the submodules on every run unless `DO_SMU=0` is
set.

Results of the 40.5 MHz-only build, Radxa target at `c58ca80ab` (before the 54 MHz mode), two
builds on the same PC (Vivado 2025.2.1); the 54 MHz build is under "54 MHz CPU mode":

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

To repeat a build bit for bit, give `make` its version string: `VERSION_PIN="<branch>,<YYYYMMDD.HH>,<commit>"`
(the build's `gitcommit` in `src/vhdl/version.vhdl`, with the first 8 hex digits of `fpga_commit`
as the commit), for example `VERSION_PIN="k325t-nofb,20261209.10,e885bf3f" make K325T_CPU_HZ=...`.
With the same sources, Vivado version, thread count and options the configuration data is then
identical; the `.bit` header (build date) still differs.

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
| `src/vhdl/linux_fb.vhdl`, `src/verilog/bt1120_*.v`, `bt656_video.v` | the module's Linux picture on the same HDMI output (bridge command `0x70`); Radxa target only with `K325T_LINUXFB=1` |
| `src/vhdl/qmtech-k325t-cm4-radxacm3-nopic.xdc` | the picture pins of the Radxa target without the module picture (inputs with a pull-down) |
| `src/vhdl/chipram_k325t.vhdl`, `colourram_k325t.vhdl`, `src/tools/k325t_chipram_lanes.py` | 1 MB chip RAM in four byte lanes, 64 KB colour RAM |
| `src/vhdl/rrb_list_expander.vhdl`, `rrb_list_frontend.vhdl` | RRB list mode (VIC-IV) |
| `src/verilog/controller_ds2.v`, `dualshock_controller.v` | DualShock2 pads on J13 |
| `src/vera65/` | VERA-compatible extension: `vera65_ext.v` (registers, clock lock, picture switch, geometry, sound, IRQ), `vera65_bus.v` / `vera65_ym.v` (bus adapters), `vera65_turbo.v` (turbo access queue), `vera_t/` (`vera_top_t.v`, `vram_if_t.v`, `main_ram_t.v`: VERA with the CPU on the video RAM's second port, generated from the VERA sources by `mk_vera_t.py`), `vera65_rs.v`, `vera65_limiter.v` (sound), the VERA and IKAOPM sources, benches in `sim/` |
| `vivado/qmtech-k325t-cm4_gen.tcl`, `_impl.tcl` | Vivado project and run script |

`src/vhdl/rk_iprog.vhdl` is not part of this build (this core reconfigures through upstream's
`$D6C8-$D6CF` registers).

Changes to upstream files, gated by target `qmtechk325t` (board id `$D629` = `$62`) or by
generics whose defaults leave the other boards unchanged:

- `gs4510.vhdl`, `viciv.vhdl`, `machine.vhdl`, `iomapper.vhdl`: the extensions below.
- `sdcard.vhdl`, `sdcardio.vhdl`, `fake_sdcard.vhdl`: generic `DESELECT_CS_G` (chip select high
  between commands), on for this target only; `sdcard.vhdl` generic `SCLK_PHASE_FAST_G` (81 MHz
  turbo only, below).
- `opl2.v`: the status bit `$7FEFFFF.1` (sample clock) is high for half the sample period when the
  divider exceeds 1024 (K325T turbo clocks only; at 40.5 MHz unchanged, see "81 MHz turbo").
- `src/hyppo/main.asm`, `syspart.asm`: boots from the SD card only (no flash menu, no
  onboarding); waits and retries while no card or no `MEGA65.ROM` is there; waits for the
  module's keyboard state before the boot key checks; ALT or both SHIFTs at reset open the
  utility menu, reloading slot 0 first if a ROM has run since configuration; falls back from
  an unusable J12 card to bus 0.
- `Makefile`, `.gitignore`: the two targets, the generated chip RAM image and Radxa project.
- Not gated: `cia6526.vhdl` powers up timer latches and counters as `$FFFF` like a MOS 6526
  (the ROM's clock calibration hung with `$0001`); `megaflash/mf_utility.c` reads board ids
  `>= $20` as whole bytes (it read `$62` as model 2, minor 6); `ghdl_screen_ram_buffer.vhdl`
  (simulation model) is 2 KB; `src/version.sh` takes the branch, date / hour and commit from
  `VERSION_PIN` when it is set (reproducible builds).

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
| XCTL2 bit 1, `$D7E2` bit 0 | CPU at 54 MHz, or 81 MHz on the 81 MHz build (54 MHz CPU mode, 81 MHz turbo below; cleared by reset) |
| XCTL2 bit 2 | VERA-compatible extension: VERA and a YM2151 at `$DF20-$DF4F` (below; cleared by reset) |
| XCTL2 bits 7 / 6 | read only: bit 7 = 1 a turbo clock exists; bit 6 = 1 it is 81 MHz (0: 54 MHz) |
| `$FFD71FD`, `$FFD728C` | extension level, read only: 4 |
| `$FFD71FE` bit 0 | read only: the module has delivered the keyboard state since configuration |
| `$FFD71A0-$FFD71C3`, `$FFD7200-$FFD728B` | object collisions (objects 0-255 / 0-1023), status, interrupt |
| `$FFD71E0-$FFD71E3` | RRB list mode diagnostic counters |
| `$BFFFFFC` | attic size: write 64 for 64 MB, anything else 8 MB |

## VERA-compatible extension

The X16's video chip VERA (RTL v48.0.1 with FX: layers, sprites, PSG, PCM) and a YM2151 (IKAOPM)
next to the VIC-IV, in both K325T targets. Off after every reset; XCTL2 bit 2 (`$FFD71F1`,
read-modify-write) switches it on. Then VERA's registers are at `$DF20-$DF3F` in the X16's order,
the YM2151 at `$DF40` / `$DF41`, control and status at `$DF42-$DF4C` (ID `$56` at `$DF45`,
VERSION `$03` at `$DF46`).

- Picture: either the VIC-IV's or VERA's (`$DF42`, switched in the vertical blank), no overlay.
  VERA's picture needs the NTSC raster; VERA's clock pauses one line per frame to stay on the
  MEGA65's 526-line frame (59.826 Hz, VERA 0.51 % faster than on an X16).
- Sound: VERA's PSG / PCM and the YM2151, mixed as on the X16, resampled to the HDMI sample tick,
  level `$DF44` (16 = the X16-compatible core's level), added to the MEGA65's sound.
- Interrupts: VERA's and the YM2151's IRQ on the CPU's IRQ line; DMA reaches the registers at the 28-bit addresses `$7FFDF20-$7FFDF4F`.
- TURBO (`$DF4B` bit 0, opt-in): CPU and DMA reach VERA at VERA's own speed through a write queue
  instead of the X16's bus timing (default, 1.93 MB/s). Measured on the board, MB/s at 40.5 / 54
  MHz: DMA fill 10.1 / 12.6, DMA copy 8.1 / 10.8, CPU fill loop 3.1 / 4.1, CPU read loop 2.0 / 2.4,
  FX cache writes 13.4 / 17.9.
- GEOMETRY (`$DF4C`): 0 (default) shows VERA's 640 pixels pixel-exact, centred; bit 0 = 1 stretches
  them to the full 720-pixel line (4:3), bit 1 then selects blended (0) or sharp (1).
- A machine reset clears TURBO and GEOMETRY.
- Cost: about 5,200 LUT, 36 RAMB36 + 20 RAMB18, 17 DSP, one MMCM.

Register map, timing, differences from an X16, tests and limits: [`docs/k325t-vera65.md`](../docs/k325t-vera65.md).
The demo port "Second Reality X16" for this extension is in the repository `beniacm/2RX16`.

The 54 MHz slot 0 build with the extension is the one under "Known-good set" (configuration data, the
`.bit` without its header, the part written to the flash: 8,035,144 bytes, md5
`0321529f85efb33da51f398d729342ab`; cpu54 setup slack as routed +0.243 ns).

Board tests of this build: with TURBO and GEOMETRY at 0 the board test program's VERA frames are
pixel-identical to those of the build before (`rig-2026-12-10`, VERSION `$02`) and the demo's
self-test passes. The regression set with the extension off missed three tight speed windows as
written; the build before missed windows of the same kind in the same session. The geometry test
program failed on its own calibration picture, so the 4:3 stretch is checked in simulation and by
eye only. The HDMI audio mute episodes of the stock output path are unchanged (Known limits in the
document above).

## 54 MHz CPU mode

The 54 MHz build has two real CPU clocks. After power-on and after every reset the CPU domain
runs at 40.5 MHz, the MEGA65's clock. On request it runs at 54 MHz (x1.333). A glitch-free
clock multiplexer (BUFGMUX_CTRL) selects between the MMCM outputs 810/20 and 810/15 MHz; neither
mode skips cycles. Radxa target only (Makefile variables below).

| switch | |
|---|---|
| `POKE $D7E2,1` / `POKE $D7E2,0` | `$D7E2` bit 0; reads `$52` at 40.5 MHz, `$53` at 54 MHz |
| `$FFD71F1` bit 1 | the same bit |
| freezer, CPU (F)REQ | entry `54MHZ` with the patched `FREEZER.M65` (known-good set); a freeze slot keeps the setting |

The switch takes place at an instruction boundary once the serial monitor's UART is between
bytes; the CPU stops for about 21 cycles (0.5 µs).

At 54 MHz everything that counts CPU cycles runs 1.333x faster: BASIC, machine code, delay loops,
and the dividers software sets in CPU cycles (buffered UARTs, microphone). The following keep their
real-time rates: CIAs, SIDs and the 1 / 2 / 3.5 MHz speed modes (paced from the video clock),
audio DMA and SID DMA pitch, OPL2 sample rate, HDMI audio, RTC, keyboard scan and repeat, mouse,
SD card clock, monitor link baud rate, I2C, DualShock clock.

Differences from upstream's MEGA65 timing:

- Reads of the extended chip RAM `$60000-$FFFFF` (only after XCTL bit 0 unlocks 1 MB) take one
  more cycle, in both modes and in this branch's 40.5 MHz-only build. Software using 384 KB
  does not see it.
- Each switch pauses the CPU for about 21 cycles.
- At a switch, peripheral timers (SD clock, I2C, PCM audio, keyboard scan, RTC tick, DualShock
  clock, HDMI audio sample timing) run one irregular period, then the new rate.

Make variables (Radxa target):

| variable | values |
|---|---|
| `K325T_CPU_HZ` | `40500000` (default), `54000000`, or `81000000` (with `K325T_CLKSW=1` only; 81 MHz turbo below) |
| `K325T_CLKSW` | `1`: the clock switch (needs `54000000` or `81000000`); `0` (default): a single CPU clock |
| `K325T_IMPL` | `default` or `extratiming` (opt Explore, the placer directive below, phys_opt / route / post-route phys_opt AggressiveExplore) |
| `K325T_PLACE` | placer directive of `extratiming` (default `ExtraTimingOpt`) |
| `K325T_THREADS` | Vivado threads per step (empty: Vivado's default) |
| `K325T_LINUXFB` | `0` (default): no module picture; `1`: with it (module picture below) |

The slot 0 bitstream of tag `rig-2026-12-09` (no module picture, no VERA-compatible extension)
was built from `e885bf3f3` with `VERSION_PIN="k325t-nofb,20261209.10,e885bf3f3"` and
`K325T_PLACE=EarlyBlockPlacement`, otherwise the command under "Known-good set" (Vivado 2025.2.1,
4 threads, 27 minutes). A placement run of the first synthesis and that full `make` gave
byte-identical configuration data; a normal build embeds its own version string and differs.
Figures of that build:

| figure | value |
|---|---|
| LUT / FF (routed) | 71,927 / 52,015 |
| block RAM (RAMB36 of 445) | 321.5 |
| configuration data | 7,283,252 bytes, md5 `5237d38eaaa010c16e8a27d713164bb7` |

Timing as routed:

| clock | setup slack | hold slack |
|---|---|---|
| cpu54 (54 MHz CPU) | +0.208 ns | +0.038 ns |
| cpu40 (40.5 MHz CPU) | +6.375 ns | +0.038 ns |
| clock162 / clock81p | +0.423 ns / +1.307 ns | |

The 54 MHz margin depends on the placement: four placer directives on this netlist gave +0.002
to +0.208 ns (table under "Module picture"). The earlier slot 0 build with the module picture
(`rig-2026-12-06`, built at `25f4cc1b5` with `K325T_PLACE=ExtraPostPlacementOpt`, configuration
data 7,733,216 bytes, md5 `569f7562bd4b5b24932e1d56e3f4d319`) had +0.029 ns. Only 54 MHz
operation uses those paths. A rebuild with another version string can miss timing; then try
other `K325T_PLACE` values.

Tested on the board, build with the module picture (`25f4cc1b5`):

- 40.5 MHz against a 40.5 MHz-only build of the same commit, both loaded alternately:
  instructiontiming, 30 + 30 runs, 150 opcodes and 4 mixes (mix means within 0.15 %; per-opcode
  differences within what shuffling the build labels produces); BASIC loop 3.2034 s; raster split
  positions within the reference build's values; RESTORE taps (NMI). In simulation the CPU is
  cycle-identical to upstream's except for the extended-RAM wait.
- 54 MHz: BASIC loop 2.4013 s (x1.3340); chip RAM 1 MB and attic 64 MB tests; SD card save and
  load; DMA and SID audio pitch and OPL2 sample clock unchanged; freezer and freeze slot save /
  restore of the mode; 30-minute soak (demo and RAM tests, FPGA 53.5 -> 58.0 C).
- Switching: 10 minutes of switches at random intervals with a DMA pattern test and serial monitor
  traffic (about 530,000 switches, no error); a reset returns to 40.5 MHz (10 of 10).
- From flash: the same set again, plus core switching to slot 1 and back (10 of 10).

Build without the module picture (`e885bf3f3`), over JTAG and then from flash slot 0:
instructiontiming mixes inside the earlier runs' ranges, BASIC loop 3.2034 / 2.4013 s (x1.3340),
raster split positions as before, chip RAM 1 MB and attic 64 MB tests in both modes, DMA and SID
audio pitch, SD card save and load in both modes, freezer 54 MHz entry and freeze slot, RESTORE
taps, 10 resets from 54 MHz, switching soaks (10 and 5 minutes, no error), a 30-minute soak at
54 MHz (FPGA 56.0 -> 59.3 C), and from flash 10 core switches to slot 1 and back.

Not tested: the Luckfox target (builds 40.5 MHz only), real I2C devices (none on this board),
a floppy drive, the buffered UARTs with a partner device, the J12 card at 54 MHz, Ethernet
throughput at 54 MHz, temperature extremes and turbo use longer than the soaks above.

K325T only: on the MEGA65's Artix-7 (-2) this CPU is estimated to close at about 46-47 MHz.

## 81 MHz turbo (overclock)

`K325T_CPU_HZ=81000000` with `K325T_CLKSW=1` builds the clock switch with 40.5 / 81 MHz instead of
40.5 / 54 MHz: the turbo clock is the MMCM output 810/10 MHz (x2). A build has one turbo speed,
54 or 81 MHz. After reset the CPU runs at 40.5 MHz as in every build; "54 MHz CPU mode" above
applies with 81 in place of 54 (switches, real-time rates, differences from upstream).

This is an overclock. The CPU domain does not meet static timing at 81 MHz on this board's
xc7k325tffg676-1 (Vivado's slow-corner analysis): worst setup slack -5.420 ns, 6,039 failing
endpoints. The worst paths run from the CPU state to the chip RAM block RAMs (write enable /
address); failing endpoints are also in other CPU paths, the divider, the math unit configuration
and the I/O mapper, a few in the monitor, VIC-IV and OPL2. The 40.5 MHz clock of the
same build (+6.913 ns), every other clock and every hold check are met, so with turbo off the build
is inside its timing. It works on the two boards it was tested on; other boards, a higher
temperature or another placement can fail. No guarantee. To go back, write the 54 MHz build
("Known-good set") to slot 0, or leave turbo off.

| item | |
|---|---|
| switch | as at 54 MHz: `POKE $D7E2,1` / `0` (reads `$53` / `$52`), `$FFD71F1` bit 1, freezer CPU (F)REQ entry `81MHZ` |
| `$FFD71F1` bit 6 | read only: 1 = the turbo clock is 81 MHz; 0 on the 54 MHz build |
| freeze | a freeze does not change the clock: hypervisor and freezer run at 81 MHz when turbo was on |
| freezer | one `FREEZER.M65` for both builds: it reads bit 6 and names the entry `54MHZ` or `81MHZ` (harness `patches/freezer/`, md5 `ddcde5b73b564334cd6c93d1adf35ad2`) |
| constraints | `src/vhdl/qmtech-k325t-cm4-clksw81.xdc` (clocks `clock81c`, `cpu40`, `cpu81`) |

What 81 MHz needed besides the clock:

- 40.5 MHz time for audio DMA and SID DMA pacing: every second cycle (`gs4510` generic `fast_half`);
  HDMI audio sample timing weight 8 per 81 MHz cycle (16 per 40.5 MHz cycle).
- OPL2 status bit `$7FEFFFF.1`: with the 81 MHz divider (1628) it rose twice per sample, so a
  program counting it saw twice the rate. It is now high for the first half of the period when the
  divider exceeds 1024. 54 MHz (1085): the rate was already right, the edge moves within the period;
  40.5 MHz (814): unchanged.
- SD bus 0 (`sd_emu`): at 81 MHz the controller's computed SCLK phase became 2 clocks, with which
  `sd_emu` repeated a written block forever (a freeze hung in the hypervisor). `sdcard.vhdl`
  generic `SCLK_PHASE_FAST_G`: `sdcardio.vhdl` sets 1 for a turbo clock of 81 MHz or more, the
  phase bus 0 has at 40.5 and 54 MHz (bus 0's SCLK is then half the CPU clock, 40.5 MHz). Card
  init and bus 1 (J12) keep their computed dividers.

Build (Vivado 2025.2.1, checkout of `191cac6d2`; this is the command of the build in "Known-good
set"; in a git worktree add `--eval=".git/HEAD: ;"`):

```
VERSION_PIN="k325t-cpu4081,20261211.22,191cac6d2" make K325T_CPU_HZ=81000000 K325T_CLKSW=1 \
     K325T_IMPL=extratiming K325T_PLACE=ExtraPostPlacementOpt K325T_THREADS=4 \
     bin/qmtech-k325t-cm4-radxacm3.bit
```

The Makefile writes the bitstream although timing fails. Check the timing summary: only `cpu81`
may have negative slack. That build: configuration data 7,864,012 bytes, md5
`a1ce6ac65b0ef5f2c1c0c1e059e16559`; `cpu81` -5.420 ns, `cpu40` +6.913 ns, `clock162` +0.286 ns,
`clock81p` +1.015 ns, hold +0.011 ns.

Tested on the board (build `191cac6d2`, two boards, room temperature; in flash slot 0 on both
since 2026-12-12):

- Passed at 40.5 and at 81 MHz on both boards: the 54 MHz build's test set (speed and
  instruction timing, chip RAM and attic tests, the VERA-compatible extension's register,
  interrupt and transfer-rate tests, OPL rate in turbo), 10 saves with verify and 10 loads of 242
  blocks from the card, 10 freeze / resume rounds per speed, cold boot from flash, the switch to
  flash slot 1 and to a JTAG-loaded core and back. On the board with a capture device also:
  raster timing, audio pitch, the extension's picture test, its full test program and the Second
  Reality X16 port to its end.
- 30 minutes at 81 MHz per board (four cycles of benchmarks, RAM tests and a stress program:
  1596 rounds, 0 errors). FPGA die 57.5-61.4 C on one board, up to 67.2 C on the other.
- Faster than the 54 MHz build's limits allow, by design: single lines of the instruction-timing
  benchmark read up to 2.14 x the 40.5 MHz figure (expected 2.0), and a plain CPU loop writing
  to the extension reaches 1886 KB/s (1441 KB/s at 40.5 MHz).
- Not clean, on this build and on the 54 MHz build alike: a machine reset during traffic to the
  VERA-compatible extension (Known limits).
- One JTAG reload of the build failed on one board and worked on the retry.
- Not tested: runs longer than 30 minutes, a die temperature above 67 C, the J12 card,
  Ethernet, the buffered UARTs and a floppy drive at 81 MHz.

## Module picture (`K325T_LINUXFB`)

With the module picture the FPGA takes the module's own display output (720x576p50; BT.656 from
a Radxa CM3, BT1120 from a Luckfox Core3566) into a video buffer of its own and can show it on
J11 instead of the MEGA65's picture (bridge command `0x70`, `m65ctl view linux` in the harness).
The Radxa CM3 has an HDMI output of its own, so the Radxa target builds without it by default
(`K325T_LINUXFB=0`); the Luckfox target always has it (top generic `linux_pic`).

Without the module picture:

- no video buffer (`linux_fb`: 104 RAMB36), no BT.656 input stage or its clock buffer, no HDMI
  source switch; the MEGA65's picture reaches the HDMI encoder through the same one-clock
  register as before, so the output timing is unchanged;
- the picture pins (C12, A13, B15, B9, A8, A9, B14, A14, E18, and the parked lines B11, C18,
  D18, C11, D10, A10, E10, B10) are unused inputs with a pull-down: a module that still drives
  BT.656 there does no harm;
- bridge command `0x70` is accepted and echoed in STATUS byte 59 but has no effect; STATUS bytes
  60-71 (picture diagnostics) read 0.

STATUS byte 51 of the bridge (both targets) tells the module what the
bitstream has: bit 7 = 1 (byte valid), bit 0 = 1 module picture present. `$81` with the picture,
`$80` without, `$00` on bitstreams built before 2026-12-09.

Synthesis, Radxa target with the 54 MHz clock switch, `K325T_LINUXFB=1` against `0`:

| figure | with picture | without |
|---|---|---|
| `linux_fb` | 504 LUT, 797 FF, 104 RAMB36, 1 DSP | none |
| whole design LUT / FF | 68,190 / 48,775 | 68,170 / 48,024 |
| block RAM tiles (of 445) | 425.5 | 321.5 |
| global clock buffers / IDDR / bonded I/O | 15 / 16 / 55 | 14 / 0 / 38 |

Both builds have the same version string; the rest of the design still synthesises to a few
hundred LUTs more or less (`machine` 64,475 against 64,923 LUTs), so only the `linux_fb` line is a
saving that every build sees.

Timing at 54 MHz did not improve by itself: the limiting path is still the CPU state ->
write enable / address of the 384 KB chip RAM (96 RAMB36). Four placements of the same
netlist (slot 0 command, `K325T_PLACE` varied):

| placer directive | cpu54 setup / hold | cpu40 | clock162 | clock81p |
|---|---|---|---|---|
| `ExtraPostPlacementOpt` | +0.014 / +0.032 ns | +6.181 | +0.285 | +1.294 |
| `ExtraTimingOpt` | +0.005 / +0.034 ns | +6.172 | +0.170 | +1.283 |
| `Explore` | +0.002 / +0.032 ns | +6.169 | +0.381 | +1.337 |
| `EarlyBlockPlacement` | +0.208 / +0.038 ns | +6.375 | +0.423 | +1.307 |

The `EarlyBlockPlacement` build is the slot 0 bitstream of tag `rig-2026-12-09` (figures under
"54 MHz CPU mode"). A pblock that keeps the 96 RAMB36 of the 384 KB chip RAM together did not
raise the margin (three runs, +0.006 to +0.030 ns).

On the board (Radxa CM3 with its own HDMI port in use): STATUS byte 51 reads `$80`; a `0x70`
write is echoed in byte 59 and leaves the J11 picture unchanged (the build with the picture
switches to the module's picture on the same write); bytes 60-71 read 0.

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
  54 MHz depends on the placement (54 MHz CPU mode).
- The 81 MHz build fails static timing at 81 MHz (overclock, 81 MHz turbo).
- A machine reset while a program is writing to the VERA-compatible extension can leave the
  extension answering one access late, or the CPU waiting on an access to it, until the next
  reset. Seen in 8 of 30 such resets on the 81 MHz build and in 3 of 30 on the 54 MHz build
  (one board); not dependent on the CPU speed. A second reset clears it.
- The OPL status-bit rate at 40.5 MHz reads 48710 or 49525 per second from run to run, on the
  54 MHz build and on the 81 MHz build (the sound output does not use that bit).
- Radxa target: J11 shows only the MEGA65; the module's Linux picture is on the module's own
  HDMI port (or build with `K325T_LINUXFB=1`).

## Following upstream

```
git remote add upstream https://github.com/MEGA65/mega65-core.git
git fetch upstream
git merge upstream/development
```

## Licences

As upstream: VHDL under the LGPL-3.0 unless marked otherwise (`LICENSE.txt`); the fork's files
under the same terms. `src/verilog/dualshock_controller.v` (Katsumi Degawa) is "freeware for
non-commercial use" per its header; only the J13 pad interface uses it. `src/vera65/vera/` (VERA,
Frank van den Hoef) is under the MIT licence and `src/vera65/ikaopm/` (IKAOPM, Raki) under the
BSD 2-Clause licence; their `LICENSE` files are next to them.
