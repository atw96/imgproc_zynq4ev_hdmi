# AXU4EVB OV5640 HDMI 图像处理

在 ALINX AXU4EVB（XCZU4EV）上采集 AV5641 / OV5640 的 MIPI 图像，经 PL 侧 ISP 写入 DDR，再由 AXI VDMA 送到 ADV7511，输出 1080p60 HDMI。PS 侧裸机程序负责摄像头初始化、ISP 寄存器和可选的 UDP 出图。

工具版本：Vivado 2020.1、Vitis 2020.1。器件 `xczu4ev-sfvc784-2-i`。

## 数据路径

```
OV5640 MIPI CSI-2
  -> mipi_csi2_rx_subsystem
  -> img_preprocessor / line buffer / detail / bilateral / CLAHE
  -> DDR 帧缓冲
  -> axi_vdma_hdmi (MM2S) -> ADV7511 HDMI
```

PS 通过 AXI IIC 配置 OV5640，通过另一路 AXI IIC 配置 ADV7511。可选路径用 AXI DMA 把 RGBX 帧经 GEM3 发到 PC。

Block Design 由 `files/create_bd_ov5640.tcl` 和 `files/add_hdmi_vdma_bd.tcl` 生成，顶层是 `files/sources_1/rtl_top/imgproc_top_ov5640.v`。PL 引脚在 `files/imgproc_axu4evb_ov5640.xdc`。

## 目录

| 路径 | 内容 |
| --- | --- |
| `files/` | RTL、约束、创建工程和 Block Design 的 Tcl |
| `vivado_proj/scripts/` | 综合、实现脚本。Vivado 工程本身不入库 |
| `vitis_project/imgproc_baremetal/src/` | 裸机固件 |
| `vitis_project/net_test_bm/src/` | GEM3 TCP echo，用来确认网口 |
| `sim/isp/` | ISP 仿真、色条激励和 MATLAB 标定脚本 |
| `pc_viewer/*.py` | PC 端收流脚本。抓到的画面不入库 |
| `tools/` | UDP 接收说明 |
| `mcp_server/` | 可选的本机 JTAG/编译辅助服务 |

## 重建 FPGA 工程

```bat
cd files
vivado -mode batch -source create_project_ov5640.tcl
```

脚本会在 `vivado_proj/` 下新建工程、生成 Block Design 并设置顶层 `imgproc_top_ov5640`。接着在 Vivado 里跑综合和实现，再 Export Hardware，把 `imgproc_top_ov5640.xsa` 放到 `vitis_project/`。

`vivado_proj/scripts/build_bit_hdmi.tcl` 是已有工程上的 HDMI 比特流流程。仓库里的 `deploy_hdmi.bat` 会调用它，并继续编固件。Vitis 安装路径由 `vitis_project/_setup_xilinx_env.bat` 查找，也可事先设置 `XILINX_VITIS`。

## 固件

用 Vitis 2020.1 打开 `vitis_project` 作为 workspace 时，应用源码在 `imgproc_baremetal/src`。若要按新的 XSA 重建 platform 和 application：

```bat
cd vitis_project
call _setup_xilinx_env.bat
xsct create_vitis_workspace.tcl
```

该脚本要求同目录已有 `imgproc_top_ov5640.xsa`，并会先把 `imgproc_baremetal/src` 拷到临时目录再重建工程。BSP、ELF 和 bitstream 都是生成物，不在仓库里。

上板烧录脚本（`burn_hot.bat`、`deploy.bat` 等）依赖本机 JTAG 和 Vitis 环境。

## 直连以太网

网线直连，使用单独的 `10.0.0.0/24`，不要借用日常局域网地址。

| 角色 | 地址 |
| --- | --- |
| 板子 | `10.0.0.10` |
| PC | `10.0.0.100/24` |
| 板端发送 | `10.0.0.255:5010`（RGBX） |

板子 MAC 使用 Xilinx 示例地址 `00:0a:35:00:01:02`。PC 网卡的真实 MAC 不写进仓库。

PC 地址可以用 `vitis_project/setup_ps_eth_motorcomm.ps1` 配到 Motorcomm 网口。收流看 `pc_viewer/recv_display.py` 和 `tools/README_udp.md`。

## 不在仓库里的内容

以下内容留在本机，没有提交：

- 手机照片、HDMI/UDP 抓帧、MATLAB 输出图和房间掩膜
- `pc_viewer` 里除 Python 脚本以外的文件
- Vivado 的 cache、runs、IP 产物和 `.xpr`（里面带有编译机器名和绝对路径）
- bitstream、XSA、ELF、Vitis platform、日志和报文抓包

`sim/isp/matlab` 里部分脚本会读取仓库根目录下的本地参考照片。这些照片只用于本机标定，不随仓库发布。没有这些文件时，RTL 仿真仍使用 `sim/isp` 里的合成色条激励。

## 许可

MIT License，见 [LICENSE](LICENSE)。
