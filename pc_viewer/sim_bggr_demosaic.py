#!/usr/bin/env python3
import cv2
import numpy as np

bayer = cv2.imread("frame_mipi_n25_raw_cb_f1.png")[:, :, 0].astype(np.int32)
h, w = bayer.shape


def demosaic_bggr(bay, row_xor=0, col_xor=0):
    p = np.pad(bay, 1, mode="edge")
    cen = p[1:-1, 1:-1]
    n, s = p[0:-2, 1:-1], p[2:, 1:-1]
    wst, e = p[1:-1, 0:-2], p[1:-1, 2:]
    nw, ne = p[0:-2, 0:-2], p[0:-2, 2:]
    sw, se = p[2:, 0:-2], p[2:, 2:]
    avg_ns = (n + s) / 2
    avg_we = (wst + e) / 2
    avg_cross = (n + s + wst + e) / 4
    avg_diag = (nw + ne + sw + se) / 4
    rr = (np.arange(h)[:, None] & 1) ^ row_xor
    cc = (np.arange(w)[None, :] & 1) ^ col_xor
    sel = (rr << 1) | cc
    # BGGR: 00=B 01=Gb 10=Gr 11=R
    R = np.where(sel == 0, avg_diag, np.where(sel == 1, avg_ns, np.where(sel == 2, avg_we, cen)))
    G = np.where((sel == 1) | (sel == 2), cen, avg_cross)
    B = np.where(sel == 0, cen, np.where(sel == 1, avg_we, np.where(sel == 2, avg_ns, avg_diag)))
    return np.stack([R, G, B], -1)


CHECKS = {
    "W": lambda r, g, b: r > 200 and g > 200 and b > 200,
    "K": lambda r, g, b: r < 40 and g < 40 and b < 40,
    "Y": lambda r, g, b: r > 120 and g > 120 and b < 0.4 * min(r, g),
    "Cy": lambda r, g, b: g > 120 and b > 120 and r < 0.4 * min(g, b),
    "G": lambda r, g, b: g > 120 and r < 0.4 * g and b < 0.4 * g,
    "Mg": lambda r, g, b: r > 120 and b > 120 and g < 0.4 * min(r, b),
    "R": lambda r, g, b: r > 120 and g < 0.4 * r and b < 0.4 * r,
    "B": lambda r, g, b: b > 120 and r < 0.4 * b and g < 0.4 * b,
}


def score(rgb, tag):
    bgr = np.clip(rgb[..., ::-1], 0, 255).astype(np.uint8)
    bw = w // 8
    names = "W Y Cy G Mg R B K".split()
    ok = 0
    print(tag)
    for i, n in enumerate(names):
        x0 = i * bw + bw // 4
        x1 = i * bw + 3 * bw // 4
        roi = bgr[h // 4 : 3 * h // 4, x0:x1]
        b, g, r = [float(roi[:, :, c].mean()) for c in range(3)]
        good = CHECKS[n](r, g, b)
        ok += int(good)
        flag = "PASS" if good else "FAIL"
        print(f"  {n}: ({r:.0f},{g:.0f},{b:.0f}) {flag}")
    print(f"  SCORE {ok}/8")
    cv2.imwrite(f"sim_bggr_{tag}.png", bgr)
    return ok


best = (-1, None)
for rx in (0, 1):
    for cx in (0, 1):
        sc = score(demosaic_bggr(bayer, rx, cx), f"r{rx}c{cx}")
        if sc > best[0]:
            best = (sc, f"r{rx}c{cx}")
print("BEST", best)
