/*
 * Malek, last step: time the same int8 network on the STM32 (180 MHz Cortex-M4) for the speed comparison.
 * 1. Copy nn/nn_ref.c to Core/Src, nn/nn_ref.h and nn/weights.h to Core/Inc.
 * 2. Project > Properties > C/C++ Build > Settings > MCU GCC Compiler > Optimization: -O2 (same as the Zynq, fair test).
 * 3. Paste the blocks below. The result prints on PuTTY at start-up.
 */

/* ===== Between  USER CODE BEGIN Includes  and  USER CODE END Includes  (add) ===== */
#include "nn_ref.h"

/* ===== Between  USER CODE BEGIN 0  and  USER CODE END 0  (add, after pc_print) ===== */
static void stm32_benchmark(void)
{
  char msg[96];
  int32_t s[NN_OUT];
  int ok = 0;
  for (int t = 0; t < NN_N_TEST; t++) {                 // same answers as Python?
    nn_infer_cpu(nn_test_x[t], s);
    int same = 1;
    for (int k = 0; k < NN_OUT; k++) if (s[k] != nn_test_scores[t][k]) same = 0;
    ok += same;
  }
  CoreDebug->DEMCR |= CoreDebug_DEMCR_TRCENA_Msk;      // enable the cycle counter
  DWT->CYCCNT = 0;
  DWT->CTRL |= DWT_CTRL_CYCCNTENA_Msk;
  const int N = 100;
  volatile int sink = 0;
  uint32_t c0 = DWT->CYCCNT;
  for (int i = 0; i < N; i++) sink += nn_infer_cpu(nn_test_x[i % NN_N_TEST], s);
  uint32_t cyc = (DWT->CYCCNT - c0) / N;
  uint32_t ns = (uint32_t)((uint64_t)cyc * 1000000000ULL / SystemCoreClock);
  snprintf(msg, sizeof(msg), "STM32 self test %d/%d OK. One inference: %lu cycles = %lu.%03lu us @ %lu MHz\r\n",
           ok, NN_N_TEST, cyc, ns / 1000, ns % 1000, SystemCoreClock / 1000000);
  pc_print(msg);
}

/* ===== Between  USER CODE BEGIN 2  and  USER CODE END 2  (add at the end) ===== */
  stm32_benchmark();
