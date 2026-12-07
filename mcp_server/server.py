#!/usr/bin/env python3
"""MCP server: imgproc_mpsoc ZynqMP JTAG / build / BSP / psu_init tools."""
from __future__ import annotations

import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
VITIS = ROOT / "vitis_project"
PREFLIGHT = VITIS / "preflight_debug.py"
FIX_PSU = VITIS / "fix_psu_init.py"

try:
    from mcp.server import Server
    from mcp.server.stdio import stdio_server
    from mcp import types
except ImportError:
    print("ERROR: pip install -r mcp_server/requirements.txt", file=sys.stderr)
    sys.exit(1)

server = Server("imgproc-zynq-debug")


def _run(cmd: list[str], cwd: Path | None = None, timeout: int = 600) -> tuple[int, str]:
    try:
        p = subprocess.run(
            cmd, cwd=cwd or ROOT, capture_output=True, text=True,
            timeout=timeout, errors="replace",
        )
        return p.returncode, ((p.stdout or "") + (p.stderr or "")).strip()
    except subprocess.TimeoutExpired:
        return 124, f"TIMEOUT {timeout}s"
    except FileNotFoundError as e:
        return 127, str(e)


def _kill_jtag() -> tuple[int, str]:
    return _run(["cmd", "/c", str(VITIS / "_kill_jtag_all.bat")])


def _fix_psu_init() -> tuple[int, str]:
    return _run([sys.executable, str(FIX_PSU), "--fix"])


def _preflight_fix() -> tuple[int, str]:
    return _run([sys.executable, str(PREFLIGHT), "--fix", "--json"])


def _ensure_burn_ready() -> tuple[bool, list[str]]:
    """Kill JTAG, fix psu_init+axidma, preflight must PASS before burn."""
    parts: list[str] = []
    rc, out = _kill_jtag()
    parts.append(f"[kill_jtag] exit={rc}\n{out}")
    rc, out = _preflight_fix()
    parts.append(f"[preflight+fix] exit={rc}\n{out}")
    if rc != 0:
        parts.append(
            "ABORT: preflight FAIL after auto-fix. "
            "Check psu_init phy=0x00F022FF, kill hw_server, then retry."
        )
        return False, parts
    parts.append(
        "READY for HOT burn (default): no cold-boot needed for repeated loads.\n"
        "Cold-boot ONLY if last burn left DAP stuck (PSU not found / dow timeout after fpga OK)."
    )
    return True, parts


@server.list_tools()
async def list_tools() -> list[types.Tool]:
    return [
        types.Tool(
            name="preflight_check",
            description=(
                "����Ԥ�졣auto_fix=true ʱ���� kill JTAG������������ fix_psu_init �� "
                "fix_axidma����¼ǰ���� PASS"
            ),
            inputSchema={
                "type": "object",
                "properties": {"auto_fix": {"type": "boolean", "default": True}},
            },
        ),
        types.Tool(
            name="ensure_burn_ready",
            description=(
                "��¼ǰ�̶�������kill_jtag + preflight --fix��"
                "δ PASS ���ֹ burn��Agent ��¼ǰ�����ȵ��˹��߻� burn_imgproc"
            ),
            inputSchema={"type": "object", "properties": {}},
        ),
        types.Tool(
            name="fix_psu_init",
            description="�� Vivado BD canonical ͬ�� psu_init��ȥ�� stale 0x00F016CF��д�� 0x00F022FF��",
            inputSchema={"type": "object", "properties": {}},
        ),
        types.Tool(name="kill_jtag", description="Kill xsct/hw_server/cs_server",
                   inputSchema={"type": "object", "properties": {}}),
        types.Tool(name="fix_axidma_bsp", description="Sync BSP sg_length_width",
                   inputSchema={"type": "object", "properties": {}}),
        types.Tool(
            name="sync_hw",
            description="deploy.bat sync + ǿ�� fix_psu_init У�飨sync �󲻵ò��� stale PHY��",
            inputSchema={"type": "object", "properties": {}},
        ),
        types.Tool(name="build_firmware", description="deploy.bat build",
                   inputSchema={"type": "object", "properties": {}}),
        types.Tool(
            name="burn_imgproc",
            description=(
                "Recommended burn entry. Default mode=hot: ensure_burn_ready + burn_hot.bat. "
                "Canonical sequence: psu_init -> fpga -> halt A53 "
                "(bootloop + clear-registers) -> dow. NEVER halt before fpga. "
                "mode=norst uses burn_silent (same tcl); mode=elf uses burn_elf_only. "
                "Cold-boot only when DAP stuck (sctlr_el3 / DONE / PSU missing)."
            ),
            inputSchema={
                "type": "object",
                "properties": {
                    "skip_preflight": {"type": "boolean", "default": False},
                    "mode": {
                        "type": "string",
                        "enum": ["hot", "norst", "elf"],
                        "default": "hot",
                        "description": (
                            "hot=burn_hot.bat / program_jtag.tcl (default); "
                            "norst=burn_silent.bat (aliases same sequence); "
                            "elf=ELF only (PL already loaded)"
                        ),
                    },
                },
            },
        ),
        types.Tool(
            name="burn_nettest",
            description="09_ps_net ������¼���� ensure_burn_ready��",
            inputSchema={"type": "object", "properties": {}},
        ),
        types.Tool(name="get_debug_playbook", description="Debug SKILL.md",
                   inputSchema={"type": "object", "properties": {}}),
    ]


@server.call_tool()
async def call_tool(name: str, arguments: dict) -> list[types.TextContent]:
    if name == "preflight_check":
        args = [sys.executable, str(PREFLIGHT)]
        if arguments.get("auto_fix", True):
            args.append("--fix")
        args.append("--json")
        rc, out = _run(args)
        return [types.TextContent(type="text", text=f"exit={rc}\n{out}")]

    if name == "ensure_burn_ready":
        ok, parts = _ensure_burn_ready()
        parts.append("PASS" if ok else "FAIL")
        return [types.TextContent(type="text", text="\n".join(parts))]

    if name == "fix_psu_init":
        rc, out = _fix_psu_init()
        return [types.TextContent(type="text", text=f"exit={rc}\n{out}")]

    if name == "kill_jtag":
        rc, out = _kill_jtag()
        return [types.TextContent(type="text", text=f"exit={rc}\n{out}")]

    if name == "fix_axidma_bsp":
        rc, out = _run([sys.executable, str(VITIS / "fix_axidma_sg_length.py")])
        return [types.TextContent(type="text", text=f"exit={rc}\n{out}")]

    if name == "sync_hw":
        parts: list[str] = []
        rc, out = _run(["cmd", "/c", "deploy.bat", "sync"], cwd=VITIS, timeout=300)
        parts.append(f"[sync] exit={rc}\n{out}")
        if rc != 0:
            return [types.TextContent(type="text", text="\n".join(parts) + "\nABORT")]
        rc, out = _fix_psu_init()
        parts.append(f"[fix_psu_init post-sync] exit={rc}\n{out}")
        rc, out = _run([sys.executable, str(PREFLIGHT), "--json"])
        parts.append(f"[preflight verify] exit={rc}\n{out}")
        if rc != 0:
            parts.append("ABORT: psu_init still invalid after sync+fix")
        return [types.TextContent(type="text", text="\n".join(parts))]

    if name == "build_firmware":
        rc, out = _run(["cmd", "/c", "deploy.bat", "build"], cwd=VITIS, timeout=900)
        return [types.TextContent(type="text", text=f"exit={rc}\n{out}")]

    if name == "burn_imgproc":
        parts: list[str] = []
        mode = str(arguments.get("mode") or "hot").lower()
        if mode not in ("hot", "norst", "elf"):
            return [types.TextContent(type="text", text=f"ERROR: bad mode={mode}")]
        if not arguments.get("skip_preflight"):
            ok, ready_parts = _ensure_burn_ready()
            parts.extend(ready_parts)
            if not ok:
                return [types.TextContent(type="text", text="\n".join(parts))]
        else:
            rc, out = _kill_jtag()
            parts.append(f"[kill only] exit={rc}\n{out}")
        bat = {
            "hot": "burn_hot.bat",
            "norst": "burn_silent.bat",
            "elf": "burn_elf_only.bat",
        }[mode]
        parts.append(f"[burn mode={mode}] {bat}")
        rc, out = _run(["cmd", "/c", bat], cwd=VITIS, timeout=300)
        parts.append(f"[burn] exit={rc}\n{out}")
        ok_flag = (VITIS / ".program_jtag.ok").is_file()
        parts.append("PASS" if ok_flag else "FAIL")
        if not ok_flag:
            parts.append(
                "RECOVERY: if PSU not found / dow timeout after fpga OK / DAP stuck -> "
                "power-cycle >=10s then burn_imgproc mode=hot again within 30s. "
                "Otherwise close Vivado HW Manager, kill_jtag, retry HOT (no cold-boot)."
            )
        return [types.TextContent(type="text", text="\n".join(parts))]

    if name == "burn_nettest":
        parts: list[str] = []
        ok, ready_parts = _ensure_burn_ready()
        parts.extend(ready_parts)
        if not ok:
            return [types.TextContent(type="text", text="\n".join(parts))]
        rc, out = _run(["cmd", "/c", "burn_nettest.bat"], cwd=VITIS, timeout=300)
        parts.append(f"[burn_nettest] exit={rc}\n{out}")
        return [types.TextContent(type="text", text="\n".join(parts))]

    if name == "get_debug_playbook":
        p = ROOT / ".cursor/skills/imgproc-zynq-debug/SKILL.md"
        text = p.read_text(encoding="utf-8") if p.is_file() else "SKILL.md missing"
        return [types.TextContent(type="text", text=text)]

    raise ValueError(name)


async def main() -> None:
    async with stdio_server() as (r, w):
        await server.run(r, w, server.create_initialization_options())


if __name__ == "__main__":
    import asyncio
    asyncio.run(main())
