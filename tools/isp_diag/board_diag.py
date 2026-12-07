#!/usr/bin/env python3
"""Board ISP color diagnosis.

Sends UART CLI commands, dumps the finished DDR page over XSCT, and scores
Bayer phase. Predicted RTL phase is (cfa ^ 3): the demosaic centre is
{row[0], col[0]} XOR bayer_fmt, and 00 is B (BGGR).

Usage:
  py -3 tools/isp_diag/board_diag.py
  py -3 tools/isp_diag/board_diag.py --port COM3 --bars
"""
import argparse
import os
import subprocess
import sys
import time

import numpy as np

try:
    import cv2
except ImportError:
    cv2 = None

try:
    import serial
except ImportError:
    serial = None

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
TCL = os.path.join(ROOT, "vitis_project", "_mrd_frame.tcl")
OUT = os.path.join(ROOT, "pc_viewer")
XSCT = os.environ.get("XSCT", r"D:\Xilinx\Vitis\2020.1\bin\xsct.bat")
W, H = 1920, 1080
CFA_NAME = ["RGGB", "GRBG", "GBRG", "BGGR"]


def stripe_energy(rgb):
    chroma = rgb[:, :, 0].astype(np.int32) - rgb[:, :, 2].astype(np.int32)
    c = chroma[2:-2, 2:-2]
    even = c[:, 0::2].mean()
    odd = c[:, 1::2].mean()
    return float(abs(even - odd))


def saturation(rgb):
    mx = rgb.max(axis=2)
    mn = rgb.min(axis=2)
    return float((mx - mn)[2:-2, 2:-2].mean())


def demosaic(raw, cfa):
    """Vector bilinear. cfa: 0 RGGB, 1 GRBG, 2 GBRG, 3 BGGR."""
    p = np.pad(raw.astype(np.int32), 1, mode="edge")
    c = p[1:-1, 1:-1]
    n = p[:-2, 1:-1]
    s = p[2:, 1:-1]
    w = p[1:-1, :-2]
    e = p[1:-1, 2:]
    nw = p[:-2, :-2]
    ne = p[:-2, 2:]
    sw = p[2:, :-2]
    se = p[2:, 2:]
    avg_ns = (n + s) >> 1
    avg_we = (w + e) >> 1
    avg_diag = (nw + ne + sw + se) >> 2
    avg_cross = (n + s + w + e) >> 2
    yy, xx = np.indices(raw.shape)
    ry, rx = (yy & 1), (xx & 1)
    # pattern of (ry, rx) -> which of B/Gb/Gr/R, then XOR by cfa
    # native BGGR (cfa 3): (0,0)=B (0,1)=Gb (1,0)=Gr (1,1)=R
    # bayer_sel encoding matches RTL: tag = {ry, rx} ^ (cfa ^ 3)
    tag = ((ry << 1) | rx) ^ (cfa ^ 3)
    r = np.where(tag == 0, avg_diag, np.where(tag == 1, avg_ns, np.where(tag == 2, avg_we, c)))
    g = np.where((tag == 0) | (tag == 3), avg_cross, c)
    b = np.where(tag == 0, c, np.where(tag == 1, avg_we, np.where(tag == 2, avg_ns, avg_diag)))
    return np.stack([r, g, b], axis=2)


def load_frame(path):
    data = np.fromfile(path, dtype=np.uint8)
    need = W * H * 4
    if data.size < need:
        raise SystemExit(f"{path} is {data.size} bytes, need {need}")
    pix = data[:need].reshape(H, W, 4)
    # byte0=R byte1=G byte2=B
    return pix[:, :, 0], pix[:, :, :3]


def save_png(path, rgb):
    if cv2 is None:
        print(f"skip png (no cv2): {path}")
        return
    bgr = rgb[:, :, ::-1].astype(np.uint8)
    cv2.imwrite(path, bgr)
    print(f"wrote {path}")


class Uart:
    def __init__(self, port, baud):
        if serial is None:
            raise SystemExit("pyserial is not installed")
        self.ser = serial.Serial(port, baud, timeout=0.2)
        self.buf = ""

    def close(self):
        self.ser.close()

    def read_for(self, sec):
        end = time.time() + sec
        while time.time() < end:
            n = self.ser.in_waiting
            chunk = self.ser.read(n or 1)
            if chunk:
                self.buf += chunk.decode("latin1", errors="replace")
        return self.buf

    def command(self, line, wait=1.2):
        self.buf = ""
        self.ser.write((line + "\r").encode("ascii"))
        time.sleep(0.05)
        text = self.read_for(wait)
        print(text.replace("\r", ""))
        return text


def mrd(bin_path, port):
    env = os.environ.copy()
    env["HW_PORT"] = str(port)
    env["FRAME_BIN"] = bin_path
    if not os.path.isfile(XSCT):
        raise SystemExit(f"xsct not found: {XSCT}")
    print(f"xsct dump -> {bin_path}")
    proc = subprocess.run(
        [XSCT, TCL],
        cwd=os.path.dirname(TCL),
        env=env,
        text=True,
        capture_output=True,
    )
    sys.stdout.write(proc.stdout)
    sys.stderr.write(proc.stderr)
    if proc.returncode != 0 or "MRD_OK" not in proc.stdout:
        raise SystemExit(f"mrd failed rc={proc.returncode}")


def score_raw(raw, out_dir):
    best = None
    print("raw CFA prediction:")
    for cfa in range(4):
        rgb = demosaic(raw, cfa)
        st = stripe_energy(rgb)
        sat = saturation(rgb)
        png = os.path.join(out_dir, f"raw_cfa{cfa}_{CFA_NAME[cfa]}.png")
        # 8-bit view of the 13-bit-scale linear result
        vis = np.clip(rgb >> 5, 0, 255).astype(np.uint8)
        save_png(png, vis)
        fmt = cfa ^ 3
        print(f"  {CFA_NAME[cfa]:5} rtl_phase={fmt} stripe={st:.1f} sat={sat:.1f}")
        if best is None or st < best[0]:
            best = (st, sat, cfa, fmt)
    return best


def score_rgb(rgb):
    return stripe_energy(rgb.astype(np.int32) << 5), saturation(rgb.astype(np.int32) << 5)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", default="COM3")
    ap.add_argument("--baud", type=int, default=115200)
    ap.add_argument("--jtag", type=int, default=12000)
    ap.add_argument("--bars", action="store_true", help="park PS color bars first")
    ap.add_argument("--skip-raw", action="store_true")
    args = ap.parse_args()
    os.makedirs(OUT, exist_ok=True)
    uart = Uart(args.port, args.baud)
    try:
        uart.read_for(0.3)
        if args.bars:
            uart.command("bars on", wait=2.0)
            print("color bars on — look at HDMI, then this script continues")
            uart.command("bars off", wait=0.8)
        predicted = None
        if not args.skip_raw:
            uart.command("src mipi", wait=0.8)
            time.sleep(0.3)
            raw_bin = os.path.join(OUT, "frame_raw.bin")
            mrd(raw_bin, args.jtag)
            raw, _ = load_frame(raw_bin)
            np.save(os.path.join(OUT, "frame_raw.npy"), raw)
            predicted = score_raw(raw, OUT)
            print(
                f"PREDICT {CFA_NAME[predicted[2]]} phase={predicted[3]} "
                f"stripe={predicted[0]:.1f} sat={predicted[1]:.1f}"
            )
        print("preproc x 4 phases:")
        pre_scores = []
        for ph in range(4):
            uart.command(f"phase {ph}", wait=0.6)
            uart.command("src pre", wait=0.6)
            time.sleep(0.25)
            path = os.path.join(OUT, f"frame_pre_p{ph}.bin")
            mrd(path, args.jtag)
            _, rgb = load_frame(path)
            st, sat = score_rgb(rgb)
            save_png(os.path.join(OUT, f"frame_pre_p{ph}.png"), rgb)
            print(f"  phase {ph} stripe={st:.1f} sat={sat:.1f}")
            pre_scores.append((st, sat, ph))
        best_pre = min(pre_scores, key=lambda t: t[0])
        uart.command("src bilat", wait=0.6)
        uart.command(f"phase {best_pre[2]}", wait=0.6)
        time.sleep(0.3)
        fin = os.path.join(OUT, "frame_final.bin")
        mrd(fin, args.jtag)
        _, rgb = load_frame(fin)
        st, sat = score_rgb(rgb)
        save_png(os.path.join(OUT, "frame_final.png"), rgb)
        print(f"FINAL phase={best_pre[2]} stripe={st:.1f} sat={sat:.1f}")
        print(f"PREPROC best phase={best_pre[2]} stripe={best_pre[0]:.1f} sat={best_pre[1]:.1f}")
        if predicted:
            agree = predicted[3] == best_pre[2]
            print(f"AGREE={agree} predict_phase={predicted[3]} board_phase={best_pre[2]}")
        worst = max(s[0] for s in pre_scores)
        ratio = worst / best_pre[0] if best_pre[0] > 1e-3 else 999.0
        print(f"STRIPE_RATIO worst/best={ratio:.1f}")
        report = os.path.join(OUT, "isp_diag_report.txt")
        with open(report, "w", encoding="utf-8") as f:
            f.write(f"predict={predicted}\n")
            f.write(f"pre={pre_scores}\n")
            f.write(f"final_stripe={st} final_sat={sat} best_phase={best_pre[2]}\n")
            f.write(f"ratio={ratio}\n")
        print(f"wrote {report}")
        if best_pre[0] > 64 and (not predicted or predicted[3] != best_pre[2]):
            print("RTL_SUSPECT all phases striped or prediction disagrees; feed frame_raw.npy to sim")
            return 2
        if ratio < 10.0:
            print("ACCEPT_WEAK stripe ratio < 10")
            return 3
        print("ACCEPT_OK")
        return 0
    finally:
        uart.close()


if __name__ == "__main__":
    sys.exit(main())
