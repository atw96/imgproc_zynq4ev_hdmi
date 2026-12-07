#!/usr/bin/env python3
"""N22 geometry check: lag peak, hstd at 1920 vs best-w reshape, colorbar score."""
from __future__ import annotations

import argparse
from pathlib import Path

import cv2
import numpy as np


def lag_scan(img: np.ndarray, lo: int = 1800, hi: int = 2000) -> list[tuple[float, int]]:
    flat = img[340:740].astype(np.float32).ravel()
    out: list[tuple[float, int]] = []
    for lag in range(lo, hi + 1):
        a, b = flat[:-lag], flat[lag:]
        a = a - a.mean()
        b = b - b.mean()
        c = float((a * b).mean() / (a.std() * b.std() + 1e-9))
        out.append((c, lag))
    out.sort(reverse=True)
    return out


def reshape_hstd(img: np.ndarray, w: int) -> float:
    flat = img.ravel()
    h = len(flat) // w
    if h < 2:
        return 0.0
    view = flat[: h * w].reshape(h, w)[: min(1080, h)].astype(np.float32)
    return float(view.mean(0).std())


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("png", type=Path)
    ap.add_argument("--colorbar", action="store_true")
    args = ap.parse_args()

    img = cv2.imread(str(args.png), 0)
    if img is None:
        raise SystemExit(f"cannot read {args.png}")
    print(f"file={args.png.name} shape={img.shape} mean={img.mean():.2f}")
    print(f"hstd1920={img.mean(0).std():.3f} vstd={img.mean(1).std():.3f}")

    peaks = lag_scan(img)
    print("lag top8:", peaks[:8])
    d = {lag: c for c, lag in peaks}
    for lag in (1864, 1865, 1920, 1980, 1982):
        print(f"  lag{lag}={d.get(lag, float('nan')):.4f}")

    best_w, best_h = 1920, reshape_hstd(img, 1920)
    for w in range(1840, 1901):
        hs = reshape_hstd(img, w)
        if hs > best_h:
            best_h, best_w = hs, w
    print(f"best_reshape_w={best_w} hstd={best_h:.3f} (vs 1920={reshape_hstd(img, 1920):.3f})")

    if args.colorbar or "colorbar" in args.png.name.lower() or "cb" in args.png.name.lower():
        # expect vertical bars → high hstd at correct w
        w = best_w
        flat = img.ravel()
        rec = flat[: w * (len(flat) // w)].reshape(-1, w)[:1080]
        blocks = [float(rec[:, i * (w // 8) : (i + 1) * (w // 8)].mean()) for i in range(8)]
        print("colorbar 8-block means:", [round(x, 1) for x in blocks])
        print("colorbar block_std:", float(np.std(blocks)))

    # write best reshape preview
    w = best_w
    flat = img.ravel()
    rec = flat[: w * (len(flat) // w)].reshape(-1, w)[:1080].astype(np.float32)
    lo, hi = np.percentile(rec, (2, 98))
    st = np.clip((rec - lo) * 255 / max(hi - lo, 1), 0, 255).astype(np.uint8)
    out = args.png.with_name(args.png.stem + f"_re{w}.png")
    cv2.imwrite(str(out), st)
    print("wrote", out.name)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
