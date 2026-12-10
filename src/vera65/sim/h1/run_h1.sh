#!/bin/bash
# H1: build and run every configuration, then compare (about 40 minutes on 3 cores).
#   OUT=<dir>   results; LANES=<n> parallel runs [3]
#   CPU_GAP=<n> the adapter GAP of the CPU-paced runs (the production value) [12]
# Runs: intrinsic GAP 32 (baseline fingerprints); intrinsic GAP 1..8 (minimum-spacing sweep;
# GAP 1 = the spacing removed = failing control); CPU-paced (pixelclock stage + synchronisers) at
# 40.5 and 54 MHz, two clk25 phases, script gaps and gap 0; CPU-paced with GAP 1 (information).
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
: "${OUT:?OUT= result directory}"
LANES="${LANES:-3}"; CPU_GAP="${CPU_GAP:-12}"
mkdir -p "$OUT"
build() { [ -x "$OUT/h1_$3" ] || OUT="$OUT" GAP=$1 REQ_SYNC=$2 TAG=$3 "$HERE/build.sh" > "$OUT/build_$3.log" 2>&1; }
for g in 1 2 3 4 5 6 7 8 32; do build $g 0 i$g; done
build "$CPU_GAP" 1 g$CPU_GAP
build 1 1 g1
JOBS="$OUT/jobs.txt"; : > "$JOBS"
for g in 32 1 2 3 4 5 6 7 8; do echo "i$g H1_MODE=intrinsic" >> "$JOBS"; done
for mhz in 40 54; do
    for ph in 0 1000; do echo "g$CPU_GAP H1_MODE=cpu H1_CPU_MHZ=$mhz H1_PHASE25=$ph" >> "$JOBS"; done
    echo "g$CPU_GAP H1_MODE=cpu H1_CPU_MHZ=$mhz H1_GAP0=1" >> "$JOBS"
    echo "g1 H1_MODE=cpu H1_CPU_MHZ=$mhz H1_GAP0=1" >> "$JOBS"
done
run1() {
    local tag=$1; shift
    local name="$tag$(echo "$*" | tr -d ' ' | sed 's/H1_MODE=//;s/H1_CPU_MHZ=/_c/;s/H1_PHASE25=/_ph/;s/H1_GAP0=1/_gap0/')"
    mkdir -p "$OUT/trace/$name"
    env "$@" H1_TRACE_OUT="$OUT/trace/$name" nice -n 19 "$OUT/h1_$tag" > "$OUT/run_$name.txt" 2>&1 || true
    tail -1 "$OUT/run_$name.txt"
}
export -f run1; export OUT
xargs -P "$LANES" -L 1 bash -c 'run1 "$@"' _ < "$JOBS"
python3 "$HERE/h1_compare.py" "$OUT/run_i32intrinsic.txt" "$OUT"/run_*.txt | tee "$OUT/compare.txt"
