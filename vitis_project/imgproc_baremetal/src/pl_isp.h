#ifndef PL_ISP_H
#define PL_ISP_H

#include "xstatus.h"
#include "xil_types.h"

/* N18 r_dbg[1:0] DDR write source */
#define PL_DBG_SRC_BILAT   0U
#define PL_DBG_SRC_MIPI    1U
#define PL_DBG_SRC_PAT     2U
#define PL_DBG_SRC_PREPROC 3U

int PlIsp_Init(void);
int PlIsp_EnableTestPattern(int enable);
int PlIsp_UseMipiSource(int enable_mipi);
void PlIsp_DumpStatus(void);
u32 PlIsp_ReadDeadPixelCnt(void);
void PlIsp_EthCapture(int enable);
u32 PlIsp_ReadSkidOvf(void);
/* N12: WB / black / wr_page helpers after axil fix */
void PlIsp_SetWbGains(u16 gain_r, u16 gain_g, u16 gain_b);
void PlIsp_SetBlackLevel(u16 black);
/* N24: load gamma 2.2 LUT via CFG 0x1C (r_gamma_wr) — bit has no INIT_FILE */
void PlIsp_LoadGammaLut(void);
void PlIsp_LoadGammaSrgb(void);
void PlIsp_LoadToneLut(void);
void PlIsp_LoadGammaIdentity(void);
void PlIsp_SetCcm(const s16 c[9]);
void PlIsp_LoadCcmCal(void);
/* cx/cy are signed pixels. en=0 forces gain 1024. sh is the r^2 shift. */
void PlIsp_SetLsc(int en, s16 cx, s16 cy, u16 kr, u16 kg, u16 kb, u8 sh);
void PlIsp_LscEnable(int en);
void PlIsp_SetCcmIdentity(void);
void PlIsp_SetSat(u16 q10);
void PlIsp_AwbEnable(int enable);
int PlIsp_AwbEnabled(void);
/* Q10 ratios. 1024 means R=G and B=G. */
void PlIsp_AwbSetTarget(u16 rg, u16 bg);
/* One non-blocking step. Call once per new frame. */
void PlIsp_AwbStep(void);
/* Returns 1 when the sensor AEC window should be rewritten. */
int PlIsp_AePoll(u8 *hi, u8 *lo);
void PlIsp_AeSetTarget(u8 hi, u8 lo);
void PlIsp_ReadStats(u32 *sum_r, u32 *sum_g, u32 *sum_b, u32 *count, u32 *hist);
void PlIsp_GetWbGains(u16 *gain_r, u16 *gain_g, u16 *gain_b);
u16 PlIsp_GetBlackLevel(void);
u32 PlIsp_ReadWrStatus(u32 *wr_frame, u32 *wr_page);
/* N18: runtime DDR debug source @ CFG 0x28; N25: [4:3]=Bayer phase */
void PlIsp_SetDbgSrc(u32 src);
u32 PlIsp_GetDbgSrc(void);
void PlIsp_SetBayerPhase(u32 ph);
/* N26: r_dbg[5]=1 writes NV12 pages, 0 keeps RGBX */
void PlIsp_SetOutFmt(u32 nv12);
u32 PlIsp_GetOutFmt(void);
u32 PlIsp_GetBayerPhase(void);
/* n30: 0x2C idx 23..27. mask bit: 0 blc 1 dem 2 lsc 3 wb 4 ccm 5 lut 6 enh 7 bil */
void PlIsp_SetBypass(u8 mask);
u8 PlIsp_GetBypass(void);
void PlIsp_SetEnhPara3(s16 v);
void PlIsp_LoadEnhNoise(u32 sigma2);
void PlIsp_SetEnhGain(u16 q10);
void PlIsp_SetEnhSy(u16 idx, u16 val);
void PlIsp_LoadBilatSigma(u16 sigma);
void PlIsp_SetBilatLut(u8 idx, u8 val);
/* mode: 0 lock (hold gains), 1 gray world 1024/1024, 2 stored ref ratios */
void PlIsp_AwbMode(u8 mode);
void PlIsp_ApplyKnobDefaults(void);
void PlIsp_Show(void);
u32 PlIsp_ReadFrameGeom(u16 *width, u16 *height, u32 *locked);
u32 PlIsp_ReadWrLines(void);

#endif /* PL_ISP_H */
