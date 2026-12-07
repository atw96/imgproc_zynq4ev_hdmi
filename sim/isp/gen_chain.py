#!/usr/bin/env python3
"""Flat RGGB/BGGR bars wide enough that an 11x11 window stays inside one bar."""
import os

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
W, H = 96, 20
BAR = 24  # 4 bars: R G B W


def main():
    rgb = np.zeros((H, W, 3), dtype=np.int32)
    colors = [(8160, 0, 0), (0, 8160, 0), (0, 0, 8160), (8160, 8160, 8160)]
    for i, c in enumerate(colors):
        rgb[:, i * BAR:(i + 1) * BAR, :] = c
    # BGGR mosaic — matches bayer_fmt 0 after the N27 fix
    raw = np.empty((H, W), dtype=np.int32)
    raw[0::2, 0::2] = rgb[0::2, 0::2, 2]
    raw[0::2, 1::2] = rgb[0::2, 1::2, 1]
    raw[1::2, 0::2] = rgb[1::2, 0::2, 1]
    raw[1::2, 1::2] = rgb[1::2, 1::2, 0]
    np.save(os.path.join(HERE, "chain_rgb.npy"), rgb)
    with open(os.path.join(HERE, "stim_chain.mem"), "w", encoding="ascii") as f:
        for v in raw.reshape(-1):
            f.write(f"{int(v) & 0x1FFF:04x}\n")
    print(f"chain stim {W}x{H} BGGR")


if __name__ == "__main__":
    main()
