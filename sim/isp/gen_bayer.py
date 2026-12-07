#!/usr/bin/env python3
"""Synthetic Bayer frames for img_preprocessor.

Writes stim_c{0..3}.mem (13-bit hex, row-major) and scene_rgb.npy.
CFA id: 0=RGGB 1=GRBG 2=GBRG 3=BGGR.
"""
import os

import numpy as np

W, H = 32, 16
HERE = os.path.dirname(os.path.abspath(__file__))

# 8 vertical bars, values already multiples of 32 so gamma quantize is exact
# on the unmixed channels. A per-pixel ramp keeps a 1-pixel shift unique.
BARS = np.array([
    [8191, 8191, 8191],  # W
    [8191, 8191, 0],     # Y
    [0, 8191, 8191],     # C
    [0, 8191, 0],        # G
    [8191, 0, 8191],     # M
    [8191, 0, 0],        # R
    [0, 0, 8191],        # B
    [0, 0, 0],           # K
], dtype=np.int32)


def quant32(v):
    v = np.clip(v, 0, 8191).astype(np.int32)
    return (v >> 5) << 5


def make_scene():
    rgb = np.zeros((H, W, 3), dtype=np.int32)
    bw = W // 8
    ys, xs = np.mgrid[0:H, 0:W]
    ramp = ((xs * 3 + ys * 5) & 15) << 5  # 0..480 step 32
    for b in range(8):
        x0, x1 = b * bw, (b + 1) * bw
        base = BARS[b]
        for ch in range(3):
            rgb[:, x0:x1, ch] = quant32(base[ch] - ramp[:, x0:x1] // 2)
    return rgb


def cfa_channel(cfa, y, x):
    """Return 0=R 1=G 2=B and a Gr/Gb tag ('R','Gr','Gb','B')."""
    table = {
        0: (("R", "Gr"), ("Gb", "B")),   # RGGB
        1: (("Gr", "R"), ("B", "Gb")),   # GRBG
        2: (("Gb", "B"), ("R", "Gr")),   # GBRG
        3: (("B", "Gb"), ("Gr", "R")),   # BGGR
    }
    return table[cfa][y & 1][x & 1]


def mosaic(rgb, cfa):
    raw = np.zeros((H, W), dtype=np.int32)
    for y in range(H):
        for x in range(W):
            tag = cfa_channel(cfa, y, x)
            ch = 0 if tag in ("R",) else 2 if tag == "B" else 1
            raw[y, x] = int(rgb[y, x, ch])
    return raw


def write_mem(path, raw):
    with open(path, "w", encoding="ascii") as f:
        for v in raw.reshape(-1):
            f.write(f"{int(v) & 0x1FFF:04x}\n")


def main():
    rgb = make_scene()
    np.save(os.path.join(HERE, "scene_rgb.npy"), rgb)
    for cfa in range(4):
        raw = mosaic(rgb, cfa)
        write_mem(os.path.join(HERE, f"stim_c{cfa}.mem"), raw)
        np.save(os.path.join(HERE, f"stim_c{cfa}.npy"), raw)
    print(f"wrote 4 CFA stimuli {W}x{H} in {HERE}")


if __name__ == "__main__":
    main()
