#include "uart_cli.h"

#include "xil_printf.h"
#include "xil_io.h"
#include "xil_cache.h"
#include "xuartps_hw.h"
#include "xtime_l.h"
#include "sleep.h"

#include "pl_isp.h"
#include "pl_iic_ov5640.h"
#include "ov5640_sensor.h"
#include "hdmi_vdma.h"

#define CLI_LINE 80
#define CLI_IDLE_MS 8U
#define PL_CFG_BASE 0xA0000000U

static char s_line[CLI_LINE];
static int s_llen;
static char s_last[CLI_LINE];
static int s_have_last;
static char s_acc[CLI_LINE];
static int s_acc_n;
static XTime s_acc_t;
static int s_prompted;

static void prompt(void)
{
	xil_printf("\r\nimgproc> ");
	if (s_llen > 0)
		xil_printf("%s", s_line);
	s_prompted = 1;
}

void UartCli_Redraw(void)
{
	if (!s_prompted)
		return;
	prompt();
}

static int is_hot(char c)
{
	return (c >= '0' && c <= '3') || c == 'c';
}

static void hotkey(char c)
{
	if (c >= '0' && c <= '3') {
		if (Hdmi_GetBars())
			Hdmi_SetBars(0);
		PlIsp_SetDbgSrc((u32)(c - '0'));
	} else if (c == 'c') {
		Hdmi_SetBars(!Hdmi_GetBars());
	}
	prompt();
}

static int parse_u32(const char *s, u32 *out)
{
	u32 v = 0U;
	int hex = 0;
	int any = 0;

	if (!s || !s[0])
		return 0;
	if (s[0] == '0' && (s[1] == 'x' || s[1] == 'X')) {
		hex = 1;
		s += 2;
	}
	while (*s) {
		char c = *s++;
		u32 d;

		if (c >= '0' && c <= '9')
			d = (u32)(c - '0');
		else if (hex && c >= 'a' && c <= 'f')
			d = (u32)(c - 'a' + 10);
		else if (hex && c >= 'A' && c <= 'F')
			d = (u32)(c - 'A' + 10);
		else
			return 0;
		any = 1;
		if (hex)
			v = (v << 4) | d;
		else
			v = v * 10U + d;
	}
	if (!any)
		return 0;
	*out = v;
	return 1;
}

static int parse_s32(const char *s, int *out)
{
	int neg = 0;
	u32 v;

	if (!s || !s[0])
		return 0;
	if (*s == '-') {
		neg = 1;
		s++;
	} else if (*s == '+') {
		s++;
	}
	if (!parse_u32(s, &v) || v > 32767U)
		return 0;
	*out = neg ? -(int)v : (int)v;
	return 1;
}

static int next_tok(char **ps, char *out, int n)
{
	char *s = *ps;
	int i = 0;

	while (*s == ' ' || *s == '\t')
		s++;
	if (*s == '\0') {
		*ps = s;
		out[0] = '\0';
		return 0;
	}
	while (*s && *s != ' ' && *s != '\t' && i < n - 1)
		out[i++] = *s++;
	out[i] = '\0';
	*ps = s;
	return 1;
}

static int eq(const char *a, const char *b)
{
	while (*a && *b && *a == *b) {
		a++;
		b++;
	}
	return *a == '\0' && *b == '\0';
}

static void cmd_help(void)
{
	xil_printf("commands (empty line: 0-3 src, c bars):\r\n");
	xil_printf("  help  ver  status  stat on|off|<sec>\r\n");
	xil_printf("  bars [on|off]     PS color bars (alias cbar)\r\n");
	xil_printf("  spat on|off       OV5640 0x503D sensor bars\r\n");
	xil_printf("  src bilat|mipi|pat|pre|0-3\r\n");
	xil_printf("  phase [0-3]       Bayer phase (alias bayer)\r\n");
	xil_printf("  fmt rgb|nv12\r\n");
	xil_printf("  wb <r> <g> <b>    bl <v>    gamma srgb|22|off\r\n");
	xil_printf("  awb auto|off|lock|gray|ref   awbtarget <rg> <bg>\r\n");
	xil_printf("  ccm id|cal|<9 coeffs>   sat <q10>\r\n");
	xil_printf("  lsc on|off|<cx> <cy> <kr> <kg> <kb>\r\n");
	xil_printf("  byp [blc|dem|lsc|wb|ccm|lut|enh|bil|all|none] [on|off]\r\n");
	xil_printf("  enh off|on | enh para3 <v> | enh noise <s2> | enh gain <q10> | enh sy <i> <v>\r\n");
	xil_printf("  bilat off|on | bilat sigma <s> | bilat lut <i> <v>\r\n");
	xil_printf("  aewin <hi> <lo>   isp show | isp default\r\n");
	xil_printf("  tone fit|srgb     ae target <v>     stats\r\n");
	xil_printf("  exp auto | exp <lines> <gain>\r\n");
	xil_printf("  sreg <addr> [val] sensor I2C   preg <off> [val]  (no write 0x08)\r\n");
	xil_printf("  md <addr> [n]     mw <addr> <val>\r\n");
	xil_printf("  i2cscan  timing  reinit\r\n");
}

static int src_from(const char *s, u32 *src)
{
	if (eq(s, "bilat") || eq(s, "0")) {
		*src = 0U;
		return 1;
	}
	if (eq(s, "mipi") || eq(s, "1")) {
		*src = 1U;
		return 1;
	}
	if (eq(s, "pat") || eq(s, "2")) {
		*src = 2U;
		return 1;
	}
	if (eq(s, "pre") || eq(s, "3")) {
		*src = 3U;
		return 1;
	}
	return 0;
}

static void select_src(u32 src)
{
	if (Hdmi_GetBars())
		Hdmi_SetBars(0);
	PlIsp_SetDbgSrc(src);
}

static void cmd_reinit(void)
{
	int ok = 0;

	if (Ov5640_PowerOn() == XST_SUCCESS) {
		sleep(1);
		if (Ov5640_Probe() == XST_SUCCESS &&
		    Ov5640_SensorInit() == XST_SUCCESS) {
			(void)Ov5640_SetManualExposure(1770U, 280U);
			ok = 1;
		}
	}
	xil_printf("%s reinit\r\n", ok ? "OK" : "ERR");
}

static void execute(char *line)
{
	char cmd[24];
	char a[24], b[24], c[24];
	char *p = line;
	u32 v0, v1, v2;

	if (!next_tok(&p, cmd, (int)sizeof(cmd)))
		return;
	for (v0 = 0; cmd[v0]; v0++) {
		if (cmd[v0] >= 'A' && cmd[v0] <= 'Z')
			cmd[v0] = (char)(cmd[v0] - 'A' + 'a');
	}

	if (eq(cmd, "help") || eq(cmd, "?")) {
		cmd_help();
	} else if (eq(cmd, "ver")) {
		xil_printf("OK fw=%s built %s %s\r\n", FW_VER, __DATE__, __TIME__);
	} else if (eq(cmd, "status")) {
		Hdmi_PrintStatus();
	} else if (eq(cmd, "stat")) {
		if (!next_tok(&p, a, (int)sizeof(a))) {
			xil_printf("OK stat %u\r\n", (unsigned)Hdmi_GetStatPeriod());
		} else if (eq(a, "off") || eq(a, "0")) {
			Hdmi_SetStatPeriod(0);
			xil_printf("OK stat off\r\n");
		} else if (eq(a, "on")) {
			Hdmi_SetStatPeriod(2);
			xil_printf("OK stat 2\r\n");
		} else if (parse_u32(a, &v0) && v0 <= 60U) {
			Hdmi_SetStatPeriod(v0);
			xil_printf("OK stat %u\r\n", (unsigned)v0);
		} else {
			xil_printf("ERR stat on|off|<sec>\r\n");
		}
	} else if (eq(cmd, "bars") || eq(cmd, "cbar")) {
		if (!next_tok(&p, a, (int)sizeof(a)))
			Hdmi_SetBars(!Hdmi_GetBars());
		else if (eq(a, "on") || eq(a, "1"))
			Hdmi_SetBars(1);
		else if (eq(a, "off") || eq(a, "0"))
			Hdmi_SetBars(0);
		else
			xil_printf("ERR bars on|off\r\n");
	} else if (eq(cmd, "spat")) {
		if (!next_tok(&p, a, (int)sizeof(a))) {
			xil_printf("ERR spat on|off\r\n");
		} else if (Ov5640_SetTestPattern(eq(a, "on") || eq(a, "1")) != XST_SUCCESS) {
			xil_printf("ERR spat\r\n");
		} else {
			xil_printf("OK spat\r\n");
		}
	} else if (eq(cmd, "src")) {
		if (!next_tok(&p, a, (int)sizeof(a)) || !src_from(a, &v0))
			xil_printf("ERR src bilat|mipi|pat|pre\r\n");
		else {
			select_src(v0);
			xil_printf("OK src=%u\r\n", (unsigned)v0);
		}
	} else if (eq(cmd, "phase") || eq(cmd, "bayer")) {
		if (!next_tok(&p, a, (int)sizeof(a))) {
			xil_printf("OK phase=%u\r\n", (unsigned)PlIsp_GetBayerPhase());
		} else if (parse_u32(a, &v0) && v0 <= 3U) {
			PlIsp_SetBayerPhase(v0);
			xil_printf("OK phase=%u\r\n", (unsigned)PlIsp_GetBayerPhase());
		} else {
			xil_printf("ERR phase 0-3\r\n");
		}
	} else if (eq(cmd, "fmt")) {
		if (!next_tok(&p, a, (int)sizeof(a))) {
			xil_printf("OK fmt=%s\r\n", PlIsp_GetOutFmt() ? "nv12" : "rgb");
		} else if (eq(a, "rgb")) {
			PlIsp_SetOutFmt(0);
			xil_printf("OK fmt=rgb\r\n");
		} else if (eq(a, "nv12")) {
			PlIsp_SetOutFmt(1);
			xil_printf("OK fmt=nv12\r\n");
		} else {
			xil_printf("ERR fmt rgb|nv12\r\n");
		}
	} else if (eq(cmd, "wb")) {
		if (!next_tok(&p, a, (int)sizeof(a)) || !parse_u32(a, &v0) ||
		    !next_tok(&p, b, (int)sizeof(b)) || !parse_u32(b, &v1) ||
		    !next_tok(&p, c, (int)sizeof(c)) || !parse_u32(c, &v2) ||
		    v0 > 4095U || v1 > 4095U || v2 > 4095U) {
			xil_printf("ERR wb <r> <g> <b>  (Q10, 1024=1.0)\r\n");
		} else {
			PlIsp_AwbEnable(0);
			PlIsp_SetWbGains((u16)v0, (u16)v1, (u16)v2);
			xil_printf("OK wb\r\n");
		}
	} else if (eq(cmd, "bl")) {
		if (!next_tok(&p, a, (int)sizeof(a)) || !parse_u32(a, &v0) || v0 > 8191U)
			xil_printf("ERR bl <0-8191>\r\n");
		else {
			PlIsp_SetBlackLevel((u16)v0);
			xil_printf("OK bl\r\n");
		}
	} else if (eq(cmd, "gamma")) {
		if (!next_tok(&p, a, (int)sizeof(a))) {
			xil_printf("ERR gamma srgb|22|off\r\n");
		} else if (eq(a, "srgb") || eq(a, "on") || eq(a, "1")) {
			PlIsp_LoadGammaSrgb();
			xil_printf("OK gamma srgb\r\n");
		} else if (eq(a, "22")) {
			PlIsp_LoadGammaLut();
			xil_printf("OK gamma 2.2\r\n");
		} else if (eq(a, "off") || eq(a, "0")) {
			PlIsp_LoadGammaIdentity();
			xil_printf("OK gamma off\r\n");
		} else {
			xil_printf("ERR gamma srgb|22|off\r\n");
		}
	} else if (eq(cmd, "tone")) {
		if (!next_tok(&p, a, (int)sizeof(a))) {
			xil_printf("ERR tone fit|srgb\r\n");
		} else if (eq(a, "fit")) {
			PlIsp_LoadToneLut();
			xil_printf("OK tone fit\r\n");
		} else if (eq(a, "srgb")) {
			PlIsp_LoadGammaSrgb();
			xil_printf("OK tone srgb\r\n");
		} else {
			xil_printf("ERR tone fit|srgb\r\n");
		}
	} else if (eq(cmd, "awbtarget")) {
		if (!next_tok(&p, a, (int)sizeof(a)) || !parse_u32(a, &v0) ||
		    !next_tok(&p, b, (int)sizeof(b)) || !parse_u32(b, &v1) ||
		    v0 > 4095U || v1 > 4095U) {
			xil_printf("ERR awbtarget <rg> <bg>  (Q10)\r\n");
		} else {
			PlIsp_AwbSetTarget((u16)v0, (u16)v1);
			xil_printf("OK awbtarget\r\n");
		}
	} else if (eq(cmd, "lsc")) {
		if (!next_tok(&p, a, (int)sizeof(a))) {
			xil_printf("ERR lsc on|off|<cx> <cy> <kr> <kg> <kb>\r\n");
		} else if (eq(a, "on")) {
			PlIsp_LscEnable(1);
			xil_printf("OK lsc on\r\n");
		} else if (eq(a, "off")) {
			PlIsp_LscEnable(0);
			xil_printf("OK lsc off\r\n");
		} else {
			int sx, sy;
			if (!parse_s32(a, &sx) ||
			    !next_tok(&p, b, (int)sizeof(b)) || !parse_s32(b, &sy) ||
			    !next_tok(&p, c, (int)sizeof(c)) || !parse_u32(c, &v0) ||
			    !next_tok(&p, a, (int)sizeof(a)) || !parse_u32(a, &v1) ||
			    !next_tok(&p, b, (int)sizeof(b)) || !parse_u32(b, &v2) ||
			    v0 > 65535U || v1 > 65535U || v2 > 65535U) {
				xil_printf("ERR lsc on|off|<cx> <cy> <kr> <kg> <kb>\r\n");
			} else {
				PlIsp_SetLsc(1, (s16)sx, (s16)sy,
					     (u16)v0, (u16)v1, (u16)v2, 12U);
				xil_printf("OK lsc\r\n");
			}
		}
	} else if (eq(cmd, "awb")) {
		if (!next_tok(&p, a, (int)sizeof(a))) {
			xil_printf("OK awb %s\r\n", PlIsp_AwbEnabled() ? "auto" : "off");
		} else if (eq(a, "auto") || eq(a, "on")) {
			PlIsp_AwbEnable(1);
			xil_printf("OK awb auto\r\n");
		} else if (eq(a, "off") || eq(a, "lock")) {
			PlIsp_AwbMode(0);
			xil_printf("OK awb lock\r\n");
		} else if (eq(a, "gray")) {
			PlIsp_AwbMode(1);
			xil_printf("OK awb gray\r\n");
		} else if (eq(a, "ref")) {
			PlIsp_AwbMode(2);
			xil_printf("OK awb ref\r\n");
		} else {
			xil_printf("ERR awb auto|off|lock|gray|ref\r\n");
		}
	} else if (eq(cmd, "byp")) {
		int bit = -1;
		u8 mask = PlIsp_GetBypass();

		if (!next_tok(&p, a, (int)sizeof(a))) {
			xil_printf("OK byp 0x%02X\r\n", (unsigned)mask);
		} else if (eq(a, "none")) {
			PlIsp_SetBypass(0U);
			xil_printf("OK byp none\r\n");
		} else if (eq(a, "all")) {
			if (next_tok(&p, b, (int)sizeof(b)) && eq(b, "off"))
				PlIsp_SetBypass(0U);
			else
				PlIsp_SetBypass(0xFFU);
			xil_printf("OK byp\r\n");
		} else if (eq(a, "blc")) {
			bit = 0;
		} else if (eq(a, "dem")) {
			bit = 1;
		} else if (eq(a, "lsc")) {
			bit = 2;
		} else if (eq(a, "wb")) {
			bit = 3;
		} else if (eq(a, "ccm")) {
			bit = 4;
		} else if (eq(a, "lut")) {
			bit = 5;
		} else if (eq(a, "enh")) {
			bit = 6;
		} else if (eq(a, "bil")) {
			bit = 7;
		} else {
			xil_printf("ERR byp blc|dem|lsc|wb|ccm|lut|enh|bil|all|none\r\n");
		}
		if (bit >= 0) {
			if (!next_tok(&p, b, (int)sizeof(b)))
				xil_printf("ERR byp <stage> on|off\r\n");
			else if (eq(b, "on")) {
				PlIsp_SetBypass((u8)(mask | (u8)(1U << bit)));
				xil_printf("OK byp\r\n");
			} else if (eq(b, "off")) {
				PlIsp_SetBypass((u8)(mask & (u8)~(1U << bit)));
				xil_printf("OK byp\r\n");
			} else {
				xil_printf("ERR byp <stage> on|off\r\n");
			}
		}
	} else if (eq(cmd, "enh")) {
		if (!next_tok(&p, a, (int)sizeof(a))) {
			xil_printf("ERR enh off|on|para3|noise|gain|sy\r\n");
		} else if (eq(a, "off")) {
			PlIsp_SetBypass((u8)(PlIsp_GetBypass() | 0x40U));
			xil_printf("OK enh off\r\n");
		} else if (eq(a, "on")) {
			PlIsp_SetBypass((u8)(PlIsp_GetBypass() & (u8)~0x40U));
			xil_printf("OK enh on\r\n");
		} else if (eq(a, "para3")) {
			int sv;
			if (!next_tok(&p, b, (int)sizeof(b)) || !parse_s32(b, &sv) ||
			    sv < -8192 || sv > 8191)
				xil_printf("ERR enh para3 <v>\r\n");
			else {
				PlIsp_SetEnhPara3((s16)sv);
				xil_printf("OK enh para3\r\n");
			}
		} else if (eq(a, "noise")) {
			if (!next_tok(&p, b, (int)sizeof(b)) || !parse_u32(b, &v0) || v0 == 0U)
				xil_printf("ERR enh noise <sigma2>\r\n");
			else {
				PlIsp_LoadEnhNoise(v0);
				xil_printf("OK enh noise\r\n");
			}
		} else if (eq(a, "gain")) {
			if (!next_tok(&p, b, (int)sizeof(b)) || !parse_u32(b, &v0) || v0 > 4095U)
				xil_printf("ERR enh gain <q10>\r\n");
			else {
				PlIsp_SetEnhGain((u16)v0);
				xil_printf("OK enh gain\r\n");
			}
		} else if (eq(a, "sy")) {
			if (!next_tok(&p, b, (int)sizeof(b)) || !parse_u32(b, &v0) || v0 > 1023U ||
			    !next_tok(&p, c, (int)sizeof(c)) || !parse_u32(c, &v1) || v1 > 8191U)
				xil_printf("ERR enh sy <i> <v>\r\n");
			else {
				PlIsp_SetEnhSy((u16)v0, (u16)v1);
				xil_printf("OK enh sy\r\n");
			}
		} else {
			xil_printf("ERR enh off|on|para3|noise|gain|sy\r\n");
		}
	} else if (eq(cmd, "bilat")) {
		if (!next_tok(&p, a, (int)sizeof(a))) {
			xil_printf("ERR bilat off|on|sigma|lut\r\n");
		} else if (eq(a, "off")) {
			PlIsp_SetBypass((u8)(PlIsp_GetBypass() | 0x80U));
			xil_printf("OK bilat off\r\n");
		} else if (eq(a, "on")) {
			PlIsp_SetBypass((u8)(PlIsp_GetBypass() & (u8)~0x80U));
			xil_printf("OK bilat on\r\n");
		} else if (eq(a, "sigma")) {
			if (!next_tok(&p, b, (int)sizeof(b)) || !parse_u32(b, &v0) || v0 == 0U || v0 > 255U)
				xil_printf("ERR bilat sigma <s>\r\n");
			else {
				PlIsp_LoadBilatSigma((u16)v0);
				xil_printf("OK bilat sigma\r\n");
			}
		} else if (eq(a, "lut")) {
			if (!next_tok(&p, b, (int)sizeof(b)) || !parse_u32(b, &v0) || v0 > 255U ||
			    !next_tok(&p, c, (int)sizeof(c)) || !parse_u32(c, &v1) || v1 > 255U)
				xil_printf("ERR bilat lut <i> <v>\r\n");
			else {
				PlIsp_SetBilatLut((u8)v0, (u8)v1);
				xil_printf("OK bilat lut\r\n");
			}
		} else {
			xil_printf("ERR bilat off|on|sigma|lut\r\n");
		}
	} else if (eq(cmd, "aewin")) {
		if (!next_tok(&p, a, (int)sizeof(a)) || !parse_u32(a, &v0) || v0 > 255U ||
		    !next_tok(&p, b, (int)sizeof(b)) || !parse_u32(b, &v1) || v1 > 255U) {
			xil_printf("ERR aewin <hi> <lo>\r\n");
		} else {
			PlIsp_AeSetTarget((u8)v0, (u8)v1);
			xil_printf("%s aewin\r\n",
				   Ov5640_SetAecTarget((u8)v0, (u8)v1) == XST_SUCCESS ? "OK" : "ERR");
		}
	} else if (eq(cmd, "isp")) {
		if (!next_tok(&p, a, (int)sizeof(a))) {
			xil_printf("ERR isp show|default\r\n");
		} else if (eq(a, "show")) {
			PlIsp_Show();
			xil_printf("OK isp show\r\n");
		} else if (eq(a, "default")) {
			PlIsp_ApplyKnobDefaults();
			xil_printf("OK isp default\r\n");
		} else {
			xil_printf("ERR isp show|default\r\n");
		}
	} else if (eq(cmd, "ccm")) {
		if (!next_tok(&p, a, (int)sizeof(a))) {
			xil_printf("ERR ccm id|cal|<9 coeffs>\r\n");
		} else if (eq(a, "id")) {
			PlIsp_SetCcmIdentity();
			xil_printf("OK ccm id\r\n");
		} else if (eq(a, "cal")) {
			PlIsp_LoadCcmCal();
			xil_printf("OK ccm cal\r\n");
		} else {
			s16 c9[9];
			int k, ok = 1;
			int sv;

			if (!parse_s32(a, &sv))
				ok = 0;
			else
				c9[0] = (s16)sv;
			for (k = 1; ok && k < 9; k++) {
				if (!next_tok(&p, a, (int)sizeof(a)) || !parse_s32(a, &sv))
					ok = 0;
				else
					c9[k] = (s16)sv;
			}
			if (!ok) {
				xil_printf("ERR ccm id|cal|<9 coeffs>\r\n");
			} else {
				PlIsp_SetCcm(c9);
				xil_printf("OK ccm\r\n");
			}
		}
	} else if (eq(cmd, "sat")) {
		if (!next_tok(&p, a, (int)sizeof(a)) || !parse_u32(a, &v0) || v0 > 4095U)
			xil_printf("ERR sat <q10>\r\n");
		else {
			PlIsp_SetSat((u16)v0);
			xil_printf("OK sat\r\n");
		}
	} else if (eq(cmd, "ae")) {
		if (!next_tok(&p, a, (int)sizeof(a)) || !eq(a, "target") ||
		    !next_tok(&p, b, (int)sizeof(b)) || !parse_u32(b, &v0) || v0 > 255U) {
			xil_printf("ERR ae target <v>\r\n");
		} else {
			u8 lo = (v0 > 8U) ? (u8)(v0 - 8U) : 0U;
			PlIsp_AeSetTarget((u8)v0, lo);
			xil_printf("%s ae\r\n",
				   Ov5640_SetAecTarget((u8)v0, lo) == XST_SUCCESS ? "OK" : "ERR");
		}
	} else if (eq(cmd, "stats")) {
		u32 sr, sg, sb, n, h;
		PlIsp_ReadStats(&sr, &sg, &sb, &n, &h);
		xil_printf("OK stats R=%u G=%u B=%u n=%u hist=%08X\r\n",
			   (unsigned)sr, (unsigned)sg, (unsigned)sb,
			   (unsigned)n, (unsigned)h);
	} else if (eq(cmd, "exp")) {
		if (!next_tok(&p, a, (int)sizeof(a))) {
			xil_printf("ERR exp auto|<lines> <gain>\r\n");
		} else if (eq(a, "auto")) {
			xil_printf("%s exp auto\r\n",
				   Ov5640_SetAutoExposure(1) == XST_SUCCESS ? "OK" : "ERR");
		} else if (parse_u32(a, &v0) && next_tok(&p, b, (int)sizeof(b)) &&
			   parse_u32(b, &v1)) {
			xil_printf("%s exp\r\n",
				   Ov5640_SetManualExposure(v0, (u16)v1) == XST_SUCCESS ?
				   "OK" : "ERR");
		} else {
			xil_printf("ERR exp auto|<lines> <gain>\r\n");
		}
	} else if (eq(cmd, "sreg")) {
		u8 rd = 0U;

		if (!next_tok(&p, a, (int)sizeof(a)) || !parse_u32(a, &v0) || v0 > 0xFFFFU) {
			xil_printf("ERR sreg <addr> [val]\r\n");
		} else if (!next_tok(&p, b, (int)sizeof(b))) {
			if (Ov5640_ReadReg((u16)v0, &rd) == XST_SUCCESS)
				xil_printf("OK sreg 0x%04X = 0x%02X\r\n",
					   (unsigned)v0, (unsigned)rd);
			else
				xil_printf("ERR sreg read\r\n");
		} else if (parse_u32(b, &v1) && v1 <= 0xFFU &&
			   Ov5640_WriteReg((u16)v0, (u8)v1) == XST_SUCCESS) {
			xil_printf("OK sreg 0x%04X <- 0x%02X\r\n",
				   (unsigned)v0, (unsigned)v1);
		} else {
			xil_printf("ERR sreg write\r\n");
		}
	} else if (eq(cmd, "preg")) {
		if (!next_tok(&p, a, (int)sizeof(a)) || !parse_u32(a, &v0) ||
		    (v0 & 3U) || v0 > 0x400U) {
			xil_printf("ERR preg <off> [val]\r\n");
		} else if (!next_tok(&p, b, (int)sizeof(b))) {
			xil_printf("OK preg 0x%03X = 0x%08X\r\n",
				   (unsigned)v0,
				   (unsigned)Xil_In32(PL_CFG_BASE + v0));
		} else if (v0 == 0x08U) {
			xil_printf("ERR preg write 0x08 hangs AXI\r\n");
		} else if (parse_u32(b, &v1)) {
			Xil_Out32(PL_CFG_BASE + v0, v1);
			xil_printf("OK preg 0x%03X <- 0x%08X\r\n",
				   (unsigned)v0, (unsigned)v1);
		} else {
			xil_printf("ERR preg\r\n");
		}
	} else if (eq(cmd, "md")) {
		u32 n = 1U;
		u32 i;

		if (!next_tok(&p, a, (int)sizeof(a)) || !parse_u32(a, &v0) || (v0 & 3U)) {
			xil_printf("ERR md <addr> [n]\r\n");
		} else {
			if (next_tok(&p, b, (int)sizeof(b))) {
				if (!parse_u32(b, &n) || n == 0U || n > 64U) {
					xil_printf("ERR md n=1..64\r\n");
					n = 0U;
				}
			}
			if (n) {
				if (v0 < 0x80000000U)
					Xil_DCacheInvalidateRange((INTPTR)v0, n * 4U);
				for (i = 0; i < n; i++)
					xil_printf("OK %08X: %08X\r\n",
						   (unsigned)(v0 + i * 4U),
						   (unsigned)Xil_In32(v0 + i * 4U));
			}
		}
	} else if (eq(cmd, "mw")) {
		if (!next_tok(&p, a, (int)sizeof(a)) || !parse_u32(a, &v0) ||
		    (v0 & 3U) || !next_tok(&p, b, (int)sizeof(b)) || !parse_u32(b, &v1)) {
			xil_printf("ERR mw <addr> <val>\r\n");
		} else if (v0 == PL_CFG_BASE + 0x08U) {
			xil_printf("ERR mw 0xA0000008 hangs AXI\r\n");
		} else {
			Xil_Out32(v0, v1);
			if (v0 < 0x80000000U)
				Xil_DCacheFlushRange((INTPTR)v0, 4);
			xil_printf("OK mw %08X <- %08X\r\n",
				   (unsigned)v0, (unsigned)v1);
		}
	} else if (eq(cmd, "i2cscan")) {
		Ov5640_I2cBusScan();
		xil_printf("OK i2cscan\r\n");
	} else if (eq(cmd, "timing")) {
		xil_printf("%s timing\r\n",
			   Ov5640_DumpTiming() == XST_SUCCESS ? "OK" : "ERR");
	} else if (eq(cmd, "reinit")) {
		cmd_reinit();
	} else {
		xil_printf("ERR unknown '%s' (help)\r\n", cmd);
	}
}

static void take_line(void)
{
	s_line[s_llen] = '\0';
	if (s_llen > 0) {
		int i;

		for (i = 0; i <= s_llen; i++)
			s_last[i] = s_line[i];
		s_have_last = 1;
		execute(s_line);
	}
	s_llen = 0;
	s_line[0] = '\0';
	prompt();
}

static void recall(void)
{
	int i;

	if (!s_have_last)
		return;
	while (s_llen > 0) {
		xil_printf("\b \b");
		s_llen--;
	}
	for (i = 0; s_last[i] && s_llen < CLI_LINE - 1; i++) {
		s_line[s_llen++] = s_last[i];
		xil_printf("%c", s_last[i]);
	}
	s_line[s_llen] = '\0';
}

static void feed_byte(char c)
{
	if (c == '\n')
		return;
	if (c == '\r') {
		xil_printf("\r\n");
		take_line();
		return;
	}
	if (c == 0x03) {
		s_llen = 0;
		s_line[0] = '\0';
		xil_printf("^C");
		prompt();
		return;
	}
	if (c == 0x08 || c == 0x7F) {
		if (s_llen > 0) {
			s_llen--;
			s_line[s_llen] = '\0';
			xil_printf("\b \b");
		}
		return;
	}
	if (c == 0x1B) {
		/* Lone ESC is ignored; a burst ESC [ A is handled in feed(). */
		return;
	}
	if (c < 0x20 || c > 0x7E)
		return;
	if (s_llen < CLI_LINE - 1) {
		s_line[s_llen++] = c;
		s_line[s_llen] = '\0';
		xil_printf("%c", c);
	}
}

static void feed(const char *buf, int n)
{
	int i;

	if (s_llen == 0 && n == 1 && is_hot(buf[0])) {
		hotkey(buf[0]);
		return;
	}
	if (n == 3 && buf[0] == 0x1B && buf[1] == '[' && buf[2] == 'A') {
		recall();
		return;
	}
	for (i = 0; i < n; i++)
		feed_byte(buf[i]);
}

void UartCli_Init(void)
{
	s_llen = 0;
	s_acc_n = 0;
	s_have_last = 0;
	s_prompted = 0;
	xil_printf("Type 'help'. Hotkeys on an empty line: 0-3 src, c bars.\r\n");
	prompt();
}

void UartCli_Poll(void)
{
	XTime now;

#ifdef STDIN_BASEADDRESS
	while (XUartPs_IsReceiveData(STDIN_BASEADDRESS) && s_acc_n < CLI_LINE - 1) {
		s_acc[s_acc_n++] = (char)XUartPs_RecvByte(STDIN_BASEADDRESS);
		XTime_GetTime(&s_acc_t);
	}
	if (s_acc_n == 0)
		return;
	XTime_GetTime(&now);
	if ((now - s_acc_t) >= (COUNTS_PER_SECOND / 1000U) * CLI_IDLE_MS) {
		int n = s_acc_n;

		s_acc_n = 0;
		feed(s_acc, n);
	}
#else
	(void)now;
#endif
}
