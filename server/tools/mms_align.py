#!/usr/bin/env python3
"""MMS_FA forced alignment of a supplied Telugu timeline against an audio file.

Read-only. Given the SAME sung lines in the SAME order as a timeline, it re-measures each word
with Meta's MMS forced aligner (torchaudio.pipelines.MMS_FA) and reports the resulting line
boundaries alongside the ones it was given, so the two can be compared before anything is
written.

Usage:
    python mms_align.py --audio vocals.wav --srt in.srt --out-dir out
"""
import argparse
import json
import os
import re
import subprocess
import sys

import numpy as np
import torch
import torchaudio

BANNER_RE = re.compile(r"^\s*\{\{.*\}\}\s*$")

# Telugu -> Latin, enough for MMS's tokenizer. Independent consonants carry no inherent vowel
# here: the vowel sign decides, and virama suppresses it.
CONSONANTS = {
    "క": "k", "ఖ": "kh", "గ": "g", "ఘ": "gh", "ఙ": "n",
    "చ": "ch", "ఛ": "chh", "జ": "j", "ఝ": "jh", "ఞ": "ny",
    "ట": "t", "ఠ": "th", "డ": "d", "ఢ": "dh", "ణ": "n",
    "త": "t", "థ": "th", "ద": "d", "ధ": "dh", "న": "n",
    "ప": "p", "ఫ": "ph", "బ": "b", "భ": "bh", "మ": "m",
    "య": "y", "ర": "r", "ల": "l", "వ": "v", "ళ": "l",
    "శ": "sh", "ష": "sh", "స": "s", "హ": "h", "ఱ": "r",
}
VOWELS = {
    "అ": "a", "ఆ": "aa", "ఇ": "i", "ఈ": "ee", "ఉ": "u", "ఊ": "oo",
    "ఋ": "ru", "ఎ": "e", "ఏ": "e", "ఐ": "ai", "ఒ": "o", "ఓ": "o", "ఔ": "au",
}
MATRAS = {
    "ా": "aa", "ి": "i", "ీ": "ee", "ు": "u", "ూ": "oo", "ృ": "ru",
    "ె": "e", "ే": "e", "ై": "ai", "ొ": "o", "ో": "o", "ౌ": "au",
}
VIRAMA = "్"
# Anusvara is written "n" here: it assimilates to the following stop, and "govinda" is a
# closer token sequence for the aligner than "govimda".
ANUSVARA = {"ం": "n", "ఁ": "n", "ః": "h"}


def romanize(word: str) -> str:
    out = []
    i = 0
    while i < len(word):
        ch = word[i]
        if ch in CONSONANTS:
            out.append(CONSONANTS[ch])
            nxt = word[i + 1] if i + 1 < len(word) else ""
            if nxt == VIRAMA:
                i += 2
                continue
            if nxt in MATRAS:
                out.append(MATRAS[nxt])
                i += 2
                continue
            out.append("a")          # inherent vowel
            i += 1
            continue
        if ch in VOWELS:
            out.append(VOWELS[ch])
        elif ch in ANUSVARA:
            out.append(ANUSVARA[ch])
        elif ch in MATRAS:
            out.append(MATRAS[ch])
        elif ch == VIRAMA:
            pass
        i += 1
    return "".join(out)


def sq_tokens(text: str):
    """The words of a line, romanised and stripped to what MMS tokenises."""
    words = [w for w in re.split(r"\s+", text.strip()) if w]
    toks = []
    for w in words:
        r = re.sub(r"[^a-z]", "", romanize(w).lower())
        if r:
            toks.append(r)
    return toks


def parse_srt(text: str):
    cues = []
    for block in re.split(r"\n\s*\n", text.strip()):
        lines = [l for l in block.split("\n") if l.strip()]
        if len(lines) < 2:
            continue
        m = re.match(r"(\d+):(\d+):(\d+)[,.](\d+)\s*-->\s*(\d+):(\d+):(\d+)[,.](\d+)", lines[1])
        if not m:
            continue
        g = [int(x) for x in m.groups()]
        start = g[0] * 3600 + g[1] * 60 + g[2] + g[3] / 1000
        end = g[4] * 3600 + g[5] * 60 + g[6] + g[7] / 1000
        cues.append({"start": start, "end": end, "text": " ".join(lines[2:]).strip()})
    return cues


def fmt(x: float) -> str:
    ms = int(round(max(0.0, x) * 1000))
    h, ms = divmod(ms, 3600000)
    m, ms = divmod(ms, 60000)
    s, ms = divmod(ms, 1000)
    return f"{h:02d}:{m:02d}:{s:02d},{ms:03d}"


def load_audio(path: str, sample_rate: int):
    """Decode to mono float32 with ffmpeg.

    torchaudio 2.8 no longer ships a file-loading backend (it wants torchcodec), and pulling in
    another decoder just to read a wav is not worth the extra surface. ffmpeg is already required
    by the Demucs step.
    """
    proc = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", path, "-ac", "1", "-ar", str(sample_rate),
         "-f", "f32le", "-"],
        capture_output=True,
    )
    if proc.returncode != 0:
        raise RuntimeError(proc.stderr.decode()[:400])
    data = np.frombuffer(proc.stdout, dtype="<f4").copy()
    if data.size == 0:
        raise RuntimeError(f"no samples decoded from {path}")
    return torch.from_numpy(data).unsqueeze(0)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--audio", required=True)
    ap.add_argument("--srt", required=True)
    ap.add_argument("--out-dir", required=True)
    ap.add_argument("--music-gap", type=float, default=3.0)
    args = ap.parse_args()
    os.makedirs(args.out_dir, exist_ok=True)

    cues = parse_srt(open(args.srt, encoding="utf-8").read())
    if not cues:
        sys.exit("no cues parsed from the supplied SRT")
    duration = cues[-1]["end"]
    print(f"supplied cues: {len(cues)}  duration {duration:.3f}s")

    # Flatten: one token stream, remembering which cue every token belongs to.
    tokens, owner = [], []
    for ci, c in enumerate(cues):
        if BANNER_RE.match(c["text"]):
            continue
        for t in sq_tokens(c["text"]):
            tokens.append(t)
            owner.append(ci)
    print(f"alignment tokens: {len(tokens)} over {len(set(owner))} sung cues")

    bundle = torchaudio.pipelines.MMS_FA
    wav = load_audio(args.audio, bundle.sample_rate)
    print(f"audio: {wav.size(1)/bundle.sample_rate:.2f}s at {bundle.sample_rate} Hz")

    model = bundle.get_model().eval()
    tokenizer = bundle.get_tokenizer()
    aligner = bundle.get_aligner()

    with torch.inference_mode():
        emission, _ = model(wav)
    ratio = wav.size(1) / emission.size(1) / bundle.sample_rate
    print(f"emission frames: {emission.size(1)}  ({ratio*1000:.2f} ms/frame)")

    spans = aligner(emission[0], tokenizer(tokens))
    starts, ends = {}, {}
    for tok_i, span in enumerate(spans):
        if not span:
            continue
        ci = owner[tok_i]
        s = span[0].start * ratio
        e = span[-1].end * ratio
        if ci not in starts or s < starts[ci]:
            starts[ci] = s
        if ci not in ends or e > ends[ci]:
            ends[ci] = e

    report, aligned = [], []
    for ci, c in enumerate(cues):
        is_banner = bool(BANNER_RE.match(c["text"]))
        if is_banner or ci not in starts:
            report.append({"cue": ci + 1, "text": c["text"], "banner": is_banner,
                           "given": [round(c["start"], 3), round(c["end"], 3)],
                           "aligned": None})
            aligned.append({"start": c["start"], "end": c["end"], "text": c["text"]})
            continue
        report.append({"cue": ci + 1, "text": c["text"], "banner": False,
                       "given": [round(c["start"], 3), round(c["end"], 3)],
                       "aligned": [round(starts[ci], 3), round(ends[ci], 3)],
                       "delta_start": round(starts[ci] - c["start"], 3),
                       "delta_end": round(ends[ci] - c["end"], 3)})
        aligned.append({"start": starts[ci], "end": ends[ci], "text": c["text"]})

    # Re-derive the timeline: sung cues keep their measured span, gaps > music_gap become music.
    timeline, prev = [], 0.0
    for a in aligned:
        if BANNER_RE.match(a["text"]):
            continue
        if a["start"] - prev > args.music_gap:
            timeline.append({"start": prev, "end": a["start"], "text": "{{Music}}"})
        timeline.append({"start": max(a["start"], prev), "end": a["end"], "text": a["text"]})
        prev = a["end"]
    if duration - prev > args.music_gap:
        timeline.append({"start": prev, "end": duration, "text": "{{Music}}"})
    for i in range(len(timeline) - 1):
        if timeline[i]["end"] < timeline[i + 1]["start"] and timeline[i]["text"] != "{{Music}}":
            timeline[i]["end"] = timeline[i + 1]["start"]
    timeline[-1]["end"] = duration

    srt = "\n\n".join(
        f"{n}\n{fmt(c['start'])} --> {fmt(c['end'])}\n{c['text']}"
        for n, c in enumerate(timeline, 1)) + "\n"
    open(os.path.join(args.out_dir, "mms-aligned.srt"), "w", encoding="utf-8", newline="").write(srt)
    json.dump({"duration": duration, "cues": report},
              open(os.path.join(args.out_dir, "mms-report.json"), "w", encoding="utf-8"),
              ensure_ascii=False, indent=1)

    moved = [r for r in report if r.get("aligned")]
    if moved:
        ds = [abs(r["delta_start"]) for r in moved]
        de = [abs(r["delta_end"]) for r in moved]
        print(f"\nsung cues measured: {len(moved)}")
        print(f"  start shift: median {np.median(ds):.3f}s  max {max(ds):.3f}s")
        print(f"  end   shift: median {np.median(de):.3f}s  max {max(de):.3f}s")
        big = sorted(moved, key=lambda r: -abs(r["delta_start"]))[:8]
        print("\n  largest start corrections:")
        for r in big:
            print(f"    cue {r['cue']:>2}  given {r['given'][0]:7.3f} -> aligned {r['aligned'][0]:7.3f}"
                  f"  ({r['delta_start']:+.3f}s)  {r['text'][:38]}")
    print(f"\nwrote {os.path.join(args.out_dir, 'mms-aligned.srt')}")


if __name__ == "__main__":
    main()
