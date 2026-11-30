#!/usr/bin/env python3
"""Scratch (uncommitted) local probe for the WhisperX CTC alignment.

Runs the SAME alignment the workflow runs (wav2vec2 Telugu CTC, whole-track trellis)
plus an experimental WINDOWED mode that aligns each script line inside a window taken
from a supplied SRT. Local only: used to decide what the production tool should do,
without an 8-minute Actions round trip per experiment.

The trellis / backtrack / merge_repeats code is the official WhisperX implementation:
  https://github.com/m-bain/whisperX/blob/main/whisperx/alignment.py

  python _local_align.py --audio X.opus --srt script.srt --duration 292 --mode global
  python _local_align.py --audio X.opus --srt supplied.srt --duration 292 --mode window
"""
import argparse
import os
import re
import subprocess
import sys

import numpy as np
import torch

SAMPLE_RATE = 16000
FRAME_SECONDS = 320 / SAMPLE_RATE
MODEL = "anuragshas/wav2vec2-large-xlsr-53-telugu"
SRT_TIME = re.compile(r"(\d+):(\d+):(\d+),(\d+) --> (\d+):(\d+):(\d+),(\d+)")


def ffmpeg_exe():
    try:
        import imageio_ffmpeg
        return imageio_ffmpeg.get_ffmpeg_exe()
    except Exception:
        return "ffmpeg"


def load_audio(path):
    pcm = subprocess.run(
        [ffmpeg_exe(), "-v", "error", "-i", path, "-f", "s16le", "-acodec", "pcm_s16le",
         "-ar", str(SAMPLE_RATE), "-ac", "1", "-"],
        capture_output=True, check=True).stdout
    return np.frombuffer(pcm, dtype="<i2").astype(np.float32) / 32768.0


def parse_srt(path):
    text = open(path, encoding="utf-8").read().replace("\r\n", "\n").strip()
    cues = []
    for block in re.split(r"\n\n+", text):
        lines = [l for l in block.split("\n") if l.strip()]
        ti = next((i for i, l in enumerate(lines) if "-->" in l), None)
        if ti is None:
            continue
        m = SRT_TIME.search(lines[ti])
        cues.append({"start": int(m.group(1)) * 3600 + int(m.group(2)) * 60 + int(m.group(3)) + int(m.group(4)) / 1000,
                     "end": int(m.group(5)) * 3600 + int(m.group(6)) * 60 + int(m.group(7)) + int(m.group(8)) / 1000,
                     "text": " ".join(lines[ti + 1:]).strip()})
    return cues


def emissions_for(model, wav, window=30.0, context=1.0):
    if not torch.is_tensor(wav):
        wav = torch.from_numpy(wav)
    total = wav.shape[0] / SAMPLE_RATE
    step = window - 2 * context
    out = []
    t0 = 0.0
    while t0 < total - 1e-6:
        w_start = max(0.0, t0 - context)
        w_end = min(total, t0 + step + context)
        seg = wav[int(w_start * SAMPLE_RATE):int(w_end * SAMPLE_RATE)]
        with torch.inference_mode():
            logits = model(seg.unsqueeze(0)).logits[0]
        lp = torch.log_softmax(logits, dim=-1)
        n = lp.shape[0]
        f_lo = int(round((t0 - w_start) / FRAME_SECONDS))
        f_hi = min(n, int(round((min(total, t0 + step) - w_start) / FRAME_SECONDS)))
        if f_hi > f_lo:
            out.append(lp[f_lo:f_hi])
        t0 += step
    return torch.cat(out, dim=0)


def get_trellis(emission, tokens, blank_id):
    num_frame = emission.size(0)
    trellis = torch.empty((num_frame + 1, len(tokens) + 1))
    trellis[0, 0] = 0
    trellis[1:, 0] = torch.cumsum(emission[:, blank_id], 0)
    trellis[0, -len(tokens):] = -float("inf")
    trellis[-len(tokens):, 0] = float("inf")
    for t in range(num_frame):
        trellis[t + 1, 1:] = torch.maximum(trellis[t, 1:] + emission[t, blank_id],
                                           trellis[t, :-1] + emission[t, tokens])
    return trellis


def backtrack(trellis, emission, tokens, blank_id):
    j = trellis.size(1) - 1
    t_start = torch.argmax(trellis[:, j]).item()
    path = []
    for t in range(t_start, 0, -1):
        stayed = trellis[t - 1, j] + emission[t - 1, blank_id]
        changed = trellis[t - 1, j - 1] + emission[t - 1, tokens[j - 1]]
        prob = emission[t - 1, tokens[j - 1] if changed > stayed else blank_id].exp().item()
        path.append((j - 1, t - 1, prob))
        if changed > stayed:
            j -= 1
            if j == 0:
                break
    else:
        return None
    return path[::-1]


def merge_repeats(path):
    i1, i2 = 0, 0
    segs = []
    while i1 < len(path):
        while i2 < len(path) and path[i1][0] == path[i2][0]:
            i2 += 1
        score = sum(path[k][2] for k in range(i1, i2)) / (i2 - i1)
        segs.append((path[i1][0], path[i1][1], path[i2 - 1][1] + 1, score))
        i1 = i2
    return segs


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--audio", required=True)
    ap.add_argument("--srt", required=True)
    ap.add_argument("--duration", type=float, required=True)
    ap.add_argument("--mode", choices=["global", "window"], default="global")
    ap.add_argument("--margin", type=float, default=2.0, help="seconds of context on each side in window mode")
    ap.add_argument("--margin-frac", type=float, default=0.35, help="extra context as a fraction of the supplied cue length")
    args = ap.parse_args()

    from transformers import Wav2Vec2ForCTC, Wav2Vec2Processor
    print("loading model (cached after the first run)...", flush=True)
    processor = Wav2Vec2Processor.from_pretrained(MODEL)
    model = Wav2Vec2ForCTC.from_pretrained(MODEL)
    model.eval()
    vocab = processor.tokenizer.get_vocab()
    blank = next((i for c, i in vocab.items() if c.lower() in ("[pad]", "<pad>")), model.config.pad_token_id)
    print(f"vocab {len(vocab)}  blank {blank}", flush=True)

    cues = parse_srt(args.srt)
    texts = [c["text"] for c in cues]
    print(f"script cues: {len(cues)}", flush=True)

    wav = load_audio(args.audio)
    print(f"audio {len(wav) / SAMPLE_RATE:.2f}s", flush=True)

    def tokens_for(text):
        toks, owners = [], []
        for ch in text:
            if ch in (" ", "\t", "\u00a0"):
                continue
            idx = vocab.get(ch.lower())
            if idx is not None:
                toks.append(idx)
                owners.append(ch)
        return toks, owners

    results = []
    if args.mode == "global":
        chars, owners = [], []
        for li, t in enumerate(texts):
            tk, chs = tokens_for(t)
            chars.extend(tk)
            owners.extend([li] * len(tk))
        print(f"alignable chars: {len(chars)}", flush=True)
        emission = emissions_for(model, wav)
        print(f"frames {emission.shape[0]}", flush=True)
        trellis = get_trellis(emission, chars, blank)
        path = backtrack(trellis, emission, chars, blank)
        if path is None:
            sys.exit("backtrack failed")
        segs = merge_repeats(path)
        span, score = {}, {}
        for cdx, (tok, s, e, sc) in enumerate(segs):
            li = owners[cdx]
            if li not in span:
                span[li] = [s, e]
                score[li] = [sc, 1]
            else:
                span[li][0] = min(span[li][0], s)
                span[li][1] = max(span[li][1], e)
                score[li][0] += sc
                score[li][1] += 1
        for li, t in enumerate(texts):
            if li in span:
                s, e = span[li]
                results.append((li + 1, s * FRAME_SECONDS, e * FRAME_SECONDS, score[li][0] / score[li][1]))
            else:
                results.append((li + 1, None, None, 0.0))
    else:
        # windowed: each line aligned inside its own supplied window
        mids = []
        for i in range(len(cues) - 1):
            mids.append((cues[i]["end"] + cues[i + 1]["start"]) / 2)
        for i, c in enumerate(cues):
            dur = max(0.5, c["end"] - c["start"])
            m = max(args.margin, args.margin_frac * dur)
            lo = max(0.0, c["start"] - m)
            hi = min(args.duration, c["end"] + m)
            if i > 0:
                lo = max(lo, cues[i - 1]["end"] + 0.05)
            if i < len(cues) - 1:
                hi = min(hi, cues[i + 1]["start"] - 0.05)
            if hi - lo < 0.5:
                results.append((i + 1, None, None, 0.0))
                continue
            tk, _ = tokens_for(c["text"])
            if not tk:
                results.append((i + 1, None, None, 0.0))
                continue
            seg_wav = wav[int(lo * SAMPLE_RATE):int(hi * SAMPLE_RATE)]
            em = emissions_for(model, seg_wav)
            trellis = get_trellis(em, tk, blank)
            path = backtrack(trellis, em, tk, blank)
            if path is None:
                results.append((i + 1, None, None, 0.0))
                continue
            segs = merge_repeats(path)
            s = lo + segs[0][1] * FRAME_SECONDS
            e = lo + segs[-1][2] * FRAME_SECONDS
            sc = sum(x[3] for x in segs) / len(segs)
            results.append((i + 1, s, e, sc))

    print(f"\n{'#':>3} {'start':>9} {'end':>9} {'span':>7} {'score':>6}  text")
    for (idx, s, e, sc), t in zip(results, texts):
        if s is None:
            print(f"{idx:>3} {'-':>9} {'-':>9} {'-':>7} {sc:>6.3f}  {t[:38]}")
        else:
            print(f"{idx:>3} {s:>9.2f} {e:>9.2f} {e - s:>7.2f} {sc:>6.3f}  {t[:38]}")
    placed = [r for r in results if r[1] is not None]
    if placed:
        med = float(np.median([r[3] for r in placed]))
        lo_sc = min(r[3] for r in placed)
        print(f"\nplaced {len(placed)}/{len(results)}  median score {med:.3f}  min {lo_sc:.3f}")
        print(f"span {placed[0][1]:.2f} -> {max(r[2] for r in placed):.2f}")


if __name__ == "__main__":
    main()
