#ifndef UART_CLI_H
#define UART_CLI_H

#define FW_VER "n30"

void UartCli_Init(void);
/* Non-blocking. Call from the HDMI service loop. */
void UartCli_Poll(void);
/* Reprint the prompt after an asynchronous log line. */
void UartCli_Redraw(void);

#endif
