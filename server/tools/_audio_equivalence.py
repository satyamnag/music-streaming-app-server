#!/usr/bin/env python3
"""Scratch (uncommitted): is the opus the pipeline downloads equivalent to the WAV
master for a 16 kHz mono aligner? Decodes both to exactly what the model receives.

  python _audio_equivalence.py --wav MASTER.wav --other R2.opus
"""
import argparse
import subprocess
import sys

import numpy as np


def ffmpeg_exe():
    try:
        import imageio_ffmpeg
        return imageio_ffmpeg.get_ffmpeg_exe()
    except Exception:
        return "ffmpeg"


def decode(path, sr=16000, channels=1, depth="f32le"):
    pcm = subprocess.run(
        [ffmpeg_exe(), "-v", "error", "-i", path, "-f", depth,
         "-ac", str(channels), "-ar", str(sr), "-"],
        capture_output=True, check=True).stdout
    return np.frombuffer(pcm, dtype="<f4").astype(np.float32)


def probe(path):
    out = subprocess.run([ffmpeg_exe(), "-v", "error", "-i", path, "-f", "null", "-"],
                         capture_output=True)
    return out.stderr.decode("utf-8", "replace")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--wav", required=True)
    ap.add_argument("--other", required=True)
    args = ap.parse_args()

    a = decode(args.wav)
    b = decode(args.other)
    print(f"master  {len(a) / 16000:.3f}s  {len(a)} samples")
    print(f"opus    {len(b) / 16000:.3f}s  {len(b)} samples")

    n = min(len(a), len(b))
    a, b = a[:n], b[:n]

    # codec delay: cross-correlate a short window to find the best lag
    probe_n = min(n, 16000 * 20)
    seg_a = a[8000 * 100:8000 * 100 + probe_n] if n > 8000 * 100 + probe_n else a
    best_lag, best_corr = 0, -2.0
    for lag in range(-4000, 4001, 8):
        bb = np.roll(b, lag)[:len(seg_a)]
        if bb.std() == 0:
            continue
        c = float(np.corrcoef(seg_a, bb[:len(seg_a)])[0, 1])
        if c > best_corr:
            best_corr, best_lag = c, lag
    print(f"best lag {best_lag} samples ({best_lag / 16000 * 1000:.1f} ms), correlation {best_corr:.5f}")
    b = np.roll(b, best_lag)

    rms_a = float(np.sqrt(np.mean(a ** 2)))
    diff = a - b
    rms_d = float(np.sqrt(np.mean(diff ** 2)))
    print(f"RMS master {rms_a:.6f}  RMS(diff) {rms_d:.6f}  -> "
          f"difference is {20 * np.log10(max(rms_d, 1e-12) / max(rms_a, 1e-12)):.1f} dB below the signal")
    print(f"correlation over the whole track: {float(np.corrcoef(a, b)[0, 1]):.5f}")

    # what bandwidth actually reaches the model? energy above 6 kHz is the first thing
    # a lossy codec removes, and 16 kHz audio is where the aligner listens.
    def band_energy(x, lo, hi, sr=16000):
        spec = np.abs(np.fft.rfft(x[: 16000 * 60]))
        freqs = np.fft.rfftfreq(len(x[: 16000 * 60]), 1 / sr)
        m = (freqs >= lo) & (freqs < hi)
        return float(np.sum(spec[m] ** 2))

    tot_a = band_energy(a, 0, 8000) + 1e-12
    tot_b = band_energy(b, 0, 8000) + 1e-12
    for lo, hi in [(0, 1000), (1000, 3000), (3000, 6000), (6000, 8000)]:
        ea = band_energy(a, lo, hi) / tot_a
        eb = band_energy(b, lo, hi) / tot_b
        print(f"  band {lo:>4}-{hi:<4} Hz: master {ea * 100:6.2f}%  opus {eb * 100:6.2f}%")


if __name__ == "__main__":
    sys.exit(main())
