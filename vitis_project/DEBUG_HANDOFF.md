# imgproc_mpsoc ISP ?????Session Handoff?

> ???2026-07-06 18:10
> ???d:/Project/Vivado/zynq4ev/imgproc_mpsoc
> ???ALINX AXU4EVB (ZU4EV) + OV5640 MIPI
> ????Vivado/Vitis 2020.1

---

## 1. ? bit ??

| ?? | ???? | generic | ?? |
|------|----------|---------|------|
| `impl_1/imgproc_top_ov5640.bit` | `fix_dma_length_and_build.tcl` | `ISP_USE_TEST_RAW=1` `ETH_USE_CLAHE=0` | **Bit A** test_raw ? 11�11+bilateral ? ETH?CLAHE ??? DDR/HDMI? |
| `impl_1/imgproc_top_ov5640_mipi.bit` | `build_bit_mipi.tcl` | `ISP_USE_TEST_RAW=0` `ETH_USE_CLAHE=1` | **Bit B** ?? MIPI ???? D? |

**??** impl ??? synth DCP ???????? `reset_run synth_1` + `reset_run impl_1`?

??????`impl_1/*.bit` ?? **>** RTL ?????`deploy.bat build` ? **??** ? `impl_1` ?? bit?`sysproj build` ???? XSA ?? `hw/*.bit`??

---

## 2. Vivado ??/??

```bat
cd vivado_proj
D:\Xilinx\Vivado\2020.1\bin\vivado.bat -mode batch -source scripts\fix_dma_length_and_build.tcl
```

- ????`ETH_AXIS_S2MM_tkeep` ??? `1'b1`????? DMA ???? 0?
- CLAHE?`clahe_engine` MAP ??? tile BRAM ????????????????

---

## 3. Vitis ???

```bat
cd vitis_project
py -3 preflight_debug.py --fix
deploy.bat sync
deploy.bat build    :: ???? re-copy impl bit
deploy.bat program  :: ???? fpga OK
```

- `program_jtag.tcl`?fpga ??? `exit 1`???? `catch`?
- `program_jtag_norst.tcl`?**??**?`burn_silent.bat` ????fpga ??????
- `program_fpga_only.tcl`??? PL + ? `0xA0000208` ?? DEAD
- **PS ? `0xA0000008` ??? AXI**?`pl_isp.c` ???????? RTL `ISP_USE_TEST_RAW` generic

---

## 4. ??????NUM_RD_REGS=7?

| ?? | ?? |
|------|------|
| 0x200 | dead_cnt |
| 0x204 | eth_tx_frame_cnt + buf_sel |
| 0x208 | mipi_beat |
| 0x20C | mipi_pix |
| 0x210 | raw_pixel_cnt |
| 0x214 | clahe_pixel_cnt |
| 0x218 | fifo_ovf |

`0x208+` ?? `0xDEADC0DE` ? ????? PL?NUM_RD_REGS?2??????? `hw/*.bit`?

---

## 5. ?????115200?

```
[PL] ISP res=1080p (RTL defaults: test_raw+clahe_eth)
[PL] st ... raw=?? mipi_beat=... clahe=... fifo_ovf=0
[PL] status[1]=0x.... (eth_frames/buf ? 16b ??)
[ETH] PL DMA mode (2073608 B/frame, wait TLAST)
[ETH] sent frame 1 (1920x1080)
```

2026-07-06 18:08 ???tkeep ?????PL `eth_frames=8`?PS `RxBuf=0` + `bad frame header`??? tkeep ????

---

## 6. PC ??

```powershell
.\setup_ps_eth_motorcomm.ps1   # PC 10.0.0.100 + 静态 ARP 板 10.0.0.10
cd ..\pc_viewer
py -3 recv_display.py --port 5010   # 与 ETH_DST_PORT 一致（避开 5002 lktsrv）
```

Windows `WinError 10013`：查 `netstat -ano | findstr :5010`；UDP 保留段 `netsh interface ipv4 show excludedportrange protocol=udp`。

**2026-07-08 已通**：板端 `10.0.0.255` 广播 + PS 梯度 fallback；pktmon comp **18** 可见大量 UDP。PL DMA 需 Vivado 重综合（`pat_raw_ready=1`）。

---

## 7. ??

- doc/course_s2/24_an5641_mipi_hdmi?OV5640?
- doc/course_s2/09_ps_net?????
- `.cursor/skills/imgproc-zynq-debug/SKILL.md`
