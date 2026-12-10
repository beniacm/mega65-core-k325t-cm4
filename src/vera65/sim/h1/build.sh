#!/bin/bash
# Build the H1 bench (h1.cpp): upstream VERA (reference) + the extension's CPU side and VERA RTL.
#   OUT=<dir>             build / result directory                                [required]
#   GAP=<n> STROBE=<n>    vera65_bus parameters                                   [12, 1]
#   REQ_SYNC=0|1          1: CPU-paced bench (pixelclock stage + synchroniser); 0: intrinsic [1]
#   TAG=<name>            binary suffix                                            [0]
#   VARIANT=turbo         the turbo access mode's RTL (h1t_dut.v: vera65_turbo + vera_top_t, turbo unused)
# Read-only inputs from the X16-compatible core's repository (x16-k325t) and an unmodified upstream
# VERA checkout, as its sim/vdiff uses them:
#   X16_REPO       a checkout of the X16-compatible core's repository (x16-k325t)    [required]
#   VERA_UPSTREAM  fpga/source of X16Community/vera-module v48.0.1 (6e8bea68a5a0)     [required]
#   YOSYS_SHARE    share/yosys of an installed yosys (iCE40 simulation models)
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
RTL="$(cd "$HERE/../.." && pwd)"
: "${OUT:?OUT= result directory}"
: "${X16_REPO:?X16_REPO= x16-k325t checkout}"
: "${VERA_UPSTREAM:?VERA_UPSTREAM= vera-module v48.0.1 fpga/source}"
: "${YOSYS_SHARE:=/opt/oss-cad-suite/share/yosys}"
GAP="${GAP:-12}"; STROBE="${STROBE:-1}"; REQ_SYNC="${REQ_SYNC:-1}"; TAG="${TAG:-0}"
mkdir -p "$OUT"
if [ ! -f "$OUT/ice40_models.v" ]; then
    python3 -I "$X16_REPO/sim/ref/extract_ice40_models.py" "$YOSYS_SHARE/ice40/cells_sim.v" "$OUT/ice40_models.v"
fi
# R1 (x16-k325t doc/vera_port.md): the reference's composer.v with its one blocking assignment in
# a clocked block made non-blocking (synthesis-identical, removes a simulation race)
mkdir -p "$OUT/ref_fix"
sed 's/always @(posedge clk) display_active = hactive \&\& vactive;/always @(posedge clk) display_active <= hactive \&\& vactive;/' \
    "$VERA_UPSTREAM/graphics/composer.v" > "$OUT/ref_fix/composer.v"
[ "$(diff "$VERA_UPSTREAM/graphics/composer.v" "$OUT/ref_fix/composer.v" | grep -c '^>')" = 1 ] || { echo "R1 patch did not apply"; exit 1; }
REF_SRCS="$(cd "$VERA_UPSTREAM" && find . -name '*.v' -not -path './sim/*' -not -path './generated/*' \
             -not -path './audio/sim/*' -not -path './spi/sim/*' -not -path './graphics/composer.v' | sort | sed "s|^\.|$VERA_UPSTREAM|")
  $OUT/ref_fix/composer.v
  $VERA_UPSTREAM/generated/palette_ram/rtl/palette_ram.v
  $VERA_UPSTREAM/generated/sprite_ram/rtl/sprite_ram.v
  $X16_REPO/sim/ref/ice40_prims.v
  $OUT/ice40_models.v"
DUT_SRCS="$(find "$RTL/vera/rtl" -name '*.v' | sort) $RTL/vera65_bus.v $HERE/h1_dut.v"
if [ "${VARIANT:-}" = turbo ]; then   # the turbo access mode's RTL, turbo never used (h1t_dut.v)
    DUT_SRCS="$(find "$RTL/vera/rtl" -name '*.v' | sort) $RTL/vera_t/vera_top_t.v $RTL/vera_t/vram_if_t.v $RTL/vera_t/main_ram_t.v $RTL/vera65_bus.v $RTL/vera65_turbo.v $HERE/h1t_dut.v"
fi
VFLAGS="--cc -O3 --x-assign 0 --x-initial 0 -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD
        --no-timing --pins-inout-enables -CFLAGS -O2 --build -j 1"
if [ ! -f "$OUT/obj_ref/Vref__ALL.a" ]; then
    nice -n 19 verilator $VFLAGS --top-module top --prefix Vref --Mdir "$OUT/obj_ref" $REF_SRCS
fi
cd "$RTL/vera/rtl"   # palette_ram.mem
nice -n 19 verilator $VFLAGS -GGAP=$GAP -GSTROBE=$STROBE -GREQ_SYNC=$REQ_SYNC --top-module h1_dut --prefix Vdut \
    --Mdir "$OUT/obj_dut_$TAG" $DUT_SRCS
VR="$(verilator --getenv VERILATOR_ROOT)"
nice -n 19 g++ -O2 -std=c++17 -I"$OUT/obj_ref" -I"$OUT/obj_dut_$TAG" -I"$VR/include" -I"$VR/include/vltstd" -I"$HERE" \
    "$HERE/h1.cpp" "$OUT/obj_ref/Vref__ALL.a" "$OUT/obj_dut_$TAG/Vdut__ALL.a" \
    "$OUT/obj_dut_$TAG/libverilated.a" -lpthread -latomic -o "$OUT/h1_$TAG"
echo "built $OUT/h1_$TAG (GAP=$GAP STROBE=$STROBE REQ_SYNC=$REQ_SYNC)"
