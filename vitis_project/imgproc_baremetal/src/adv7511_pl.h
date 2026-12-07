#ifndef ADV7511_PL_H
#define ADV7511_PL_H

#include "xstatus.h"

/* axi_iic_1 @ 0xA0060000. Register table from ALINX 24_an5641 adv7511.c. */
int Adv7511_Init(void);
int Adv7511_Hpd(void);

#endif
