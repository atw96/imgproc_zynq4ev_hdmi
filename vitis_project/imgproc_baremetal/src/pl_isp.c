/*
 * PL ISP / display config (M_AXIL_CFG @ imgproc_top_ov5640)
 * r_ctrl[8]  legacy ETH test_pat bypass
 * r_ctrl[9]  ISP test RAW source
 * r_ctrl[10] ETH from CLAHE
 * r_dbg@0x28 N18 DDR debug mux (safe; do NOT write r_ctrl@0x08)
 *
 * N12: axil_cfg_reg wready gate fixed — CFG writes are safe again.
 */
#include "pl_isp.h"
#include "xparameters.h"
#include "xil_io.h"
#include "xil_printf.h"

#ifndef XPAR_M_AXIL_CFG_BASEADDR
#define XPAR_M_AXIL_CFG_BASEADDR 0xA0000000U
#endif

#define PL_ISP_CTRL_OFF         0x08U
#define PL_ISP_BLACK_OFF        0x0CU
#define PL_ISP_WB_R_OFF         0x10U
#define PL_ISP_WB_G_OFF         0x14U
#define PL_ISP_WB_B_OFF         0x18U
#define PL_ISP_GAMMA_OFF        0x1CU /* cfg_wreg[7] = r_gamma_wr */
#define PL_ISP_ETH_CAP_OFF      0x20U /* cfg_wreg[8] = r_ddr3_base */
#define PL_ISP_DBG_OFF          0x28U /* cfg_wreg[10] = r_dbg N18 */
#define PL_ISP_SY_OFF           0x24U /* cfg_wreg[9] = s(Y) LUT {addr[22:13], data[12:0]} */
#define PL_ISP_CCM_OFF          0x2CU /* cfg_wreg[11] indirect CCM / stats */
#define PL_ISP_STATUS_BASE      0x200U
#define PL_ISP_ST_SUM_R         0x238U
#define PL_ISP_ST_SUM_G         0x23CU
#define PL_ISP_ST_SUM_B         0x240U
#define PL_ISP_ST_STAT_N        0x244U
#define PL_ISP_ST_STAT_HIST     0x248U
#define PL_ISP_ST_STAT_FRAME    0x24CU
#define PL_ISP_ST_DEAD_CNT      (PL_ISP_STATUS_BASE + 0x00U)
#define PL_ISP_ST_ETH_BUF       (PL_ISP_STATUS_BASE + 0x04U)
#define PL_ISP_ST_MIPI_BEAT     (PL_ISP_STATUS_BASE + 0x08U)
#define PL_ISP_ST_MIPI_PIX      (PL_ISP_STATUS_BASE + 0x0CU)
#define PL_ISP_ST_RAW_PIX       (PL_ISP_STATUS_BASE + 0x10U)
#define PL_ISP_ST_CLAHE_PIX     (PL_ISP_STATUS_BASE + 0x14U)
#define PL_ISP_ST_FIFO_OVF      (PL_ISP_STATUS_BASE + 0x18U)
#define PL_ISP_ST_LINE_PX       (PL_ISP_STATUS_BASE + 0x1CU) /* N16 measured_line_px */
#define PL_ISP_ST_SI_GEOM       (PL_ISP_STATUS_BASE + 0x20U) /* N18 {h,w} */
#define PL_ISP_ST_SI_FLAGS      (PL_ISP_STATUS_BASE + 0x24U) /* N18 locked/bayer/pre_line */
#define PL_ISP_ST_WR_LINES      (PL_ISP_STATUS_BASE + 0x28U) /* N18 wr lines/frame */
#define PL_ISP_ST_CSI_LINE      (PL_ISP_STATUS_BASE + 0x2CU) /* N22 ungated CSI line px */
#define PL_ISP_ST_WR_DROP       (PL_ISP_STATUS_BASE + 0x30U) /* N23 DDR packer drop cnt */

#define PL_CTRL_RES_1080P       0x00000002U
#define PL_CTRL_TEST_PAT        0x00000100U
#define PL_CTRL_ISP_TEST_RAW    0x00000200U
#define PL_CTRL_ETH_FROM_CLAHE  0x00000400U

static u32 s_dbg_src;
static u32 s_bayer_phase; /* N25: r_dbg[4:3] */
static u32 s_out_nv12;    /* N26: r_dbg[5] */
static u16 s_wb_r, s_wb_g, s_wb_b;
static u16 s_black;
static u8 s_awb_en;
static u32 s_awb_frame;
static u16 s_awb_rg = 1025U;
static u16 s_awb_bg = 848U;
static u8 s_ae_div;
static u8 s_ae_hi = 0x53U;
static u8 s_ae_lo = 0x47U;
static u8 s_ae_anchor = 0x53U;
static s16 s_lsc_cx = 960;
static s16 s_lsc_cy = 540;
static u16 s_lsc_kr = 1U, s_lsc_kg = 1U, s_lsc_kb = 1U;
static u8 s_lsc_sh = 12U;
static u8 s_lsc_en;
static s16 s_ccm[9];
static u8 s_ccm_on;
static u8 s_byp;
static s16 s_para3 = -256;
static u32 s_noise2 = 1536U;
static u16 s_enh_gain = 1024U;
static u16 s_bil_sigma = 80U;
static u8 s_awb_mode; /* 0 lock, 1 gray, 2 ref, 3 legacy auto */
static u16 s_awb_ref_rg = 1025U;
static u16 s_awb_ref_bg = 848U;

static u32 pl_dbg_word(void)
{
	return (s_dbg_src & 0x7U) |
	       ((s_bayer_phase & 0x3U) << 3) |
	       ((s_out_nv12 & 0x1U) << 5);
}

static void pl_write32(u32 off, u32 val)
{
	Xil_Out32((UINTPTR)XPAR_M_AXIL_CFG_BASEADDR + off, val);
}

static void pl_write_ctrl(u32 ctrl)
{
	pl_write32(PL_ISP_CTRL_OFF, ctrl);
}

int PlIsp_Init(void)
{
	/* N12: CFG write path fixed in RTL, but keep init conservative —
	 * source select still comes from Vivado generics. WB uses PlIsp_SetWbGains. */
	PlIsp_EthCapture(0);
	s_dbg_src = 0U;
	/* N27: demosaic centre phase is {row[0],col[0]} ^ bayer_fmt, and 00 is
	 * BGGR (B at even,even). The old default of 3 belonged to the broken
	 * selector (extra column XOR on a one-pixel-late parity). */
	s_bayer_phase = 0U;
	s_wb_r = 1024U;
	s_wb_g = 1024U;
	s_wb_b = 1024U;
	s_black = 0U;
	xil_printf("[PL] ISP init (N27 r_dbg@0x28 bayer default=0 BGGR)\r\n");
	return XST_SUCCESS;
}

int PlIsp_EnableTestPattern(int enable)
{
	xil_printf("[PL] enable legacy eth test_pattern=%d...\r\n", enable ? 1 : 0);
	u32 ctrl = PL_CTRL_RES_1080P;
	if (enable)
		ctrl |= PL_CTRL_TEST_PAT;
	pl_write_ctrl(ctrl);
	return XST_SUCCESS;
}

int PlIsp_UseMipiSource(int enable_mipi)
{
	u32 ctrl = PL_CTRL_RES_1080P;
	if (!enable_mipi)
		ctrl |= PL_CTRL_ISP_TEST_RAW;
	pl_write_ctrl(ctrl);
	xil_printf("[PL] isp_src=%s\r\n", enable_mipi ? "MIPI" : "test_raw");
	return XST_SUCCESS;
}

void PlIsp_EthCapture(int enable)
{
	(void)enable;
}

static void pl_wb_write(u16 gain_r, u16 gain_g, u16 gain_b)
{
	s_wb_r = gain_r;
	s_wb_g = gain_g;
	s_wb_b = gain_b;
	pl_write32(PL_ISP_WB_R_OFF, (u32)gain_r);
	pl_write32(PL_ISP_WB_G_OFF, (u32)gain_g);
	pl_write32(PL_ISP_WB_B_OFF, (u32)gain_b);
}

void PlIsp_SetWbGains(u16 gain_r, u16 gain_g, u16 gain_b)
{
	pl_wb_write(gain_r, gain_g, gain_b);
	xil_printf("[PL] WB gains R=%u G=%u B=%u (Q10)\r\n",
		   (unsigned)gain_r, (unsigned)gain_g, (unsigned)gain_b);
}

void PlIsp_SetBlackLevel(u16 black)
{
	s_black = black;
	pl_write32(PL_ISP_BLACK_OFF, (u32)black);
	xil_printf("[PL] black=%u\r\n", (unsigned)black);
}

void PlIsp_GetWbGains(u16 *gain_r, u16 *gain_g, u16 *gain_b)
{
	if (gain_r)
		*gain_r = s_wb_r;
	if (gain_g)
		*gain_g = s_wb_g;
	if (gain_b)
		*gain_b = s_wb_b;
}

u16 PlIsp_GetBlackLevel(void)
{
	return s_black;
}

/* Identity: lut[i] = i<<5, so the 8-bit address round-trips the top bits. */
void PlIsp_LoadGammaIdentity(void)
{
	u32 i;

	for (i = 0U; i < 256U; i++) {
		u32 v = (i << 13) | ((i << 5) & 0x1FFFU);
		pl_write32(PL_ISP_GAMMA_OFF, v);
	}
	xil_printf("[PL] gamma identity LUT loaded\r\n");
}

/*
 * N24: gamma 2.2 LUT (13-bit out). Bit has no gamma22_13b.mem INIT_FILE, so
 * BRAM starts at 0 and go_*_eff falls back to linear. Write via r_gamma_wr:
 *   [20:13]=addr, [12:0]=data; each CFG write pulses lut_wr_en.
 * Approximate pow(i/255, 1/2.2)*8191 with a fixed piecewise table.
 */
void PlIsp_LoadGammaLut(void)
{
	static const u16 g22[256] = {
		   0,  660,  904, 1087, 1239, 1371, 1490, 1598, 1698, 1791, 1879, 1963, 2042, 2117, 2190, 2260,
		2327, 2392, 2455, 2516, 2575, 2633, 2689, 2744, 2798, 2850, 2902, 2952, 3001, 3049, 3097, 3143,
		3189, 3234, 3278, 3321, 3364, 3406, 3448, 3489, 3529, 3569, 3608, 3647, 3685, 3723, 3761, 3798,
		3834, 3870, 3906, 3941, 3976, 4011, 4045, 4079, 4112, 4146, 4178, 4211, 4243, 4275, 4307, 4338,
		4370, 4401, 4431, 4462, 4492, 4522, 4551, 4581, 4610, 4639, 4668, 4696, 4725, 4753, 4781, 4809,
		4836, 4863, 4891, 4918, 4945, 4971, 4998, 5024, 5050, 5076, 5102, 5128, 5153, 5179, 5204, 5229,
		5254, 5279, 5303, 5328, 5352, 5377, 5401, 5425, 5449, 5472, 5496, 5520, 5543, 5566, 5589, 5612,
		5635, 5658, 5681, 5703, 5726, 5748, 5771, 5793, 5815, 5837, 5859, 5880, 5902, 5924, 5945, 5967,
		5988, 6009, 6030, 6051, 6072, 6093, 6114, 6135, 6155, 6176, 6196, 6217, 6237, 6257, 6277, 6297,
		6317, 6337, 6357, 6377, 6396, 6416, 6436, 6455, 6474, 6494, 6513, 6532, 6551, 6570, 6589, 6608,
		6627, 6646, 6665, 6683, 6702, 6721, 6739, 6757, 6776, 6794, 6812, 6831, 6849, 6867, 6885, 6903,
		6921, 6938, 6956, 6974, 6992, 7009, 7027, 7044, 7062, 7079, 7097, 7114, 7131, 7148, 7166, 7183,
		7200, 7217, 7234, 7251, 7268, 7284, 7301, 7318, 7335, 7351, 7368, 7384, 7401, 7417, 7434, 7450,
		7467, 7483, 7499, 7515, 7531, 7548, 7564, 7580, 7596, 7612, 7628, 7644, 7659, 7675, 7691, 7707,
		7722, 7738, 7754, 7769, 7785, 7800, 7816, 7831, 7847, 7862, 7877, 7892, 7908, 7923, 7938, 7953,
		7968, 7983, 7998, 8013, 8028, 8043, 8058, 8073, 8088, 8103, 8118, 8132, 8147, 8162, 8176, 8191
	};
	u32 i;

	for (i = 0U; i < 256U; i++) {
		u32 v = ((i & 0xFFU) << 13) | ((u32)g22[i] & 0x1FFFU);
		pl_write32(PL_ISP_GAMMA_OFF, v);
	}
	xil_printf("[PL] gamma 2.2 LUT loaded (256 entries, 13-bit)\r\n");
}

void PlIsp_LoadToneLut(void)
{
	static const u16 gt[256] = {
#include "tone_lut.inc"
	};
	u32 i;

	for (i = 0U; i < 256U; i++) {
		u32 v = ((i & 0xFFU) << 13) | ((u32)gt[i] & 0x1FFFU);
		pl_write32(PL_ISP_GAMMA_OFF, v);
	}
	xil_printf("[PL] tone LUT loaded\r\n");
}

void PlIsp_LoadGammaSrgb(void)
{
	static const u16 gs[256] = {
#include "srgb_gamma.inc"
	};
	u32 i;

	for (i = 0U; i < 256U; i++) {
		u32 v = ((i & 0xFFU) << 13) | ((u32)gs[i] & 0x1FFFU);
		pl_write32(PL_ISP_GAMMA_OFF, v);
	}
	xil_printf("[PL] gamma sRGB LUT loaded\r\n");
}

static void pl_ccm_write(u32 idx, u16 data)
{
	pl_write32(PL_ISP_CCM_OFF, (idx << 16) | (u32)data);
}

void PlIsp_SetCcm(const s16 c[9])
{
	u32 i;

	for (i = 0U; i < 9U; i++) {
		s_ccm[i] = c[i];
		pl_ccm_write(i, (u16)c[i]);
	}
	s_ccm_on = 1U;
	pl_ccm_write(9U, 410U);
	pl_ccm_write(11U, 7372U);
	pl_ccm_write(10U, 1U);
	xil_printf("[PL] CCM on %d %d %d / %d %d %d / %d %d %d\r\n",
		   (int)c[0], (int)c[1], (int)c[2],
		   (int)c[3], (int)c[4], (int)c[5],
		   (int)c[6], (int)c[7], (int)c[8]);
}

void PlIsp_LoadCcmCal(void)
{
	/* Row-sum 1024, row-major. Chroma scale about 3.4x around neutral.
	 * Bayer phase 2 is what makes the RAW planes line up; this matrix
	 * only stretches the color that demosaic already recovered. */
	static const s16 cal[9] = {
		2662, -819, -819,
		-819, 2662, -819,
		-819, -819, 2662
	};
	PlIsp_SetCcm(cal);
}

void PlIsp_SetLsc(int en, s16 cx, s16 cy, u16 kr, u16 kg, u16 kb, u8 sh)
{
	s_lsc_en = en ? 1U : 0U;
	s_lsc_cx = cx;
	s_lsc_cy = cy;
	s_lsc_kr = kr;
	s_lsc_kg = kg;
	s_lsc_kb = kb;
	s_lsc_sh = sh & 31U;
	pl_ccm_write(16U, (u16)cx);
	pl_ccm_write(17U, (u16)cy);
	pl_ccm_write(18U, kr);
	pl_ccm_write(19U, kg);
	pl_ccm_write(20U, kb);
	pl_ccm_write(22U, s_lsc_sh);
	pl_ccm_write(21U, s_lsc_en);
	xil_printf("[PL] LSC %s cx=%d cy=%d k=%u %u %u sh=%u\r\n",
		   s_lsc_en ? "on" : "off", (int)cx, (int)cy,
		   (unsigned)kr, (unsigned)kg, (unsigned)kb,
		   (unsigned)s_lsc_sh);
}

void PlIsp_LscEnable(int en)
{
	s_lsc_en = en ? 1U : 0U;
	pl_ccm_write(21U, s_lsc_en);
	xil_printf("[PL] LSC %s\r\n", s_lsc_en ? "on" : "off");
}

void PlIsp_SetCcmIdentity(void)
{
	s_ccm_on = 0U;
	pl_ccm_write(10U, 0U);
	xil_printf("[PL] CCM identity\r\n");
}

void PlIsp_SetSat(u16 q10)
{
	int s = (int)q10;
	int b, a;
	s16 c[9];

	if (s > 4095)
		s = 4095;
	b = (1024 - s) / 3;
	a = 1024 - 2 * b;
	c[0] = (s16)a; c[1] = (s16)b; c[2] = (s16)b;
	c[3] = (s16)b; c[4] = (s16)a; c[5] = (s16)b;
	c[6] = (s16)b; c[7] = (s16)b; c[8] = (s16)a;
	PlIsp_SetCcm(c);
}

void PlIsp_AwbEnable(int enable)
{
	s_awb_en = enable ? 1U : 0U;
	s_awb_mode = enable ? 3U : 0U;
	s_awb_frame = 0U;
	xil_printf("[PL] AWB %s\r\n", s_awb_en ? "auto" : "off");
}

void PlIsp_AwbSetTarget(u16 rg, u16 bg)
{
	if (rg < 256U)
		rg = 256U;
	if (bg < 256U)
		bg = 256U;
	if (rg > 4095U)
		rg = 4095U;
	if (bg > 4095U)
		bg = 4095U;
	s_awb_rg = rg;
	s_awb_bg = bg;
	s_awb_ref_rg = rg;
	s_awb_ref_bg = bg;
	xil_printf("[PL] AWB target R/G=%u B/G=%u (Q10)\r\n",
		   (unsigned)rg, (unsigned)bg);
}

static u8 bilat_weight(u32 d, u32 sigma)
{
	u32 den, x, x2, t, w;

	if (d == 0U || sigma == 0U)
		return 255U;
	den = sigma * sigma;
	if (den == 0U)
		return 0U;
	x = (d * d * 128U) / den;
	x2 = (x * x) >> 8;
	t = 256U + x + (x2 >> 1);
	if (t == 0U)
		return 0U;
	w = (255U * 256U) / t;
	return (u8)(w > 255U ? 255U : w);
}

void PlIsp_SetBypass(u8 mask)
{
	s_byp = mask;
	pl_ccm_write(23U, (u16)mask);
	xil_printf("[PL] bypass=0x%02X\r\n", (unsigned)mask);
}

u8 PlIsp_GetBypass(void)
{
	return s_byp;
}

void PlIsp_SetEnhPara3(s16 v)
{
	s_para3 = v;
	pl_ccm_write(25U, (u16)((u16)v & 0x3FFFU));
	xil_printf("[PL] enh para3=%d\r\n", (int)v);
}

void PlIsp_LoadEnhNoise(u32 sigma2)
{
	u32 i;

	if (sigma2 == 0U)
		sigma2 = 1U;
	s_noise2 = sigma2;
	for (i = 0U; i < 512U; i++) {
		u32 k = 0U;

		pl_ccm_write(26U, (u16)i);
		if (i != 0U) {
			u32 den = i * 256U + sigma2;
			k = (i * 256U * 8192U) / den;
			if (k > 8191U)
				k = 8191U;
		}
		pl_ccm_write(27U, (u16)k);
	}
	xil_printf("[PL] enh noise sigma2=%u\r\n", (unsigned)sigma2);
}

void PlIsp_SetEnhGain(u16 q10)
{
	u32 i, s;

	s_enh_gain = q10;
	s = ((u32)8192U * (u32)q10) >> 10;
	if (s > 8191U)
		s = 8191U;
	for (i = 0U; i < 1024U; i++)
		pl_write32(PL_ISP_SY_OFF, (i << 13) | (s & 0x1FFFU));
	xil_printf("[PL] enh gain=%u s(Y)=%u\r\n", (unsigned)q10, (unsigned)s);
}

void PlIsp_SetEnhSy(u16 idx, u16 val)
{
	if (idx > 1023U)
		return;
	pl_write32(PL_ISP_SY_OFF, ((u32)idx << 13) | ((u32)val & 0x1FFFU));
	xil_printf("[PL] enh sy[%u]=%u\r\n", (unsigned)idx, (unsigned)(val & 0x1FFFU));
}

void PlIsp_LoadBilatSigma(u16 sigma)
{
	u32 i;

	if (sigma == 0U)
		sigma = 1U;
	s_bil_sigma = sigma;
	for (i = 0U; i < 256U; i++)
		pl_ccm_write(24U, (u16)((i << 8) | bilat_weight(i, sigma)));
	xil_printf("[PL] bilat sigma=%u\r\n", (unsigned)sigma);
}

void PlIsp_SetBilatLut(u8 idx, u8 val)
{
	pl_ccm_write(24U, (u16)(((u16)idx << 8) | val));
	xil_printf("[PL] bilat lut[%u]=%u\r\n", (unsigned)idx, (unsigned)val);
}

void PlIsp_AwbMode(u8 mode)
{
	s_awb_mode = mode;
	if (mode == 1U) {
		s_awb_rg = 1024U;
		s_awb_bg = 1024U;
		s_awb_en = 1U;
		xil_printf("[PL] AWB gray\r\n");
	} else if (mode == 2U) {
		s_awb_rg = s_awb_ref_rg;
		s_awb_bg = s_awb_ref_bg;
		s_awb_en = 1U;
		xil_printf("[PL] AWB ref R/G=%u B/G=%u\r\n",
			   (unsigned)s_awb_rg, (unsigned)s_awb_bg);
	} else {
		s_awb_en = 0U;
		s_awb_mode = 0U;
		xil_printf("[PL] AWB lock\r\n");
	}
	s_awb_frame = 0U;
}

void PlIsp_ApplyKnobDefaults(void)
{
	PlIsp_SetBypass(0U);
	PlIsp_SetEnhPara3(-256);
	PlIsp_LoadEnhNoise(1536U);
	PlIsp_SetEnhGain(1024U);
	PlIsp_LoadBilatSigma(80U);
}

void PlIsp_Show(void)
{
	const char *awb = "lock";

	if (s_awb_mode == 1U)
		awb = "gray";
	else if (s_awb_mode == 2U)
		awb = "ref";
	else if (s_awb_en)
		awb = "auto";
	xil_printf("wb %u %u %u\r\n", (unsigned)s_wb_r, (unsigned)s_wb_g, (unsigned)s_wb_b);
	xil_printf("bl %u\r\n", (unsigned)s_black);
	if (s_ccm_on)
		xil_printf("ccm %d %d %d %d %d %d %d %d %d\r\n",
			   (int)s_ccm[0], (int)s_ccm[1], (int)s_ccm[2],
			   (int)s_ccm[3], (int)s_ccm[4], (int)s_ccm[5],
			   (int)s_ccm[6], (int)s_ccm[7], (int)s_ccm[8]);
	else
		xil_printf("ccm id\r\n");
	if (s_lsc_en)
		xil_printf("lsc %d %d %u %u %u\r\n",
			   (int)s_lsc_cx, (int)s_lsc_cy,
			   (unsigned)s_lsc_kr, (unsigned)s_lsc_kg, (unsigned)s_lsc_kb);
	else
		xil_printf("lsc off\r\n");
	xil_printf("byp 0x%02X\r\n", (unsigned)s_byp);
	xil_printf("enh para3 %d\r\n", (int)s_para3);
	xil_printf("enh noise %u\r\n", (unsigned)s_noise2);
	xil_printf("enh gain %u\r\n", (unsigned)s_enh_gain);
	xil_printf("bilat sigma %u\r\n", (unsigned)s_bil_sigma);
	xil_printf("awb %s\r\n", awb);
	xil_printf("awbtarget %u %u\r\n", (unsigned)s_awb_ref_rg, (unsigned)s_awb_ref_bg);
	xil_printf("aewin %u %u\r\n", (unsigned)s_ae_hi, (unsigned)s_ae_lo);
}

int PlIsp_AwbEnabled(void)
{
	return s_awb_en ? 1 : 0;
}

void PlIsp_ReadStats(u32 *sum_r, u32 *sum_g, u32 *sum_b, u32 *count, u32 *hist)
{
	UINTPTR base = (UINTPTR)XPAR_M_AXIL_CFG_BASEADDR;

	if (sum_r)
		*sum_r = Xil_In32(base + PL_ISP_ST_SUM_R);
	if (sum_g)
		*sum_g = Xil_In32(base + PL_ISP_ST_SUM_G);
	if (sum_b)
		*sum_b = Xil_In32(base + PL_ISP_ST_SUM_B);
	if (count)
		*count = Xil_In32(base + PL_ISP_ST_STAT_N);
	if (hist)
		*hist = Xil_In32(base + PL_ISP_ST_STAT_HIST);
}

static u16 awb_nudge(u16 gain, u32 sum_c, u32 sum_g, u16 target)
{
	/* sum_g is ~2e8 on a 1080p frame. A 32-bit product wraps and the
	 * gain walks to the 0.5x clamp, which paints the picture green.
	 * target is the Q10 R/G or B/G the wall should converge to. */
	u32 des = (u32)(((u64)s_wb_g * (u64)sum_g * (u64)target) /
			((u64)sum_c * 1024ULL));
	u32 cur = gain;
	u32 step = cur / 50U;

	if (step < 1U)
		step = 1U;
	if (des > cur) {
		if (des - cur > step)
			des = cur + step;
	} else if (cur - des > step) {
		des = cur - step;
	}
	if (des < 512U)
		des = 512U;
	if (des > 4095U)
		des = 4095U;
	return (u16)des;
}

void PlIsp_AwbStep(void)
{
	u32 frame, sumr, sumg, sumb, cnt;
	u16 nr, nb;
	UINTPTR base = (UINTPTR)XPAR_M_AXIL_CFG_BASEADDR;

	if (!s_awb_en)
		return;
	frame = Xil_In32(base + PL_ISP_ST_STAT_FRAME);
	if (frame == s_awb_frame)
		return;
	s_awb_frame = frame;
	sumr = Xil_In32(base + PL_ISP_ST_SUM_R);
	sumg = Xil_In32(base + PL_ISP_ST_SUM_G);
	sumb = Xil_In32(base + PL_ISP_ST_SUM_B);
	cnt = Xil_In32(base + PL_ISP_ST_STAT_N);
	if (cnt < 64U || sumr == 0U || sumg == 0U || sumb == 0U)
		return;
	/* Firmware chroma gate: the hardware window already drops clipped
	 * pixels. A frame this far from neutral is not a gray reference. */
	if ((sumr << 1) < sumg || (sumg << 1) < sumr ||
	    (sumb << 1) < sumg || (sumg << 1) < sumb)
		return;
	nr = awb_nudge(s_wb_r, sumr, sumg, s_awb_rg);
	nb = awb_nudge(s_wb_b, sumb, sumg, s_awb_bg);
	if (nr != s_wb_r || nb != s_wb_b)
		pl_wb_write(nr, s_wb_g, nb);
}

void PlIsp_AeSetTarget(u8 hi, u8 lo)
{
	s_ae_hi = hi;
	s_ae_lo = lo;
	s_ae_anchor = hi;
}

int PlIsp_AePoll(u8 *hi, u8 *lo)
{
	u32 sumr, sumg, sumb, cnt, mean, mean8;
	UINTPTR base = (UINTPTR)XPAR_M_AXIL_CFG_BASEADDR;

	s_ae_div++;
	if ((s_ae_div & 15U) != 0U)
		return 0;
	sumr = Xil_In32(base + PL_ISP_ST_SUM_R);
	sumg = Xil_In32(base + PL_ISP_ST_SUM_G);
	sumb = Xil_In32(base + PL_ISP_ST_SUM_B);
	cnt = Xil_In32(base + PL_ISP_ST_STAT_N);
	if (cnt < 64U)
		return 0;
	mean = (sumr + (sumg << 1) + sumb) / (cnt << 2);
	mean8 = mean >> 5;
	/* The old 40..70 band walked a p95~200 exposure back down to 0x26.
	 * Stay within a few counts of the calibrated anchor. */
	if (mean8 > 170U && s_ae_hi + 4U > s_ae_anchor && s_ae_hi > 0x10U) {
		s_ae_hi--;
		if (s_ae_lo > 0x08U)
			s_ae_lo--;
	} else if (mean8 < 90U && s_ae_hi < 0x70U &&
		   s_ae_hi < (u8)(s_ae_anchor + 16U)) {
		s_ae_hi++;
		if (s_ae_lo < s_ae_hi)
			s_ae_lo++;
	} else {
		return 0;
	}
	if (hi)
		*hi = s_ae_hi;
	if (lo)
		*lo = s_ae_lo;
	return 1;
}

void PlIsp_SetDbgSrc(u32 src)
{
	/* [1:0]=ddr src; [2]=force pat; [4:3]=Bayer phase; [5]=NV12 */
	s_dbg_src = src & 0x3U;
	{
		u32 v = pl_dbg_word();
		pl_write32(PL_ISP_DBG_OFF, v);
		xil_printf("[PL] r_dbg=0x%X ddr_src=%u bayer=%u "
		   "(0=bilat 1=mipi_raw 2=pat 3=preproc)\r\n",
		   (unsigned)v, (unsigned)s_dbg_src,
		   (unsigned)s_bayer_phase);
	}
}

u32 PlIsp_GetDbgSrc(void)
{
	return s_dbg_src;
}

void PlIsp_SetBayerPhase(u32 ph)
{
	s_bayer_phase = ph & 0x3U;
	/* rewrite r_dbg preserving ddr src (SetDbgSrc prints phase) */
	PlIsp_SetDbgSrc(s_dbg_src);
}

void PlIsp_SetOutFmt(u32 nv12)
{
	s_out_nv12 = nv12 ? 1U : 0U;
	pl_write32(PL_ISP_DBG_OFF, pl_dbg_word());
	xil_printf("[PL] out_fmt=%s r_dbg=0x%X\r\n",
		   s_out_nv12 ? "NV12" : "RGBX", (unsigned)pl_dbg_word());
}

u32 PlIsp_GetBayerPhase(void)
{
	return s_bayer_phase;
}

u32 PlIsp_GetOutFmt(void)
{
	return s_out_nv12;
}

u32 PlIsp_ReadFrameGeom(u16 *width, u16 *height, u32 *locked)
{
	UINTPTR base = (UINTPTR)XPAR_M_AXIL_CFG_BASEADDR;
	u32 geom = Xil_In32(base + PL_ISP_ST_SI_GEOM);
	u32 flags = Xil_In32(base + PL_ISP_ST_SI_FLAGS);
	if (width)
		*width = (u16)(geom & 0xFFFFU);
	if (height)
		*height = (u16)((geom >> 16) & 0xFFFFU);
	if (locked)
		*locked = (flags >> 31) & 1U;
	return geom;
}

u32 PlIsp_ReadWrLines(void)
{
	return Xil_In32((UINTPTR)XPAR_M_AXIL_CFG_BASEADDR + PL_ISP_ST_WR_LINES) &
	       0xFFFFU;
}

u32 PlIsp_ReadSkidOvf(void)
{
	u32 ethb = Xil_In32((UINTPTR)XPAR_M_AXIL_CFG_BASEADDR + PL_ISP_ST_ETH_BUF);
	return (ethb >> 16) & 0xFFFFU;
}

u32 PlIsp_ReadDeadPixelCnt(void)
{
	return Xil_In32((UINTPTR)XPAR_M_AXIL_CFG_BASEADDR + PL_ISP_ST_DEAD_CNT);
}

u32 PlIsp_ReadWrStatus(u32 *wr_frame, u32 *wr_page)
{
	u32 v = Xil_In32((UINTPTR)XPAR_M_AXIL_CFG_BASEADDR + PL_ISP_ST_CLAHE_PIX);
	if (wr_frame)
		*wr_frame = v & 0xFFFFU;
	if (wr_page)
		*wr_page = (v >> 31) & 1U;
	return v;
}

void PlIsp_DumpStatus(void)
{
	UINTPTR base = (UINTPTR)XPAR_M_AXIL_CFG_BASEADDR;
	u32 dead = Xil_In32(base + PL_ISP_ST_DEAD_CNT);
	u32 ethb = Xil_In32(base + PL_ISP_ST_ETH_BUF);
	u32 mbeat = Xil_In32(base + PL_ISP_ST_MIPI_BEAT);
	u32 mpix = Xil_In32(base + PL_ISP_ST_MIPI_PIX);
	u32 raw = Xil_In32(base + PL_ISP_ST_RAW_PIX);
	u32 wrst = Xil_In32(base + PL_ISP_ST_CLAHE_PIX);
	u32 sofdiag = Xil_In32(base + PL_ISP_ST_FIFO_OVF);
	u32 linepx = Xil_In32(base + PL_ISP_ST_LINE_PX);
	u32 geom = Xil_In32(base + PL_ISP_ST_SI_GEOM);
	u32 flags = Xil_In32(base + PL_ISP_ST_SI_FLAGS);
	u32 wrlines = Xil_In32(base + PL_ISP_ST_WR_LINES);
	u32 csi_ln = Xil_In32(base + PL_ISP_ST_CSI_LINE);
	u32 wr_drop = Xil_In32(base + PL_ISP_ST_WR_DROP);
	u32 cap = Xil_In32(base + PL_ISP_ETH_CAP_OFF);
	u32 dbg = Xil_In32(base + PL_ISP_DBG_OFF);
	xil_printf("[PL] st dead=0x%08X eth_frm=%u skid_ovf=%u mipi_beat=%u mipi_pix=%u "
		   "raw=%u wr_frm=%u wr_page=%u diag=0x%08X line_px=%u cap=0x%08X\r\n",
		   dead, ethb & 0xFFFFU, (ethb >> 16) & 0xFFFFU,
		   mbeat, mpix, raw,
		   wrst & 0xFFFFU, (wrst >> 31) & 1U,
		   sofdiag, linepx & 0xFFFFU, cap);
	xil_printf("[PL] n18 si_w=%u si_h=%u locked=%u bayer=%u pre_line=%u "
		   "wr_lines=%u csi_line=%u wr_drop=%u r_dbg=0x%X\r\n",
		   (unsigned)(geom & 0xFFFFU),
		   (unsigned)((geom >> 16) & 0xFFFFU),
		   (unsigned)((flags >> 31) & 1U),
		   (unsigned)((flags >> 24) & 3U),
		   (unsigned)(flags & 0xFFFFU),
		   (unsigned)(wrlines & 0xFFFFU),
		   (unsigned)(csi_ln & 0xFFFFU),
		   (unsigned)wr_drop,
		   (unsigned)dbg);
}
