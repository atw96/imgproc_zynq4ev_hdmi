#!/usr/bin/env python3
"""N18: demosaic RAW-gray, pattern SAD, Tenengrad focus / contrast metrics."""
from __future__ import annotations

import argparse
from pathlib import Path

import cv2
import numpy as np


def load_gray(path: Path) -> np.ndarray:
    img = cv2.imread(str(path), cv2.IMREAD_UNCHANGED)
    if img is None:
        raise SystemExit(f"cannot read {path}")
    if img.ndim == 3:
        if img.shape[2] == 4:
            # RGBX stored as BGRX by OpenCV? capture saves BGR from RGBX
            g = cv2.cvtColor(img[:, :, :3], cv2.COLOR_BGR2GRAY)
        else:
            g = cv2.cvtColor(img, cv2.COLOR_BGR2GRAY)
    else:
        g = img
    return g.astype(np.float32)


def demosaic_rggb(raw: np.ndarray) -> np.ndarray:
    """Bilinear demosaic assuming RGGB; input is uint8 Bayer gray."""
    u8 = np.clip(raw, 0, 255).astype(np.uint8)
    # OpenCV: COLOR_BayerBG2BGR means first pixel is B for OpenCV's naming;
    # RGGB first pixel R → COLOR_BayerRG2BGR
    return cv2.cvtColor(u8, cv2.COLOR_BayerRG2BGR)


def tenengrad(gray: np.ndarray) -> float:
    gx = cv2.Sobel(gray, cv2.CV_32F, 1, 0, ksize=3)
    gy = cv2.Sobel(gray, cv2.CV_32F, 0, 1, ksize=3)
    return float(np.mean(gx * gx + gy * gy))


def synth_pat_grad(h: int = 1080, w: int = 1920) -> np.ndarray:
    """Match isp_raw_pat_gen N20: top8 = (col>>3) + row[7:0]."""
    cols = np.arange(w, dtype=np.uint16)
    rows = np.arange(h, dtype=np.uint16)[:, None]
    return ((cols >> 3) + (rows & 0xFF)).astype(np.uint8)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("images", nargs="+", type=Path)
    ap.add_argument("--demosaic", action="store_true", help="treat as Bayer RGGB gray")
    ap.add_argument("--pattern-sad", action="store_true")
    ap.add_argument("--out-dir", type=Path, default=None)
    args = ap.parse_args()
    out_dir = args.out_dir or Path(__file__).resolve().parent

    ref = synth_pat_grad() if args.pattern_sad else None

    for p in args.images:
        g = load_gray(p)
        mean = float(g.mean())
        std = float(g.std())
        tg = tenengrad(g)
        black = int(np.mean(g, axis=1).min() < 1.0)
        black_rows = int(np.sum(np.mean(g, axis=1) < 1.0))
        print(
            f"{p.name}: mean={mean:.1f} std={std:.1f} tenengrad={tg:.1f} "
            f"black_rows={black_rows}",
            flush=True,
        )
        if args.demosaic:
            bgr = demosaic_rggb(g)
            out = out_dir / f"{p.stem}_demosaic.png"
            cv2.imwrite(str(out), bgr)
            tg2 = tenengrad(cv2.cvtColor(bgr, cv2.COLOR_BGR2GRAY))
            print(f"  demosaic -> {out.name} tenengrad={tg2:.1f} mean={bgr.mean():.1f}", flush=True)
        if args.pattern_sad and ref is not None:
            a = g[:1080, :1920]
            sad = float(np.mean(np.abs(a.astype(np.float32) - ref.astype(np.float32))))
            corr = float(np.corrcoef(a.ravel(), ref.ravel())[0, 1])
            print(f"  pattern SAD={sad:.2f} corr={corr:.4f} (pass if SAD<8)", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
