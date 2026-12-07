#!/usr/bin/env python3
"""Sync and validate psu_init.tcl from Vivado BD (canonical source only)."""
from __future__ import annotations
import argparse, shutil, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
VITIS = Path(__file__).resolve().parent
CANONICAL_SRC = ROOT / "vivado_proj/imgproc_axu4evb_ov5640.srcs/sources_1/bd/zynq_imgproc_bd/ip/zynq_imgproc_bd_zynq_ultra_ps_e_0_0/psu_init.tcl"
MEM_INIT_COPY = ROOT / "vivado_proj/imgproc_axu4evb_ov5640.ip_user_files/mem_init_files/psu_init.tcl"
DESTINATIONS = [VITIS / "zynq_imgproc_platform/hw/psu_init.tcl", VITIS / "imgproc_baremetal/_ide/psinit/psu_init.tcl"]
PHY_GOOD, PHY_STALE, MIN_SIZE = "0x00F022FF", "0x00F016CF", 600_000

def validate_psu_init(path: Path):
    if not path.is_file():
        return False, {"exists": False, "path": str(path)}
    txt = path.read_text(encoding="utf-8", errors="replace")
    sz = path.stat().st_size
    info = {"path": str(path), "size": sz, "has_phy_good": PHY_GOOD in txt,
            "has_gem3": "GEM3" in txt, "has_stale_phy": PHY_STALE in txt, "size_ok": sz > MIN_SIZE}
    ok = info["has_phy_good"] and info["has_gem3"] and not info["has_stale_phy"] and info["size_ok"]
    return ok, info

def resolve_canonical():
    if not CANONICAL_SRC.is_file():
        raise FileNotFoundError(f"Missing {CANONICAL_SRC}; run regen_psu_init_and_sync.bat")
    ok, info = validate_psu_init(CANONICAL_SRC)
    if not ok:
        raise ValueError(f"Vivado BD psu_init invalid: {info}")
    return CANONICAL_SRC

def sync_psu_init():
    src = resolve_canonical()
    logs = []
    for dst in DESTINATIONS:
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, dst)
        logs.append(f"copied -> {dst.relative_to(ROOT)}")
    if MEM_INIT_COPY.parent.is_dir():
        stale = not MEM_INIT_COPY.is_file()
        if MEM_INIT_COPY.is_file():
            _, info = validate_psu_init(MEM_INIT_COPY)
            stale = info.get("has_stale_phy", False)
        if stale:
            shutil.copy2(src, MEM_INIT_COPY)
            logs.append(f"refreshed mem_init_files -> {MEM_INIT_COPY.relative_to(ROOT)}")
    return logs

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--fix", action="store_true")
    args = ap.parse_args()
    if args.check and not args.fix:
        ok, info = validate_psu_init(DESTINATIONS[0])
        print(f"psu_init: {'OK' if ok else 'FAIL'} phy_good={info.get('has_phy_good')} stale={info.get('has_stale_phy')}")
        return 0 if ok else 1
    try:
        for line in sync_psu_init():
            print(line)
    except (FileNotFoundError, ValueError) as e:
        print(f"ERROR: {e}", file=sys.stderr)
        return 1
    ok, info = validate_psu_init(DESTINATIONS[0])
    print(f"verify: {'OK' if ok else 'FAIL'}")
    return 0 if ok else 1

if __name__ == "__main__":
    sys.exit(main())
