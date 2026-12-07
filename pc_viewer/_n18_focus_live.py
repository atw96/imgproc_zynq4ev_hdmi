#!/usr/bin/env python3
"""Live Tenengrad from UDP Y8/RGBX — turn lens while watching the number."""
from __future__ import annotations

import argparse
import socket
import struct
import time
from pathlib import Path

import cv2
import numpy as np

EXPECTED_RGBX = 1920 * 1080 * 4
EXPECTED_Y8 = 1920 * 1080
CHUNK_PAD = 1464


def tenengrad(gray: np.ndarray) -> float:
    gx = cv2.Sobel(gray, cv2.CV_32F, 1, 0, ksize=3)
    gy = cv2.Sobel(gray, cv2.CV_32F, 0, 1, ksize=3)
    return float(np.mean(gx * gx + gy * gy))


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--bind", default="10.0.0.100")
    ap.add_argument("--port", type=int, default=5010)
    ap.add_argument("--min-frac", type=float, default=0.85)
    args = ap.parse_args()

    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 64 * 1024 * 1024)
    sock.bind((args.bind, args.port))
    sock.settimeout(0.5)
    print(f"[focus] listen {args.bind}:{args.port} — turn focus ring for peak Tenengrad", flush=True)

    frames: dict[int, dict[int, bytes]] = {}
    totals: dict[int, int] = {}
    best = 0.0
    t_last = time.time()

    while True:
        try:
            data, _ = sock.recvfrom(2048)
        except socket.timeout:
            continue
        if len(data) < 8:
            continue
        fid, total, idx = struct.unpack_from(">HHH", data, 0)
        payload = data[8:]
        if fid not in frames:
            frames[fid] = {}
            totals[fid] = total
        frames[fid][idx] = payload
        got = len(frames[fid])
        tot = totals[fid]
        if tot <= 0 or got / tot < args.min_frac:
            continue
        parts = [frames[fid].get(i, b"\x00" * CHUNK_PAD) for i in range(tot)]
        raw = b"".join(parts)
        if len(raw) >= EXPECTED_RGBX:
            rgbx = np.frombuffer(raw[:EXPECTED_RGBX], dtype=np.uint8).reshape((1080, 1920, 4))
            gray = (0.299 * rgbx[:, :, 0] + 0.587 * rgbx[:, :, 1] + 0.114 * rgbx[:, :, 2]).astype(np.float32)
        elif len(raw) >= EXPECTED_Y8:
            gray = np.frombuffer(raw[:EXPECTED_Y8], dtype=np.uint8).reshape((1080, 1920)).astype(np.float32)
        else:
            del frames[fid]
            continue
        tg = tenengrad(gray)
        mean = float(gray.mean())
        if tg > best:
            best = tg
        now = time.time()
        if now - t_last >= 0.25:
            bar = "#" * min(60, int(tg / max(best, 1.0) * 40))
            print(
                f"\r tenengrad={tg:8.1f} best={best:8.1f} mean={mean:5.1f} |{bar:<40}|",
                end="",
                flush=True,
            )
            t_last = now
        # keep only recent fids
        if len(frames) > 8:
            for k in sorted(frames)[:-4]:
                del frames[k]
                totals.pop(k, None)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
