#!/usr/bin/env python3
"""Rebuild ModelSim gold from the 8-bit stimulus (byte<<5), matching RTL."""
import os
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "out")
H, W = 64, 128


def demosaic(raw):
    p = np.pad(raw.astype(np.int32), 1, mode="edge")
    c = p[1:-1, 1:-1]
    n = p[0:-2, 1:-1]
    s = p[2:, 1:-1]
    w = p[1:-1, 0:-2]
    e = p[1:-1, 2:]
    nw = p[0:-2, 0:-2]
    ne = p[0:-2, 2:]
    sw = p[2:, 0:-2]
    se = p[2:, 2:]
    avg_ns = (n + s) >> 1
    avg_we = (w + e) >> 1
    avg_diag = (nw + ne + sw + se) >> 2
    avg_cross = (n + s + w + e) >> 2
    yy, xx = np.mgrid[0:raw.shape[0], 0:raw.shape[1]]
    tag = ((yy & 1) << 1) | (xx & 1)  # BGGR: 0=B 1=Gb 2=Gr 3=R
    R = np.where(tag == 0, avg_diag, np.where(tag == 1, avg_ns, np.where(tag == 2, avg_we, c)))
    G = np.where((tag == 1) | (tag == 2), c, avg_cross)
    B = np.where(tag == 0, c, np.where(tag == 1, avg_we, np.where(tag == 2, avg_ns, avg_diag)))
    return np.stack([R, G, B], axis=2).astype(np.int32)


def sat_shift(v):
    q = v >> 10
    return np.clip(q, 0, 8191).astype(np.int32)


def isp(raw, wb, ccm, lut):
    lin = demosaic(raw)
    wb_im = np.stack([sat_shift(lin[:, :, c] * int(wb[c])) for c in range(3)], axis=2)
    o = np.zeros_like(wb_im)
    for r in range(3):
        acc = (int(ccm[r][0]) * wb_im[:, :, 0]
               + int(ccm[r][1]) * wb_im[:, :, 1]
               + int(ccm[r][2]) * wb_im[:, :, 2])
        o[:, :, r] = sat_shift(acc)
    idx = np.clip(o >> 5, 0, 255)
    g = lut[idx]
    z = np.zeros_like(g)
    z[1:, 1:, :] = g[:-1, :-1, :]
    z[0, :, :] = z[1, :, :]
    z[:, 0, :] = z[:, 1, :]
    return z, lin


def write_rgb(path, rgb):
    with open(path, "w", encoding="ascii") as f:
        for y in range(rgb.shape[0]):
            for x in range(rgb.shape[1]):
                f.write("%d %d %d\n" % (int(rgb[y, x, 0]), int(rgb[y, x, 1]), int(rgb[y, x, 2])))


def stats_of(lin):
    """4x4 subsample on the lagged linear image. lo/hi match the RTL defaults."""
    h, w, _ = lin.shape
    z = np.zeros_like(lin)
    z[1:, 1:, :] = lin[:-1, :-1, :]
    z[0, :, :] = z[1, :, :]
    z[:, 0, :] = z[:, 1, :]
    lo, hi = 410, 7372
    sr = sg = sb = cnt = 0
    bins = [0, 0, 0, 0]
    for y in range(0, h, 4):
        for x in range(0, w, 4):
            r, g, b = int(z[y, x, 0]), int(z[y, x, 1]), int(z[y, x, 2])
            yuma = (r + 2 * g + b) >> 2
            if yuma < 2048:
                bins[0] += 1
            elif yuma < 4096:
                bins[1] += 1
            elif yuma < 6144:
                bins[2] += 1
            else:
                bins[3] += 1
            if lo <= r <= hi and lo <= g <= hi and lo <= b <= hi:
                sr += r
                sg += g
                sb += b
                cnt += 1
    hist = 0
    for b in bins:
        packed = min(255, b >> 1)
        hist = (hist << 8) | packed
    return sr, sg, sb, cnt, hist


def main():
    with open(os.path.join(OUT, "stim_raw.mem"), "r", encoding="ascii") as f:
        stim = np.array([int(line.strip(), 16) for line in f if line.strip()], dtype=np.int32)
    stim = stim.reshape(H, W)
    raw = (stim << 5).astype(np.int32)
    lut = np.loadtxt(os.path.join(OUT, "gamma_srgb.txt"), dtype=np.int32)
    assert lut.shape[0] == 256
    wb = [956, 1024, 873]
    ccm = [[1332, -154, -154], [-154, 1332, -154], [-154, -154, 1332]]
    ident = [[1024, 0, 0], [0, 1024, 0], [0, 0, 1024]]
    ext = [[8000, 0, 0], [0, 0, 0], [0, 0, 0]]
    gold, lin = isp(raw, wb, ccm, lut)
    gid, _ = isp(raw, [1024, 1024, 1024], ident, lut)
    gext, _ = isp(raw, [1024, 1024, 1024], ext, lut)
    write_rgb(os.path.join(OUT, "gold_q.txt"), gold)
    write_rgb(os.path.join(OUT, "gold_id.txt"), gid)
    write_rgb(os.path.join(OUT, "gold_ext.txt"), gext)
    sr, sg, sb, cnt, hist = stats_of(lin)
    with open(os.path.join(OUT, "gold_stats_rtl.txt"), "w", encoding="ascii") as f:
        f.write("%d %d %d %d %d\n" % (sr, sg, sb, cnt, hist))
    print("gold_q mean", gold.mean(), "ext R mean", gext[:, :, 0].mean(), "stats", cnt, hex(hist))


if __name__ == "__main__":
    main()
