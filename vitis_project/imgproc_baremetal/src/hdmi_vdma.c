#include "hdmi_vdma.h"

#include "xil_io.h"
#include "xil_cache.h"
#include "xil_printf.h"
#include "sleep.h"
#include "xtime_l.h"
#include "adv7511_pl.h"
#include "pl_isp.h"
#include "ov5640_sensor.h"
#include "uart_cli.h"

#ifndef XPAR_AXI_VDMA_HDMI_BASEADDR
#define XPAR_AXI_VDMA_HDMI_BASEADDR 0xA0050000U
#endif

#define VDMA_BASE   ((UINTPTR)XPAR_AXI_VDMA_HDMI_BASEADDR)
#define VDMA_CR     0x00U
#define VDMA_SR     0x04U
#define VDMA_PARK   0x28U
#define VDMA_VSIZE  0x50U
#define VDMA_HSIZE  0x54U
#define VDMA_STRIDE 0x58U
#define VDMA_ADDR0  0x5CU
/* PG020 MM2S_VDMASR: bits[11:4] are errors; bit12 is frame-count IRQ, not an error. */
#define VDMA_SR_ERR_MASK 0x00000FF0U
#define VDMA_SR_IRQ_MASK 0x00007000U

#define DDR_STATUS  0xA0000214U
#define DDR_DIAG    0xA0000218U
#define DDR_LINE_PX 0xA000021CU
#define DDR_GEOM    0xA0000220U
#define DDR_FLAGS   0xA0000224U
#define DDR_ROWS    0xA0000228U
#define DDR_CSI     0xA000022CU
#define DDR_DROP    0xA0000230U
#define DDR_FRAME   0xA0000234U

#define FB_PAGE0    0x60000000U
#define FB_PAGE1    0x607E9000U
#define FB_PAGE2    0x60FD2000U
#define FB_BARS     0x70000000U
#define FB_BARS_IDX 3U
#define FRAME_BYTES (1920U * 1080U * 4U)
#define LINE_BYTES  (1920U * 4U)
#define FRAME_ROWS  1080U

static u32 s_last_frm = 0xFFFFFFFFU;
static u32 s_park = FB_BARS_IDX;
static XTime s_t0;
static u32 s_frm_at_print;
static int s_hold_bars;
static u32 s_stat_sec;

static void vdma_park(u32 idx)
{
	Xil_Out32(VDMA_BASE + VDMA_PARK, idx & 0x1FU);
	s_park = idx;
}

static int vdma_reset_and_run(u32 park_idx)
{
	unsigned n;
	u32 sr;

	Xil_Out32(VDMA_BASE + VDMA_CR, 0x4U);
	for (n = 0; n < 10000U; n++) {
		if ((Xil_In32(VDMA_BASE + VDMA_CR) & 0x4U) == 0U)
			break;
		usleep(10);
	}
	if (Xil_In32(VDMA_BASE + VDMA_CR) & 0x4U) {
		xil_printf("[HDMI] VDMA reset timeout\r\n");
		return XST_FAILURE;
	}
	/* RS=1, Circular_Park=0 (park mode). VSIZE write starts the channel. */
	Xil_Out32(VDMA_BASE + VDMA_CR, 0x1U);
	Xil_Out32(VDMA_BASE + VDMA_ADDR0 + 0U, FB_PAGE0);
	Xil_Out32(VDMA_BASE + VDMA_ADDR0 + 4U, FB_PAGE1);
	Xil_Out32(VDMA_BASE + VDMA_ADDR0 + 8U, FB_PAGE2);
	Xil_Out32(VDMA_BASE + VDMA_ADDR0 + 12U, FB_BARS);
	Xil_Out32(VDMA_BASE + VDMA_STRIDE, LINE_BYTES);
	Xil_Out32(VDMA_BASE + VDMA_HSIZE, LINE_BYTES);
	vdma_park(park_idx);
	Xil_Out32(VDMA_BASE + VDMA_VSIZE, FRAME_ROWS);
	usleep(1000);
	sr = Xil_In32(VDMA_BASE + VDMA_SR);
	xil_printf("[HDMI] VDMA run park=%u sr=0x%08X\r\n",
		   (unsigned)park_idx, (unsigned)sr);
	return XST_SUCCESS;
}

static void fill_color_bars(void)
{
	static const u32 bars[8] = {
		0x00FFFFFFU, /* W  B<<16|G<<8|R */
		0x0000FFFFU, /* Y */
		0x00FFFF00U, /* C */
		0x0000FF00U, /* G */
		0x00FF00FFU, /* M */
		0x000000FFU, /* R */
		0x00FF0000U, /* B */
		0x00000000U  /* K */
	};
	volatile u32 *fb = (volatile u32 *)FB_BARS;
	u32 y, x, pix;

	xil_printf("[HDMI] fill color bars @ 0x%08X\r\n", FB_BARS);
	for (y = 0; y < FRAME_ROWS; y++) {
		for (x = 0; x < 1920U; x++) {
			pix = bars[x / 240U];
			fb[y * 1920U + x] = pix;
		}
	}
	Xil_DCacheFlushRange((INTPTR)FB_BARS, FRAME_BYTES);
}

void Hdmi_SetBars(int on)
{
	s_hold_bars = on ? 1 : 0;
	if (s_hold_bars)
		vdma_park(FB_BARS_IDX);
	else
		s_last_frm = 0xFFFFFFFFU;
	xil_printf("[HDMI] color bars %s\r\n", s_hold_bars ? "on" : "off");
}

int Hdmi_GetBars(void)
{
	return s_hold_bars;
}

void Hdmi_SetStatPeriod(u32 sec)
{
	s_stat_sec = sec;
	XTime_GetTime(&s_t0);
	s_frm_at_print = 0xFFFFFFFFU;
}

u32 Hdmi_GetStatPeriod(void)
{
	return s_stat_sec;
}

void Hdmi_PrintStatus(void)
{
	u32 st = Xil_In32(DDR_STATUS);
	u32 frm = st & 0xFFFFU;
	u32 wr_page = (st >> 30) & 0x3U;
	u32 sr = Xil_In32(VDMA_BASE + VDMA_SR);
	u32 drop = Xil_In32(DDR_DROP);
	u32 geom = Xil_In32(DDR_GEOM);
	u32 flags = Xil_In32(DDR_FLAGS);
	u16 wb_r, wb_g, wb_b;
	u32 fps;
	XTime now;
	static XTime fps_t;
	static u32 fps_frm;
	static u32 fps_val;
	static u8 fps_init;

	XTime_GetTime(&now);
	if (!fps_init) {
		fps_t = now;
		fps_frm = frm;
		fps_init = 1U;
	} else if (now - fps_t >= (XTime)COUNTS_PER_SECOND) {
		fps_val = (u32)(((XTime)((frm - fps_frm) & 0xFFFFU) * COUNTS_PER_SECOND) /
				(now - fps_t));
		fps_t = now;
		fps_frm = frm;
	}
	fps = fps_val;
	PlIsp_GetWbGains(&wb_r, &wb_g, &wb_b);
	xil_printf("[HDMI] fps=%u awb=%s vdma_sr=0x%08X hpd=%d park=%u frm=%u pg=%u drop=%u bars=%d\r\n",
		   (unsigned)fps, PlIsp_AwbEnabled() ? "auto" : "off",
		   (unsigned)sr, Adv7511_Hpd(),
		   (unsigned)s_park, (unsigned)frm, (unsigned)wr_page,
		   (unsigned)drop, s_hold_bars);
	xil_printf("[HDMI] wh=%ux%u src=%u phase=%u sens_bayer=%u fmt=%s wb=%u,%u,%u bl=%u\r\n",
		   (unsigned)(geom & 0xFFFFU),
		   (unsigned)((geom >> 16) & 0xFFFFU),
		   (unsigned)PlIsp_GetDbgSrc(),
		   (unsigned)PlIsp_GetBayerPhase(),
		   (unsigned)((flags >> 24) & 3U),
		   PlIsp_GetOutFmt() ? "nv12" : "rgb",
		   (unsigned)wb_r, (unsigned)wb_g, (unsigned)wb_b,
		   (unsigned)PlIsp_GetBlackLevel());
	s_frm_at_print = frm;
}

int HdmiVdma_Start(void)
{
	/* Keep Bayer phase in r_dbg[4:3]. A raw write of 0 cleared it to RGGB. */
	PlIsp_SetDbgSrc(PL_DBG_SRC_BILAT);

	fill_color_bars();
	if (vdma_reset_and_run(FB_BARS_IDX) != XST_SUCCESS)
		return XST_FAILURE;
	xil_printf("[HDMI] color bars 2s\r\n");
	sleep(2);

	s_last_frm = 0xFFFFFFFFU;
	s_frm_at_print = 0xFFFFFFFFU;
	XTime_GetTime(&s_t0);
	return XST_SUCCESS;
}

void Hdmi_Service(void)
{
	u32 st = Xil_In32(DDR_STATUS);
	u32 frm = st & 0xFFFFU;
	u32 wr_page = (st >> 30) & 0x3U;
	/* Writer is on wr_page. Show the page finished two flips ago so the
	 * 60 Hz scan cannot meet the writer (3 pages, ~66 ms of slack). */
	u32 done_page = (wr_page + 2U) % 3U;
	u32 sr = Xil_In32(VDMA_BASE + VDMA_SR);
	XTime now;

	UartCli_Poll();

	if ((sr & VDMA_SR_IRQ_MASK) != 0U)
		Xil_Out32(VDMA_BASE + VDMA_SR, sr & VDMA_SR_IRQ_MASK);

	if ((sr & VDMA_SR_ERR_MASK) != 0U) {
		xil_printf("[HDMI] VDMA err sr=0x%08X, restart\r\n", (unsigned)sr);
		Xil_Out32(VDMA_BASE + VDMA_SR, sr & VDMA_SR_ERR_MASK);
		(void)vdma_reset_and_run(s_hold_bars ? FB_BARS_IDX : done_page);
		s_last_frm = frm;
		UartCli_Redraw();
	} else if (!s_hold_bars && frm != 0U && frm != s_last_frm) {
		u8 ae_hi, ae_lo;

		vdma_park(done_page);
		s_last_frm = frm;
		PlIsp_AwbStep();
		if (PlIsp_AePoll(&ae_hi, &ae_lo))
			(void)Ov5640_SetAecTarget(ae_hi, ae_lo);
	}

	if (s_stat_sec != 0U) {
		XTime_GetTime(&now);
		if ((now - s_t0) >= (XTime)COUNTS_PER_SECOND * (XTime)s_stat_sec) {
			Hdmi_PrintStatus();
			s_t0 = now;
			UartCli_Redraw();
		}
	}
}
