# imgproc_mpsoc 调试交接（Session Handoff）

> 更新：2026-07-08  
> 工程：`d:/Project/Vivado/zynq4ev/imgproc_mpsoc`  
> 板卡：ALINX AXU4EVB (ZU4EV) + OV5640 MIPI  
> 工具链：Vivado/Vitis 2020.1  
> 网络：PS ETH 直连 Windows Motorcomm YT6801（非 WiFi/Realtek）

---

## 1. 当前状态（一句话）

**PC 端 ETH 出图已打通**（PS 梯度 fallback + UDP 广播），60s 内稳定收到 300+ 帧 1920×1080；**PL ISP→DMA 真图路径仍未跑通**（需 Vivado 重综合 `pat_raw_ready=1`）。

---

## 2. 硬件连接

| 项目 | 配置 |
|------|------|
| 板子 PS ETH | 直连 PC **Motorcomm YT6801**（pktmon comp **18**，Windows 网卡 index 通常 **27**） |
| 板子 IP | `10.0.0.10`，MAC `00:0a:35:00:01:02` |
| PC IP | `10.0.0.100/24`（仅 Motorcomm 口） |
| 串口 | COM3，115200 |
| HDMI | 未接（本轮未验证） |

用户已更换网线并直连 Motorcomm；**问题根因不在网线**，在软件端口占用 + ARP + PL 流水线。

---

## 3. 已解决问题与修复

### 3.1 `ETH_AXIS_S2MM_tkeep` 未接（历史）

- **现象**：串口 `dma_wait`，`RxBuf=0`，`bad frame header`
- **修复**：RTL `eth_axis_tkeep = 1'b1` 并重综合（已合入当前 bit）

### 3.2 陈旧 bitstream / `0xDEADC0DE`

- **现象**：`0xA0000208+` 读回 `0xDEADC0DE`
- **修复**：`reset_run synth_1` + `reset_run impl_1`；`deploy.bat build` 后 **强制 re-copy** `impl_1/*.bit` 到 `hw/*.bit`（防 XSA 覆盖）

### 3.3 PS 写 `0xA0000008` 挂死

- **修复**：`pl_isp.c` 中 `pl_write_ctrl()` 为空；源选择靠 Vivado generic `ISP_USE_TEST_RAW` / `ETH_USE_CLAHE`

### 3.4 Windows UDP 5002 无法 bind（`WinError 10013`）

- **现象**：`netstat` 显示 `UDP 0.0.0.0:5002` 被 **`lktsrv.exe`** 占用（非 Python）
- **修复**：端口改为 **5010**（板端 `ETH_DST_PORT` + `recv_display.py --port 5010`）
- **注意**：UDP 保留段为 50000–50059，**5002 不在保留段**，是进程占用

### 3.5 板端发帧但 PC 收不到（ARP 单播失败）

- **现象**：串口有 `[ETH] sent frame N`，PC `udp_probe_recv.py` 为 `rx=0`；pktmon comp18 几乎无 UDP
- **根因**：lwIP 单播 `10.0.0.100` 时未缓存 PC MAC，包被静默丢弃
- **修复**：`ETH_DST_IP_STR = "10.0.0.255"` 子网广播（无需 ARP 解析 PC MAC）
- **辅助**：`setup_ps_eth_motorcomm.ps1` 为板子加静态 ARP；板端周期性 `eth_arp_probe_pc()`

### 3.6 PL DMA 无帧 → 自动 PS 梯度 fallback

- **现象**：`[PL] st ... raw=0 eth=0`；`dma_wait...` 或超时
- **修复（固件）**：`pl_pipeline_idle()` 等待 2s 后切 **PS gradient**；串口见 `PL idle 2s -> PS gradient fallback`
- **修复（RTL，待 Vivado 烧录）**：`pat_raw_ready = 1'b1`（原 `~clahe_fifo_almost_full` 可能导致启动死锁）

### 3.7 `setup_ps_eth_motorcomm.ps1` 硬编码 index 24

- **问题**：index 24 现为蓝牙，非 Realtek
- **修复**：动态遍历非 Motorcomm 网卡，清除其 `10.0.0.x`；并加板子静态 neighbor

---

## 4. 当前固件/网络参数

| 参数 | 值 |
|------|-----|
| `ETH_DST_IP_STR` | `10.0.0.255`（广播） |
| `ETH_DST_PORT` | **5010** |
| `ETH_PROBE_PORT` | 5003 |
| `ETH_SRC_PORT` | 5001 |
| 帧格式 | 1920×1080 灰度，UDP 分片，chunk 1392B |

**当前 bit（Vitis hw）**：`ISP_USE_TEST_RAW=1` `ETH_USE_CLAHE=0`（Bit A），大小约 7797814 B，时间 2026-07-06 19:17。

---

## 5. 验收结果（2026-07-08）

| 检查项 | 结果 |
|--------|------|
| JTAG `fpga OK` | 通过 |
| 串口 PS fallback + `sent frame N (PS grad)` | 通过 |
| `udp_probe_recv.py` 60s | **339 帧**，`bytes=2073600` |
| 存图 `pc_viewer/frame_test.png` | 水平灰度渐变，min=0 max=239 |
| pktmon comp18（广播修复后） | 大量 UDP |
| PL `raw/eth` 递增 | **未通过**（仍为 0） |
| Bit B MIPI 真图 | **未验证** |

---

## 6. 新 Session 快速复现（PC 出图）

```powershell
# 1. 配网（建议管理员）
cd d:\Project\Vivado\zynq4ev\imgproc_mpsoc\vitis_project
powershell -ExecutionPolicy Bypass -File .\setup_ps_eth_motorcomm.ps1

# 2. 烧录
py -3 preflight_debug.py --fix
cmd /c deploy.bat program

# 3. 无 GUI 验收
py -3 udp_probe_recv.py          # 应 FRAME ok>0

# 4. 看 live 图（Windows 桌面）
cd ..\pc_viewer
py -3 recv_display.py --port 5010
```

**顺序**：先配 PC 网口，再烧录/复位板子（ARP 时序）。

---

## 7. 无 Wireshark 时的 PC 侧诊断

```powershell
# 端口占用
netstat -ano | findstr :5010
tasklist /fi "pid eq <PID>"

# UDP 系统保留段
netsh interface ipv4 show excludedportrange protocol=udp

# ARP
arp -a | findstr 10.0.0

# Motorcomm 链路
Get-NetAdapter | ? InterfaceDescription -like '*YT6801*'

# pktmon（Motorcomm = comp 18）
pktmon filter remove
pktmon start --capture --comp 18 --pkt-size 128 -f $env:TEMP\mc.etl
Start-Sleep 15
pktmon stop
pktmon counters
```

脚本：`vitis_project/pktmon_motorcomm.ps1`、`vitis_project/udp_probe_recv.py`

---

## 8. 串口期望日志（当前固件）

```
[ETH] UDP -> 10.0.0.255:5010 probe:5003
[ETH] PL DMA mode (2073608 B/frame, wait TLAST)
[PL] st ... raw=0 eth=0 ...
[ETH] PL idle 2s (raw/eth=0) -> PS gradient fallback
[ETH] probe x20 done, start stream
[ETH] sent frame 1 (PS grad, 1920x1080) err=0
```

---

## 9. 待办（下一 Session）

1. **Vivado 重综合 Bit A**（RTL 已改 `pat_raw_ready=1`，**尚未烧入当前 bit**）  
   ```bat
   cd vivado_proj
   vivado -mode batch -source scripts\fix_dma_length_and_build.tcl
   cd ..\vitis_project
   deploy.bat sync && deploy.bat build && deploy.bat program
   ```
   验收：串口 `raw/eth` 递增，`[ETH] sent frame N (1920x1080)` 非 PS grad。

2. **（可选）恢复单播** `10.0.0.100`：在 lwipopts 开 `ETHARP_SUPPORT_STATIC_ENTRIES=1`，重编 `liblwip4.a`，板端 `etharp_add_static_entry` 写入 PC 网卡 MAC（以 `pktmon list` 为准，不要把真实 MAC 写进仓库）。

3. **Bit B MIPI**：`build_bit_mipi.tcl` → 烧 `imgproc_top_ov5640_mipi.bit`，验证 `mipi_beat>0` + PC 收真实图。

4. **OV5640 I2C**：当前 probe 失败（无 ACK），不影响 test_raw/PS grad，但影响 MIPI 真图。

---

## 10. 关键文件索引

| 文件 | 说明 |
|------|------|
| `vitis_project/imgproc_baremetal/src/eth_stream.c` | UDP 端口、广播 IP、PS fallback、周期性 ARP |
| `vitis_project/setup_ps_eth_motorcomm.ps1` | PC 10.0.0.100、静态 ARP 板子、防火墙 |
| `pc_viewer/recv_display.py` | PC 收图，默认端口 5010，bind 失败诊断 |
| `files/sources_1/rtl_top/imgproc_top_ov5640.v` | `pat_raw_ready=1`（待综合） |
| `vivado_proj/scripts/fix_dma_length_and_build.tcl` | Bit A 构建 |
| `vivado_proj/scripts/build_bit_mipi.tcl` | Bit B 构建 |
| `.cursor/skills/imgproc-zynq-debug/SKILL.md` | 烧录/预检/ETH 排障表 |
| `pc_viewer/frame_test.png` | 2026-07-08 验收截图 |

---

## 11. 烧录注意（勿跳过）

1. 关闭 Vivado Hardware Manager  
2. `py -3 vitis_project/preflight_debug.py --fix` 全 `[OK]`  
3. 冷启动板子（断电 ≥10s）后 30s 内烧录  
4. hw_server 端口 **10245**  
5. 成功标志：`psu_init done` → `fpga OK` → `dow OK`

---

## 12. 问题定位流程图

```
板子 sent frame? ──否──► PL/DMA/tkeep/bit 版本
      │
      是
      ▼
PC netstat :5010 可 bind? ──否──► lktsrv/换端口
      │
      是
      ▼
pktmon comp18 有 UDP? ──否──► ARP/广播/线缆/网口
      │
      是
      ▼
recv_display / udp_probe 拼帧 ok? ──否──► 防火墙/端口/分片
      │
      是 → 出图成功
```

---

*本文档供新 Cursor Session 直接读取；细节亦见 `DEBUG_HANDOFF.md`（部分章节编码损坏，以本文件为准）。*
