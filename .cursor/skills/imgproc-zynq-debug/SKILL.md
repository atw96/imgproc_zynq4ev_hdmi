---
name: imgproc-zynq-debug
description: >-
  ALINX AXU4EVB imgproc_mpsoc 板级调试：JTAG 烧录、Vitis 2020.1 编译、BSP
  c_sg_length_width、psu_init、OV5640/PL DMA 串口判读。在 JTAG 卡住、烧录失败、
  编译/BSP 不一致、DMA PS grad、调试环境问题时使用。优先调用 MCP imgproc-zynq-debug。
---

# imgproc_mpsoc ZynqMP 调试（固定流程）

工程：`imgproc_mpsoc`，工具链 **Vivado/Vitis 2020.1**，板 **ALINX AXU4EVB**。

## 烧录前强制链（禁止跳过）

**Agent 烧录必须走以下之一，禁止直接裸跑 `xsct` / 旧版无 preflight 脚本：**

1. MCP **`burn_imgproc`**（推荐，默认 `mode=hot`，内置 `ensure_burn_ready`）
2. MCP **`ensure_burn_ready`** → `burn_hot.bat` / `deploy.bat program`
3. 手动：`kill_jtag` → `py -3 preflight_debug.py --fix` 全 `[OK]` → `burn_hot.bat`

`burn_hot.bat` / `burn_silent.bat` / `deploy.bat jtag|program` **已内置** preflight；preflight 失败则**不启动** hw_server。

## 热加载默认（已验证：可不冷启动多次烧录）

**唯一正确核心顺序**（`program_jtag.tcl`；norst 同源）：

```
[若 A53 Running 或 Suspended：rst -system 一次，仅作热重载前缀]
psu_init → fpga → halt A53 (bootloop @0xffff0000 + rst -processor -clear-registers) → dow → con
```

**禁止**：在 `fpga` **之前** `rst -processor`（会导致 DONE 不拉高、DAP 卡死）。  
**允许**：热重载时若 A53 为 Running **或** Suspended（含 AXI 挂死后的 EL3），在 `psu_init` **之前**做一次 `rst -system`（与 fpga 前 halt 不同）。  
**禁止**：`dow` 失败后再跑一遍 `psu_init`/`fpga`；只允许 re-halt 后重试 `dow`。

| 入口 | 实际脚本 | 何时用 |
|------|----------|--------|
| MCP `burn_imgproc`（默认） | `burn_hot.bat` → `program_jtag.tcl` | **日常迭代热加载** |
| MCP `burn_imgproc mode=norst` | `burn_silent.bat` → 同源 `program_jtag.tcl` | 与 hot 相同顺序 |
| MCP `burn_imgproc mode=elf` | `burn_elf_only.bat` | 只换固件、PL 已加载 |
| `deploy.bat program` | 同 `program_jtag.tcl` | 手动热加载 |

**成功标志**：`psu_init done` → `fpga OK` → `dow OK` → `.program_jtag.ok` / `RESULT: PASS (hot)`

**hw_server 端口固定 `10245`**

### 冷启动仅作恢复（不要每次烧录都冷启）

仅当出现以下之一时，才断电 ≥10s，上电后 **30s 内** 再跑 `burn_imgproc`（仍用 hot）：

- 日志 `PSU not found` / `Cannot read sctlr_el3` / DAP 无响应
- `DONE PIN is not HIGH` 且 kill 后仍失败
- `fpga OK` 之后 `dow` 仍超时（re-halt 无效）

否则：**关 Vivado HW Manager → kill_jtag → 再 burn_hot**，不要冷启动。

## 调试前必做

1. **关闭** Vivado Hardware Manager
2. `py -3 vitis_project\preflight_debug.py --fix` → 全部 `[OK]`
3. 直接热加载烧录（见上）；**不要**默认要求冷启动

## psu_init 两类问题（勿混）

| 类型 | 现象 | 处理 |
|------|------|------|
| **文件错误** | preflight `phy=False`、含 `0x00F016CF` | `fix_psu_init --fix` 或 MCP `sync_hw` / `ensure_burn_ready` |
| **JTAG 卡住** | 日志停在 `psu_init...`、preflight 已 OK | kill_jtag；仍卡再冷启动；非 psu 内容问题 |

Canonical PHY：**`0x00F022FF`**（Vivado BD）。`deploy.bat sync` 后必须再跑 fix（脚本已链入）。

## JTAG 烧录入口

| 目标 | 命令 / MCP |
|------|------------|
| imgproc（推荐热加载） | MCP `burn_imgproc` → `burn_hot.bat` |
| 全量 build+jtag | `deploy.bat jtag` |
| 仅烧录（热） | `burn_hot.bat` / `deploy.bat program` |
| 仅烧录（norst） | `burn_silent.bat` |
| 09_ps_net 对照 | MCP `burn_nettest` |

## 常见问题 → 固定修复

| 现象 | 原因 | 修复 |
|------|------|------|
| `psu_init...` 卡住 | JTAG 占用 / CPU 跑旧程序 | kill_jtag；仍卡再冷启动 |
| `Socket bind error` 10245 | 残留 hw_server | `_kill_jtag_all.bat` |
| `sg_width=14` / PS grad | BSP 滞后 Vivado | `fix_axidma_sg_length.py` + rebuild |
| `phy=False` / `0x00F016CF` | sync 覆盖为 stale 副本 | preflight `--fix`（自动二次修复） |
| sync 后仍 phy 错 | mem_init_files 旧副本 | MCP `sync_hw`（sync + fix + verify） |
| `0x208` = DEADC0DE | 陈旧 hw bit / 旧 PL | `deploy.bat build` 后 re-copy impl bit；查 `fpga OK` |
| `fpga OK` 后 `dow` 超时 / `sctlr_el3` | Running 核 halt 失败或 DAP 僵死 | 脚本已：fpga 后 bootloop→clear-registers（勿先 stop）；仍失败→**冷启动**再 `burn_hot` |
| `DONE PIN is not HIGH` | 曾在 fpga **前** halt | **禁止** fpga 前 `rst -processor`；冷启动恢复 |
| PS `RxBuf=0` / bad header | `ETH_AXIS_S2MM_tkeep` 未接 | RTL 接 `tkeep=1` 并重综合 |
| PS 写 0xA0000008 挂死 | AXI-lite 互联 | 勿写；用 generic `ISP_USE_TEST_RAW` 双 bit |
| PC WinError 10013 / 无 UDP | lktsrv 占用 5002 | 改用 **5010**；`recv_display.py --port 5010` |
| sent frame 但 PC rx=0 | lwIP 无 PC MAC（ARP 时序） | `ETH_DST_IP=10.0.0.255` 广播；先 `setup_ps_eth_motorcomm.ps1` 再烧板 |
| pktmon comp18 无 UDP | 线缆/网口错误 | 确认 PS ETH 直连 Motorcomm YT6801 |
| PL raw=0 / dma_wait | pat_raw 被 CLAHE FIFO 反压 | RTL `pat_raw_ready=1` + Vivado 重综合；固件 PS 梯度 fallback |

## 编译/sync 顺序

```
deploy.bat sync    # bit + psu_init + fix（MCP sync_hw 等价且带校验）
deploy.bat build
MCP burn_imgproc   # 默认 hot；或 burn_hot.bat / deploy.bat program
```

Vivado 改 BD/RTL 后：`vivado_proj\scripts\fix_dma_length_and_build.tcl` → `deploy.bat sync` → `deploy.bat build`（会 re-copy impl bit）

**烧录前核对 synth DCP**：`impl_1` 所用 `synth_1/*.dcp` 时间必须 **晚于** 本次 RTL 保存时间；`hw/*.bit` SHA256 须与 `impl_1/*.bit` 一致（`deploy.bat build` 已防 XSA 覆盖）。

**板上验收**：`0xA0000208` 非 `0xDEADC0DE`；烧录日志含 `fpga OK`。

## 串口 115200 期望

```
OV5640 ID: 0x56 0x40
[ETH] PL DMA mode (2073608 B/frame, wait TLAST)
[PL] st ... eth=... mipi_beat=... clahe=...
```

## 禁止事项

- **禁止**跳过 preflight 直接烧录（含 Agent 裸调 bat 而不先 `ensure_burn_ready`）
- **禁止**把冷启动当成每次烧录的默认步骤（仅 DAP/dow 失败恢复时使用）
- 勿手工乱改 `program_jtag.tcl` / `psu_init.tcl` 核心流程；`program_jtag_norst.tcl` 仅作 norst 备用
- 勿禁 WiFi / 勿 tailscale down
- 烧录前勿开 Vivado HW Manager

## MCP 工具（imgproc-zynq-debug）

| 工具 | 用途 |
|------|------|
| `ensure_burn_ready` | 烧录前 gate：kill + preflight --fix（提示可热加载） |
| `burn_imgproc` | 推荐烧录；默认 `mode=hot`（`burn_hot.bat`） |
| `sync_hw` | sync + fix_psu_init + verify |
| `preflight_check` | 预检；`auto_fix=true` 默认 |
| `fix_psu_init` | 单独修 PHY |
| `get_debug_playbook` | 本文件 |

详见 `mcp_server/README.md`、[reference.md](reference.md)
