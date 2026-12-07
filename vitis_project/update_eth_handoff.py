# -*- coding: utf-8 -*-
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

handoff = ROOT / "vitis_project/DEBUG_HANDOFF.md"
section = """

---

## 8. PC ETH image debug (2026-07-08 PASS)

### Root causes fixed
1. UDP port **5002** taken by `lktsrv.exe` -> use **5010** (`ETH_DST_PORT` + `recv_display.py --port 5010`)
2. Board unicast failed: **no PC MAC in lwIP ARP** -> packets never left GEM (pktmon comp18 ~0 UDP)
3. Fix: `ETH_DST_IP_STR="10.0.0.255"` broadcast + `setup_ps_eth_motorcomm.ps1` static neighbor for board
4. PL DMA idle (raw/eth=0) -> firmware **PS gradient fallback** until Vivado rebuild (`pat_raw_ready=1`)

### PC checks (no Wireshark)
- `netstat -ano | findstr :5010`
- `netsh interface ipv4 show excludedportrange protocol=udp`
- Run `setup_ps_eth_motorcomm.ps1` **before** board boot/burn

### pktmon (Motorcomm YT6801 = pktmon comp **18**)
- `pktmon start --capture --comp 18 ...` then `pktmon counters`

### Verify
```
cd vitis_project && py -3 udp_probe_recv.py   # FRAME ok>0
cd pc_viewer && py -3 recv_display.py --port 5010
```

### Next: PL ISP frames
- RTL: `pat_raw_ready = 1'b1` in imgproc_top_ov5640.v (needs Vivado impl rebuild)
- Optional unicast: enable `ETHARP_SUPPORT_STATIC_ENTRIES` in lwipopts + rebuild liblwip4
"""

text = handoff.read_text(encoding="utf-8", errors="replace")
if "## 8. PC ETH image debug" not in text:
    handoff.write_text(text.rstrip() + section, encoding="utf-8")
    print("DEBUG_HANDOFF updated")

skill = ROOT / ".cursor/skills/imgproc-zynq-debug/SKILL.md"
st = skill.read_text(encoding="utf-8")
rows = """| PC no UDP / WinError 10013 | lktsrv on 5002 / port in use | Use UDP **5010**; `recv_display --port 5010` |
| Board sent frame but PC rx=0 | lwIP no PC MAC (ARP timing) | `10.0.0.255` broadcast or static ARP; setup PC first |
| pktmon comp18 delta=0 | L2 not reaching Motorcomm | Check cable to YT6801; not WiFi/Realtek |
| PL raw/eth=0, dma_wait | pat_raw backpressure / stale bit | `pat_raw_ready=1`; Vivado rebuild; PS grad fallback |"""
if "lktsrv on 5002" not in st:
    st = st.replace(
        "| PS 写 0xA0000008 挂死 | AXI-lite 互联 | 勿写；用 generic `ISP_USE_TEST_RAW` 双 bit |",
        "| PS 写 0xA0000008 挂死 | AXI-lite 互联 | 勿写；用 generic `ISP_USE_TEST_RAW` 双 bit |\n" + rows,
    )
    skill.write_text(st, encoding="utf-8")
    print("SKILL updated")
