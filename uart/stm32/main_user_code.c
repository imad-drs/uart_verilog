/*
 * Malek's STM32 code for the Nucleo-F446RE (STM32CubeIDE, HAL).
 * Paste each block into main.c between the matching USER CODE comments.
 * Do NOT paste outside the USER CODE comments: CubeIDE deletes that code when it regenerates.
 *
 * USART2 = PC (ST-LINK virtual COM port, 115200)   -- already set up by the board defaults
 * USART1 = Zybo FPGA (9600 8N1): PA9 = D8 = TX,  PA10 = D2 = RX
 */

/* ===== 1. Between  USER CODE BEGIN Includes  and  USER CODE END Includes ===== */
#include <string.h>
#include <stdio.h>

/* ===== 2. Between  USER CODE BEGIN 0  and  USER CODE END 0 ===== */
// Print text to the PC (PuTTY).
static void pc_print(const char *s)
{
  HAL_UART_Transmit(&huart2, (uint8_t *)s, strlen(s), 100);
}

// 1 if a byte is waiting in this UART (also clears an overrun error).
static int byte_ready(UART_HandleTypeDef *h)
{
  return __HAL_UART_GET_FLAG(h, UART_FLAG_RXNE) || __HAL_UART_GET_FLAG(h, UART_FLAG_ORE);
}

static uint8_t byte_read(UART_HandleTypeDef *h)
{
  return (uint8_t)(h->Instance->DR & 0xFF);
}

// Blue button: send "hello fpga" one byte at a time to USART1 and print what comes back.
// Works with a jumper D8-D2 (loopback) or with the Zybo connected.
static void self_test(void)
{
  const char *msg = "hello fpga";
  int len = strlen(msg), ok = 0;
  char line[64];

  pc_print("\r\n[TEST] sent:     hello fpga\r\n[TEST] received: ");
  for (int i = 0; i < len; i++) {
    uint8_t tx = (uint8_t)msg[i], rx = 0;
    while (byte_ready(&huart1)) byte_read(&huart1);          // empty old bytes
    HAL_UART_Transmit(&huart1, &tx, 1, 10);                   // send 1 byte to the FPGA
    if (HAL_UART_Receive(&huart1, &rx, 1, 50) == HAL_OK) {    // wait up to 50 ms for the answer
      HAL_UART_Transmit(&huart2, &rx, 1, 10);                 // show it on the PC
      if (rx == tx || rx == (tx ^ 0x20)) ok++;                // same letter, any case
    } else {
      pc_print("?");                                          // nothing came back
    }
  }
  snprintf(line, sizeof(line), "\r\n[TEST] %d/%d bytes came back\r\n", ok, len);
  pc_print(line);
}

/* ===== 3. Between  USER CODE BEGIN 2  and  USER CODE END 2  (runs once) ===== */
  pc_print("\r\n=== Nucleo UART bridge ready ===\r\n");
  pc_print("Type to talk to the FPGA. Blue button = self-test.\r\n");

/* ===== 4. Between  USER CODE BEGIN 3  and  USER CODE END 3  (inside while(1)) ===== */
    // PC -> FPGA
    if (byte_ready(&huart2)) {
      uint8_t c = byte_read(&huart2);
      HAL_UART_Transmit(&huart1, &c, 1, 10);
    }
    // FPGA -> PC
    if (byte_ready(&huart1)) {
      uint8_t c = byte_read(&huart1);
      HAL_UART_Transmit(&huart2, &c, 1, 10);
      HAL_GPIO_TogglePin(LD2_GPIO_Port, LD2_Pin);   // green LED blinks on every byte from the FPGA
    }
    // Blue button B1 pressed (it reads 0 when pressed)
    if (HAL_GPIO_ReadPin(B1_GPIO_Port, B1_Pin) == GPIO_PIN_RESET) {
      self_test();
      while (HAL_GPIO_ReadPin(B1_GPIO_Port, B1_Pin) == GPIO_PIN_RESET) {}  // wait for release
      HAL_Delay(50);
    }
