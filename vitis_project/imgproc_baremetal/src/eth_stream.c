/*
 * eth_stream.c -- AXI DMA S2MM + LwIP RAW UDP
 * ref: doc/course_s2/09_ps_net
 */
#define LWIP_SUPPORT_CUSTOM_PBUF 1
#include "xparameters.h"
#include "xil_printf.h"
#include "xil_cache.h"
#include "xil_io.h"
#include "sleep.h"
#include "xtime_l.h"
#include <string.h>
#include "ov5640_config.h"

#if defined(XPAR_XEMACPS_0_BASEADDR) && defined(XPAR_AXIDMA_0_DEVICE_ID)

#include "xaxidma.h"
#include "xaxidma_hw.h"
#include "lwip/init.h"
#include "lwip/udp.h"
#include "netif/xadapter.h"
#include "lwip/ip_addr.h"
#include "lwip/etharp.h"
#include "platform.h"
#include "platform_config.h"
#include "ov5640_sensor.h"
#include "pl_isp.h"
#include "xuartps_hw.h"
#include "xemacps_hw.h"
#include <string.h>

/* Motorcomm 直连：广播到网段（板端 RX/ARP 不可靠时单播会全丢） */
#define ETH_DST_IP_STR   "10.0.0.255"
#define ETH_PROBE_PORT   5003U
#define ETH_DST_PORT     5010U   /* PC listen; avoid lktsrv.exe on 5002 */
#define ETH_SRC_PORT     5001U
#define UDP_MTU_DATA     1472U

#define IMG_W            ((u32)VIDEO_COLUMNS)
#define IMG_H            ((u32)VIDEO_ROWS)
/* 12B header = 3 full 32-bit AXIS beats (TKEEP=F); bytes[0..9] same as before */
#define FRAME_HDR_SZ     12U
#define FRAME_DATA_SZ    (IMG_W * IMG_H * 4U)  /* RGBX from PL DMA */
#define FRAME_Y8_SZ      (IMG_W * IMG_H * 1U)  /* PS packs Y8 for UDP */
#define FRAME_TOT_SZ     (FRAME_HDR_SZ + FRAME_DATA_SZ)
/* ETH_UDP_Y8=1: PS converts RGBX→Y8 before UDP (4x less packets, higher FPS).
 * N24: default 0 — keep RGBX so PL demosaic color reaches PC. */
#ifndef ETH_UDP_Y8
#define ETH_UDP_Y8       0
#endif
/* N12 2B: AXI-R dead on HP1 — PS reads DDR ping-pong pages written by PL */
#ifndef ETH_PS_DDR3_READ
#define ETH_PS_DDR3_READ 1
#endif
#define DDR3_BASE_ADDR   0x60000000U
/*
 * N16: PL may write more than IMG_W px/line (pre-S3 ≈1988). Crop on read.
 * After S3 col-gate, DDR stride == IMG_W. Override to 1988 only on old N12 bit.
 */
/*
 * N18 bit (pre-gate): FB=1988*H, set N18_LEGACY_STRIDE=1 when testing that bit.
 * N19 bit (sensor_if gate): stride=IMG_W, FB=IMG_W*H.
 */
#ifndef N18_LEGACY_STRIDE
#define N18_LEGACY_STRIDE 0
#endif
#if N18_LEGACY_STRIDE
#ifndef DDR3_LINE_STRIDE_PX
#define DDR3_LINE_STRIDE_PX 1988U
#endif
#ifndef DDR3_FB_BYTES
#define DDR3_FB_BYTES     (1988U * IMG_H * 4U)
#endif
#else
#ifndef DDR3_LINE_STRIDE_PX
#define DDR3_LINE_STRIDE_PX IMG_W
#endif
#ifndef DDR3_FB_BYTES
#define DDR3_FB_BYTES     (IMG_W * IMG_H * 4U)
#endif
#endif
#ifndef PL_DBG_DDR_SRC
/* N25b deliverable: PL ISP preproc RGBX; UART still allows '1'=MIPI raw */
#define PL_DBG_DDR_SRC    PL_DBG_SRC_PREPROC
#endif
static u32 s_line_stride_px = DDR3_LINE_STRIDE_PX;
static u32 s_stride_bytes   = DDR3_LINE_STRIDE_PX * 4U;
/* N22b: when set, reinterpret FB as content_w (e.g. 1864) then pad to IMG_W */
static u32 s_deskew_w;
static u32 s_fb_bytes       = DDR3_FB_BYTES;

#define CHUNK_HDR_SZ     8U
#define CHUNK_DATA_SZ    (UDP_MTU_DATA - CHUNK_HDR_SZ)
/* N8: Bit A 固定 H-wrap=449；Bit B 先关（PLAN_v3 §3），溢出未清前盲目旋转无意义 */
#ifndef ETH_HWRAP_ROT_PIX
#define ETH_HWRAP_ROT_PIX 0U
#endif
/* N16 S4: 20us/chunk ≈ RGBX~0.1s + Y8~0.03s; was 200us + 1s gap ≈0.47fps */
/* N19b: Y8 still loses chunks at 100us; pace harder for full frames */
#define ETH_DEBUG_CHUNK_SLEEP_US 250U

static XAxiDma DmaInst;
static struct netif Netif;
struct netif *echo_netif;
static struct udp_pcb *UdpPcb;
static ip_addr_t DstIp;


static void eth_print_ip(const char *msg, const ip4_addr_t *ip)
{
	xil_printf("%s%d.%d.%d.%d\r\n", msg,
		   ip4_addr1(ip), ip4_addr2(ip), ip4_addr3(ip), ip4_addr4(ip));
}

static u32 eth_link_cnt;

static void eth_poll_tick(void)
{
	/* 09_ps_net main.c: while(1) { xemacif_input(echo_netif); } */
	if (echo_netif)
		xemacif_input(echo_netif);
	/* timer 约 1s 做一次 eth_link_detect；poll 下按帧率折算 */
	if (++eth_link_cnt >= 30U) {
		eth_link_cnt = 0U;
		if (echo_netif)
			eth_link_detect(echo_netif);
	}
}

static void eth_poll_burst(u32 n)
{
	u32 i;
	for (i = 0U; i < n; i++)
		eth_poll_tick();
}

static void eth_arp_probe_pc(void)
{
	ip4_addr_t pc_ip;

	if (!echo_netif)
		return;
	IP4_ADDR(&pc_ip, 10, 0, 0, 100);
	etharp_gratuitous(echo_netif);
	etharp_request(echo_netif, &pc_ip);
	xil_printf("[ETH] ARP: gratuitous + who-has 10.0.0.100\r\n");
	eth_poll_burst(2000U);
}


static void udp_send_probe(const char *tag)
{
	struct pbuf *p;
	u8 *pld;
	size_t len;

	if (!UdpPcb)
		return;
	len = strlen(tag);
	if (len > 32U)
		len = 32U;
	p = pbuf_alloc(PBUF_TRANSPORT, (u16)len, PBUF_RAM);
	if (!p)
		return;
	pld = (u8 *)p->payload;
	memcpy(pld, tag, len);
	udp_sendto(UdpPcb, p, &DstIp, ETH_PROBE_PORT);
	pbuf_free(p);
	eth_poll_burst(64U);
}

/* Double-buffer: rearm DMA on the free bank before UDP send so PL sees
 * tready=1 during the next frame (pairs with frame_eth_tx S_DONE wait). */
static u8 RxBuf[2][FRAME_TOT_SZ + 64U] __attribute__((aligned(64U)));
static unsigned rx_fill; /* bank currently armed / receiving */
#if ETH_UDP_Y8
static u8 YBuf[FRAME_Y8_SZ] __attribute__((aligned(64U)));
#endif
#if ETH_PS_DDR3_READ || (ETH_HWRAP_ROT_PIX > 0U)
static u8 RotBuf[FRAME_DATA_SZ] __attribute__((aligned(64U)));
#endif
#if (ETH_HWRAP_ROT_PIX > 0U)
/* Rotate RGBX left by rot_pix (fix fixed H-wrap; full-frame, no mix). */
static void rgbx_rotate_left(u8 *pix, u32 rot_pix)
{
	u32 rot_b = rot_pix * 4U;

	if (rot_b == 0U || rot_b >= FRAME_DATA_SZ)
		return;
	memcpy(RotBuf, pix + rot_b, FRAME_DATA_SZ - rot_b);
	memcpy(RotBuf + (FRAME_DATA_SZ - rot_b), pix, rot_b);
	memcpy(pix, RotBuf, FRAME_DATA_SZ);
}
#endif

#if ETH_PS_DDR3_READ
/* N18/N22b: PS row stride = PL written px/line (may be < IMG_W; pad on pack) */
static void ddr3_apply_stride(u32 stride_px)
{
	if (stride_px < 640U)
		stride_px = IMG_W;
	if (stride_px > 4096U)
		stride_px = 4096U;
	if ((stride_px & 1U) != 0U)
		stride_px &= ~1U; /* RGBX packer / Bayer: even */
	s_line_stride_px = stride_px;
	s_stride_bytes   = stride_px * 4U;
	/* PL page size stays FB_BYTES; short lines are packed contiguously */
	s_fb_bytes = DDR3_FB_BYTES;
	xil_printf("[ETH] stride=%u fb=%u B\r\n",
		   (unsigned)s_line_stride_px, (unsigned)s_fb_bytes);
}

static u32 ddr3_read_line_px(void)
{
#ifdef XPAR_M_AXIL_CFG_BASEADDR
	return Xil_In32((UINTPTR)XPAR_M_AXIL_CFG_BASEADDR + 0x21CU) & 0xFFFFU;
#else
	return DDR3_LINE_STRIDE_PX;
#endif
}

static void ddr3_sync_stride_from_hw(void)
{
	u16 w = 0U, h = 0U;
	u32 locked = 0U;
	u32 line_px = ddr3_read_line_px();
	u32 src = PlIsp_GetDbgSrc();
	u32 use = DDR3_LINE_STRIDE_PX;

	(void)PlIsp_ReadFrameGeom(&w, &h, &locked);
	/* N22b: prefer DDR measured_line_px / si_w (csi_line match after out=1864) */
	if (line_px >= 1600U && line_px <= 2048U)
		use = line_px;
	else if (w >= 1600U && w <= 2048U)
		use = (u32)w;
	ddr3_apply_stride(use);
	xil_printf("[ETH] geom si_w=%u si_h=%u line_px=%u locked=%u src=%u\r\n",
		   (unsigned)w, (unsigned)h, (unsigned)line_px,
		   (unsigned)locked, (unsigned)src);
}

/* Pack DDR rows (stride may be < IMG_W) into contiguous IMG_W RGBX; pad X.
 * Optional deskew: linear reinterpret at s_deskew_w (fixes ~55px/row shear). */
static u8 *ddr3_pack_crop(const u8 *src)
{
	u32 row;
	u32 max_rows = s_fb_bytes / s_stride_bytes;
	u32 copy_px = s_line_stride_px;
	u32 copy_b;

	if (s_deskew_w >= 1600U && s_deskew_w < IMG_W &&
	    s_line_stride_px == IMG_W) {
		u32 dw = s_deskew_w;
		u32 n_src = IMG_W * IMG_H;
		u32 d_rows = (n_src / dw);

		if (d_rows > IMG_H)
			d_rows = IMG_H;
		for (row = 0U; row < d_rows; row++) {
			u32 col = 0U;

			while (col < dw) {
				u32 idx = row * dw + col;
				u32 sr = idx / IMG_W;
				u32 sc = idx % IMG_W;
				u32 run = IMG_W - sc;

				if (run > (dw - col))
					run = dw - col;
				memcpy(RotBuf + (row * IMG_W + col) * 4U,
				       src + (sr * IMG_W + sc) * 4U,
				       run * 4U);
				col += run;
			}
			memset(RotBuf + (row * IMG_W + dw) * 4U, 0,
			       (IMG_W - dw) * 4U);
		}
		if (d_rows < IMG_H)
			memset(RotBuf + d_rows * IMG_W * 4U, 0,
			       (IMG_H - d_rows) * IMG_W * 4U);
		return RotBuf;
	}

	if (copy_px > IMG_W)
		copy_px = IMG_W;
	copy_b = copy_px * 4U;

	if (s_line_stride_px == IMG_W)
		return (u8 *)(UINTPTR)src;
	if (max_rows > IMG_H)
		max_rows = IMG_H;
	for (row = 0U; row < max_rows; row++) {
		memcpy(RotBuf + row * IMG_W * 4U,
		       src + row * s_stride_bytes,
		       copy_b);
		if (copy_px < IMG_W)
			memset(RotBuf + row * IMG_W * 4U + copy_b, 0,
			       (IMG_W - copy_px) * 4U);
	}
	if (max_rows < IMG_H)
		memset(RotBuf + max_rows * IMG_W * 4U, 0,
		       (IMG_H - max_rows) * IMG_W * 4U);
	return RotBuf;
}

/* N18 exposure ladder (lines); 'e' advances, 'E' resets; 'g' bumps gain */
static const u32 s_exp_ladder[] = {
	100U, 200U, 400U, 800U, 1200U, 1600U, 2000U, 3000U
};
static u32 s_exp_idx;
static u16 s_gain_q4 = 0x10U; /* 1.0x */
/* ~40 s of paced NV12 before any RGBX fallback, so the ceiling
 * measurement is not mixed with an unpaced 8 MB RGBX flood. */
static u32 s_bench_left = 1200U;
static u32 s_use_nv12 = 1U;
static u32 s_hw_nv12;

/* UART '0'..'3' switch r_dbg; 'e'/'g' exposure; 's' status — non-blocking */
static void eth_poll_dbg_cmd(void)
{
#ifdef STDIN_BASEADDRESS
	if (XUartPs_IsReceiveData(STDIN_BASEADDRESS)) {
		char c = (char)XUartPs_RecvByte(STDIN_BASEADDRESS);
		if (c >= '0' && c <= '3') {
			u32 src = (u32)(c - '0');
			PlIsp_SetDbgSrc(src);
			usleep(200000U); /* settle one frame */
			ddr3_sync_stride_from_hw();
			PlIsp_DumpStatus();
		} else if (c == 's' || c == 'S') {
			PlIsp_DumpStatus();
		} else if (c == 'e') {
			if (s_exp_idx + 1U < (u32)(sizeof(s_exp_ladder) / sizeof(s_exp_ladder[0])))
				s_exp_idx++;
			(void)Ov5640_SetManualExposure(s_exp_ladder[s_exp_idx], s_gain_q4);
		} else if (c == 'E') {
			s_exp_idx = 0U;
			(void)Ov5640_SetManualExposure(s_exp_ladder[s_exp_idx], s_gain_q4);
		} else if (c == 'g') {
			if (s_gain_q4 < 0x100U)
				s_gain_q4 = (u16)(s_gain_q4 << 1);
			else if (s_gain_q4 < 0x3FFU)
				s_gain_q4 = 0x3FFU;
			(void)Ov5640_SetManualExposure(s_exp_ladder[s_exp_idx], s_gain_q4);
		} else if (c == 'G') {
			s_gain_q4 = 0x10U;
			(void)Ov5640_SetManualExposure(s_exp_ladder[s_exp_idx], s_gain_q4);
		} else if (c == 'a' || c == 'A') {
			(void)Ov5640_SetAutoExposure(1);
		} else if (c == 't') {
			(void)Ov5640_SetTestPattern(1);
		} else if (c == 'T') {
			(void)Ov5640_SetTestPattern(0);
		} else if (c == 'w') {
			/* N22b: 1864 matches measured content period (shear=56@1920) */
			(void)Ov5640_SetOutputSize(1864U, 1080U);
			s_deskew_w = 0U;
			usleep(200000U);
			ddr3_sync_stride_from_hw();
		} else if (c == 'W') {
			(void)Ov5640_SetOutputSize(1920U, 1080U);
			s_deskew_w = 0U;
			usleep(200000U);
			ddr3_sync_stride_from_hw();
		} else if (c == 'r') {
			/* keep sensor 1920; PS reshape deskew @1864 */
			(void)Ov5640_SetOutputSize(1920U, 1080U);
			s_deskew_w = 1864U;
			usleep(200000U);
			ddr3_sync_stride_from_hw();
			xil_printf("[ETH] deskew_w=%u\r\n", (unsigned)s_deskew_w);
		} else if (c == 'R') {
			s_deskew_w = 0U;
			xil_printf("[ETH] deskew off\r\n");
		} else if (c == 'd' || c == 'D') {
			(void)Ov5640_DumpTiming();
		} else if (c == 'b') {
			/* N25: cycle Bayer phase 0..3 via r_dbg[4:3] */
			u32 ph = (PlIsp_GetBayerPhase() + 1U) & 0x3U;
			PlIsp_SetBayerPhase(ph);
			usleep(200000U);
			PlIsp_DumpStatus();
		} else if (c == 'f' || c == 'F') {
			s_use_nv12 ^= 1U;
			PlIsp_SetOutFmt(s_use_nv12);
			xil_printf("[ETH] out_fmt %s\r\n",
				   s_use_nv12 ? "NV12" : "RGBX");
		} else if (c == 'B') {
			s_bench_left = 60U;
			xil_printf("[ETH] NV12 bench x60\r\n");
		}
	}
#endif
}
#endif

static void be16_pack(u8 *p, u16 v)
{
	p[0] = (u8)(v >> 8);
	p[1] = (u8)(v & 0xFFU);
}

static u32 dma_max_xfer_bytes(void)
{
	u32 w = (u32)XPAR_AXI_DMA_ETH_SG_LENGTH_WIDTH;

	if (w < 8U)
		w = 26U;
	return (1U << w) - 1U;
}

static int dma_init(void)
{
	u32 max_len = dma_max_xfer_bytes();
	XAxiDma_Config *cfg = XAxiDma_LookupConfig(XPAR_AXIDMA_0_DEVICE_ID);

	if (!cfg)
		return XST_FAILURE;
	if (XAxiDma_CfgInitialize(&DmaInst, cfg) != XST_SUCCESS)
		return XST_FAILURE;
	DmaInst.RxBdRing[0].MaxTransferLen = max_len;
	xil_printf("[ETH] DMA S2MM sg_width=%u max_xfer=%u B\r\n",
		   (unsigned)XPAR_AXI_DMA_ETH_SG_LENGTH_WIDTH, (unsigned)max_len);
	if (FRAME_TOT_SZ > max_len) {
		xil_printf("[ETH] frame %u B > DMA max, need wider c_sg_length_width\r\n",
			   (unsigned)FRAME_TOT_SZ);
		return XST_FAILURE;
	}
	if (XAxiDma_HasSg(&DmaInst))
		xil_printf("[ETH] WARN: DMA SG enabled\r\n");
	XAxiDma_IntrDisable(&DmaInst, XAXIDMA_IRQ_ALL_MASK, XAXIDMA_DEVICE_TO_DMA);
	return XST_SUCCESS;
}

static void dma_reset_s2mm(void)
{
	XAxiDma_Reset(&DmaInst);
	while (!XAxiDma_ResetIsDone(&DmaInst))
		;
	XAxiDma_IntrDisable(&DmaInst, XAXIDMA_IRQ_ALL_MASK, XAXIDMA_DEVICE_TO_DMA);
}

static void dma_log_status(const char *tag)
{
	u32 cr = XAxiDma_ReadReg(DmaInst.RegBase + XAXIDMA_RX_OFFSET,
				  XAXIDMA_CR_OFFSET);
	u32 sr = XAxiDma_ReadReg(DmaInst.RegBase + XAXIDMA_RX_OFFSET,
				  XAXIDMA_SR_OFFSET);
	u32 len = XAxiDma_ReadReg(DmaInst.RegBase + XAXIDMA_RX_OFFSET,
				   0x28U); /* S2MM_LENGTH offset */
	Xil_DCacheInvalidateRange((UINTPTR)RxBuf[rx_fill], 32U);
	xil_printf("[ETH] %s CR=0x%08X SR=0x%08X LEN=0x%08X"
		   " RxBuf[%u][0..3]=0x%02X%02X%02X%02X\r\n",
		   tag, cr, sr, len, rx_fill,
		   RxBuf[rx_fill][0], RxBuf[rx_fill][1],
		   RxBuf[rx_fill][2], RxBuf[rx_fill][3]);
}

/* Read PL AXI-Lite status registers (read-only, safe) */
static void pl_status_dump(void)
{
	PlIsp_DumpStatus();
}

/* 重 arm S2MM；do_reset=0 保持 PL AXIS 连续流，避免每帧 reset 打断帧边界 */
static int dma_arm_transfer_ex(int do_reset)
{
	u8 *buf = RxBuf[rx_fill];

	if (do_reset)
		dma_reset_s2mm();
	Xil_DCacheInvalidateRange((UINTPTR)buf, FRAME_TOT_SZ);
	memset(buf, 0, 32U);
	Xil_DCacheFlushRange((UINTPTR)buf, 32U);
	if (XAxiDma_SimpleTransfer(&DmaInst, (UINTPTR)buf, FRAME_TOT_SZ,
				   XAXIDMA_DEVICE_TO_DMA) != XST_SUCCESS) {
		dma_log_status("arm fail");
		return XST_FAILURE;
	}
	return XST_SUCCESS;
}

static int dma_arm_transfer(void)
{
	static int logged;
	int st = dma_arm_transfer_ex(1);
	if (st == XST_SUCCESS && !logged) {
		u32 cr = XAxiDma_ReadReg(DmaInst.RegBase + XAXIDMA_RX_OFFSET,
					  XAXIDMA_CR_OFFSET);
		xil_printf("[ETH] S2MM CR=0x%08X RS=%u MaxLen=%u\r\n",
			   cr, (cr & 1U),
			   (unsigned)DmaInst.RxBdRing[0].MaxTransferLen);
		logged = 1;
	}
	return st;
}

static int dma_rearm_transfer(void)
{
	return dma_arm_transfer_ex(0);
}

static int pl_pipeline_idle(void)
{
#ifdef XPAR_M_AXIL_CFG_BASEADDR
	u32 raw = Xil_In32((UINTPTR)XPAR_M_AXIL_CFG_BASEADDR + 0x210U);
	u32 ethb = Xil_In32((UINTPTR)XPAR_M_AXIL_CFG_BASEADDR + 0x204U);
	return (raw == 0U) && ((ethb & 0xFFFFU) == 0U);
#else
	return 0;
#endif
}

static int dma_wait_done(void)
{
	/* ~2–3s-ish wall time; was 50M and hung for minutes with no TLAST */
	u32 tmo = 8000000UL;
	u32 hb  = 0U;

	while (XAxiDma_Busy(&DmaInst, XAXIDMA_DEVICE_TO_DMA)) {
		eth_poll_tick();
		if ((++hb % 1000000U) == 0U) {
			xil_printf("[ETH] dma_wait... (link=%u)\r\n",
				   (unsigned)Netif.flags);
			dma_log_status("wait");
			pl_status_dump();
		}
		if (--tmo == 0U) {
			dma_log_status("timeout");
			pl_status_dump();
			dma_reset_s2mm();
			return XST_FAILURE;
		}
	}
	Xil_DCacheInvalidateRange((UINTPTR)RxBuf[rx_fill], FRAME_TOT_SZ);
	return XST_SUCCESS;
}

static int dma_recv_frame(void)
{
	if (dma_arm_transfer_ex(1) != XST_SUCCESS)
		return XST_FAILURE;
	return dma_wait_done();
}

static int parse_header(const u8 *buf, u16 *frame_id, u16 *w, u16 *h)
{
	if (buf[0] != 0xAAU || buf[1] != 0x55U)
		return -1;
	*frame_id = ((u16)buf[2] << 8) | buf[3];
	*w = ((u16)buf[4] << 8) | buf[5];
	*h = ((u16)buf[6] << 8) | buf[7];
	return 0;
}

/* DMA 应在 gap 内对齐到帧头；完整帧要求 AA55 在 offset 0 */
static int find_frame_offset(const u8 *buf, u32 scan_len, u16 *frame_id,
			     u16 *w, u16 *h)
{
	(void)scan_len;
	if (parse_header(buf, frame_id, w, h) != 0)
		return -1;
	/* 正常路径：W/H 与固件一致 */
	if (*w == (u16)IMG_W && *h == (u16)IMG_H)
		return 0;
	/*
	 * 兼容旧 bit：第 2 个 AXIS 字宽高打包曾综合错（见 07 00 00 00），
	 * 但 AA55 + format=1 且后续为 RGBX 载荷时仍可出图。
	 */
	if (buf[8] == 1U) {
		*w = (u16)IMG_W;
		*h = (u16)IMG_H;
		return 0;
	}
	return -1;
}

static void dump_frame_pixels(const u8 *pix, u32 n)
{
	u32 i, nz = 0U;
	u8 pmin = 255U, pmax = 0U;

	for (i = 0U; i < n && i < 4096U; i++) {
		if (pix[i] != 0U)
			nz++;
		if (pix[i] < pmin)
			pmin = pix[i];
		if (pix[i] > pmax)
			pmax = pix[i];
	}
	xil_printf("[ETH] pix sample[0..3]=%02X %02X %02X %02X"
		   " min=%u max=%u nz4k=%u\r\n",
		   pix[0], pix[1], pix[2], pix[3],
		   (unsigned)pmin, (unsigned)pmax, (unsigned)nz);
}

#if ETH_UDP_Y8
/* Fast Y8: take G plane from RGBX (skip BT.601 mul at -O0) */
static u32 rgbx_to_y8(const u8 *rgbx, u32 nbytes, u8 *y8)
{
	u32 npix = nbytes / 4U;
	u32 i;

	for (i = 0U; i < npix; i++)
		y8[i] = rgbx[i * 4U + 1U];
	return npix;
}
#endif

static void udp_send_pixels(u16 frame_id, const u8 *pix, u32 data_len)
{
	u32 total_chunks =
		(data_len + (u32)CHUNK_DATA_SZ - 1U) / (u32)CHUNK_DATA_SZ;
	u32 offset = 0U;
	u16 i;
	static int err_logged;

	for (i = 0U; i < (u16)total_chunks; i++) {
		u32 this_len = (offset + (u32)CHUNK_DATA_SZ <= data_len)
				       ? (u32)CHUNK_DATA_SZ
				       : (data_len - offset);
		struct pbuf *p = pbuf_alloc(PBUF_TRANSPORT,
					    CHUNK_HDR_SZ + this_len,
					    PBUF_RAM);
		err_t er;

		if (!p) {
			xil_printf("[ETH] pbuf_alloc failed @chunk %u\r\n",
				   (unsigned)i);
			break;
		}
		u8 *pld = (u8 *)p->payload;
		be16_pack(pld + 0U, frame_id);
		be16_pack(pld + 2U, i);
		be16_pack(pld + 4U, (u16)total_chunks);
		be16_pack(pld + 6U, 0U);
		memcpy(pld + CHUNK_HDR_SZ, pix + offset, this_len);
		/* 同一 pbuf 只能 send 一次：lwIP 会就地加 UDP/IP 头 */
		er = udp_sendto(UdpPcb, p, &DstIp, ETH_DST_PORT);
		if (er != ERR_OK && err_logged < 8) {
			xil_printf("[ETH] udp_sendto err=%d chunk=%u\r\n",
				   (int)er, (unsigned)i);
			err_logged++;
		}
		pbuf_free(p);
		offset += this_len;
		if ((i & 0x3FU) == 0U)
			eth_poll_burst(32U);
		else
			eth_poll_tick();
		if (ETH_DEBUG_CHUNK_SLEEP_US != 0U)
			usleep(ETH_DEBUG_CHUNK_SLEEP_US);
	}
}

/* N26: NV12 is 1.5 B/px. Chunk payload is a multiple of 64 so GEM cache
 * flushes never share a line with a neighbor outside the frame. */
#define ETH_FMT_RGBX     1U
#define ETH_FMT_NV12     2U
#define NV12_BYTES       ((IMG_W * IMG_H * 3U) / 2U)
#define NV12_PAGE_STRIDE 0x002F8000U
/* 8192-byte chunks: 380 packets/frame. 80 us pace is above the
 * jumbo wire time (~66 us) and still finishes a frame in ~30.4 ms. */
#define ZC_CHUNK         8192U
#define ZC_SLOTS         40U
#define ZC_PACE_US       80U

struct zc_slot {
	struct pbuf_custom pc;
	volatile u8 busy;
};

static struct zc_slot zc_slots[ZC_SLOTS];
static u8 BenchNv12[NV12_BYTES] __attribute__((aligned(64)));

static void zc_release(struct pbuf *p)
{
	struct zc_slot *s = (struct zc_slot *)p;

	s->busy = 0U;
}

static struct zc_slot *zc_acquire(void)
{
	u32 n;
	u32 spins = 0U;

	for (;;) {
		for (n = 0U; n < ZC_SLOTS; n++) {
			if (!zc_slots[n].busy) {
				zc_slots[n].busy = 1U;
				return &zc_slots[n];
			}
		}
		eth_poll_tick();
		if (++spins > 200000U)
			return NULL;
	}
}

static u8 clip_u8(int v)
{
	if (v < 0)
		return 0U;
	if (v > 255)
		return 255U;
	return (u8)v;
}

static void fill_bench_nv12(u8 *dst)
{
	static const u8 bars[8][3] = {
		{255, 0, 0}, {0, 255, 0}, {0, 0, 255}, {255, 255, 0},
		{0, 255, 255}, {255, 0, 255}, {255, 255, 255}, {0, 0, 0}
	};
	u32 y, x, b;
	u8 *uv = dst + IMG_W * IMG_H;

	for (y = 0U; y < IMG_H; y++) {
		for (x = 0U; x < IMG_W; x++) {
			const u8 *rgb = bars[(x * 8U) / IMG_W];
			int r = rgb[0], g = rgb[1], bl = rgb[2];
			int Y = ((66 * r + 129 * g + 25 * bl + 128) >> 8) + 16;
			dst[y * IMG_W + x] = clip_u8(Y);
		}
	}
	for (y = 0U; y < IMG_H; y += 2U) {
		for (x = 0U; x < IMG_W; x += 2U) {
			u32 cb = 0U, cr = 0U, k;
			for (k = 0U; k < 4U; k++) {
				u32 xx = x + (k & 1U);
				const u8 *rgb = bars[(xx * 8U) / IMG_W];
				int r = rgb[0], g = rgb[1], bl = rgb[2];
				cb += (u32)clip_u8(((-38 * r - 74 * g + 112 * bl + 128) >> 8) + 128);
				cr += (u32)clip_u8(((112 * r - 94 * g - 18 * bl + 128) >> 8) + 128);
			}
			b = (y / 2U) * IMG_W + x;
			uv[b] = (u8)(cb / 4U);
			uv[b + 1U] = (u8)(cr / 4U);
		}
	}
	Xil_DCacheFlushRange((UINTPTR)dst, NV12_BYTES);
}

/* Zero-copy UDP: 8-byte chunk header (heap) + PBUF_REF onto the frame.
 * pace_us spreads chunks across the frame; 0 sends as fast as the MAC allows.
 * Returns elapsed microseconds. */
static u32 udp_send_frame_zc(u16 frame_id, const u8 *pix, u32 data_len,
			     u16 fmt, u32 pace_us)
{
	u32 total = (data_len + (u32)ZC_CHUNK - 1U) / (u32)ZC_CHUNK;
	u32 offset = 0U;
	u32 i;
	u32 tpu = (u32)(COUNTS_PER_SECOND / 1000000U);
	XTime t0, now;
	static int err_logged;

	if (tpu == 0U)
		tpu = 1U;
	XTime_GetTime(&t0);
	for (i = 0U; i < total; i++) {
		u32 this_len = (offset + (u32)ZC_CHUNK <= data_len)
				       ? (u32)ZC_CHUNK
				       : (data_len - offset);
		struct zc_slot *slot;
		struct pbuf *hdr, *body;
		err_t er;
		u32 tries;
		u32 send_tries = 0U;

		if (pace_us != 0U) {
			XTime due = t0 + (XTime)(i + 1U) * pace_us * tpu;
			do {
				XTime_GetTime(&now);
				eth_poll_tick();
			} while (now < due);
		} else {
			eth_poll_tick();
		}

		slot = NULL;
		hdr = NULL;
		for (tries = 0U; tries < 1000U; tries++) {
			slot = zc_acquire();
			if (!slot) {
				eth_poll_tick();
				continue;
			}
			hdr = pbuf_alloc(PBUF_TRANSPORT, CHUNK_HDR_SZ, PBUF_RAM);
			if (hdr)
				break;
			slot->busy = 0U;
			slot = NULL;
			eth_poll_tick();
		}
		if (!hdr || !slot) {
			if (err_logged < 8) {
				xil_printf("[ETH] zc alloc fail @chunk %u\r\n",
					   (unsigned)i);
				err_logged++;
			}
			break;
		}
		slot->pc.custom_free_function = zc_release;
		body = pbuf_alloced_custom(PBUF_RAW, (u16)this_len, PBUF_REF,
					   &slot->pc, (void *)(pix + offset),
					   (u16)this_len);
		if (!body) {
			slot->busy = 0U;
			pbuf_free(hdr);
			break;
		}
		{
			u8 *pld = (u8 *)hdr->payload;
			be16_pack(pld + 0U, frame_id);
			be16_pack(pld + 2U, (u16)i);
			be16_pack(pld + 4U, (u16)total);
			be16_pack(pld + 6U, fmt);
		}
		pbuf_cat(hdr, body);
		er = udp_sendto(UdpPcb, hdr, &DstIp, ETH_DST_PORT);
		pbuf_free(hdr);
		if (er != ERR_OK) {
			/* Ring or heap was full. Do not skip the chunk: poll the
			 * MAC and retry this same offset, or the frame is torn. */
			if (err_logged < 8) {
				xil_printf("[ETH] zc udp err=%d chunk=%u\r\n",
					   (int)er, (unsigned)i);
				err_logged++;
			}
			for (tries = 0U; tries < 200U; tries++)
				eth_poll_tick();
			if (++send_tries < 400U) {
				i--;
				continue;
			}
			break;
		}
		offset += this_len;
	}
	XTime_GetTime(&now);
	return (u32)((now - t0) / tpu);
}

static int net_init(void)
{
	/* doc/course_s2/09_ps_net net_test main.c 默认 MAC */
	static unsigned char mac[6] = {0x00, 0x0a, 0x35, 0x00, 0x01, 0x02};
	ip4_addr_t ipaddr, netmask, gw;

	init_platform();
	lwip_init();

	/* 10.0.0.0/24 直连，与 WiFi 192.168.x 无关 */
	IP4_ADDR(&ipaddr, 10, 0, 0, 10);
	IP4_ADDR(&netmask, 255, 255, 255, 0);
	IP4_ADDR(&gw, 10, 0, 0, 1);

	if (!xemac_add(&Netif, &ipaddr, &netmask, &gw, mac,
		       PLATFORM_EMAC_BASEADDR)) {
		xil_printf("[ETH] xemac_add failed\r\n");
		return -1;
	}
	netif_set_default(&Netif);
	echo_netif = &Netif;
	platform_enable_interrupts();
	netif_set_up(&Netif);
	{
		/* TX jumbo only. RX buffers stay 1536; the GEM still needs
		 * the jumbo bit or it truncates an 8 KB frame. */
		u32 nwcfg = XEmacPs_ReadReg(PLATFORM_EMAC_BASEADDR,
					    XEMACPS_NWCFG_OFFSET);
		nwcfg |= XEMACPS_NWCFG_JUMBO_MASK;
		XEmacPs_WriteReg(PLATFORM_EMAC_BASEADDR, XEMACPS_NWCFG_OFFSET,
				 nwcfg);
		XEmacPs_WriteReg(PLATFORM_EMAC_BASEADDR,
				 XEMACPS_JUMBOMAXLEN_OFFSET, 10240U);
		xil_printf("[ETH] jumbo unicast nwcfg=0x%08x\r\n",
			   (unsigned)XEmacPs_ReadReg(PLATFORM_EMAC_BASEADDR,
						     XEMACPS_NWCFG_OFFSET));
	}
	eth_arp_probe_pc();

	eth_print_ip("[ETH] Board IP: ", &ipaddr);
	eth_print_ip("[ETH] Netmask : ", &netmask);
	eth_print_ip("[ETH] Gateway : ", &gw);

	if (!ipaddr_aton(ETH_DST_IP_STR, &DstIp)) {
		xil_printf("[ETH] bad dst ip\r\n");
		return -1;
	}

	UdpPcb = udp_new();
	if (!UdpPcb) {
		xil_printf("[ETH] udp_new failed\r\n");
		return -1;
	}
#if IP_SOF_BROADCAST
	ip_set_option(UdpPcb, SOF_BROADCAST);
#endif
	udp_bind(UdpPcb, IP_ADDR_ANY, ETH_SRC_PORT);

	xil_printf("[ETH] UDP -> %s:%u probe:%u\r\n",
		   ETH_DST_IP_STR, (unsigned)ETH_DST_PORT,
		   (unsigned)ETH_PROBE_PORT);
	return 0;
}

static void mipi_dump_status(void)
{
#ifdef XPAR_MIPI_CSI2_RX_SUBSYSTEM_0_BASEADDR
	UINTPTR base = (UINTPTR)XPAR_MIPI_CSI2_RX_SUBSYSTEM_0_BASEADDR;
	xil_printf("[ETH] MIPI CSIRXSS @0x%08X ctrl=0x%08X status=0x%08X\r\n",
		   (unsigned)base, (unsigned)Xil_In32(base + 0x00U),
		   (unsigned)Xil_In32(base + 0x04U));
#endif
}

/* =====================================================================
 * PS 梯度测试帧 (DMA 路径不可用时的 fallback)
 * 与 PL test_pat_gen 输出一致: pixel_byte = col >> 3
 * ===================================================================== */
static void ps_fill_gradient_frame(u16 fid)
{
	u32 row, col;
	u8 *pix;
	u8 v;
	u8 *buf = RxBuf[0];

	buf[0] = 0xAAU; buf[1] = 0x55U;
	buf[2] = (u8)(fid >> 8); buf[3] = (u8)(fid & 0xFFU);
	buf[4] = (u8)(IMG_W >> 8); buf[5] = (u8)(IMG_W & 0xFFU);
	buf[6] = (u8)(IMG_H >> 8); buf[7] = (u8)(IMG_H & 0xFFU);
	buf[8] = 1U; /* format RGBX */
	buf[9] = 0U;
	pix = buf + FRAME_HDR_SZ;
	for (row = 0U; row < IMG_H; row++) {
		for (col = 0U; col < IMG_W; col++) {
			v = (u8)(col >> 3);
			pix[0] = v;
			pix[1] = v;
			pix[2] = v;
			pix[3] = 0U;
			pix += 4U;
		}
	}
}

int eth_stream_main(void)
{
	xil_printf("[ETH] enter eth_stream_main (%ux%u buf, %u B/frame)\r\n",
		   (unsigned)IMG_W, (unsigned)IMG_H, (unsigned)FRAME_TOT_SZ);

#if ETH_PS_DDR3_READ
	/* ---- N12 2B: skip PL DMA; PS reads DDR3 ping-pong ---- */
	xil_printf("[ETH] N18 PS-DDR3 mode (base=0x%08X fb=%u B stride=%u "
		   "Y8=%u sleep_us=%u dbg=%u)\r\n",
		   (unsigned)DDR3_BASE_ADDR, (unsigned)s_fb_bytes,
		   (unsigned)s_line_stride_px, (unsigned)ETH_UDP_Y8,
		   (unsigned)ETH_DEBUG_CHUNK_SLEEP_US, (unsigned)PL_DBG_DDR_SRC);
	xil_printf("[ETH] UART: '0'..'3'=dbg_src 's'=status "
		   "'e'/'E'=exp+ /reset 'g'/'G'=gain+ /reset 'a'=AEC "
		   "'t'/'T'=colorbar 'b'=bayer_phase 'f'=NV12/RGBX 'B'=bench\r\n");

	xil_printf("[ETH] step: net_init...\r\n");
	if (net_init() != 0) {
		xil_printf("[ETH] net init failed\r\n");
		return -1;
	}

	mipi_dump_status();
	/* N24: load gamma before switching dbg src so first preproc frame is correct */
	PlIsp_LoadGammaLut();
	PlIsp_SetDbgSrc(PL_DBG_DDR_SRC);
	usleep(300000U);
	ddr3_sync_stride_from_hw();
	pl_status_dump();

	PlIsp_SetLsc(0, 960, 540, 1U, 1U, 1U, 12U);
	PlIsp_SetWbGains(1045U, 1024U, 1140U);
	PlIsp_AwbSetTarget(1200U, 944U);
	PlIsp_LoadCcmCal();
	PlIsp_SetOutFmt(1U);
	{
		u32 wr = 0U, pg = 0U;
		u32 stv = PlIsp_ReadWrStatus(&wr, &pg);
		s_hw_nv12 = (stv >> 29) & 1U;
		xil_printf("[ETH] N26 fmt readback nv12=%u page=%u (0 => old RGBX bit)\r\n",
			   (unsigned)s_hw_nv12, (unsigned)pg);
	}
	fill_bench_nv12(BenchNv12);

	{
		u32 p;
		for (p = 0U; p < 20U; p++) {
			udp_send_probe("IMGPROC_PROBE");
			usleep(200000U);
		}
		xil_printf("[ETH] probe x20 done, start PS-DDR3 stream\r\n");
	}

	{
		u32 ok = 0U, err = 0U;
		u16 fid = 0U;
		u32 last_wr = 0xFFFFFFFFU;
		u32 stall = 0U;

		for (;;) {
			u32 wr_frame = 0U, wr_page = 0U;
			u32 st = PlIsp_ReadWrStatus(&wr_frame, &wr_page);
			u32 rd_page;
			u8 *pix;
			(void)st;

			eth_poll_dbg_cmd();
			{
				static XTime fps_t0;
				static u32 fps_wr;
				static int fps_on;
				XTime now;
				XTime_GetTime(&now);
				if (!fps_on) {
					fps_t0 = now;
					fps_wr = wr_frame;
					fps_on = 1;
				} else if ((now - fps_t0) >= (XTime)COUNTS_PER_SECOND) {
					xil_printf("[ETH] PL wr_fps=%u\r\n",
						   (unsigned)((wr_frame - fps_wr) & 0xFFFFU));
					fps_t0 = now;
					fps_wr = wr_frame;
				}
			}
			if (!s_bench_left && wr_frame == last_wr) {
				stall++;
				if (stall > 50000U) {
					xil_printf("[ETH] wr_frame stuck=%u page=%u\r\n",
						   (unsigned)wr_frame, (unsigned)wr_page);
					pl_status_dump();
					stall = 0U;
				}
				eth_poll_tick();
				usleep(100U);
				continue;
			}
			/* Need at least one completed frame before reading opposite page */
			if (!s_bench_left && wr_frame == 0U) {
				eth_poll_tick();
				usleep(1000U);
				continue;
			}
			last_wr = wr_frame;
			stall = 0U;
			{
				u32 send_len;
				u16 fmt;
				u32 pace;
				u32 dt_us;
				u32 wr_after = 0U, pg_after = 0U;
				int nv12 = (s_hw_nv12 && s_use_nv12);

				if (s_bench_left) {
					pix = BenchNv12;
					send_len = NV12_BYTES;
					fmt = ETH_FMT_NV12;
					pace = ZC_PACE_US;
					rd_page = 0U;
				} else if (nv12) {
					/* wr_page is the page PL is writing now */
					rd_page = (wr_page + 3U - 1U) % 3U;
					pix = (u8 *)(UINTPTR)(DDR3_BASE_ADDR +
							      rd_page * NV12_PAGE_STRIDE);
					Xil_DCacheInvalidateRange((UINTPTR)pix, NV12_BYTES);
					send_len = NV12_BYTES;
					fmt = ETH_FMT_NV12;
					pace = ZC_PACE_US;
				} else {
					rd_page = wr_page ? 0U : 1U;
					pix = (u8 *)(UINTPTR)(DDR3_BASE_ADDR +
							      rd_page * s_fb_bytes);
					Xil_DCacheInvalidateRange((UINTPTR)pix, s_fb_bytes);
					pix = ddr3_pack_crop(pix);
#if (ETH_HWRAP_ROT_PIX > 0U)
					rgbx_rotate_left(pix, ETH_HWRAP_ROT_PIX);
#endif
					send_len = FRAME_DATA_SZ;
					fmt = ETH_FMT_RGBX;
					pace = 0U;
				}
				dt_us = udp_send_frame_zc(fid, pix, send_len, fmt, pace);
				if (s_bench_left)
					s_bench_left--;
				(void)PlIsp_ReadWrStatus(&wr_after, &pg_after);
				if (!s_bench_left && nv12 &&
				    (((wr_after - wr_frame) & 0xFFFFU) >= 2U))
					err++;
				ok++;
				fid++;
				if ((ok & 0x0FU) == 1U) {
					xil_printf("[ETH] sent %u fmt=%u page=%u wr=%u "
						   "dt=%u us torn=%u bench=%u\r\n",
						   (unsigned)ok, (unsigned)fmt,
						   (unsigned)rd_page, (unsigned)wr_frame,
						   (unsigned)dt_us, (unsigned)err,
						   (unsigned)s_bench_left);
					if ((ok & 0x3FU) == 1U)
						pl_status_dump();
				}
			}
			if ((ok & 0x3FU) == 0U)
				eth_arp_probe_pc();
			eth_poll_tick();
		}
	}
#else /* !ETH_PS_DDR3_READ — original PL DMA path */

	/* ---- DMA 初始化 ---- */
	xil_printf("[ETH] step: dma_init...\r\n");
	if (dma_init() != XST_SUCCESS) {
		xil_printf("[ETH] DMA init failed\r\n");
		return -1;
	}

	/* ---- 网络初始化 ---- */
	xil_printf("[ETH] step: net_init...\r\n");
	if (net_init() != 0) {
		xil_printf("[ETH] net init failed\r\n");
		return -1;
	}

	/* ---- PL DMA 路径：可 arm 则等 PL test_pat/frame_eth_tx 写入 ---- */
	xil_printf("[ETH] step: arm DMA S2MM...\r\n");
	int ps_mode = (dma_arm_transfer() != XST_SUCCESS);
	if (ps_mode) {
		xil_printf("[ETH] DMA arm failed -> PS gradient fallback\r\n");
	} else {
		xil_printf("[ETH] PL DMA mode (%u B/frame, wait TLAST)\r\n",
			   (unsigned)FRAME_TOT_SZ);
	}

	mipi_dump_status();
	pl_status_dump();

	u32 ok = 0U, err = 0U;
	u16 fid = 0U;
	int dma_armed = !ps_mode; /* DMA 模式下首帧已 arm */

	if (ps_mode)
		xil_printf("[ETH] sending PS gradient frames (1920x1080)...\r\n");
	else
		xil_printf("[ETH] waiting PL frames via AXI DMA S2MM...\r\n");

	/* PL 长时间无像素则切 PS 梯度，先验证 ETH/PC 收包链路 */
	if (!ps_mode) {
		u32 wait;
		for (wait = 0U; wait < 40U; wait++) {
			if (!pl_pipeline_idle())
				break;
			usleep(50000U);
			eth_poll_tick();
		}
		if (pl_pipeline_idle()) {
			xil_printf("[ETH] PL idle 2s (raw/eth=0) -> PS gradient fallback\r\n");
			ps_mode = 1;
		}
	}

	{
		u32 p;
		for (p = 0U; p < 20U; p++) {
			udp_send_probe("IMGPROC_PROBE");
			usleep(200000U);
		}
		xil_printf("[ETH] probe x20 done, start stream\r\n");
	}

	/*
	 * n7n: PL only emits a frame while capture_en=1. Arm DMA first, then
	 * raise capture_en; clear it as soon as TLAST is seen (before UDP).
	 */
	if (!ps_mode && dma_armed) {
		xil_printf("[ETH] n7n capture_en sync...\r\n");
		PlIsp_EthCapture(0);
		usleep(1000U);
		PlIsp_EthCapture(1);
		(void)dma_wait_done();
		PlIsp_EthCapture(0);
		usleep(1000U);
		dma_armed = (dma_arm_transfer_ex(0) == XST_SUCCESS);
		if (dma_armed)
			PlIsp_EthCapture(1);
		pl_status_dump();
	}

	for (;;) {
		/* ============ PS 梯度模式（主路径：DMA 不可用时） ============ */
		if (ps_mode) {
			ps_fill_gradient_frame(fid);
			udp_send_pixels(fid, RxBuf[0] + FRAME_HDR_SZ, FRAME_DATA_SZ);
			ok++;
			fid++;
			if ((ok % 30U) == 1U)
				xil_printf("[ETH] sent frame %u (PS grad, 1920x1080) err=%u\r\n",
					   (unsigned)ok, (unsigned)err);
			if ((ok & 0x3FU) == 0U)
				eth_arp_probe_pc();
			usleep(100000U); /* 10fps，减轻 USB 网卡压力 */
			if ((ok % 10U) == 1U)
				udp_send_probe("IMGPROC_PROBE");
			eth_poll_burst(128U);
			continue;
		}

		/* ============ PL DMA 模式 ============ */
		int rc;
		XTime t0, t1, t2;
		XTime_GetTime(&t0);
		if (dma_armed) {
			dma_armed = 0;
			rc = dma_wait_done();
		} else {
			if (dma_arm_transfer_ex(1) != XST_SUCCESS)
				rc = XST_FAILURE;
			else {
				PlIsp_EthCapture(1);
				rc = dma_wait_done();
			}
		}
		PlIsp_EthCapture(0);
		XTime_GetTime(&t1);
		if (rc != XST_SUCCESS) {
			err++;
			if ((err & 0x3FU) == 1U)
				xil_printf("[ETH] dma err=%u\r\n", err);
			if (err >= 2U && pl_pipeline_idle()) {
				xil_printf("[ETH] DMA stall -> PS gradient fallback\r\n");
				ps_mode = 1;
				continue;
			}
			usleep(1000U);
			eth_poll_tick();
			dma_armed = (dma_arm_transfer_ex(0) == XST_SUCCESS);
			if (dma_armed)
				PlIsp_EthCapture(1);
			continue;
		}
		u16 fw, fh, hdr_fid;
		int off = find_frame_offset(RxBuf[rx_fill], FRAME_TOT_SZ, &hdr_fid, &fw, &fh);

		if (off < 0) {
			err++;
			if ((err & 0x3FU) == 1U) {
				u16 tw, th, tfid;
				int ph = parse_header(RxBuf[rx_fill], &tfid, &tw, &th);
				xil_printf("[ETH] bad frame header"
					   " RxBuf=%02X%02X%02X%02X"
					   " %02X%02X%02X%02X %02X%02X%02X%02X"
					   " parse=%d fid=%u w=%u h=%u\r\n",
					   RxBuf[rx_fill][0], RxBuf[rx_fill][1],
					   RxBuf[rx_fill][2], RxBuf[rx_fill][3],
					   RxBuf[rx_fill][4], RxBuf[rx_fill][5],
					   RxBuf[rx_fill][6], RxBuf[rx_fill][7],
					   RxBuf[rx_fill][8], RxBuf[rx_fill][9],
					   RxBuf[rx_fill][10], RxBuf[rx_fill][11],
					   ph, (unsigned)tfid, (unsigned)tw, (unsigned)th);
				pl_status_dump();
			}
			usleep(1000U);
			eth_poll_tick();
			dma_armed = (dma_arm_transfer_ex(0) == XST_SUCCESS);
			if (dma_armed)
				PlIsp_EthCapture(1);
			continue;
		}
		if (off != 0) {
			err++;
			if ((err & 0x3FU) == 1U)
				xil_printf("[ETH] mid-buf AA55 off=%d -> rearm gap\r\n",
					   off);
			usleep(1000U);
			dma_armed = (dma_arm_transfer_ex(0) == XST_SUCCESS);
			if (dma_armed)
				PlIsp_EthCapture(1);
			continue;
		}
		fid = hdr_fid;
		/* Swap banks + rearm + capture_en BEFORE UDP (n7n). */
		{
			unsigned done = rx_fill;
			u8 *pix = RxBuf[done] + FRAME_HDR_SZ;
			u32 n = FRAME_DATA_SZ;
			u32 skid_before = PlIsp_ReadSkidOvf();

			rx_fill ^= 1U;
			usleep(500U);
			dma_armed = (dma_rearm_transfer() == XST_SUCCESS);
			if (dma_armed)
				PlIsp_EthCapture(1);

#if (ETH_HWRAP_ROT_PIX > 0U)
			rgbx_rotate_left(pix, ETH_HWRAP_ROT_PIX);
#endif
#if ETH_UDP_Y8
			n = rgbx_to_y8(pix, FRAME_DATA_SZ, YBuf);
			pix = YBuf;
#endif
			if ((ok & 0xFFU) == 0U)
				dump_frame_pixels(pix, n);
			udp_send_pixels(fid, pix, n);
			XTime_GetTime(&t2);
			ok++;
			if ((ok & 0x0FU) == 1U) {
				u32 dma_us = (u32)((t1 - t0) / (COUNTS_PER_SECOND / 1000000U));
				u32 udp_us = (u32)((t2 - t1) / (COUNTS_PER_SECOND / 1000000U));
				u32 skid_now = PlIsp_ReadSkidOvf();
				xil_printf("[ETH] sent frame %u (%ux%u) err=%u"
					   " dma_us=%u udp_us=%u y8=%d"
					   " skid_ovf=%u(+%u) bank=%u\r\n",
					   (unsigned)ok, (unsigned)fw, (unsigned)fh,
					   (unsigned)err, (unsigned)dma_us, (unsigned)udp_us,
					   ETH_UDP_Y8,
					   (unsigned)skid_now,
					   (unsigned)(skid_now - skid_before),
					   done);
			}
		}
		if ((ok & 0x3FU) == 0U)
			eth_arp_probe_pc();
		eth_poll_tick();
	}
#endif /* ETH_PS_DDR3_READ */
}

#else

int eth_stream_main(void)
{
	xil_printf("[ETH] Skip: need GEM3+AXI DMA in BSP\r\n");
	return 0;
}

#endif
