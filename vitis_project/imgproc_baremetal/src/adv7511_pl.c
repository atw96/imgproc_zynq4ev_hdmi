#include "adv7511_pl.h"

#include "xil_printf.h"
#include "sleep.h"
#include "xiic_l.h"

#ifndef XPAR_AXI_IIC_1_BASEADDR
#define XPAR_AXI_IIC_1_BASEADDR 0xA0060000U
#endif

#define ADV_IIC_BASE ((UINTPTR)XPAR_AXI_IIC_1_BASEADDR)
#define ADV7511_ADDR 0x39U

/* Copied from doc/course_s2/24_an5641_mipi_hdmi adv7511.c (0x72>>1 = 0x39). */
static const u8 adv7511_init_data[][2] = {
	{0x41, 0x00},
	{0x98, 0x03},
	{0x9a, 0xe0},
	{0x9c, 0x30},
	{0x9d, 0x61},
	{0xa2, 0xa4},
	{0xa3, 0xa4},
	{0xe0, 0xd0},
	{0xf9, 0x00},
	{0x55, 0x12},
	{0x15, 0x00},
	{0x16, 0x00},
	{0xd0, 0x3c},
	{0xaf, 0x04},
	{0x4c, 0x04},
	{0x40, 0x00},
	{0xd6, 0xC0},
	{0xff, 0xff}
};

static int adv_iic_reset(void)
{
	XIic_WriteReg(ADV_IIC_BASE, XIIC_RESETR_OFFSET, XIIC_RESET_MASK);
	usleep(1000);
	XIic_IntrGlobalDisable(ADV_IIC_BASE);
	XIic_ClearIisr(ADV_IIC_BASE,
		       XIIC_INTR_TX_ERROR_MASK | XIIC_INTR_RX_FULL_MASK |
			       XIIC_INTR_TX_EMPTY_MASK | XIIC_INTR_BNB_MASK |
			       XIIC_INTR_ARB_LOST_MASK);
	return XIic_WaitBusFree(ADV_IIC_BASE);
}

static int adv_write(u8 reg, u8 val)
{
	u8 buf[2];
	unsigned n;
	buf[0] = reg;
	buf[1] = val;
	n = XIic_Send(ADV_IIC_BASE, ADV7511_ADDR, buf, 2U, XIIC_STOP);
	return (n == 2U) ? XST_SUCCESS : XST_FAILURE;
}

static int adv_read(u8 reg, u8 *val)
{
	unsigned n;
	n = XIic_Send(ADV_IIC_BASE, ADV7511_ADDR, &reg, 1U, XIIC_REPEATED_START);
	if (n != 1U)
		return XST_FAILURE;
	n = XIic_Recv(ADV_IIC_BASE, ADV7511_ADDR, val, 1U, XIIC_STOP);
	return (n == 1U) ? XST_SUCCESS : XST_FAILURE;
}

int Adv7511_Init(void)
{
	unsigned i;
	int st;
	u8 hpd = 0;

	st = adv_iic_reset();
	if (st != XST_SUCCESS)
		xil_printf("[HDMI] ADV7511 I2C bus not free after reset\r\n");

	for (i = 0;; i++) {
		if (adv7511_init_data[i][0] == 0xff &&
		    adv7511_init_data[i][1] == 0xff)
			break;
		st = adv_write(adv7511_init_data[i][0], adv7511_init_data[i][1]);
		if (st != XST_SUCCESS) {
			xil_printf("[HDMI] ADV7511 write 0x%02X failed\r\n",
				   adv7511_init_data[i][0]);
			return XST_FAILURE;
		}
	}
	if (adv_read(0x42, &hpd) == XST_SUCCESS)
		xil_printf("[HDMI] ADV7511 HPD=%u (reg42=0x%02X)\r\n",
			   (hpd & 0x40U) ? 1U : 0U, hpd);
	else
		xil_printf("[HDMI] ADV7511 HPD read failed\r\n");
	return XST_SUCCESS;
}

int Adv7511_Hpd(void)
{
	u8 hpd = 0;
	if (adv_read(0x42, &hpd) != XST_SUCCESS)
		return 0;
	return (hpd & 0x40U) ? 1 : 0;
}
