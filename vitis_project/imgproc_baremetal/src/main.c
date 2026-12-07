#include "xil_printf.h"
#include "xil_io.h"
#include "sleep.h"
#include "xtime_l.h"
#include "platform.h"
#include "pl_iic_ov5640.h"
#include "ov5640_sensor.h"
#include "pl_isp.h"
#include "eth_stream.h"
#include "adv7511_pl.h"
#include "hdmi_vdma.h"
#include "uart_cli.h"

/* 1 = legacy UDP stream. 0 = HDMI_OUT (default). */
#ifndef APP_OUTPUT_ETH
#define APP_OUTPUT_ETH 0
#endif

#define PL_TAG_ADDR 0xA0000208U
#define INIT_STEPS 8

static XTime s_step_t0;
static int s_step_fail;

static void step_begin(int n, const char *name)
{
	xil_printf("[INIT %d/%d] %s ... ", n, INIT_STEPS, name);
	XTime_GetTime(&s_step_t0);
}

static void step_end(int ok)
{
	XTime now;
	u32 ms;

	XTime_GetTime(&now);
	ms = (u32)(((now - s_step_t0) * 1000U) / COUNTS_PER_SECOND);
	xil_printf("%s (%u ms)\r\n", ok ? "OK" : "FAIL", (unsigned)ms);
	if (!ok)
		s_step_fail++;
}

static int step_camera(int *cam_ok)
{
	int attempt;

	*cam_ok = 0;
	for (attempt = 1; attempt <= 3; attempt++) {
		int st;

		xil_printf("\r\n[INIT] Ov5640_PowerOn try %d/3\r\n", attempt);
		st = (attempt == 3) ? Ov5640_PowerOn_AltPolarity() : Ov5640_PowerOn();
		if (st != XST_SUCCESS) {
			xil_printf("[INIT] WARN: power-on failed try %d/3\r\n", attempt);
			continue;
		}
		sleep(1);
		if (Ov5640_Probe() == XST_SUCCESS) {
			if (Ov5640_SensorInit() == XST_SUCCESS)
				*cam_ok = 1;
			return 1;
		}
		xil_printf("[INIT] WARN: I2C NACK try %d/3\r\n", attempt);
	}
	return 0;
}

int main(void)
{
	int cam_ok = 0;
	int probed = 0;
	u32 tag;

	init_platform();
	xil_printf("\r\n==== imgproc HDMI  FW %s  built %s %s ====\r\n",
		   FW_VER, __DATE__, __TIME__);
	tag = Xil_In32(PL_TAG_ADDR);
	xil_printf("[INIT] PL tag 0x%08X=%08X%s\r\n",
		   (unsigned)PL_TAG_ADDR, (unsigned)tag,
		   (tag == 0xDEADC0DEU) ? " STALE" : "");

	step_begin(1, "platform");
	step_end(1);

	step_begin(2, "PL IIC");
	step_end(PlIic_Init() == XST_SUCCESS);

	step_begin(3, "OV5640 power+ID");
	probed = step_camera(&cam_ok);
	step_end(probed);

	step_begin(4, "OV5640 SensorInit");
	/* SensorInit already ran inside the probe retry when the ID matched. */
	step_end(cam_ok);

	step_begin(5, "PL ISP");
	step_end(PlIsp_Init() == XST_SUCCESS);
	PlIsp_DumpStatus();

	step_begin(6, "tone/LSC/CCM/AWB");
	/* Fitted tone lifted blacks into a gray veil. Gamma 2.2 keeps contrast. */
	PlIsp_LoadGammaLut();
	PlIsp_SetBlackLevel(0U);
	/* LSC stayed off: the flat-wall residual did not improve. */
	PlIsp_SetLsc(0, 960, 540, 1U, 1U, 1U, 12U);
	PlIsp_LoadCcmCal();
	PlIsp_SetWbGains(1045U, 1024U, 1140U);
	/* AWB stays locked so the gains above do not walk. */
	PlIsp_AwbSetTarget(1200U, 944U);
	PlIsp_AwbMode(0);
	PlIsp_AeSetTarget(112U, 100U);
	/* RAW planes show the two greens on the diagonal. Phase 0 (BGGR)
	 * averaged those into gray. Phase 2 matches GRBG. */
	PlIsp_SetBayerPhase(2U);
	PlIsp_SetDbgSrc(PL_DBG_SRC_BILAT);
	step_end(1);

	if (cam_ok) {
		xil_printf("[MAIN] camera_ok=1\r\n");
		/* Auto AEC wrote 1968 lines into VTS 1120 and the picture stayed gray.
		 * 1770 lines at gain 0x118 extends VTS and matches the bright HDMI. */
		(void)Ov5640_SetManualExposure(1770U, 280U);
	} else {
		xil_printf("[MAIN] camera_ok=0, HDMI may show the ISP test pattern\r\n");
	}

#if APP_OUTPUT_ETH
	step_begin(7, "ETH stream");
	step_end(1);
	step_begin(8, "ETH (no VDMA)");
	step_end(1);
	xil_printf("[INIT] %d step(s) failed\r\n", s_step_fail);
	(void)eth_stream_main();
#else
	step_begin(7, "ADV7511");
	step_end(Adv7511_Init() == XST_SUCCESS);

	step_begin(8, "HDMI VDMA");
	step_end(HdmiVdma_Start() == XST_SUCCESS);

	xil_printf("[INIT] done, %d step(s) failed. Type 'help'.\r\n", s_step_fail);
	UartCli_Init();
	for (;;)
		Hdmi_Service();
#endif
	return 0;
}
