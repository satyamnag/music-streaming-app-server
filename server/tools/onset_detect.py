#!/usr/bin/env python3
"""Measure the vocal ONSET of each sung line acoustically, on an isolated vocal stem.

An ASR cannot do this: whisper reportsword times anchored to its own decoding, and on a short
clip the first word always starts at 0.00 (measured). The onset of the first syllable is an
acoustic event, so it is measured acoustically:

  * short-time RMS envelope at 10 ms hop on the vocal stem (instrumental already removed);
  * inside a +/- WINDOW around the line's current start, take the quiet floor from the quietest
    fifth of the window;
  * an onset is the first frame that crosses  floor + FRACTION * (peak - floor) and keeps
    climbing; the reported time is the local minimum immediately before that rise, i.e. where
    the sound actually leaves silence.

Read-only: writes a JSON report and an updated SRT, nothing else.
"""
import argparse
import json
import re
import subprocess
import sys

import numpy as np

BANNER_RE = re.compile(r"^\s*\{\{.*\}\}\s*$")


def load_mono(path, sr=16000):
    p = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-ac", "1", "-ar", str(sr),
                        "-f", "f32le", "-"], capture_output=True)
    if p.returncode != 0:
        sys.exit(p.stderr.decode()[:300])
    return np.frombuffer(p.stdout, dtype="<f4").copy(), sr


def parse_srt(text):
    cues = []
    for block in re.split(r"\n\s*\n", text.strip()):
        ls = [l for l in block.split("\n") if l.strip()]
        if len(ls) < 3:
            continue
        m = re.match(r"(\d+):(\d+):(\d+),(\d+)\s*-->\s*(\d+):(\d+):(\d+),(\d+)", ls[1])
        if not m:
            continue
        g = [int(x) for x in m.groups()]
        cues.append({"start": g[0] * 3600 + g[1] * 60 + g[2] + g[3] / 1000,
                     "end": g[4] * 3600 + g[5] * 60 + g[6] + g[7] / 1000,
                     "text": " ".join(ls[2:]).strip()})
    return cues


def fmt(x):
    ms = int(round(max(0.0, x) * 1000))
    h, ms = divmod(ms, 3600000)
    m, ms = divmod(ms, 60000)
    s, ms = divmod(ms, 1000)
    return f"{h:02d}:{m:02d}:{s:02d},{ms:03d}"


def onset_in(x, sr, centre, window, hop=0.010, fraction=0.18):
    """Return the acoustic onset nearest to `centre`, or None if that stretch is silent."""
    a = max(0.0, centre - window)
    z = min(len(x) / sr, centre + window)
    seg = x[int(a * sr):int(z * sr)]
    if seg.size < int(0.15 * sr):
        return None
    n = max(1, int(hop * sr))
    frames = seg.size // n
    if frames < 6:
        return None
    rms = np.array([np.sqrt(np.mean(seg[i * n:(i + 1) * n] ** 2)) for i in range(frames)])
    if not np.isfinite(rms).all() or rms.max() <= 0:
        return None
    floor = np.percentile(rms, 20)
    peak = np.percentile(rms, 98)
    if peak - floor <= 1e-5:
        return None
    thresh = floor + fraction * (peak - floor)
    times = a + np.arange(frames) * hop
    # search outward-in from the centre so the line's own attack is preferred
    order = np.argsort(np.abs(times - centre))
    for idx in order:
        if rms[idx] >= thresh and (idx == 0 or rms[idx - 1] < thresh):
            # step back to the local minimum that precedes the rise
            j = idx
            while j > 0 and rms[j - 1] <= rms[j]:
                j -= 1
            t = times[j]
            if abs(t - centre) <= window:
                return round(float(t), 3)
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--audio", required=True)
    ap.add_argument("--srt", required=True)
    ap.add_argument("--out-json", required=True)
    ap.add_argument("--out-srt", required=True)
    ap.add_argument("--window", type=float, default=1.2)
    ap.add_argument("--reference", default=None,
                    help="the original (unseparated) audio, to check the stem is time-aligned")
    ap.add_argument("--max-lag", type=float, default=1.0)
    args = ap.parse_args()

    x, sr = load_mono(args.audio)
    dur = len(x) / sr
    cues = parse_srt(open(args.srt, encoding="utf-8").read())
    total = cues[-1]["end"]
    print(f"stem: {dur:.2f}s   cues: {len(cues)}   timeline duration: {total:.2f}s")

    report = []
    for i, c in enumerate(cues):
        if BANNER_RE.match(c["text"]):
            continue
        o = onset_in(x, sr, c["start"], args.window)
        report.append({"cue": i + 1, "text": c["text"], "old_start": c["start"],
                       "onset": o, "delta": None if o is None else round(o - c["start"], 3)})
        if o is None:
            print(f"  cue {i+1:>2}  no onset found near {c['start']:7.3f}  {c['text'][:34]}")
        else:
            print(f"  cue {i+1:>2}  {c['start']:8.3f} -> {o:8.3f}  ({o-c['start']:+6.3f})  {c['text'][:34]}")

    got = [r for r in report if r["onset"] is not None]
    if got:
        d = [r["delta"] for r in got]
        print(f"\nmeasured {len(got)}/{len(report)}   mean delta {np.mean(d):+.3f}s   "
              f"median {np.median(d):+.3f}s   max |delta| {max(abs(v) for v in d):.3f}s")

    # ---- is the stem time-aligned with the file the app actually plays? -------------------
    # Every onset above was measured on the Demucs stem. If the separation step shifted it, all
    # of them are shifted by the same amount and the timeline would be uniformly wrong no matter
    # how carefully each onset was found. Cross-correlating the stem against the original file
    # answers that directly: lag 0 means the measurement chain is aligned.
    lag = None
    if args.reference:
        ref, _ = load_mono(args.reference, sr)
        n = min(len(x), len(ref))
        a = x[:n].astype(np.float64)
        b = ref[:n].astype(np.float64)
        a -= a.mean()
        b -= b.mean()
        maxs = int(args.max_lag * sr)
        nfft = 1 << int(np.ceil(np.log2(2 * n)))
        cc = np.fft.irfft(np.fft.rfft(a, nfft) * np.conj(np.fft.rfft(b, nfft)), nfft)
        cc = np.concatenate((cc[-maxs:], cc[:maxs + 1]))
        lags = np.arange(-maxs, maxs + 1)
        k = int(np.argmax(cc))
        lag = float(lags[k] / sr)
        peak = cc[k] / (np.std(cc) + 1e-12)
        print(f"stem vs original lag: {lag:+.4f}s   (correlation peak {peak:.1f} sigma)")
        if abs(lag) > 0.05:
            print(f"  -> the stem is offset by {lag:+.3f}s; onsets are corrected by {-lag:+.3f}s")
            for r in report:
                if r["onset"] is not None:
                    r["onset"] = round(r["onset"] - lag, 3)
                    r["delta"] = round(r["onset"] - r["old_start"], 3)
        else:
            print("  -> no meaningful offset; the onsets need no correction")

    # apply the onsets, keep the structure, rebuild a contiguous timeline
    out = [dict(c) for c in cues]
    owner = {r["cue"]: r for r in report}
    for i, c in enumerate(out):
        r = owner.get(i + 1)
        if r and r["onset"] is not None:
            c["start"] = r["onset"]
    for i in range(len(out) - 1):
        a, b = out[i], out[i + 1]
        if a["end"] < b["start"]:
            if BANNER_RE.match(a["text"]) or BANNER_RE.match(b["text"]):
                a["end"] = b["start"]          # a banner absorbs the gap beside it
            else:
                mid = (a["end"] + b["start"]) / 2
                a["end"] = mid
                b["start"] = mid
        elif a["end"] > b["start"]:
            if BANNER_RE.match(a["text"]):
                b["start"] = a["end"]
            elif BANNER_RE.match(b["text"]):
                a["end"] = b["start"]
            else:
                mid = (a["end"] + b["start"]) / 2
                a["end"] = mid
                b["start"] = mid
    out[0]["start"] = 0.0
    out[-1]["end"] = total

    srt = "\n\n".join(f"{n}\n{fmt(c['start'])} --> {fmt(c['end'])}\n{c['text']}"
                      for n, c in enumerate(out, 1)) + "\n"
    open(args.out_srt, "w", encoding="utf-8", newline="").write(srt)
    json.dump({"stem_duration": dur, "cues": report},
              open(args.out_json, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    print(f"\nwrote {args.out_srt}\nwrote {args.out_json}")


if __name__ == "__main__":
    main()
