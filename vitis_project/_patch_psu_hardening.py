#!/usr/bin/env python3
"""One-shot patch helper for psu_init hardening (local dev)."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

# server.py indent
p = ROOT / "mcp_server/server.py"
t = p.read_text(encoding="utf-8")
t = t.replace(
    "def _fix_psu_init() -> tuple[int, str]:\n  return _run",
    "def _fix_psu_init() -> tuple[int, str]:\n    return _run",
)
p.write_text(t, encoding="utf-8")

# burn_silent.bat
bs = ROOT / "vitis_project/burn_silent.bat"
bt = bs.read_text(encoding="utf-8")
needle = 'ping 127.0.0.1 -n 2 >nul\n\nstart "hw_server"'
insert = """ping 127.0.0.1 -n 2 >nul

echo [burn] preflight + fix psu_init (mandatory)
py -3 "%SCRIPT_DIR%preflight_debug.py" --fix
if errorlevel 1 (
  echo ===== RESULT: FAIL ^(preflight before burn^) =====
  echo Fix psu_init / kill JTAG, cold-boot board, retry.
  exit /b 1
)

start "hw_server\""""
if "preflight + fix psu_init" not in bt:
    if needle not in bt:
        raise SystemExit("burn_silent needle missing")
    bt = bt.replace(needle, insert)
    bs.write_text(bt, encoding="utf-8")
    print("burn_silent patched")
else:
    print("burn_silent already patched")

print("ok")
