#!/usr/bin/env python3
"""Analyze RGBX frame for Bayer phase / channel balance / 2px checker energy."""
from __future__ import annotations

import argparse
from pathlib import Path

import cv2
import numpy as np


def checker_energy_2px(ch: np.ndarray) -> float:
    """Energy of 2-pixel period checkerboard (Bayer phase mismatch signature)."""
    # difference of even/odd rows and cols
    e = ch.astype(np.float32)
    drow = np.mean(np.abs(e[0::2, :] - e[1::2, :]))
    dcol = np.mean(np.abs(e[:, 0::2] - e[:, 1::2]))
    return float(drow + dcol)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("images", nargs="+", type=Path)
    args = ap.parse_args()

    for p in args.images:
        bgr = cv2.imread(str(p), cv2.IMREAD_COLOR)
        if bgr is None:
            print(f"[err] cannot read {p}")
            continue
        b, g, r = cv2.split(bgr)
        h, w = b.shape
        print(f"=== {p.name} {w}x{h} ===")
        for name, ch in (("R", r), ("G", g), ("B", b)):
            print(
                f"  {name}: mean={ch.mean():.1f} std={ch.std():.1f} "
                f"min={int(ch.min())} max={int(ch.max())} "
                f"checker2={checker_energy_2px(ch):.2f}"
            )
        # channel correlation (colorful if R/G/B differ)
        rg = float(np.corrcoef(r.ravel()[::64], g.ravel()[::64])[0, 1])
        rb = float(np.corrcoef(r.ravel()[::64], b.ravel()[::64])[0, 1])
        gb = float(np.corrcoef(g.ravel()[::64], b.ravel()[::64])[0, 1])
        print(f"  corr RG={rg:.3f} RB={rb:.3f} GB={gb:.3f}")
        grayish = abs(r.mean() - g.mean()) < 2 and abs(g.mean() - b.mean()) < 2
        print(f"  grayish={grayish}  (False => real color)")
        # suggested WB to equalize means on gray card (Q10, 1024=1.0)
        m = max(r.mean(), g.mean(), b.mean(), 1.0)
        wr = int(round(1024 * m / max(r.mean(), 1.0)))
        wg = int(round(1024 * m / max(g.mean(), 1.0)))
        wb = int(round(1024 * m / max(b.mean(), 1.0)))
        print(f"  suggested WB Q10: R={wr} G={wg} B={wb}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
