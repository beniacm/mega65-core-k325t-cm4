#!/usr/bin/env python3
"""audio_comb.py -- frame-rate comb test of the extension's sound (h2 'audio' runs, standard library only).
usage: audio_comb.py REF.txt RUN.txt [RUN.txt ...]   (one sample per line, 48 kHz, the core's mixer input)
A PSG triangle tone is held; VERA's clock stops one line per MEGA65 frame (59.826 Hz).  For each file:
the tone frequency f0 (peak search), then the level (dB relative to the tone) of
  comb lines   f0 +- k * 59.826 Hz and 3 f0 +- k * 59.826 Hz, k = 1..4
  floor        the same offsets + 0.5 * 59.826 Hz (between the lines)
with a 4-term Blackman-Harris window over the last 65536 samples.
Criteria (fixed before the runs): a gated run passes when its highest comb line is not more than 3 dB above
the REFERENCE's highest floor value; the failing control must exceed that floor by at least 20 dB."""
import math
import sys

FR = 27e6 / (858 * 526)          # 59.826 Hz
FS = 48000.0
N = 65536


def load(fn):
    x = [float(int(l)) for l in open(fn) if l.strip()]
    x = [v - 1048576 if v >= 524288 else v for v in x]     # the bench writes the 20-bit value unsigned
    return x[-N:]


def window(x):
    a0, a1, a2, a3 = 0.35875, 0.48829, 0.14128, 0.01168
    n = len(x)
    return [x[i] * (a0 - a1 * math.cos(2 * math.pi * i / (n - 1)) + a2 * math.cos(4 * math.pi * i / (n - 1))
                    - a3 * math.cos(6 * math.pi * i / (n - 1))) for i in range(n)]


def power(xw, f):
    # Goertzel
    w = 2 * math.pi * f / FS
    c = 2 * math.cos(w)
    s1 = s2 = 0.0
    for v in xw:
        s0 = v + c * s1 - s2
        s2, s1 = s1, s0
    return s1 * s1 + s2 * s2 - c * s1 * s2


def analyse(fn):
    x = load(fn)
    m = sum(x) / len(x)
    xw = window([v - m for v in x])
    # tone: coarse then fine peak search around 1 kHz
    best = max((power(xw, f), f) for f in [900 + i * 2.0 for i in range(101)])
    lo = best[1] - 2
    best = max((power(xw, f), f) for f in [lo + i * 0.05 for i in range(81)])
    p0, f0 = best
    def db(p):
        return 10 * math.log10(max(p, 1e-30) / p0)
    comb, floor = [], []
    for h in (1, 3):
        for k in range(1, 5):
            for sgn in (-1, 1):
                comb.append(db(power(xw, h * f0 + sgn * k * FR)))
                floor.append(db(power(xw, h * f0 + sgn * (k + 0.5) * FR)))
    return f0, max(comb), max(floor), comb


ref = analyse(sys.argv[1])
print(f"{sys.argv[1]}: tone {ref[0]:.2f} Hz, highest comb line {ref[1]:.1f} dBc, highest floor {ref[2]:.1f} dBc (REFERENCE)")
rc = 0
for fn in sys.argv[2:]:
    f0, cmax, fmax, comb = analyse(fn)
    over = cmax - ref[2]
    print(f"{fn}: tone {f0:.2f} Hz, highest comb line {cmax:.1f} dBc ({over:+.1f} dB against the reference floor), "
          f"highest floor {fmax:.1f} dBc; lines: " + " ".join(f"{c:.0f}" for c in comb))
print("criteria: gated run <= +3 dB, control >= +20 dB")
