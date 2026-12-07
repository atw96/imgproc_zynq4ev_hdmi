# UDP 图像接收器使用说明

此目录包含接收板端 `eth_stream.c` UDP 分片图像流的工具。

文件：

- `udp_img_viewer.py`：主接收与显示脚本（依赖 `numpy` + `opencv-python`）。
- `start_udp_receiver.ps1`：Windows 启动脚本（临时防火墙规则 + Python）。
- `run_full_flow.ps1`：JTAG 上板 + 启动接收器一键流程。
- `requirements.txt`：Python 依赖。

当前固件把 RGBX 发到子网广播 `10.0.0.255:5010`（`eth_stream.c` 的 `ETH_DST_IP_STR` / `ETH_DST_PORT`）。下面的 `5002` 是本目录旧接收脚本的默认端口，需要对齐时加 `--port 5010`。

## 快速开始

1. 安装依赖：

```powershell
python -m pip install -r tools/requirements.txt
```

2. 仅接收图像：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools/start_udp_receiver.ps1
```

或：

```bash
python tools/udp_img_viewer.py --bind 0.0.0.0 --port 5002 --width 1920 --height 1080
```

3. 上板 + 接收（Vivado 已 Program bit 时加 `-ElfOnly`）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_full_flow.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_full_flow.ps1 -ElfOnly
```

## 网络

- 直连网段：`10.0.0.0/24`。板子 `10.0.0.10`，PC `10.0.0.100`
- 板端发送：`10.0.0.255:5010`（`eth_stream.c`）
- 可用 `ping 10.0.0.10` 确认板子在线

## 常见问题

- `WinError 10048`：端口被占用，换 `--port` 或改板端 `ETH_DST_PORT`。
- `WinError 10013`：用 `--bind 0.0.0.0` 或以管理员运行 `start_udp_receiver.ps1`。
