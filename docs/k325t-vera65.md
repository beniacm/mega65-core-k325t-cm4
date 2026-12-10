# VERA-compatible extension (K325T target)

The K325T target (`qmtech-k325t-cm4-radxacm3`, `qmtech-k325t-cm4`) carries a video and sound
extension next to the VIC-IV: the X16's video chip VERA (RTL v48.0.1, FX included) and a YM2151
(IKAOPM). It is off after every reset; until a program switches it on, the machine is a MEGA65.
Source: `src/vera65/`.

What it is:

- functionally the X16's VERA (registers, VRAM, layers, sprites, FX, PSG, PCM, interrupts) and
  YM2151, reached by the 45GS02 at `$DF20-$DF41`;
- one picture at a time on the HDMI output: the VIC-IV's or VERA's, switchable at run time;
- VERA's and the YM2151's sound added to the MEGA65's sound.

What it is not:

- no overlay or mix of the two pictures;
- no VERA picture in PAL: VERA's 640x480 frame is shown only in the MEGA65's NTSC raster
  (720x480, 858 x 526 at 27 MHz);
- no VERA SD card, no composite or RGB output, no X16 KERNAL or X16 memory map.

## Enabling

The master switch is bit 2 of XCTL2 `$FFD71F1` (`soft_rtc.vhdl`):

- read-modify-write: bit 0 is the 4-pixel painting switch, bit 1 the 54 MHz CPU switch (the CPU
  snoops the write), bit 7 is read only;
- every reset clears it; it reads back 1 while set;
- `$FFD71F1` exists on this target only. On MEGA65 boards R3-R6 the range `$FFD71xx` is the I2C
  peripheral block (`iomapper.vhdl`; on an R4 a write to `$FFD71F1` sets an I2C debug line). Check
  first that `$D629` reads `$62` (this target's board id, MEGA65 I/O personality), then set bit 2,
  read it back and check `$DF45` = `$56`. When any of these fails, put bit 2 back as found, report
  that the extension is absent and stop.
- Clearing bit 2 hides the registers, removes the extension's sound, masks its interrupt and shows
  the VIC-IV from the next vertical blank. It does not reset VERA or the YM2151; they keep running
  and keep their state.

The registers are visible at `$DF20-$DF4F` in the CPU's I/O area while bit 2 is set and

- the SD card sector buffer is not mapped (`$D680`),
- the second KB of colour RAM is not at `$DC00` (`$D030` bit 0 = 0),
- in the C64-banked map: the I/O mode is not the Ethernet buffer (`$D02F` personality "10") and
  the Ocean cartridge mode is off (`gs4510.vhdl`, mapping of `$DE00-$DFFF`).

These CPU addresses map to the 28-bit slow-device addresses `$7FFDF20-$7FFDF4F`, which DMA uses
(below). While the extension is on, slow_devices no longer sees `$DF20-$DF4F`; of its SFX
cartridge emulation (only active after `$7FEFFFF` bit 0 = 1) that hides the OPL address register
`$DF40`, while `$DF50` and `$DF60` still reach it. `$DF00-$DF1F` and `$DF50-$DFFF` are unchanged.

## Registers

Reset values are those after a machine reset. Reads of write-only bits and writes to read-only
registers have no effect unless stated.

| address | name | access | reset | function |
|---|---|---|---|---|
| `$DF20-$DF3F` | VERA | as on the X16 | VERA's reset | VERA's 32 registers in the X16's order (`$9F20-$9F3F` there) |
| `$DF40` | YM address | W; R = status | | YM2151 register address |
| `$DF41` | YM data | W; R = status | | YM2151 register data; a read at either address gives the status: bit 7 busy, bits 1 / 0 timer flags |
| `$DF42` | PICTURE | R/W | `$00` | bits 1..0: 0 = VIC-IV, 1 = VERA; 2 and 3 read back and act as 0; bits 7..2 read 0 |
| `$DF43` | STATUS | R | | bit 0 = VERA picture available (NTSC raster and VERA locked to it); bit 1 = NTSC raster (858 x 526); bit 2 = VERA picture shown now; bits 7..3 read 0 |
| `$DF44` | LEVEL | R/W | `$10` | gain of the extension's sound in the MEGA65 mix: LEVEL / 16 (16 = the level of the X16-compatible core's HDMI output, 8 = -6 dB, 0 = mute, up to 255 = +23.5 dB, saturating) |
| `$DF45` | ID | R | `$56` | "V" |
| `$DF46` | VERSION | R | `$02` | register interface version |
| `$DF47-$DF4A` | MIX | R | | the extension's current sound sample after the limiter, before LEVEL: L low, L high, R low, R high, 16-bit signed. An access to `$DF47` takes a snapshot of all four bytes and returns L low; `$DF48-$DF4A` return the rest of that snapshot |
| `$DF4B-$DF4F` | | R | 0 | reserved |

The machine reset also resets VERA (registers, FX, layers, composer, sprite engine, PSG, PCM; its
video timing keeps running) and the YM2151. VRAM, palette and sprite attribute RAM keep their
contents; the X16's default palette is there only after FPGA configuration. A write of 1 to bit 7
of VERA's CTRL register restarts VERA's power-on reset (no FPGA reconfiguration: VRAM, palette and
sprite attributes are kept).

## Picture

- VERA shows a picture only in its output mode 1 (VGA: `DC_VIDEO` bits 1..0 = 1). Modes 0, 2 and
  3 give black; modes 2 and 3 also switch VERA's line and frame timing to its composite generator
  (not tested with this extension).
- PICTURE = 1 shows VERA's picture from the next vertical blank on, and only while STATUS bit 0 is
  set. Every frame comes from one source. If the raster leaves NTSC, the VIC-IV is shown again
  and PICTURE keeps its value. STATUS bit 2 tells what is shown.
- Switch the VIC-IV to NTSC with `$D06F` bit 7 = 1. VERA locks to the new raster within a few
  frames (STATUS bit 0).
- VERA's 640 pixels sit at pixels 40-679 of the 720-pixel line; the 40 pixels on each side are
  black. VERA's 480 lines are the raster's 480 active lines. Colours are VERA's 12 bits, each
  4-bit component repeated to 8 bits.
- The VIC-IV keeps running while VERA is shown (its raster interrupts and DMA continue).

## Interrupts

VERA's IRQ (VSYNC, LINE, SPRCOL, AFLOW, as on the X16) and the YM2151's timer IRQ are combined
(either one pulls the line), synchronised to the CPU clock and ANDed into the CPU's IRQ with the
MEGA65's own sources. Level-sensitive, not latched or masked on the MEGA65 side: acknowledge at
the source (VERA's ISR register; the YM2151's timer flags through its register `$14`). With the
extension off, its IRQ is masked even when VERA has one pending.

## DMA

DMA reaches the registers by their 28-bit address with the I/O flag clear, e.g. VERA's DATA0 as
destination `$7FFDF23` (megabyte `$7F` by the enhanced-mode option, bank `$F`, address `$DF23`),
destination hold set. A DMA address with the I/O flag set goes to `$FFD3xxx` (`gs4510.vhdl`) and
does not reach the extension. Every byte is one handshaked access, paced like the CPU's (below);
the CPU cannot take interrupts during the job.

## Timing

- VERA accesses: a write is posted (the CPU continues after 8 cycles at 40.5 MHz, 9 at 54 MHz);
  a read waits for the data (9-11 / 11-13 cycles). Consecutive VERA accesses are spaced at least
  13 VERA clocks = 516 ns apart (an X16 at 8 MHz: 4 cycles = 500 ns); a later access waits for
  the gap. A loop of `STA DATA0` takes max(516 ns, about 205 ns + the loop's own cycles) per byte.
- YM2151 accesses: writes are posted; two accesses are spaced at least 1.27 µs apart. Poll the
  busy flag as on the X16.
- VERA's clock stops for one line (800 clocks, 31.8 µs) once per frame, at the start of its line
  500, 20 lines (about 0.64 ms) after its VSYNC interrupt. That keeps VERA's 525-line frame on
  the MEGA65's 526-line NTSC frame. A VERA access (read or write) that arrives during the stop
  completes after it. The YM2151 does not stop.
- Consequences in NTSC: VERA's frame rate is the MEGA65's, 27 MHz / (858 x 526) = 59.826 Hz
  (X16: 59.524 Hz). VERA's time runs on average at 25.127 MHz, 0.51 % faster than an X16's
  25.000 MHz: PSG and PCM pitch +9 cents, PCM sample rate +0.51 %, VERA's audio rate 49,076 Hz
  (X16: 48,828 Hz). The YM2151 runs at the X16's 3.579545 MHz.
- PAL raster: VERA's clock never stops (25.1748 MHz, frames at 59.94 Hz, +0.70 %), no picture;
  registers, sound and interrupts work.
- The MEGA65's CIA timers count 17,062.5 phi2 pulses per NTSC frame on average (the frame
  generator: 65 per raster line pair, accumulator reset at every frame wrap), i.e. 1,020,783 Hz,
  not 1,022,727 Hz; PAL: 982,800 Hz. This is the stock MEGA65's behaviour. Derive CIA timer
  latches for X16 music rates from these figures.

## Sound

- VERA's PSG + PCM and the YM2151 are mixed as on the X16: 2 x (PSG + PCM) + YM.
- Both streams are resampled to the MEGA65's HDMI sample tick: 47,943 Hz at 40.5 MHz, 47,957 Hz at
  54 MHz (the stock MEGA65 counter; not exactly 48 kHz). VERA's stream is resampled at instants
  uniform in VERA's time, so its one-line stop does not modulate the sound, and its rate follows
  the tick.
- The sum goes through the limiter of the X16-compatible core (ceiling 29,204 = -1 dBFS, fast
  cut, slow recovery), then x LEVEL / 16, then is added to the MEGA65's sound with 20-bit
  saturation. At LEVEL 16 the extension's HDMI samples have the X16-compatible core's level by
  construction (same gain chain; not measured side by side).
- In silence the extension adds exactly 0.

## Differences from an X16 for a port

- Register page `$DF00` instead of `$9F00`: VERA at `$DF20`, YM2151 at `$DF40` / `$DF41`. Code that
  writes I/O addresses as numbers (including generated code) needs relocation.
- Read-modify-write: the 65C02 reads an absolute operand twice (read, read, write); the 45GS02
  reads once and writes once (`gs4510.vhdl`; a dummy write is made only for `$D019`). INC / DEC /
  shifts / TSB / TRB on DATA0 / DATA1, or on FX registers whose reads have side effects, give
  other results than on the X16. RMW on registers without read side effects behaves the same.
- 45GS02 specifics: `STZ` stores the Z register and `(zp)` is `(zp),Z`; keep Z = 0 in X16 code.
- VERA's SPI registers (`$DF3E` / `$DF3F`) exist, but no SD card is attached: MISO reads 1 (bytes
  `$FF`), the select and clock lines go nowhere.
- CTRL bit 7 resets VERA instead of reconfiguring it (VRAM and palette kept, see Registers).
- Picture: 59.826 Hz instead of 59.524 Hz, 40 black pixels on each side of the 640, NTSC raster
  required.
- Zero page and `$0200-$03FF`: the X16 KERNAL clears `$0000-$03FF` at reset (`ramtas`); BASIC 65
  leaves its own values there. X16 programs that rely on cleared memory must clear it.
- No X16 KERNAL, banked RAM / ROM registers at `$00` / `$01`, VIA or SMC. On the MEGA65, `$00` /
  `$01` are the CPU port.

## Build

Both K325T targets contain the extension (no build option). Builds and board tests so far are of
the Radxa target with the 54 MHz clock switch and without the module picture; the Luckfox target
and `K325T_LINUXFB=1` builds with the extension have not been built. The build command of the
bitstream in flash slot 0 is in the README.

Resources (routed, head `888a0ef6c`, placer directive `ExtraPostPlacementOpt`):

| figure | with the extension | known-good build without it (`e885bf3f3`) |
|---|---|---|
| LUT / FF | 75,909 / 56,393 | 71,927 / 52,015 |
| block RAM (RAMB36 of 445) | 368.5 | 321.5 |
| DSP | 167 | 153 |
| BUFGCTRL / MMCM | 16 / 6 | 14 / 5 |

The extension itself (`vera0`, hierarchical count): 4,674 LUT, 4,178 FF, 36 RAMB36 + 20 RAMB18,
14 DSP; of it VERA 2,071 LUT / 33 RAMB36 + 16 RAMB18 / 3 DSP, YM2151 1,172 LUT / 3 RAMB18.

Clock: 50 MHz x 18 / 35.75 = 3600/143 MHz (25.1748 MHz = 27 MHz x 400/429, so 800 VERA clocks
are one MEGA65 line) in an MMCM of its own; VERA runs on a BUFGCE copy of it. Every crossing to
the other clocks is a toggle handshake or a two-flip-flop synchroniser, bounded with
`set_max_delay -datapath_only 10` (`qmtech-k325t-cm4.xdc`, `-clksw.xdc`).

Timing of the same sources, placer directive varied (each build with its own version string):

| placer directive | cpu54 setup | cpu40 | clock81p | worst `vera_clk25` crossing |
|---|---|---|---|---|
| `EarlyBlockPlacement` | -0.004 ns (not met) | +6.163 | +0.554 | |
| `ExtraPostPlacementOpt` | +0.026 ns | +6.193 | +0.953 | +5.107 |
| `ExtraTimingOpt` | +0.054 ns | +6.221 | +1.118 | +4.774 |
| `Explore` | +0.013 ns | +6.180 | +1.195 | +5.108 |
| `ExtraNetDelay_high` | +0.037 ns | +6.204 | +1.273 | |

In the build that missed, the failing path was inside the CPU (instruction register to the chip
RAM write enable), as in builds without the extension. A rebuild with another version string can miss timing at 54 MHz;
then try another `K325T_PLACE`.

## Verification

Benches (Verilator; `src/vera65/sim/`):

- `h1`: the CPU-side adapter with VERA against the unmodified upstream VERA v48.0.1 as reference,
  20 scripts (registers, VRAM, FX modes, fuzz), checked for pin equality, every access arriving
  once at the right register, read data, and the end state of VRAM / palette / sprites. Gap sweep:
  1-2 clocks misdirect writes (failing control), 3-8 and 10 return stale reads in FX scripts, 12,
  16 and 24 equal the reference; production gap 12. CPU-paced runs at 40.5 and 54 MHz with gap 12: 20 of 20.
  Needs a checkout of `beniacm/x16-k325t` and of upstream VERA (variables in `h1/build.sh`).
- `h2`: the extension in a model of the board top. `measure` / `lock` (NTSC: every stop 800 clocks
  at VERA line 500; PAL: no stop), `picture` (VERA frames pixel-exact at x + 40, switch only
  between frames, reserved value 3 = VIC-IV, PAL never VERA), `pause` (register traffic across the
  stops: every access once, VRAM read-back equal), `ym` (back-to-back writes all reach IKAOPM, timer
  IRQ only while enabled), `off` (disabled: every request reaches slow_devices, picture identical,
  no sound, IRQ masked), `lastx` (board sample tick modelled exactly, 2 s at 40.5 and 54 MHz: every
  tick gets exactly one new value, no FIFO refill), `level` (LEVEL 16 = 16 x the limiter output;
  full-scale input limited at 29,204), `audio` (writes the output stream for `audio_error.py`).
  All PASS on this head.
- Recorded as failed: the sound error-signal test (`audio_error.py`: output minus VERA's own stream
  ideally resampled, frame-rate lines <= +6 dB) failed 2 of 3 signals; the ungated reference
  exceeded the criterion too, and no frame-rate mechanism was found in the error. A first comb test
  ran on a mixer with a sign error (since fixed) and is void.

On the board (Radxa target, 40.5 MHz unless stated, HDMI captured):

- Extension off: BASIC screen and `$DF40-$DF4F` (all `$00`) as without the extension; regression
  set as the known-good build (BASIC loop 3.2035 / 2.4013 s at 40.5 / 54 MHz, instruction timing
  inside the control's run-to-run range, raster split, RAM tests, DMA / SID / OPL pitch).
- Registers: ID `$56`, VERSION `$02`, LEVEL `$10`, STATUS `$03` in NTSC and `$00` in PAL, `$07`
  with PICTURE = 1; setting bit 2 by read-modify-write keeps the 54 MHz bit; reset clears bit 2.
- Picture: a 320x240 8 bpp bitmap at 2x shown centred with black sides; PICTURE toggled every frame
  for 4 s: 8 captured frames, each entirely VIC-IV or entirely VERA, none torn; PAL: VIC-IV.
- Interrupts: VSYNC 3,590 and LINE 3,590 in 60 s (59.83 Hz). An earlier 20 s run counted one LINE
  too many (59.90 Hz, failed its criterion; candidate cause in that program: interrupts pending
  before the count started; the 60 s program acknowledges them first).
- Sound: PSG sawtooth 442.18 Hz (expected 439.95 x 1.0051 = 442.2), YM2151 439.93 Hz, PCM burst
  191.70 Hz for 0.334 s; LEVEL 8 gives x 0.5002 of LEVEL 16, LEVEL 0 silence; silence adds 0
  (the capture's idle level of -945 is the MEGA65's own and is the same without the extension).
- Continuous tone (triangle + YM2151, LEVEL 16, NTSC): 660 s at 40.5 MHz and 180 s at 54 MHz
  without a click. An earlier build produced clicks (3 in 20 s: torn samples at the last clock
  crossing); the sample-tick design above replaced that path.

## Known limits

- The 54 MHz margin is thin (table above); one placement missed by 4 ps.
- Mute episodes on HDMI captures: the sound ramps to silence and back over about 0.33 s, once in
  each 660 s capture with the extension and once in a capture of the core without it. Not seen in
  51 minutes of captures of the X16-compatible core (mostly short files). Whether the board or the capture device causes
  it is open.
- Not tested: the Luckfox target, `K325T_LINUXFB=1` with the extension, VERA output modes 2 and 3,
  CTRL bit 7, the SPI registers.
- A future option (not built): a faster CPU access mode; VERA's internal pipeline accepts a data
  write every 2 clocks, but bus traffic then takes render slots from the picture.

## Minimal example

Assembled (acme 0.97: `acme veramin.a65`), not run in this form. It is a reduced version of the
board test program whose enable, picture and disable phases ran on the board. Load and `RUN` it
in BASIC 65; it shows a 320x240 pattern for 256 frames and returns to BASIC.

```
!cpu m65
!to "veramin.prg", cbm
VERA = $df20
ADDR_L = VERA+0 : ADDR_M = VERA+1 : ADDR_H = VERA+2 : DATA0 = VERA+3 : CTRL = VERA+5
DC_VIDEO = VERA+9 : DC_HSCALE = VERA+10 : DC_VSCALE = VERA+11
L1_CONFIG = VERA+$14 : L1_MAPBASE = VERA+$15 : L1_TILEBASE = VERA+$16
PICTURE = $df42 : STATUS = $df43 : ID = $df45
ptr = $fb                                   ; 32-bit pointer to $FFD71F1

        * = $2001
        !word bas_end, 10
        !byte $fe, $02, $30, $3a, $9e       ; 10 BANK0:SYS8224
        !text "8224"
        !byte 0
bas_end !word 0
        !fill $2020 - *, 0
        sei
        lda #$47 : sta $d02f : lda #$53 : sta $d02f   ; MEGA65 I/O personality
        lda #0 : tab : ldz #0
        lda $d629 : cmp #$62 : lbne done              ; K325T only
        lda #$f1 : sta ptr : lda #$71 : sta ptr+1 : lda #$fd : sta ptr+2 : lda #$0f : sta ptr+3
        lda [ptr],z : sta xctl2_old
        ora #$04 : sta [ptr],z                        ; extension on (read-modify-write)
        lda [ptr],z : and #$04 : lbeq restore
        lda ID : cmp #$56 : lbne restore
        lda $d06f : sta d06f_old : ora #$80 : sta $d06f   ; NTSC
-       lda STATUS : and #$01 : beq -                 ; wait for the lock (no time-out here)
        lda #0 : sta CTRL : sta ADDR_L : sta ADDR_M
        lda #$10 : sta ADDR_H                         ; VRAM $00000, increment 1
        ldy #0
--      ldx #0
-       txa : sta tmp : tya : eor tmp : sta DATA0 : inx : bne -   ; pixels 0-255
        ldx #64
-       tya : sta DATA0 : dex : bne -                 ; pixels 256-319
        iny : cpy #240 : bne --
        lda #$07 : sta L1_CONFIG                      ; layer 1: bitmap, 8 bpp
        lda #0 : sta L1_TILEBASE : sta L1_MAPBASE     ; at VRAM 0, 320 wide
        lda #$40 : sta DC_HSCALE : sta DC_VSCALE      ; 2x
        lda #$21 : sta DC_VIDEO                       ; output mode 1 (VGA), layer 1 on
        lda #1 : sta PICTURE                          ; VERA from the next frame
        ldx #0                                        ; 256 frames
frame   lda #$80
-       cmp $d012 : bne -
-       cmp $d012 : beq -
        dex : bne frame
        lda #0 : sta PICTURE                          ; VIC-IV again
-       lda STATUS : and #$04 : bne -
        lda d06f_old : sta $d06f
restore lda [ptr],z : and #$fb : sta tmp
        lda xctl2_old : and #$04 : ora tmp : sta [ptr],z  ; bit 2 as found
done    cli
        rts
tmp        !byte 0
xctl2_old  !byte 0
d06f_old   !byte 0
```

## Licences

- `src/vera65/vera/`: VERA RTL, MIT, (c) 2022 Frank van den Hoef (`src/vera65/vera/LICENSE`); the
  same files as `vera/rtl/` of the X16-compatible core `beniacm/x16-k325t` (its
  `doc/vera_port.md` lists the changes against upstream v48.0.1); its `vera_cpu_port.v` is
  replaced here by `vera65_bus.v`.
- `src/vera65/ikaopm/`: IKAOPM, BSD 2-Clause, (c) 2022 Raki (`src/vera65/ikaopm/LICENSE`),
  unmodified.
- The rest of `src/vera65/`: as the fork.
