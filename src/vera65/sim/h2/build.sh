#!/bin/bash
# Build the H2 bench (h2.cpp + h2_top.v around vera65_ext).
#   OUT=<dir> [required]   TAG=<name> [0]   HOLD_K / REL_R: vera65_ext parameters   DEFS="-DX ..." extra defines
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
RTL="$(cd "$HERE/../.." && pwd)"
: "${OUT:?OUT= result directory}"
TAG="${TAG:-0}"; GEN=""; [ -n "$HOLD_K" ] && GEN="$GEN -GHOLD_K=$HOLD_K"; [ -n "$REL_R" ] && GEN="$GEN -GREL_R=$REL_R"
mkdir -p "$OUT"
SRCS="$(find "$RTL/vera/rtl" "$RTL/ikaopm" -name '*.v' | sort) $RTL/vera_t/vera_top_t.v $RTL/vera_t/vram_if_t.v $RTL/vera_t/main_ram_t.v $RTL/vera65_ext.v $RTL/vera65_bus.v $RTL/vera65_turbo.v $RTL/vera65_ym.v \
      $RTL/vera65_rs.v $RTL/vera65_limiter.v $RTL/vera65_gate.v $RTL/vera65_fir_ym_rom.v $RTL/vera65_fir_vera_rom.v $HERE/h2_top.v"
cd "$RTL/vera/rtl"   # palette_ram.mem
nice -n 19 verilator --cc -O3 --x-assign 0 --x-initial 0 -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD --no-timing \
    -DVERA65_SIM $DEFS $GEN --top-module h2_top --prefix Vh2 --Mdir "$OUT/obj_h2_$TAG" \
    -CFLAGS -O2 --build -j 1 $SRCS "$HERE/h2.cpp" --exe -o "$OUT/h2_$TAG" > "$OUT/build_h2_$TAG.log" 2>&1
cp "$OUT/obj_h2_$TAG/h2_$TAG" "$OUT/h2_$TAG" 2>/dev/null || true
echo "built $OUT/h2_$TAG ($GEN $DEFS)"
