# imgproc_mpsoc 当前调试进度导出（2026-07-08）

> 目的：便于开启新 session 后快速复现“链路已通、sensor 出图（灰度 Y）”的当前阶段，并继续做清晰度/条纹微调。

---

## 1. 当前结论（已达成）

- **OV5640 → MIPI → ISP → AXI DMA(S2MM) → UDP → PC** 的“真图出图”链路已打通。
- 现阶段输出为 **灰度 Y 通道**（黑白图为预期表现之一，不等价于全黑异常）。
- 图像内容：**非全黑**，但仍可见明显噪声/水平条纹（后续需要 demosaic 边界、bilateral 参数、以及部分 LUT/卷积权重的微调）。

---

## 2. 本轮关键改动（为保证“不会因 PS 写寄存器失败导致全黑”）

### 2.1 白平衡增益默认值（修复 wb_gain=0 导致全黑）
- 文件：`[files/sources_1/rtl_top/imgproc_top_ov5640.v](files/sources_1/rtl_top/imgproc_top_ov5640.v)`
- 改动：当 `cfg_wreg[...]` 为 0（PS 未写 config / 写入受限）时，`wb_gain_r/g/b` 回落为 **1024（1.0x）**，避免全乘 0：
  - `r_wb_gain_r/g/b = 12'd1024`

关联原因：
- 先前观察到：`axil_cfg_reg.v` 复位时未正确复位 `wreg_o`，而 PS 端又不能安全写 `M_AXIL_CFG+0x08`，导致 `wb_gain_r/g/b` 可能为 0，从而 `img_preprocessor` 输出恒 0。

### 2.2 Gamma LUT 预加载（修复 gamma LUT 未初始化导致 Y 通道异常）
- 文件：`[files/sources_1/common/ram/ram_sp_bram.v](files/sources_1/common/ram/ram_sp_bram.v)`
- 改动：给 `ram_sp_bram` 增加可选参数 `INIT_FILE`，在 `initial` 中用 `$readmemh(INIT_FILE, mem)` 预加载。

- 文件：`[files/sources_1/project/src/img_preprocessor.v](files/sources_1/project/src/img_preprocessor.v)`
- 改动：
  - `u_gamma` 使用 `INIT_FILE("gamma22_13b.mem")`
  - 增加 `lut_ever_wr` 锁存，若 LUT 未写入且 LUT 输出为 0，则用 **线性直通兜底**，避免 gamma BRAM 全 0 造成全黑。
  - 兜底锁存加入 `rst_n` 复位。

- LUT 文件：`[files/sources_1/project/mem/gamma22_13b.mem](files/sources_1/project/mem/gamma22_13b.mem)`
  - 内容：256 项 gamma 2.2 曲线，13-bit 归一到 0..8191（以 `max=8191` 编码）。

- Vivado 构建脚本：`[vivado_proj/scripts/build_bit_mipi.tcl](vivado_proj/scripts/build_bit_mipi.tcl)`
  - 改动：确保 `gamma22_13b.mem` 被添加到 `sources_1`。

### 2.3 ETH 抽头保持稳定（用于出帧验证）
- 文件：`[files/sources_1/rtl_top/imgproc_top_ov5640.v](files/sources_1/rtl_top/imgproc_top_ov5640.v)`
- 当前使用：`bilat_Y / bilat_valid / bilat_sof`（用于稳定出帧/验收，不再在未完成参数修正前频繁更换抽头点）。

---

## 3. 验收证据（串口 + UDP）

### 3.1 串口（PL DMA 模式持续出帧）
从 `serial_isp_defaults.log` 中可见：

- `[ETH] pix sample[0..3]=... min=0 max=255 nz4k=...`
- `[ETH] sent frame <N> (1920x1080 off=0) err=1`（err 为内部统计/帧头扫描相关计数，关键是 `sent frame` 持续递增）

### 3.2 UDP + PC 保存图
- 通过 UDP 分片接收并拼帧，得到：
  - `frame fid=<...> min=0 max=255 nz≈2,068,957`（非全黑，绝大多数像素非 0）
- 已保存：
  - `pc_viewer/frame_sensor_test.png`

---

## 4. 当前图像观感与解释

- 目前图像为 **灰度/黑白**：这与“仅取 Y 通道”一致，属于正常表现之一。
- 仍可见的水平条纹/噪声，可能来源：
  - demosaic 边界 padding/时序对齐还未精调；
  - bilateral range LUT 的默认近似参数（或 sigma_r 等）未与真实场景匹配；
  - detail_enhance / Wiener k-LUT 是否完全符合预期输入分布。

---

## 5. 后续建议（下一轮微调方向）

1. **不再改 ETH 抽头**，保持 `bilat_Y` 作为稳定出帧基线。
2. 优先调“清晰度/去条纹”的模块参数：
   - `bilateral_filter.v`：补上/更新 range LUT（sigma_r）与归一化（NORM_SHIFT）策略，观察条纹是否收敛；
   - `local_detail_enhance_11x11.v`：确认 `sy_lut`（若当前为直通，可能需要加载/预加载默认 k/权重）；
   - 若条纹是行同步问题：检查 `col_sof` / `bilat_sof` 与上游 vsync 对齐（尽量通过 `mark_debug` 信号或 PL status 寄存器观测）。
3. 每次只改动一个子模块，配合：
   - 串口 `pix sample/min/max/nz4k`
   - PC 保存图（便于做“同一场景对比”）

---

## 6. 快速复现（新 session）

（根据当前工程结构，建议按以下顺序：先完成 bitstream + 编译，再 program，最后用 UDP/串口验收）

1. 依次跑：
   - `deploy.bat sync`
   - `deploy.bat build`
   - `deploy.bat program`
2. 烧录后 60s 内验收：
   - 串口：`vitis_project/capture_serial.ps1`（COM3,115200）
   - UDP：`pc_viewer/recv_display.py --port 5010`

---

## 7. 关键文件清单（便于新 session 定位）

- `files/sources_1/rtl_top/imgproc_top_ov5640.v`
- `files/sources_1/project/src/img_preprocessor.v`
- `files/sources_1/common/ram/ram_sp_bram.v`
- `files/sources_1/project/mem/gamma22_13b.mem`
- `files/sources_1/project/src/bilateral_filter.v`
- `files/sources_1/project/src/local_detail_enhance_11x11.v`
- `files/sources_1/project/src/frame_eth_tx.v`
- `vitis_project/imgproc_baremetal/src/eth_stream.c`

