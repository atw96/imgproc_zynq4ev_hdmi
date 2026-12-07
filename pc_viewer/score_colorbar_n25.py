#!/usr/bin/env python3
"""Score OV5640 8-bar colorbar (W-Y-Cy-G-Mg-R-B-K) per N25 plan."""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

import cv2
import numpy as np

NAMES = ["W", "Y", "Cy", "G", "Mg", "R", "B", "K"]


def bar_means(bgr: np.ndarray) -> list[tuple[float, float, float]]:
    """Mid-height, central 1/4 of each bar (avoid inter-bar bilinear bleed)."""
    h, w, _ = bgr.shape
    y0, y1 = h // 3, (2 * h) // 3
    bw = w // 8
    out = []
    for i in range(8):
        x0 = i * bw + (3 * bw) // 8
        x1 = i * bw + (5 * bw) // 8
        roi = bgr[y0:y1, x0:x1, :]
        b, g, r = [float(roi[:, :, c].mean()) for c in range(3)]
        out.append((r, g, b))
    return out


def pass_bar(name: str, rgb: tuple[float, float, float]) -> bool:
    r, g, b = rgb
    if name == "W":
        return r > 200 and g > 200 and b > 200
    if name == "K":
        return r < 40 and g < 40 and b < 40
    if name == "Y":
        return r > 120 and g > 120 and b < 0.4 * min(r, g)
    if name == "Cy":
        return g > 120 and b > 120 and r < 0.4 * min(g, b)
    if name == "G":
        return g > 120 and r < 0.4 * g and b < 0.4 * g
    if name == "Mg":
        return r > 120 and b > 120 and g < 0.4 * min(r, b)
    if name == "R":
        return r > 120 and g < 0.4 * r and b < 0.4 * r
    if name == "B":
        return b > 120 and r < 0.4 * b and g < 0.4 * b
    return False


def score_image(path: Path) -> tuple[int, list[str]]:
    bgr = cv2.imread(str(path), cv2.IMREAD_COLOR)
    if bgr is None:
        raise SystemExit(f"cannot read {path}")
    means = bar_means(bgr)
    ok = 0
    lines = []
    for name, rgb in zip(NAMES, means):
        good = pass_bar(name, rgb)
        ok += int(good)
        r, g, b = rgb
        lines.append(
            f"  {name}: RGB=({r:.1f},{g:.1f},{b:.1f}) {'PASS' if good else 'FAIL'}"
        )
    return ok, lines


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("images", nargs="+", type=Path)
    args = ap.parse_args()
    best = (-1, None)
    for img in args.images:
        sc, lines = score_image(img)
        print(f"{img.name}: {sc}/8")
        print("\n".join(lines))
        if sc > best[0]:
            best = (sc, img.name)
    print(f"BEST: {best[1]} score={best[0]}/8")
    return 0 if best[0] >= 7 else 2


if __name__ == "__main__":
    sys.exit(main())
