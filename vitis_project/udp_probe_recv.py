#!/usr/bin/env python3
"""Headless UDP probe receiver for imgproc (no OpenCV)."""
import socket
import struct
import sys
import time

PORT = 5010
PROBE_PORT = 5003
IMG_W, IMG_H = 1920, 1080
CHUNK_HDR = 8

def main():
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 8 * 1024 * 1024)
    sock.bind(("", PORT))
    print(f"[probe] listening UDP :{PORT} (probe :{PROBE_PORT}) timeout=60s")
    sock.settimeout(1.0)
    t0 = time.time()
    rx = ok = probe = 0
    frames = {}
    while time.time() - t0 < 60:
        try:
            data, addr = sock.recvfrom(65535)
        except socket.timeout:
            continue
        if len(data) < 4:
            continue
        rx += 1
        if addr[1] == PROBE_PORT or (len(data) < CHUNK_HDR and data.startswith(b"IMGPROC")):
            probe += 1
            print(f"[probe] probe from {addr[0]}:{addr[1]} len={len(data)} tag={data[:20]!r}")
            continue
        if len(data) < CHUNK_HDR:
            continue
        fid, cidx, total, _ = struct.unpack_from(">HHHH", data, 0)
        if fid not in frames:
            frames[fid] = {}
        frames[fid][cidx] = len(data) - CHUNK_HDR
        if len(frames[fid]) == total:
            ok += 1
            nbytes = sum(frames[fid][i] for i in range(total))
            print(f"[probe] FRAME ok={ok} fid={fid} chunks={total} bytes={nbytes} from {addr[0]}")
            del frames[fid]
        if rx % 500 == 0:
            print(f"[probe] rx={rx} frames_ok={ok} probes={probe}")
    print(f"[probe] DONE rx={rx} frames_ok={ok} probes={probe}")
    return 0 if ok > 0 else 1

if __name__ == "__main__":
    sys.exit(main())
