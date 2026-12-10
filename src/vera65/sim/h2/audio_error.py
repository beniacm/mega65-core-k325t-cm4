#!/usr/bin/env python3
"""audio_error.py -- error-signal test of the extension's sound path (h2 'audio' runs; standard library only).
usage: audio_error.py RUN.txt MODE [RUN.txt MODE ...]    MODE = ntsc (VERA's clock stops one line per frame)
                                                          or pal (VERA ungated); MODE:lo:hi limits the
                                                          delay search (VERA samples; a periodic tone aliases)
RUN.txt: the 48 kHz output (what the core's mixer receives); RUN.txt.raw: VERA's own samples, one per
VERA sample period of VERA's time.  The ideal output is VERA's stream resampled at the exact ratio
(VERA samples per output sample: ntsc 19687500/37609/512, pal 75000/143/512) with a 96-tap Kaiser
windowed sinc; delay and gain are fitted.  e = output - ideal over the last 65536 samples (4-term
Blackman-Harris window).  Reported per run: the tone f0, the highest frame-rate line of e at f0 +- k *
59.826 Hz (k = 1..4) and its level above the median of e's spectrum over f0 +- 300 Hz (1 Hz steps).
Criteria (lead, fixed 2026-12-10 before the runs): gated (ntsc) run <= +6 dB; the unbuffered control
>= +20 dB; the ungated reference (pal) is shown as the path's own error floor."""
import math
import sys

FR = 27e6 / (858 * 526)
FS = 48000.0
N = 65536
TAPS = 96
BETA = 9.0


def i0(x):
    s, t, k = 1.0, 1.0, 1
    while t > 1e-12 * s:
        t *= (x / (2 * k)) ** 2
        s += t
        k += 1
    return s


def load(fn, bits):
    x = []
    for l in open(fn):
        l = l.strip()
        if not l:
            continue
        v = int(l) & ((1 << bits) - 1)
        if v >= 1 << (bits - 1):
            v -= 1 << bits
        x.append(float(v))
    return x


def kernel(frac, fc):
    # taps for position (integer part handled outside) frac in [0,1): h(j - frac), j = -TAPS/2+1 .. TAPS/2
    out = []
    for j in range(-TAPS // 2 + 1, TAPS // 2 + 1):
        t = j - frac
        w = i0(BETA * math.sqrt(max(0.0, 1 - (t / (TAPS / 2)) ** 2))) / i0(BETA)
        s = 2 * fc * (1.0 if t == 0 else math.sin(math.pi * 2 * fc * t) / (math.pi * 2 * fc * t))
        out.append(s * w)
    return out


KCACHE = {}


def interp(r, pos, fc):
    i = math.floor(pos)
    frac = pos - i
    q = round(frac * 1024)
    if q == 1024:
        i += 1
        q = 0
    key = (q, fc)
    k = KCACHE.get(key)
    if k is None:
        k = kernel(q / 1024.0, fc)
        g = sum(k)
        k = [v / g for v in k]
        KCACHE[key] = k
    s = 0.0
    base = i - TAPS // 2 + 1
    if base < 0 or base + TAPS > len(r):
        return None
    for j in range(TAPS):
        s += k[j] * r[base + j]
    return s


def window(x):
    a0, a1, a2, a3 = 0.35875, 0.48829, 0.14128, 0.01168
    n = len(x)
    return [x[i] * (a0 - a1 * math.cos(2 * math.pi * i / (n - 1)) + a2 * math.cos(4 * math.pi * i / (n - 1))
                    - a3 * math.cos(6 * math.pi * i / (n - 1))) for i in range(n)]


def power(xw, f):
    w = 2 * math.pi * f / FS
    c = 2 * math.cos(w)
    s1 = s2 = 0.0
    for v in xw:
        s0 = v + c * s1 - s2
        s2, s1 = s1, s0
    return s1 * s1 + s2 * s2 - c * s1 * s2


def analyse(fn, mode):
    lo_d, hi_d = -60, 1
    if ':' in mode:                                   # mode:lo:hi -- delay search range (a periodic tone has aliases)
        mode, a, b = mode.split(':')
        lo_d, hi_d = int(a), int(b)
    y = load(fn, 20)
    r = load(fn + '.raw', 18)
    R = (19687500 / 37609 / 512) if mode == 'ntsc' else (75000 / 143 / 512)
    fc = 0.45                                         # cutoff in units of VERA's sample rate
    # the two files start at the same instant: output n is at VERA position p0 + n * R; fit p0 and gain
    seg = range(len(y) - N - 2700, len(y) - N - 2200)
    def fit(p0):
        a = b = c = 0.0
        for n in seg:
            v = interp(r, p0 + n * R, fc)
            if v is None:
                return None
            a += v * y[n]; b += v * v
        g = a / b if b else 0.0
        err = sum((y[n] - g * interp(r, p0 + n * R, fc)) ** 2 for n in seg)
        return err, g
    best = None
    for p in [float(i) for i in range(lo_d, hi_d + 1)]:
        f = fit(p)
        if f and (best is None or f[0] < best[0]):
            best = (f[0], f[1], p)
    lo = best[2] - 1.0
    for p in [lo + i * 0.05 for i in range(41)]:
        f = fit(p)
        if f and f[0] < best[0]:
            best = (f[0], f[1], p)
    lo = best[2] - 0.05
    for p in [lo + i * 0.0025 for i in range(41)]:
        f = fit(p)
        if f and f[0] < best[0]:
            best = (f[0], f[1], p)
    _, g, p0 = best
    idx = range(len(y) - N - 200, len(y) - 200)        # VERA's stream must cover the interpolation
    e = []
    yy = []
    for n in idx:
        v = interp(r, p0 + n * R, fc)
        if v is None:
            v = 0.0
        e.append(y[n] - g * v)
        yy.append(y[n])
    ew = window(e)
    yw = window(yy)
    # tone
    ys = window(yy[:8192])
    cand = max((power(ys, f), f) for f in [50 + i * 5.0 for i in range(1000)])
    lo = cand[1] - 6
    p0w, f0 = max((power(yw, f), f) for f in [lo + i * 0.1 for i in range(121)])
    spec = [power(ew, f0 - 300 + i) for i in range(601)]
    med = sorted(spec)[300]
    lines = []
    for k in range(1, 5):
        for sg in (-1, 1):
            lines.append(10 * math.log10(max(power(ew, f0 + sg * k * FR), 1e-30) / med))
    rms_y = math.sqrt(sum(v * v for v in yy) / len(yy))
    rms_e = math.sqrt(sum(v * v for v in e) / len(e))
    return f0, max(lines), lines, 20 * math.log10(max(rms_e, 1e-9) / rms_y), p0, g


for i in range(1, len(sys.argv), 2):
    fn, mode = sys.argv[i], sys.argv[i + 1]
    f0, mx, lines, erel, p0, g = analyse(fn, mode)
    print(f"{fn} ({mode}): tone {f0:.1f} Hz, delay {p0:.2f} VERA samples, gain {g:.3f}, error rms {erel:.1f} dB rel. output; "
          f"highest frame-rate line {mx:+.1f} dB over the median; lines " + " ".join(f"{v:+.0f}" for v in lines))
    sys.stdout.flush()
