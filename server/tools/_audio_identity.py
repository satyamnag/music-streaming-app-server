#!/usr/bin/env python3
"""Scratch (uncommitted): are two audio files the same recording?

Decodes both to 16 kHz mono, compares their energy envelopes (robust to codec phase
and to a gain difference), searches a wide lag range, and prints the best match plus
a coarse structural profile so a different take/mix is obvious.

  python _audio_identity.py --a MASTER.wav --b R2.opus
"""
import argparse
import subprocess

import numpy as np


def ffmpeg_exe():
    try:
        import imageio_ffmpeg
        return imageio_ffmpeg.get_ffmpeg_exe()
    except Exception:
        return "ffmpeg"


def decode(path, sr=16000):
    pcm = subprocess.run(
        [ffmpeg_exe(), "-v", "error", "-i", path, "-f", "f32le", "-ac", "1", "-ar", str(sr), "-"],
        capture_output=True, check=True).stdout
    return np.frombuffer(pcm, dtype="<f4").astype(np.float32)


def envelope(x, sr=16000, hop=160):          # 10 ms frames
    n = len(x) // hop * hop
    f = x[:n].reshape(-1, hop)
    env = np.sqrt((f ** 2).mean(axis=1))
    return env


def profile(env, sr=16000, hop=160):
    """Per-second RMS, printed as a coarse bar so structure can be compared by eye."""
    per = sr // hop
    n = len(env) // per
    return env[:n * per].reshape(n, per).mean(axis=1)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--a", required=True)
    ap.add_argument("--b", required=True)
    args = ap.parse_args()

    a, b = decode(args.a), decode(args.b)
    print(f"A {len(a) / 16000:.3f}s   B {len(b) / 16000:.3f}s")
    ea, eb = envelope(a), envelope(b)

    # normalise (envelope shape, not gain)
    ea_n = (ea - ea.mean()) / (ea.std() or 1)
    eb_n = (eb - eb.mean()) / (eb.std() or 1)

    n = 1 << int(np.ceil(np.log2(len(ea_n) + len(eb_n))))
    corr = np.fft.irfft(np.fft.rfft(ea_n, n) * np.conj(np.fft.rfft(eb_n, n)), n)
    lags = np.arange(n)
    lags[lags > n // 2] -= n
    keep = np.abs(lags) <= len(ea_n) // 2
    corr, lags = corr[keep], lags[keep]
    i = int(np.argmax(corr))
    best = float(corr[i] / (np.linalg.norm(ea_n) * np.linalg.norm(eb_n) + 1e-12))
    print(f"best envelope lag {lags[i]} frames (10 ms) = {lags[i] * 0.01:.2f}s   "
          f"normalised peak {best:.4f}")

    pa, pb = profile(ea), profile(eb)
    lo = min(len(pa), len(pb))
    print("\nper-second RMS, first 60s (A then B), scaled to each file's peak:")
    for tag, p in (("A", pa), ("B", pb)):
        v = p[:min(60, lo)] / (p.max() or 1)
        print(f"  {tag}: " + "".join(" .:-=+*#%@"[min(9, int(x * 9.99))] for x in v))
    print("\ncorrelation of the per-second profiles (no lag): "
          f"{float(np.corrcoef(pa[:lo], pb[:lo])[0, 1]):.4f}")
    for shift in (-4, -2, -1, 0, 1, 2, 4):
        if shift == 0:
            c = float(np.corrcoef(pa[:lo], pb[:lo])[0, 1])
        elif shift > 0:
            c = float(np.corrcoef(pa[shift:lo], pb[:lo - shift])[0, 1])
        else:
            c = float(np.corrcoef(pa[:lo + shift], pb[-shift:lo])[0, 1])
        print(f"  shift {shift:+d}s -> {c:+.4f}")


if __name__ == "__main__":
    main()
