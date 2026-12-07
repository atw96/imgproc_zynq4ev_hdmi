#!/usr/bin/env python3
"""Geometry/brightness/color acceptance metrics for N25 real-scene frame."""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

import cv2
import numpy as np


def row_shift_stats(bgr: np.ndarray) -> tuple[float, float]:
    """Median / absmax of cross-corr shift vs previous row (center crop)."""
    gray = cv2.cvtColor(bgr, cv2.COLOR_BGR2GRAY)
    h, w = gray.shape
    y0, y1 = h // 4, (3 * h) // 4
    x0, x1 = w // 4, (3 * w) // 4
    crop = gray[y0:y1, x0:x1].astype(np.float32)
    shifts = []
    for i in range(1, crop.shape[0]):
        a = crop[i - 1]
        b = crop[i]
        # FFT cross-correlation on 1D row means of 32-px strips is heavy;
        # use simple argmax of correlation on downsampled rows.
        aa = a[::4]
        bb = b[::4]
        aa = aa - aa.mean()
        bb = bb - bb.mean()
        corr = np.correlate(bb, aa, mode="same")
        peak = int(np.argmax(corr)) - len(aa) // 2
        shifts.append(peak)
    arr = np.asarray(shifts, dtype=np.float32)
    return float(np.median(arr)), float(np.max(np.abs(arr)))


def tenengrad(bgr: np.ndarray) -> float:
    gray = cv2.cvtColor(bgr, cv2.COLOR_BGR2GRAY)
    gx = cv2.Sobel(gray, cv2.CV_64F, 1, 0, ksize=3)
    gy = cv2.Sobel(gray, cv2.CV_64F, 0, 1, ksize=3)
    return float(np.mean(gx * gx + gy * gy))


def gray_world_gains(bgr: np.ndarray) -> tuple[float, float, float]:
    """Return Q10 gains (1024=1.0) for R,G,B to equalize means."""
    b, g, r = [float(bgr[:, :, c].mean()) for c in range(3)]
    m = (r + g + b) / 3.0
    if min(r, g, b) < 1e-3:
        return 1024.0, 1024.0, 1024.0
    return 1024.0 * m / r, 1024.0 * m / g, 1024.0 * m / b


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("image", type=Path)
    ap.add_argument("--white-roi", default="", help="x,y,w,h for white-wall color check")
    args = ap.parse_args()
    bgr = cv2.imread(str(args.image), cv2.IMREAD_COLOR)
    if bgr is None:
        raise SystemExit(f"cannot read {args.image}")
    h, w, _ = bgr.shape
    mean = float(bgr.mean())
    sat = float(np.mean(np.max(bgr, axis=2) >= 250) * 100.0)
    med_s, absmax_s = row_shift_stats(bgr)
    tg = tenengrad(bgr)
    gr, gg, gb = gray_world_gains(bgr)
    print(f"size={w}x{h} mean={mean:.1f} sat%={sat:.2f}")
    print(f"row_shift median={med_s:.2f} absmax={absmax_s:.2f}")
    print(f"tenengrad={tg:.1f}")
    print(f"gray_world Q10 gains R/G/B = {gr:.0f}/{gg:.0f}/{gb:.0f}")

    ok_bright = 90 <= mean <= 160 and sat < 5.0
    ok_geom = abs(med_s) <= 0.5 and absmax_s <= 1.0
    print(f"brightness_ok={ok_bright} geom_shift_ok={ok_geom}")

    if args.white_roi:
        x, y, ww, hh = [int(v) for v in args.white_roi.split(",")]
        roi = bgr[y : y + hh, x : x + ww]
        b, g, r = [float(roi[:, :, c].mean()) for c in range(3)]
        m = (r + g + b) / 3.0
        dev = max(abs(r - m), abs(g - m), abs(b - m)) / max(m, 1.0) * 100.0
        print(f"white_roi RGB=({r:.1f},{g:.1f},{b:.1f}) max_dev%={dev:.1f}")
        print(f"white_ok={dev < 10.0}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
