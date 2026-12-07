# imgproc-zynq-debug MCP Server

ZynqMP JTAG / Vitis build / BSP 环境工具，供 Cursor Agent 调用。

## 安装

```powershell
cd <repo>
py -3 -m pip install -r mcp_server/requirements.txt
```

## Cursor 配置

项目已含 `.cursor/mcp.json`。在 Cursor：**Settings → MCP** 确认 `imgproc-zynq-debug` 已启用（或重载窗口）。

## Agent 烧录规范（强制）

1. **`ensure_burn_ready`** 或 **`burn_imgproc`** — 禁止跳过
2. **默认热加载**（`burn_imgproc` → `burn_hot.bat`）：
   `psu_init → fpga → halt A53 (bootloop+clear-registers) → dow`  
   **禁止** fpga 前 halt；可连续多次，**不要求**每次冷启动
3. **冷启动仅恢复**：`PSU not found`（PS TAP rst 无效）/ `sctlr_el3` / DONE 异常 / DAP 死时，断电 ≥10s 后 30s 内再烧
4. `sync_hw` 替代裸 `deploy.bat sync`（自动 fix + verify psu_init）

`burn_hot.bat` / `burn_silent.bat` / `deploy.bat jtag|program` 本地也已内置 `preflight_debug.py --fix`。

## 工具列表

| 工具 | 说明 |
|------|------|
| `ensure_burn_ready` | kill_jtag + preflight --fix；未 PASS 禁止烧录；提示可热加载 |
| `burn_imgproc` | 推荐；默认 `mode=hot`（`burn_hot.bat`）；可选 `norst` / `elf` |
| `preflight_check` | 环境预检；`auto_fix=true` 先 kill（若残留）+ 修 psu_init/axidma |
| `fix_psu_init` | 从 Vivado BD 同步（`0x00F022FF`，去除 `0x00F016CF`） |
| `sync_hw` | deploy sync + fix_psu_init + preflight verify |
| `kill_jtag` | 清理 xsct/hw_server/cs_server |
| `fix_axidma_bsp` | 同步 c_sg_length_width |
| `build_firmware` | deploy.bat build |
| `burn_nettest` | 09_ps_net 对照（先 ensure_burn_ready） |
| `get_debug_playbook` | 返回 SKILL.md |

## 手动预检 / 热烧录

```powershell
py -3 vitis_project/preflight_debug.py --fix
py -3 vitis_project/fix_psu_init.py --check
cd vitis_project
.\burn_hot.bat
```
