#!/usr/bin/env python3
"""Receive 1920x1080 NV12 (or RGBX) UDP frames from the Zynq board.

Chunk header (8 bytes, big-endian):
  frame_id, chunk_index, chunk_count, format
  format 1 = RGBX, format 2 = NV12

  py -3 recv_nv12.py --port 5010
  py -3 recv_nv12.py --stats-only          # P0 ceiling, no window
  py -3 recv_nv12.py --save 20             # write the next 20 complete frames
"""
import argparse
import socket
import struct
import sys
import threading
import time

import numpy as np

try:
    import cv2
except ImportError:
    cv2 = None

BIND_IP = "10.0.0.100"
IMG_W = 1920
IMG_H = 1080
CHUNK_HDR = 8
NV12_BYTES = IMG_W * IMG_H * 3 // 2
RGBX_BYTES = IMG_W * IMG_H * 4
FMT_RGBX = 1
FMT_NV12 = 2
SLOTS = 16


class Assembler:
    def __init__(self):
        self.buf = [bytearray(RGBX_BYTES) for _ in range(SLOTS)]
        self.seen = [bytearray(8000) for _ in range(SLOTS)]
        self.fid = [-1] * SLOTS
        self.total = [0] * SLOTS
        self.fmt = [0] * SLOTS
        self.got = [0] * SLOTS
        self.lock = threading.Lock()
        self.latest = None
        self.latest_fmt = 0
        self.stats = {
            "rx": 0,
            "ok": 0,
            "drop": 0,
            "partial": 0,
            "fps": 0.0,
            "loss": 0.0,
        }
        self._fps_n = 0
        self._fps_t = time.time()
        self._save_left = 0
        self._save_tag = "n26"
        self.copy_payload = True

    def set_save(self, n, tag):
        self._save_left = n
        self._save_tag = tag

    def _reset_slot(self, s, fid, total, fmt):
        if self.fid[s] >= 0 and self.got[s] != self.total[s]:
            self.stats["partial"] += 1
            missing = self.total[s] - self.got[s]
            self.stats["drop"] += max(missing, 1)
        self.fid[s] = fid
        self.total[s] = total
        self.fmt[s] = fmt
        self.got[s] = 0
        self.seen[s][:] = b"\x00" * len(self.seen[s])

    def push(self, pkt: bytes):
        if len(pkt) < CHUNK_HDR:
            return
        fid, idx, total, fmt = struct.unpack_from(">HHHH", pkt, 0)
        payload = pkt[CHUNK_HDR:]
        self.stats["rx"] += 1
        self.latest_fmt = fmt
        if total == 0 or idx >= total or total > 8000:
            self.stats["drop"] += 1
            return
        s = fid % SLOTS
        if self.fid[s] != fid:
            self._reset_slot(s, fid, total, fmt)
        if self.seen[s][idx]:
            return
        # Full chunks are 8192 bytes (jumbo). Only the last chunk is short.
        stride = 8192
        off = idx * stride
        end = off + len(payload)
        if self.copy_payload:
            if end > len(self.buf[s]):
                self.stats["drop"] += 1
                return
            self.buf[s][off:end] = payload
        self.seen[s][idx] = 1
        self.got[s] += 1
        self.fmt[s] = fmt
        if self.got[s] == self.total[s]:
            nbytes = NV12_BYTES if fmt == FMT_NV12 else RGBX_BYTES
            raw = bytes(self.buf[s][:nbytes])
            self.latest = raw
            self.latest_fmt = fmt
            self.stats["ok"] += 1
            self._fps_n += 1
            now = time.time()
            dt = now - self._fps_t
            if dt >= 1.0:
                self.stats["fps"] = self._fps_n / dt
                self._fps_n = 0
                self._fps_t = now
            # Partials are frames evicted before every chunk arrived.
            self.stats["loss"] = (
                100.0 * self.stats["partial"] / max(1, self.stats["ok"] + self.stats["partial"])
            )
            if self._save_left > 0 and cv2 is not None:
                self._save_frame(raw, fmt)
                self._save_left -= 1
            self.fid[s] = -1

    def _save_frame(self, raw, fmt):
        bgr = decode(raw, fmt)
        name = f"frame_sensor_nv12_{self._save_tag}_{self.stats['ok']:04d}.png"
        cv2.imwrite(name, bgr)
        print(f"\n[SAVE] {name}")

    def snapshot(self):
        with self.lock:
            raw = self.latest
            fmt = self.latest_fmt
            st = dict(self.stats)
        return raw, fmt, st


def decode(raw: bytes, fmt: int):
    if fmt == FMT_NV12:
        nv = np.frombuffer(raw, dtype=np.uint8, count=NV12_BYTES)
        nv = nv.reshape((IMG_H * 3 // 2, IMG_W))
        if cv2 is None:
            return np.repeat(nv[:IMG_H, :, None], 3, axis=2)
        return cv2.cvtColor(nv, cv2.COLOR_YUV2BGR_NV12)
    rgba = np.frombuffer(raw, dtype=np.uint8, count=RGBX_BYTES).reshape((IMG_H, IMG_W, 4))
    return rgba[:, :, [2, 1, 0]].copy()


def recv_loop(sock: socket.socket, asm: Assembler, stop: threading.Event):
    buf = bytearray(65535)
    while not stop.is_set():
        try:
            n = sock.recv_into(buf)
        except socket.timeout:
            continue
        except OSError as exc:
            print(f"[RX] {exc}", file=sys.stderr)
            break
        if n:
            asm.push(memoryview(buf)[:n])


def main():
    ap = argparse.ArgumentParser(description="NV12/RGBX UDP viewer")
    ap.add_argument("--port", type=int, default=5010)
    ap.add_argument("--bind", default=BIND_IP)
    ap.add_argument("--stats-only", action="store_true")
    ap.add_argument("--save", type=int, default=0)
    ap.add_argument("--tag", default="n26")
    ap.add_argument("--seconds", type=int, default=0, help="exit after N seconds (0=forever)")
    args = ap.parse_args()

    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    try:
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 64 * 1024 * 1024)
    except OSError as exc:
        print(f"[RX] SO_RCVBUF 64MB rejected: {exc}")
    sock.bind((args.bind, args.port))
    sock.settimeout(0.5)
    rcv = sock.getsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF)
    print(f"[RX] {args.bind}:{args.port} SO_RCVBUF={rcv}")

    asm = Assembler()
    asm.copy_payload = not args.stats_only
    if args.save:
        asm.set_save(args.save, args.tag)
    stop = threading.Event()
    threading.Thread(target=recv_loop, args=(sock, asm, stop), daemon=True).start()

    t_end = time.time() + args.seconds if args.seconds else None
    if args.stats_only or cv2 is None:
        if cv2 is None and not args.stats_only:
            print("[RX] opencv missing, stats only")
        last = 0
        while t_end is None or time.time() < t_end:
            time.sleep(1.0)
            _, _, st = asm.snapshot()
            label = "NV12" if asm.latest_fmt == FMT_NV12 else (
                "RGBX" if asm.latest_fmt == FMT_RGBX else "none")
            print(
                f"[RX] {label} fps={st['fps']:.1f} ok={st['ok']} partial={st['partial']} "
                f"loss={st['loss']:.2f}% pkts={st['rx']}",
                flush=True,
            )
            if st["ok"] == last and args.seconds:
                pass
            last = st["ok"]
        stop.set()
        return

    cv2.namedWindow("sensor NV12", cv2.WINDOW_NORMAL)
    cv2.resizeWindow("sensor NV12", 960, 540)
    while t_end is None or time.time() < t_end:
        raw, fmt, st = asm.snapshot()
        if raw is None:
            frame = np.zeros((540, 960, 3), np.uint8)
            cv2.putText(frame, f"wait {args.bind}:{args.port}", (40, 270),
                        cv2.FONT_HERSHEY_SIMPLEX, 0.8, (0, 200, 255), 2)
        else:
            frame = decode(raw, fmt)
            label = "NV12" if fmt == FMT_NV12 else "RGBX"
            cv2.putText(
                frame,
                f"{label}  fps={st['fps']:.1f}  ok={st['ok']}  partial={st['partial']}  loss={st['loss']:.2f}%",
                (16, 36), cv2.FONT_HERSHEY_SIMPLEX, 0.8, (0, 255, 0), 2,
            )
        cv2.imshow("sensor NV12", frame)
        key = cv2.waitKey(1) & 0xFF
        if key in (ord("q"), ord("Q"), 27):
            break
    stop.set()
    cv2.destroyAllWindows()
    _, _, st = asm.snapshot()
    print(f"[RX] done ok={st['ok']} partial={st['partial']} fps={st['fps']:.1f}")


if __name__ == "__main__":
    main()
