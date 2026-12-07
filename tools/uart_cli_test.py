#!/usr/bin/env python3
"""On-target UART CLI regression. Expects the imgproc prompt on COM3."""
import argparse
import sys
import time

try:
    import serial
except ImportError:
    serial = None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", default="COM3")
    ap.add_argument("--baud", type=int, default=115200)
    args = ap.parse_args()
    if serial is None:
        print("FAIL pyserial missing")
        return 1
    ser = serial.Serial(args.port, args.baud, timeout=0.3)
    buf = ""

    def read_for(sec):
        nonlocal buf
        end = time.time() + sec
        while time.time() < end:
            chunk = ser.read(ser.in_waiting or 1)
            if chunk:
                buf += chunk.decode("latin1", errors="replace")
        return buf

    def cmd(line, must, wait=1.0):
        nonlocal buf
        buf = ""
        ser.write((line + "\r").encode("ascii"))
        text = read_for(wait)
        show = text.replace("\r", "")
        ok = all(s in text for s in must)
        print(f"{'OK' if ok else 'FAIL'} {line!r} -> {show.strip()[:240]}")
        return ok

    try:
        read_for(0.4)
        checks = [
            ("help", ["phase", "bars", "sreg"], 1.2),
            ("ver", ["OK fw=n27"], 0.8),
            ("status", ["wh=", "phase="], 0.8),
            ("stat off", ["OK stat off"], 0.6),
            ("phase 0", ["OK phase=0"], 0.8),
            ("src bilat", ["OK src=0"], 0.8),
            ("fmt rgb", ["OK fmt=rgb"], 0.8),
            ("bars off", ["color bars off"], 0.8),
            ("wb 1024 1024 1024", ["OK wb"], 0.8),
            ("bl 0", ["OK bl"], 0.8),
            ("gamma on", ["OK gamma on"], 1.5),
            ("preg 0x28", ["OK preg"], 0.8),
            ("preg 0x08 1", ["ERR preg write 0x08"], 0.8),
            ("sreg 0x300a", ["OK sreg"], 0.8),
            ("nosuch", ["ERR unknown"], 0.6),
        ]
        nfail = 0
        for line, must, wait in checks:
            if not cmd(line, must, wait):
                nfail += 1
        buf = ""
        ser.write(b"b")
        text = read_for(0.8)
        hot_ok = "bayer=" in text
        print(f"{'OK' if hot_ok else 'FAIL'} hotkey b -> {text.replace(chr(13), '').strip()[:180]}")
        if not hot_ok:
            nfail += 1
        ser.write(b"phase 0\r")
        read_for(0.6)
        print(f"{'PASS' if nfail == 0 else 'FAIL'} uart_cli {nfail} failed")
        return 0 if nfail == 0 else 1
    finally:
        ser.close()


if __name__ == "__main__":
    sys.exit(main())
