#!/usr/bin/env python3
"""Scratch (uncommitted): why did a given line not snap? Replicates the snap decision."""
import json
import re
import sys

sys.path.insert(0, "server/tools")
from reconcile_timeline import (  # noqa: E402
    coverage, norm, parse_srt, ASSOC_TOL, SNAP_COVERAGE, SNAP_GAIN, SNAP_MIN_MOVE,
    SNAP_MAX_RATE, SNAP_OVERLAP_TOL,
)

aligned, words_path, duration = sys.argv[1], sys.argv[2], float(sys.argv[3])
want = [int(x) for x in sys.argv[4].split(",")]

cues = [c for c in parse_srt(aligned) if c["text"].strip() != "{{Music}}"]
words = json.load(open(words_path, encoding="utf-8"))

accepted_end = 0.0
for i, c in enumerate(cues, 1):
    line = norm(c["text"])
    next_start = cues[i]["start"] if i < len(cues) else duration
    cand = [w for w in words
            if min(c["start"], accepted_end) - ASSOC_TOL <= w["start"] < next_start + ASSOC_TOL]
    best = (0.0, None, None)
    if cand and len(line) >= 6:
        k = max(2, round(len(line) / 5))
        found = []
        for a in range(len(cand)):
            for ln in range(max(1, k - 3), k + 4):
                if a + ln > len(cand):
                    break
                sc = coverage(line, "".join(x["n"] for x in cand[a:a + ln]))
                found.append((sc, cand[a]["start"], cand[a + ln - 1]["end"]))
        if found:
            top = max(f[0] for f in found)
            near = [f for f in found if f[0] >= top - 0.02]
            best = min(near, key=lambda f: abs(f[1] - c["start"]))
    sc, bs, be = best
    inside = [w for w in words if w["start"] >= c["start"] - 0.05 and w["start"] < c["end"]]
    cur = coverage(line, "".join(x["n"] for x in inside))
    fire = False
    if bs is not None:
        gain = sc > cur + SNAP_GAIN
        tie = cur < 0.95 and sc >= SNAP_COVERAGE and abs(sc - cur) <= 0.05
        rate_ok = (be - bs) >= len(line) / SNAP_MAX_RATE
        fire = (sc >= SNAP_COVERAGE and (gain or tie) and rate_ok
                and max(abs(bs - c["start"]), abs(be - c["end"])) >= SNAP_MIN_MOVE
                and be > bs and abs(bs - c["start"]) <= 20.0
                and bs >= accepted_end - SNAP_OVERLAP_TOL
                and be - max(bs, accepted_end) >= 0.5)
    if i in want:
        print(f"line {i}: cue {c['start']:.2f}-{c['end']:.2f}  accepted_end {accepted_end:.2f}")
        print(f"  cand words {len(cand)}: {[(round(w['start'],2), w['word']) for w in cand]}")
        print(f"  best window {bs}-{be} sc={sc:.3f}   own={cur:.3f}   "
              f"gain={sc-cur:+.3f} rate={len(line)/max(1e-6,(be or 0)-(bs or 1)):.2f} "
              f"move={max(abs((bs or 0)-c['start']), abs((be or 0)-c['end'])):.2f}  FIRE={fire}")
        print(f"  text: {c['text']}")
    if fire:
        c["start"], c["end"] = bs, be
    accepted_end = max(accepted_end, c["end"])
