#!/usr/bin/env python3
"""Scratch (uncommitted): print, per line, how well the cue's own span explains the
line versus the best contiguous ASR word window. Used to calibrate the word-snap
thresholds on real numbers instead of guessing.

  python _snap_probe.py --aligned a.srt --words w.json
"""
import argparse
import json
import re
import sys

SRT_TIME = re.compile(r"(\d+):(\d+):(\d+),(\d+) --> (\d+):(\d+):(\d+),(\d+)")
MUSIC = "{{Music}}"


def parse_srt(path):
    text = open(path, encoding="utf-8").read().replace("\r\n", "\n").strip()
    out = []
    for block in re.split(r"\n\n+", text):
        lines = [l for l in block.split("\n") if l.strip()]
        ti = next((i for i, l in enumerate(lines) if "-->" in l), None)
        if ti is None:
            continue
        m = SRT_TIME.search(lines[ti])
        out.append({"start": int(m.group(1)) * 3600 + int(m.group(2)) * 60 + int(m.group(3)) + int(m.group(4)) / 1000,
                    "end": int(m.group(5)) * 3600 + int(m.group(6)) * 60 + int(m.group(7)) + int(m.group(8)) / 1000,
                    "text": " ".join(lines[ti + 1:]).strip()})
    return out


def norm(s):
    return "".join(ch for ch in str(s) if ch.isalnum() or "\u0c00" <= ch <= "\u0c7f").lower()


def coverage(line, span):
    if not line or not span:
        return 0.0
    if line in span:
        return 1.0
    n, m = len(line), len(span)
    prev = list(range(m + 1))
    for i in range(1, n + 1):
        cur = [i] + [0] * m
        ci = line[i - 1]
        for j in range(1, m + 1):
            cur[j] = min(prev[j - 1] + (0 if ci == span[j - 1] else 1), prev[j] + 1, cur[j - 1] + 1)
        prev = cur
    return max(0.0, 1 - min([prev[0]] + prev[1:]) / n)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--aligned", required=True)
    ap.add_argument("--words", required=True)
    ap.add_argument("--tol", type=float, default=1.5)
    args = ap.parse_args()

    cues = [c for c in parse_srt(args.aligned) if c["text"].strip() != MUSIC]
    words = json.load(open(args.words, encoding="utf-8"))
    print(f"cues {len(cues)}  words {len(words)}")
    print(f"{'#':>3} {'own':>5} {'asr':>5} {'gain':>6} {'from':>16} {'to':>16}  chars  text")
    for i, c in enumerate(cues, 1):
        line = norm(c["text"])
        inside = [w for w in words if w["start"] >= c["start"] - 0.05 and w["start"] < c["end"]]
        own = coverage(line, "".join(w["n"] for w in inside))
        cand = [w for w in words if c["start"] - args.tol <= w["start"] < c["end"] + args.tol]
        best = (0.0, None, None)
        if cand and len(line) >= 6:
            k = max(2, round(len(line) / 5))
            for a in range(len(cand)):
                for ln in range(max(1, k - 3), k + 4):
                    if a + ln > len(cand):
                        break
                    sc = coverage(line, "".join(x["n"] for x in cand[a:a + ln]))
                    if sc > best[0]:
                        best = (sc, cand[a]["start"], cand[a + ln - 1]["end"])
        sc, bs, be = best
        frm = f"{c['start']:.2f}-{c['end']:.2f}"
        to = f"{bs:.2f}-{be:.2f}" if bs is not None else "-"
        print(f"{i:>3} {own:>5.2f} {sc:>5.2f} {sc - own:>6.2f} {frm:>16} {to:>16}  {len(line):>5}  {c['text'][:26]}")


if __name__ == "__main__":
    sys.exit(main())
