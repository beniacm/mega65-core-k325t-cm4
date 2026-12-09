#!/usr/bin/env python3
"""Summarise H1 runs: per script PASS/FAIL and the timing-independent fingerprint (masked read
sequence + end state of video RAM / palette / sprite attributes) against a baseline run.
usage: h1_compare.py BASELINE.txt RUN.txt [RUN.txt ...]
A run is good when every script PASSes (pins, monitor, read data) AND every fingerprint equals the
baseline's.  The baseline is the intrinsic run at a generous spacing (GAP 32)."""
import re
import sys

LINE = re.compile(r"^(\S+)\s+(.*?): (\d+) clk25.*fingerprint reads (\d+) ([0-9a-f]+) state ([0-9a-f]+) -> (PASS|FAIL) "
                  r"\(pins (\d+), monitor (\d+), reads (\d+)\)")
COST = re.compile(r"^  cost (\S+) write cycles:(.*) \| read cycles:(.*) \| (\d+) CPU cycles")


def load(fn):
    res, cost = {}, {}
    for ln in open(fn):
        m = LINE.match(ln)
        if m:
            res[m.group(1)] = dict(cfg=m.group(2), fp=(m.group(4), m.group(5), m.group(6)), verdict=m.group(7),
                                   pins=int(m.group(8)), mon=int(m.group(9)), rd=int(m.group(10)))
        m = COST.match(ln)
        if m:
            cost[m.group(1)] = (m.group(2).strip(), m.group(3).strip())
    return res, cost


def hist(s):
    h = {}
    for tok in s.split():
        if ':' in tok:
            k, v = tok.split(':')
            h[int(k)] = h.get(int(k), 0) + int(v)
    return h


base, _ = load(sys.argv[1])
allgood = True
for fn in sys.argv[2:]:
    res, cost = load(fn)
    bad = []
    for name, b in base.items():
        r = res.get(name)
        if r is None:
            bad.append(f"{name}: not run")
            continue
        why = []
        if r['verdict'] != 'PASS':
            why.append(f"pins {r['pins']} monitor {r['mon']} reads {r['rd']}")
        if r['fp'] != b['fp']:
            why.append("fingerprint differs" + (" (reads)" if r['fp'][1] != b['fp'][1] else "") +
                       (" (state)" if r['fp'][2] != b['fp'][2] else ""))
        if why:
            bad.append(f"{name}: " + ", ".join(why))
    cfg = next(iter(res.values()))['cfg'] if res else '?'
    wsum, rsum = {}, {}
    for w, rr in cost.values():
        for k, v in hist(w).items():
            wsum[k] = wsum.get(k, 0) + v
        for k, v in hist(rr).items():
            rsum[k] = rsum.get(k, 0) + v
    def fmt(h):
        if not h:
            return "-"
        n = sum(h.values())
        return f"min {min(h)} max {max(h)} mean {sum(k * v for k, v in h.items()) / n:.2f} (n {n})"
    good = not bad and len(res) == len(base)
    allgood &= good
    print(f"{fn}: {cfg}: {'GOOD' if good else 'BAD'} ({len(res)} scripts, {len(bad)} bad)")
    if cost:
        print(f"    access cost in CPU cycles: write {fmt(wsum)}; read {fmt(rsum)}")
    for b in bad[:25]:
        print("    " + b)
sys.exit(0 if allgood else 1)
