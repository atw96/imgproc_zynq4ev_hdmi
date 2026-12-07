#!/usr/bin/env python3
"""Convert xsct mrd hex dump of RGBX to PNG."""
from __future__ import annotations

import argparse
import re
from pathlib import Path

import cv2
import numpy as np


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("hexfile", type=Path)
    ap.add_argument("-o", "--out", type=Path, required=True)
    ap.add_argument("--h", type=int, default=480)
    ap.add_argument("--w", type=int, default=1920)
    args = ap.parse_args()
    text = args.hexfile.read_text(encoding="utf-8", errors="ignore")
    words = [
        int(m.group(2), 16)
        for m in re.finditer(r"([0-9A-Fa-f]+):\s+([0-9A-Fa-f]+)", text)
    ]
    n = args.h * args.w
    if len(words) < n:
        print(f"[err] need {n} words got {len(words)}")
        return 1
    arr = np.array(
        [(x & 0xFF, (x >> 8) & 0xFF, (x >> 16) & 0xFF) for x in words[:n]],
        dtype=np.uint8,
    ).reshape(args.h, args.w, 3)
    bgr = arr[:, :, ::-1].copy()
    cv2.imwrite(str(args.out), bgr)
    print(f"[ok] {args.out} {bgr.shape} meanRGB={bgr[:,:,2].mean():.1f}/"
          f"{bgr[:,:,1].mean():.1f}/{bgr[:,:,0].mean():.1f}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
