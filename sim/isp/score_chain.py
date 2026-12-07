#!/usr/bin/env python3
"""Saturation / hue of preproc vs enhance+bilateral on flat colour bars."""
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
W, H = 96, 20
BAR = 24
# Centres sit >5 px from a bar edge, outside the 11x11 and 5-tap windows.
INSET = (12, 18)


def load(path):
    """Keep X pixels as -1 so a few reciprocal-LUT holes do not drop the frame."""
    pix = []
    if not os.path.isfile(path):
        return None
    with open(path, "r", encoding="ascii") as f:
        for line in f:
            p = line.split()
            if len(p) < 3 or "x" in line.lower():
                pix.append([-1, -1, -1])
            else:
                pix.append([int(p[0]), int(p[1]), int(p[2])])
    rows = len(pix) // W
    if rows < 8:
        print(f"{path}: only {rows} rows")
        return None
    return np.array(pix[: rows * W], dtype=np.int32).reshape(rows, W, 3)


def sat(rgb):
    return rgb.max(axis=-1) - rgb.min(axis=-1)


def row_locked(row):
    """True when the four bar centres are still R, G, B, white."""
    centres = [row[i * BAR + 14] for i in range(4)]
    if any(int(c[0]) < 0 for c in centres):
        return False
    dom = [int(np.argmax(c)) for c in centres[:3]]
    white = centres[3]
    bright = all(int(c.max()) > 6000 for c in centres)
    return dom == [0, 1, 2] and bright and int(white.max() - white.min()) < 500


def main():
    pre = load(os.path.join(HERE, "chain_pre.txt"))
    post = load(os.path.join(HERE, "chain_bilat.txt"))
    if pre is None or post is None:
        print("FAIL chain dumps missing or short")
        return 1
    # Demosaic itself must be saturated on the source frame.
    pre_sat = []
    for i, name in enumerate(("R", "G", "B")):
        block = pre[4:-2, i * BAR + INSET[0]:i * BAR + INSET[1]]
        block = block[np.all(block >= 0, axis=-1)]
        s = float(sat(block).mean()) if len(block) else 0.0
        pre_sat.append(s)
        print(f"pre {name} sat={s:.0f}")
        if s < 4000:
            print("FAIL preproc centre is not saturated")
            return 1
    locked = []
    for y in range(post.shape[0]):
        if row_locked(post[y]):
            locked.append(y)
    print(f"bilateral locked rows: {locked}")
    if len(locked) < 3:
        print("FAIL fewer than 3 rows kept R/G/B/W after enhance+bilateral")
        return 1
    worst = 0.0
    # Reference is the flat bar level (8160), not a shifted preproc coordinate.
    for y in locked:
        for i, name in enumerate(("R", "G", "B")):
            pix = post[y, i * BAR + 14]
            s = int(pix.max() - pix.min())
            drop = (8160 - s) / 8160.0
            worst = max(worst, drop)
            if drop > 0.20:
                print(f"FAIL y={y} {name} sat={s} drop={drop*100:.1f}%")
                return 1
    print(f"PASS chain saturation on {len(locked)} rows, worst drop {worst*100:.1f}%")
    return 0


if __name__ == "__main__":
    sys.exit(main())
