#!/usr/bin/env python3
"""Golden bilinear demosaic and score for tb_img_preprocessor.

RTL centre is one row and one column behind the pixel being written, so a
correct pipeline matches the golden frame at shift (dy, dx) = (-1, -1).
Gamma identity LUT keeps only the top 8 bits: (v >> 5) << 5.
"""
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
W, H = 32, 16
CFA_NAME = ["RGGB", "GRBG", "GBRG", "BGGR"]


def cfa_tag(cfa, y, x):
    table = {
        0: (("R", "Gr"), ("Gb", "B")),
        1: (("Gr", "R"), ("B", "Gb")),
        2: (("Gb", "B"), ("R", "Gr")),
        3: (("B", "Gb"), ("Gr", "R")),
    }
    return table[cfa][y & 1][x & 1]


def sample(raw, y, x):
    h, w = raw.shape
    y = 0 if y < 0 else (h - 1 if y >= h else y)
    x = 0 if x < 0 else (w - 1 if x >= w else x)
    return int(raw[y, x])


def demosaic(raw, cfa):
    """Bit-accurate 3x3 bilinear. Truncating shifts match the RTL."""
    h, w = raw.shape
    rgb = np.zeros((h, w, 3), dtype=np.int32)
    for y in range(h):
        for x in range(w):
            c = sample(raw, y, x)
            n = sample(raw, y - 1, x)
            s = sample(raw, y + 1, x)
            w_ = sample(raw, y, x - 1)
            e = sample(raw, y, x + 1)
            nw = sample(raw, y - 1, x - 1)
            ne = sample(raw, y - 1, x + 1)
            sw = sample(raw, y + 1, x - 1)
            se = sample(raw, y + 1, x + 1)
            avg_ns = (n + s) >> 1
            avg_we = (w_ + e) >> 1
            avg_diag = (nw + ne + sw + se) >> 2
            avg_cross = (n + s + w_ + e) >> 2
            tag = cfa_tag(cfa, y, x)
            if tag == "B":
                r, g, b = avg_diag, avg_cross, c
            elif tag == "Gb":
                r, g, b = avg_ns, c, avg_we
            elif tag == "Gr":
                r, g, b = avg_we, c, avg_ns
            else:
                r, g, b = c, avg_cross, avg_diag
            rgb[y, x, 0] = r
            rgb[y, x, 1] = g
            rgb[y, x, 2] = b
    return (rgb >> 5) << 5


def stripe_energy(rgb):
    """Mean |even-col chroma - odd-col chroma|. High when G and R/B are swapped."""
    chroma = rgb[:, :, 0].astype(np.int32) - rgb[:, :, 2].astype(np.int32)
    # ignore a 2 px border
    c = chroma[2:-2, 2:-2]
    if c.shape[1] < 2:
        return 0.0
    even = c[:, 0::2].mean()
    odd = c[:, 1::2].mean()
    return float(abs(even - odd))


def load_rtl(path):
    """Return dict (cfa, fmt, mode) -> (H, W, 3) int32. mode 0/1/2."""
    frames = {}
    buckets = {}
    with open(path, "r", encoding="ascii") as f:
        for line in f:
            p = line.split()
            if len(p) != 8:
                continue
            cfa, fmt, mode = int(p[0]), int(p[1]), int(p[2])
            r, g, b = int(p[5]), int(p[6]), int(p[7])
            buckets.setdefault((cfa, fmt, mode), []).append((r, g, b))
    for key, pix in buckets.items():
        if len(pix) != W * H:
            frames[key] = np.array(pix, dtype=np.int32)  # ragged, scored later
        else:
            frames[key] = np.array(pix, dtype=np.int32).reshape(H, W, 3)
    return frames, buckets


def max_err(rtl, gold, dy, dx, border=2):
    h, w, _ = gold.shape
    errs = []
    for y in range(border, h - border):
        for x in range(border, w - border):
            gy, gx = y + dy, x + dx
            if gy < border or gx < border or gy >= h - border or gx >= w - border:
                continue
            errs.append(int(np.max(np.abs(rtl[y, x].astype(np.int32) - gold[gy, gx]))))
    if not errs:
        return 999999
    return max(errs)


def best_shift(rtl, gold, border=2):
    best = (999999, 0, 0)
    for dy in range(-2, 3):
        for dx in range(-2, 3):
            e = max_err(rtl, gold, dy, dx, border)
            if e < best[0]:
                best = (e, dy, dx)
    return best


def main():
    rtl_path = os.path.join(HERE, "rtl_out.txt")
    if not os.path.isfile(rtl_path):
        print("FAIL missing rtl_out.txt")
        return 1
    frames, buckets = load_rtl(rtl_path)
    nfail = 0
    shifts = []
    print("cfa   fmt  err  dy dx  stripe  n_f0 n_f1 n_gap")
    for cfa in range(4):
        raw = np.load(os.path.join(HERE, f"stim_c{cfa}.npy"))
        gold = demosaic(raw, cfa)
        winners = []
        for fmt in range(4):
            key0 = (cfa, fmt, 0)
            key1 = (cfa, fmt, 1)
            key2 = (cfa, fmt, 2)
            n0 = len(buckets.get(key0, []))
            n1 = len(buckets.get(key1, []))
            n2 = len(buckets.get(key2, []))
            if n0 != W * H or key0 not in frames or frames[key0].ndim != 3:
                print(f"{CFA_NAME[cfa]:5} {fmt}  FRAME_LEN {n0} expected {W*H}")
                nfail += 1
                continue
            rtl = frames[key0]
            err, dy, dx = best_shift(rtl, gold)
            st = stripe_energy(rtl)
            print(f"{CFA_NAME[cfa]:5} {fmt:3} {err:5} {dy:3} {dx:3} {st:8.1f} {n0:5} {n1:5} {n2:5}")
            if err <= 1:
                winners.append((fmt, err, dy, dx, st))
            # frame2 and gap must match frame1 exactly (no phase drift)
            for mode, label in ((1, "frame2"), (2, "gap")):
                key = (cfa, fmt, mode)
                if key not in frames or frames[key].shape != rtl.shape:
                    print(f"  FAIL {CFA_NAME[cfa]} fmt {fmt} {label} missing/short")
                    nfail += 1
                elif not np.array_equal(frames[key], rtl):
                    diff = int(np.max(np.abs(frames[key].astype(np.int32) - rtl.astype(np.int32))))
                    print(f"  FAIL {CFA_NAME[cfa]} fmt {fmt} {label} != frame1 max {diff}")
                    nfail += 1
        if len(winners) != 1:
            print(f"  FAIL {CFA_NAME[cfa]} expected exactly 1 fmt within 1 LSB, got {len(winners)}")
            nfail += 1
        else:
            fmt, err, dy, dx, st = winners[0]
            shifts.append((dy, dx))
            if st > 64.0:
                print(f"  FAIL {CFA_NAME[cfa]} winning fmt {fmt} stripe {st:.1f} > 64")
                nfail += 1
            else:
                print(f"  OK   {CFA_NAME[cfa]} -> bayer_fmt {fmt} shift ({dy},{dx}) stripe {st:.1f}")
    if shifts and len(set(shifts)) != 1:
        print(f"FAIL winning shift differs across CFA: {shifts}")
        nfail += 1
    if nfail:
        print(f"FAIL {nfail} checks")
        return 1
    print("PASS demosaic 4x4 + gap + two-frame")
    return 0


if __name__ == "__main__":
    sys.exit(main())
