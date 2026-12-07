# imgproc_mpsoc 环境问题参考

## 烧录固定链（已固化）

### 默认：热加载（可连续多次，无需冷启动）

```
kill_jtag → preflight --fix → hw_server:10245 → program_jtag.tcl
  psu_init → fpga → halt A53 (bootloop + clear-registers) → dow → con
```

**禁止** fpga 前 halt；**禁止** dow 失败后重跑 psu_init/fpga。

| 入口 | 脚本 |
|------|------|
| MCP `burn_imgproc`（默认 `mode=hot`） | `vitis_project/burn_hot.bat` |
| 手动等价 | `deploy.bat program` / `burn_silent.bat`（同源 tcl） |
| 仅 ELF | MCP `mode=elf` → `burn_elf_only.bat` |

成功标志：`psu_init done` → `fpga OK` → `dow OK` → `.program_jtag.ok`

### 恢复阶梯（仅失败时）

1. 关 Vivado HW Manager → `kill_jtag` → 再 `burn_imgproc`（hot）
2. 仍失败且出现 `PSU not found` / `sctlr_el3` / DONE 异常 / DAP 死 → **冷启动 ≥10s**，30s 内再 hot 烧录

- **bat**：`burn_hot.bat`、`burn_silent.bat`、`deploy.bat jtag|program` 在启动 hw_server 前强制 `preflight_debug.py --fix`
- **MCP**：`ensure_burn_ready`、`burn_imgproc`、`sync_hw`（sync 后 fix+verify）
- **preflight `--fix`**：若检测到 xsct/hw_server 残留则先 kill；psu 仍含 stale PHY 时二次 `fix_psu_init`

## JTAG / hw_server

- **端口 10245**：`_start_hw_server.bat` / `burn_hot.bat` / `burn_silent.bat` 固定使用，勿改回 3121
- **烧录前 kill**：`xsct.exe`、`hw_server.exe`、`cs_server.exe`
- **psu_init 超时**：preflight OK 时多为 JTAG/CPU 未停，非文件内容错误 → 先 kill 再热加载；仍卡再冷启动
- **冷启动**：仅作 DAP/dow 僵死恢复，**不是**每次烧录默认步骤

## BSP vs Vivado

- `axi_dma_eth`：`c_sg_length_width=26`（2MB+ 帧），BSP 曾卡在 14
- 脚本：`vitis_project/fix_axidma_sg_length.py`（读 `zynq_imgproc_bd.hwh`）
- `eth_stream.c`：用 `dma_arm_transfer()` 判 PL 模式，**禁止**用 LENGTH 回读 `hw_len`

## psu_init

- **Canonical 源**：`vivado_proj/.../zynq_imgproc_bd_zynq_ultra_ps_e_0_0/psu_init.tcl`（含 `0x00F022FF`）
- **勿用** `ip_user_files/mem_init_files/psu_init.tcl` 作 sync 源（曾为旧 PHY `0x00F016CF`）
- **一键修复**：`py -3 vitis_project/fix_psu_init.py --fix`
- **deploy.bat sync** 末尾自动 `--fix`；MCP `sync_hw` 额外 preflight verify
- 校验：`check_psu_init.bat` 或 `fix_psu_init.py --check`
- Vivado BD 源也坏时：`vivado_proj/regen_psu_init_and_sync.bat`

## 工具链路径

- Vitis：`D:\Xilinx\Vitis\2020.1`（`_setup_xilinx_env.bat` 自动探测）
- 预检：`py -3 vitis_project/preflight_debug.py --json`

## 以太网（独立问题）

- 板 `10.0.0.10`，PC Motorcomm `10.0.0.100`
- 网线/L2 未通时不阻塞 OV5640/DMA 串口调试
