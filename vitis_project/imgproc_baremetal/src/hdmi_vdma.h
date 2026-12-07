#ifndef HDMI_VDMA_H
#define HDMI_VDMA_H

#include "xstatus.h"
#include "xil_types.h"

/* Park color bars, then follow the DDR page ddr3_pixel_buf just finished. */
int HdmiVdma_Start(void);
void Hdmi_Service(void);
void Hdmi_SetBars(int on);
int Hdmi_GetBars(void);
void Hdmi_PrintStatus(void);
/* 0 = quiet (default). Otherwise print a status line every sec seconds. */
void Hdmi_SetStatPeriod(u32 sec);
u32 Hdmi_GetStatPeriod(void);

#endif
