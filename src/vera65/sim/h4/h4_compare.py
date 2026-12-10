#!/usr/bin/env python3
"""h4_compare.py FPBASE[,FPBASE2...] REGSBASE RUN.txt...  -- per run: GOOD when every script PASSes, its
fingerprint (masked read values + end state of video RAM / palette / sprite attributes) equals the baseline's
and its VERA register-state hash equals REGSBASE's.  Fingerprint baselines are merged in the order given
(first file wins): H1's intrinsic GAP 32 run for the H1 scripts, an H4 run with TURBO = 0 for h4's own."""
import re, sys
LINE = re.compile(r"^(\S+)\s+(.*?): (\d+) clk25.*fingerprint reads (\d+) ([0-9a-f]+) state ([0-9a-f]+) -> (PASS|FAIL) "
                  r"\(pins (\d+), monitor (\d+), reads (\d+)\)")
REGS = re.compile(r"^  regs (\S+) ([0-9a-f]+) gated (\d+) time_ns (\d+)")


def load(fn):
    res, regs = {}, {}
    for ln in open(fn):
        m = LINE.match(ln)
        if m:
            res[m.group(1)] = dict(cfg=m.group(2), fp=(m.group(4), m.group(5), m.group(6)), v=m.group(7),
                                   detail=f"monitor {m.group(9)} reads {m.group(10)}")
        m = REGS.match(ln)
        if m:
            regs[m.group(1)] = (m.group(2), int(m.group(3)))
    return res, regs


base = {}
for fn in sys.argv[1].split(","):
    for n, r in load(fn)[0].items():
        base.setdefault(n, r)
_, rbase = load(sys.argv[2])
allgood = True
for fn in sys.argv[3:]:
    res, regs = load(fn)
    bad = []
    for n in rbase:
        r = res.get(n)
        if r is None:
            bad.append(f"{n}: not run"); continue
        why = []
        if r['v'] != 'PASS': why.append(r['detail'])
        b = base.get(n)
        if b is None: why.append("no fingerprint baseline")
        elif r['fp'] != b['fp']:
            why.append("fingerprint differs" + (" (reads)" if r['fp'][1] != b['fp'][1] else "") + (" (state)" if r['fp'][2] != b['fp'][2] else ""))
        if n not in regs or regs[n][0] != rbase[n][0]: why.append("regs differ")
        if why: bad.append(f"{n}: " + ", ".join(why))
    good = not bad and len(res) == len(rbase)
    allgood &= good
    cfg = next(iter(res.values()))['cfg'] if res else '?'
    gated = sum(v[1] for v in regs.values())
    print(f"{fn}: {cfg}: {'GOOD' if good else 'BAD'} ({len(res)} scripts, {len(bad)} bad; gated clk25 {gated})")
    for x in bad[:25]: print("    " + x)
sys.exit(0 if allgood else 1)
