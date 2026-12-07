#!/usr/bin/env python3
"""Capture Bit B RGBX frames bound to Motorcomm 10.0.0.100:5010."""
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


def try_save(
    out_dir: Path,
    tag: str,
    saved: int,
    fid: int,
    chunks: dict[int, bytes],
    total: int,
    min_frac: float,
) -> tuple[int, bool]:
    got = len(chunks)
    if total <= 0 or got / total < min_frac:
        return saved, False
    parts = [chunks.get(i, b"\x00" * CHUNK_PAD) for i in range(total)]
    raw = b"".join(parts)
    if len(raw) >= EXPECTED_RGBX:
        rgbx = np.frombuffer(raw[:EXPECTED_RGBX], dtype=np.uint8).reshape((1080, 1920, 4))
        bgr = rgbx[:, :, [2, 1, 0]].copy()
        kind_fmt = "rgbx"
    elif len(raw) >= EXPECTED_Y8:
        plane = np.frombuffer(raw[:EXPECTED_Y8], dtype=np.uint8).reshape((1080, 1920))
        bgr = cv2.cvtColor(plane, cv2.COLOR_GRAY2BGR)
        kind_fmt = "y8"
    else:
        print(f"[cap] short fid={fid} {len(raw)}", flush=True)
        return saved, False
    saved += 1
    out = out_dir / f"frame_mipi_{tag}_f{saved}.png"
    cv2.imwrite(str(out), bgr)
    kind = "full" if got == total else f"partial {got}/{total}"
    print(
        f"[cap] saved({kind}/{kind_fmt}) {out.name} fid={fid} min={int(bgr.min())} "
        f"max={int(bgr.max())} mean={float(bgr.mean()):.1f}",
        flush=True,
    )
    return saved, True


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--bind", default="10.0.0.100")
    ap.add_argument("--port", type=int, default=5010)
    ap.add_argument("--frames", type=int, default=2)
    ap.add_argument("--timeout", type=float, default=90.0)
    ap.add_argument("--tag", default="bitb_n9_rot0")
    ap.add_argument("--min-frac", type=float, default=0.90)
    args = ap.parse_args()

    out_dir = Path(__file__).resolve().parent
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 64 * 1024 * 1024)
    sock.bind((args.bind, args.port))
    sock.settimeout(0.5)
    print(f"[cap] listen {args.bind}:{args.port} tag={args.tag}", flush=True)

    t0 = time.time()
    frames: dict[int, dict[int, bytes]] = {}
    totals: dict[int, int] = {}
    saved = 0
    rx = 0
    last_stat = t0
    cur_fid = None

    while time.time() - t0 < args.timeout and saved < args.frames:
        try:
            data, addr = sock.recvfrom(65535)
        except socket.timeout:
            if time.time() - last_stat > 3.0:
                best_fid = None
                best = 0
                bt = 0
                for f, ch in frames.items():
                    if len(ch) > best:
                        best = len(ch)
                        best_fid = f
                        bt = totals.get(f, 0)
                print(
                    f"[cap] rx={rx} open={len(frames)} best_fid={best_fid} "
                    f"best={best}/{bt}",
                    flush=True,
                )
                last_stat = time.time()
            continue

        rx += 1
        if rx <= 3:
            print(f"[cap] pkt {rx} {addr} {len(data)} hdr={data[:8].hex()}", flush=True)
        if len(data) < 8:
            continue
        fid, cidx, total, _ = struct.unpack_from(">HHHH", data, 0)
        if total == 0 or cidx >= total:
            continue

        # New frame started: try to flush previous
        if cur_fid is not None and fid != cur_fid and cur_fid in frames:
            saved, ok = try_save(
                out_dir, args.tag, saved, cur_fid,
                frames.pop(cur_fid), totals.pop(cur_fid, 0), args.min_frac,
            )
            if ok and saved >= args.frames:
                break

        cur_fid = fid
        frames.setdefault(fid, {})[cidx] = data[8:]
        totals[fid] = total

        if len(frames) > 4:
            for old in sorted(frames.keys())[:-2]:
                if old == cur_fid:
                    continue
                saved, ok = try_save(
                    out_dir, args.tag, saved, old,
                    frames.pop(old), totals.pop(old, 0), args.min_frac,
                )
                if ok and saved >= args.frames:
                    break
            if saved >= args.frames:
                break

        if len(frames.get(fid, {})) == total:
            saved, ok = try_save(
                out_dir, args.tag, saved, fid,
                frames.pop(fid), totals.pop(fid, 0), 1.0,
            )
            if ok and saved >= args.frames:
                break

        if time.time() - last_stat > 5.0:
            best = max((len(v) for v in frames.values()), default=0)
            bt = max(totals.values(), default=0)
            print(f"[cap] rx={rx} open={len(frames)} best={best}/{bt}", flush=True)
            last_stat = time.time()

    print(f"[cap] done rx={rx} saved={saved}", flush=True)
    return 0 if saved >= 1 else 1


if __name__ == "__main__":
    raise SystemExit(main())
