// gesture_app.c : runs on the Zynq ARM core (Vitis, standalone, "Hello World" template).
// Also add ../nn/nn_ref.c, ../nn/nn_ref.h and ../nn/weights.h to the application's src folder.
//
//  Nucleo (MPU6050) --115200--> UART0 (EMIO, JE3/JE4) --> preprocess --> network on the FPGA --> PuTTY (UART1, micro-USB)
//  The same "S / 100 lines / E" text can also come from the PC (python/send_test.py) on UART1.
#include <string.h>
#include "xparameters.h"
#include "xuartps.h"
#include "xil_io.h"
#include "xil_printf.h"
#include "xtime_l.h"
#include "nn_ref.h"

// ---- accelerator address: from xparameters.h, or the default from the Address Editor ----
#if defined(XPAR_MLP_ACCEL_0_BASEADDR)
#define ACC XPAR_MLP_ACCEL_0_BASEADDR
#else
#define ACC 0x43C00000
#endif
#define R_CTRL   (ACC + 0x00)
#define R_STATUS (ACC + 0x04)
#define R_NBLK   (ACC + 0x08)
#define R_NOUT   (ACC + 0x0C)
#define R_WBASE  (ACC + 0x10)
#define R_CYCLES (ACC + 0x14)
#define R_LED    (ACC + 0x18)
#define R_ID     (ACC + 0x1C)
#define X_MEM    (ACC + 0x1000)
#define Y_MEM    (ACC + 0x2000)
#define W_MEM    (ACC + 0x4000)
#define FPGA_MHZ 100
#define TRACE_ECHO 1   // 1 = also send each MPU sample to the PC as "~ax,ay,az,gx,gy,gz" (pen trace in the dashboard)

static XUartPs uart_pc, uart_stm;
static u32 last_cycles;   // accelerator clock cycles of the last inference (all layers)

static int uart_init(XUartPs *u, UINTPTR base, u32 baud)
{
    XUartPs_Config *cfg = XUartPs_LookupConfig(base);
    if (!cfg || XUartPs_CfgInitialize(u, cfg, cfg->BaseAddress) != XST_SUCCESS) return -1;
    return XUartPs_SetBaudRate(u, baud);
}

// ---------------- FPGA inference ----------------
static void fpga_load_weights(void)
{
    for (int i = 0; i < NN_W_BYTES / 4; i++) {
        u32 w;
        memcpy(&w, &nn_w[4 * i], 4);            // 4 int8 per word, little endian
        Xil_Out32(W_MEM + 4 * i, w);
    }
}

static int fpga_infer(const int8_t xq[NN_IN_PAD], int32_t scores[NN_OUT])
{
    int8_t act[128] __attribute__((aligned(4)));
    int32_t dot[64];
    const int8_t *in = xq;
    last_cycles = 0;

    for (int l = 0; l < NN_LAYERS; l++) {
        int n_in = nn_n_in[l], n_out = nn_n_out[l];
        for (int i = 0; i < n_in / 4; i++) {    // send the input vector
            u32 w;
            memcpy(&w, &in[4 * i], 4);
            Xil_Out32(X_MEM + 4 * i, w);
        }
        Xil_Out32(R_NBLK, n_in / 16);
        Xil_Out32(R_NOUT, n_out);
        Xil_Out32(R_WBASE, nn_wbase[l]);
        Xil_Out32(R_CTRL, 1);                   // start
        while (Xil_In32(R_STATUS) & 1) {}        // wait while busy
        last_cycles += Xil_In32(R_CYCLES);
        for (int r = 0; r < n_out; r++) dot[r] = (int32_t)Xil_In32(Y_MEM + 4 * r);

        if (l == NN_LAYERS - 1) {
            for (int r = 0; r < n_out; r++) scores[r] = dot[r] + nn_b[nn_boff[l] + r];
        } else {
            nn_post_hidden(l, dot, act);        // bias + ReLU + shift on the ARM
            in = act;
        }
    }
    int best = 0;
    for (int r = 1; r < NN_OUT; r++) if (scores[r] > scores[best]) best = r;
    return best;
}

// ---------------- timing helpers ----------------
static u64 now(void) { XTime t; XTime_GetTime(&t); return t; }
static u32 to_ns(u64 ticks) { return (u32)(ticks * 1000000000ULL / COUNTS_PER_SECOND); }
static void print_us(const char *label, u32 ns) { xil_printf("%s %d.%03d us\r\n", label, ns / 1000, ns % 1000); }

// ---------------- 1. self test: CPU and FPGA must give exactly the Python scores ----------------
static void self_test(void)
{
    int fails = 0;
    for (int t = 0; t < NN_N_TEST; t++) {
        int32_t sc[NN_OUT], sf[NN_OUT];
        int pc = nn_infer_cpu(nn_test_x[t], sc);
        int pf = fpga_infer(nn_test_x[t], sf);
        int ok = 1;
        for (int k = 0; k < NN_OUT; k++)
            if (sc[k] != nn_test_scores[t][k] || sf[k] != nn_test_scores[t][k]) ok = 0;
        xil_printf("  test %d: label %s  cpu %s  fpga %s  %s\r\n", t, nn_names[nn_test_label[t]],
                   nn_names[pc], nn_names[pf], ok ? "OK" : "MISMATCH");
        fails += !ok;
    }
    xil_printf("Self test: %s\r\n", fails ? "FAILED" : "PASSED");
}

// ---------------- 2. speed comparison ----------------
static void benchmark(void)
{
    const int N = 1000;
    int32_t s[NN_OUT];
    volatile int sink = 0;
    u64 t0 = now();
    for (int i = 0; i < N; i++) sink += nn_infer_cpu(nn_test_x[i % NN_N_TEST], s);
    u64 t1 = now();
    for (int i = 0; i < N; i++) sink += fpga_infer(nn_test_x[i % NN_N_TEST], s);
    u64 t2 = now();
    (void)sink;
    xil_printf("\r\n=== Speed, one inference (average of %d) ===\r\n", N);
    print_us("ARM Cortex-A9 (C code)        :", to_ns(t1 - t0) / N);
    print_us("FPGA incl. AXI transfers      :", to_ns(t2 - t1) / N);
    print_us("FPGA compute only (100 MHz)   :", last_cycles * (1000 / FPGA_MHZ));
    xil_printf("FPGA cycles for all 3 layers  : %d\r\n\r\n", last_cycles);
}

// ---------------- 3. live gestures ----------------
typedef struct { char line[64]; int len; int n; int active; int16_t raw[NN_SAMPLES][NN_AXES]; } parser_t;
static parser_t from_stm, from_pc;

static int parse_ints(const char *s, int16_t *v)
{
    int n = 0;
    while (*s && n < NN_AXES) {
        int sign = 1, val = 0, digits = 0;
        if (*s == '-') { sign = -1; s++; }
        while (*s >= '0' && *s <= '9') { val = val * 10 + (*s - '0'); s++; digits++; }
        if (!digits) return 0;
        v[n++] = (int16_t)(sign * val);
        if (*s == ',') s++;
    }
    return n == NN_AXES;
}

static void classify(parser_t *p, const char *src)
{
    int8_t xq[NN_IN_PAD] __attribute__((aligned(4)));
    int32_t sf[NN_OUT], sc[NN_OUT];
    nn_preprocess(p->raw, xq);
    u64 t0 = now();
    int pf = fpga_infer(xq, sf);
    u64 t1 = now();
    int pc = nn_infer_cpu(xq, sc);
    u64 t2 = now();
    Xil_Out32(R_LED, 1u << pf);                 // LED0..3 = shape 0..3
    xil_printf("\r\n>>> %s   (from %s)\r\n", nn_names[pf], src);
    xil_printf("    scores:");
    for (int k = 0; k < NN_OUT; k++) xil_printf(" %s=%d", nn_names[k], sf[k]);
    u32 nf = to_ns(t1 - t0), na = to_ns(t2 - t1);
    xil_printf("\r\n    FPGA %d.%03d us (compute %d ns) | ARM %d.%03d us | ARM agrees: %s\r\n",
               nf / 1000, nf % 1000, last_cycles * (1000 / FPGA_MHZ), na / 1000, na % 1000,
               pc == pf ? "yes" : "NO");
}

static void feed(parser_t *p, u8 c, const char *src)
{
    if (c == '\r') return;
    if (c != '\n') { if (p->len < 63) p->line[p->len++] = c; return; }
    p->line[p->len] = 0;
    p->len = 0;
    int echo = TRACE_ECHO && p == &from_stm;
    if (strcmp(p->line, "S") == 0) { p->active = 1; p->n = 0; if (echo) xil_printf("~S\r\n"); }
    else if (strcmp(p->line, "E") == 0 && p->active) {
        p->active = 0;
        if (p->n == NN_SAMPLES) classify(p, src);
        else xil_printf("got %d samples, need %d\r\n", p->n, NN_SAMPLES);
    } else if (p->active && p->n < NN_SAMPLES) {
        if (parse_ints(p->line, p->raw[p->n])) {
            p->n++;
            if (echo) xil_printf("~%s\r\n", p->line);   // ~3 ms at 115200, the next sample comes 20 ms later
        }
    }
}

int main(void)
{
    // UART1 = micro-USB to PC (PuTTY), UART0 = EMIO pins JE3/JE4 to the Nucleo.
    // If these names don't exist, open xparameters.h and use the BASEADDR of ps7_uart_1 and ps7_uart_0.
    if (uart_init(&uart_pc, XPAR_XUARTPS_1_BASEADDR, 115200) ||
        uart_init(&uart_stm, XPAR_XUARTPS_0_BASEADDR, 115200)) {
        xil_printf("UART init failed\r\n");
        return -1;
    }
    xil_printf("\r\n=== Air-drawn shape recognizer ===\r\n");
    u32 id = Xil_In32(R_ID);
    xil_printf("Accelerator ID: %08x %s\r\n", id, id == 0x4D4C5031 ? "(OK)" : "(WRONG: check the address)");
    if (id != 0x4D4C5031) return -1;

    fpga_load_weights();
    xil_printf("Loaded %d weight bytes into the FPGA\r\n", NN_W_BYTES);
    self_test();
    benchmark();
    xil_printf("Ready: press the Nucleo button and draw a shape.\r\n");

    u8 c;
    while (1) {
        if (XUartPs_Recv(&uart_stm, &c, 1) == 1) feed(&from_stm, c, "Nucleo");
        if (XUartPs_Recv(&uart_pc, &c, 1) == 1)  feed(&from_pc, c, "PC");
    }
}
