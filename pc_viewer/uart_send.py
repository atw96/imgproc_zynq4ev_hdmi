#!/usr/bin/env python3
"""Send bytes to board UART (default COM3 @115200) and optionally read reply."""
from __future__ import annotations

import argparse
import sys
import time

try:
    import serial
except ImportError:
    print("pip install pyserial", file=sys.stderr)
    raise


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", default="COM3")
    ap.add_argument("--baud", type=int, default=115200)
    ap.add_argument("--cmd", required=True, help="chars to send, e.g. t3b")
    ap.add_argument("--gap", type=float, default=0.35, help="sec between chars")
    ap.add_argument("--read", type=float, default=2.0, help="sec to read after")
    args = ap.parse_args()

    ser = serial.Serial(args.port, args.baud, timeout=0.2)
    time.sleep(0.05)
    # drain
    while ser.in_waiting:
        ser.read(ser.in_waiting)
    for ch in args.cmd:
        ser.write(ch.encode("ascii"))
        ser.flush()
        print(f"[uart] sent {ch!r}", flush=True)
        time.sleep(args.gap)
    t0 = time.time()
    buf = b""
    while time.time() - t0 < args.read:
        chunk = ser.read(4096)
        if chunk:
            buf += chunk
            sys.stdout.write(chunk.decode("latin1", errors="replace"))
            sys.stdout.flush()
    ser.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
