#!/bin/bash
# Build the H4 bench (h4.cpp + h4_top.v around vera65_ext; turbo access mode).
#   OUT=<dir> [required]   TAG=<name> [0]
#   N_W / N_R / N_FX / N_CTRL / N_SPI: turbo spacing (vera65_ext T_N_*; other than 2 / 4 / 9 / 2 / 2 only for
#   the failing controls)   DEFS="-DVERA65_CTL_NO_PORTB ..." control defines
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
RTL="$(cd "$HERE/../.." && pwd)"
: "${OUT:?OUT= result directory}"
TAG="${TAG:-0}"
GEN="-GT_N_W=${N_W:-2} -GT_N_R=${N_R:-4} -GT_N_FX=${N_FX:-9} -GT_N_CTRL=${N_CTRL:-2} -GT_N_SPI=${N_SPI:-2}"
mkdir -p "$OUT"
SRCS="$(find "$RTL/vera/rtl" "$RTL/ikaopm" -name '*.v' | sort) $RTL/vera_t/vera_top_t.v $RTL/vera_t/vram_if_t.v $RTL/vera_t/main_ram_t.v \
      $RTL/vera65_ext.v $RTL/vera65_bus.v $RTL/vera65_turbo.v $RTL/vera65_ym.v $RTL/vera65_rs.v $RTL/vera65_limiter.v \
      $RTL/vera65_gate.v $RTL/vera65_fir_ym_rom.v $RTL/vera65_fir_vera_rom.v $HERE/h4_top.v"
cd "$RTL/vera/rtl"   # palette_ram.mem
nice -n 19 verilator --cc -O3 --x-assign 0 --x-initial 0 -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD --no-timing \
    -DVERA65_SIM ${DEFS:-} $GEN --top-module h4_top --prefix Vh4 --Mdir "$OUT/obj_h4_$TAG" \
    -CFLAGS "-O2 -I$HERE/../h1" --build -j 1 $SRCS "$HERE/h4.cpp" --exe -o "$OUT/h4_$TAG" > "$OUT/build_h4_$TAG.log" 2>&1
cp "$OUT/obj_h4_$TAG/h4_$TAG" "$OUT/h4_$TAG" 2>/dev/null || true
rm -rf "$OUT/obj_h4_$TAG"
echo "built $OUT/h4_$TAG ($GEN ${DEFS:-})"
