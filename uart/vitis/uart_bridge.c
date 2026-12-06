// Project 4: runs on the Zynq ARM core.
// PC terminal <-> UART1 (micro-USB, 115200)  <==>  UART0 (EMIO, 9600) <-> your uart_echo in the FPGA.
#include "xparameters.h"
#include "xuartps.h"
#include "xil_printf.h"

static XUartPs pc, fpga;

static int init(XUartPs *u, UINTPTR base, u32 baud) {
    XUartPs_Config *cfg = XUartPs_LookupConfig(base);
    if (!cfg) return -1;
    if (XUartPs_CfgInitialize(u, cfg, cfg->BaseAddress) != XST_SUCCESS) return -1;
    return XUartPs_SetBaudRate(u, baud);
}

int main(void) {
    // UART1 = micro-USB to PC, UART0 = EMIO to your FPGA logic.
    // If these names don't exist, open xparameters.h and pick the two XPAR_..._BASEADDR for ps7_uart_0 and ps7_uart_1.
    if (init(&pc,   XPAR_XUARTPS_1_BASEADDR, 115200) || init(&fpga, XPAR_XUARTPS_0_BASEADDR, 9600)) {
        xil_printf("UART init failed\r\n");
        return -1;
    }
    xil_printf("\r\nBridge ready. Type: your FPGA UART echoes. SW0 up = case swap.\r\n");

    u8 c;
    while (1) {
        if (XUartPs_Recv(&pc, &c, 1) == 1)   XUartPs_Send(&fpga, &c, 1);  // PC   -> FPGA
        if (XUartPs_Recv(&fpga, &c, 1) == 1) XUartPs_Send(&pc, &c, 1);    // FPGA -> PC
    }
}
