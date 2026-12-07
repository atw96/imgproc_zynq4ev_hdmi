#!/usr/bin/env python3
"""Score a captured RGBX frame against the color-acceptance thresholds."""
import os
import sys
import numpy as np

H, W = 1080, 1920


def load_rgb(path):
    b = np.fromfile(path, dtype=np.uint8)
    if b.size < H * W * 4:
        raise SystemExit(f"short frame {path} bytes={b.size}")
    b = b[: H * W * 4].reshape(H, W, 4)
    return b[:, :, :3]


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else "pc_viewer/ch_pre0.bin"
    rgb = load_rgb(path).astype(np.int16)
    mean = float(rgb.mean())
    sat = float((rgb.max(axis=2) - rgb.min(axis=2)).mean())
    # Neutral: low chroma, not clipped, not black.
    mx = rgb.max(axis=2)
    mn = rgb.min(axis=2)
    mask = (mx - mn < 12) & (rgb[:, :, 1] > 40) & (rgb[:, :, 1] < 230)
    if mask.sum() < 500:
        rg = bg = float("nan")
    else:
        rg = float((rgb[:, :, 0] - rgb[:, :, 1])[mask].mean())
        bg = float((rgb[:, :, 2] - rgb[:, :, 1])[mask].mean())
    print(f"file={path}")
    print(f"mean={mean:.1f} sat={sat:.1f} neutral_rg={rg:.2f} neutral_bg={bg:.2f} n={int(mask.sum())}")
    ok_bri = 100 <= mean <= 150
    ok_neu = abs(rg) <= 8 and abs(bg) <= 8
    print(f"brightness_100_150={ok_bri} neutral_8={ok_neu}")


if __name__ == "__main__":
    main()
