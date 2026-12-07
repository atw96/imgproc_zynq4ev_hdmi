#!/usr/bin/env python3
"""Deskew a mis-strided capture: treat pixels as linear, reshape with true
row period (stride), then crop to W x H.

N16: sensor→DDR path wrote ~1988 px/line while consumer assumed 1920.
"""
from __future__ import annotations

import argparse
from pathlib import Path

import cv2
import numpy as np


def deskew_bgr(bgr: np.ndarray, stride: int, out_w: int, out_h: int) -> np.ndarray:
    pix = bgr.reshape(-1, 3)
    n_rows = len(pix) // stride
    if n_rows < 1:
        raise ValueError(f"too few pixels for stride={stride}")
    img = pix[: n_rows * stride].reshape(n_rows, stride, 3)
    h = min(out_h, n_rows)
    w = min(out_w, stride)
    return img[:h, :w].copy()


def vert_corr(gray: np.ndarray) -> float:
    g = gray.astype(np.float32)
    a = g[:-1].ravel()[::11]
    b = g[1:].ravel()[::11]
    if a.size < 8:
        return float("nan")
    return float(np.corrcoef(a, b)[0, 1])


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("inputs", nargs="+", help="BGR PNG(s) captured as WxH")
    ap.add_argument("--stride", type=int, default=1988)
    ap.add_argument("--out-w", type=int, default=1920)
    ap.add_argument("--out-h", type=int, default=1080)
    ap.add_argument("--suffix", default="deskew1988")
    args = ap.parse_args()

    for inp in args.inputs:
        src = Path(inp)
        bgr = cv2.imread(str(src), cv2.IMREAD_COLOR)
        if bgr is None:
            print(f"[deskew] skip (unreadable): {src}")
            continue
        g0 = cv2.cvtColor(bgr, cv2.COLOR_BGR2GRAY)
        out = deskew_bgr(bgr, args.stride, args.out_w, args.out_h)
        g1 = cv2.cvtColor(out, cv2.COLOR_BGR2GRAY)
        dst = src.with_name(f"{src.stem}_{args.suffix}.png")
        cv2.imwrite(str(dst), out)
        print(
            f"[deskew] {src.name} {bgr.shape} -> {out.shape} "
            f"vertcorr {vert_corr(g0):.4f} -> {vert_corr(g1):.4f}  wrote {dst.name}",
            flush=True,
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
