/*
 * Malek: Nucleo-F446RE reads the MPU6050 and streams gestures (STM32CubeIDE, HAL).
 * Paste each block into main.c between the matching USER CODE comments.
 *
 * CubeMX (.ioc) settings (step-by-step in GUIDE.md, M1 and M2):
 *   I2C1   : I2C mode, standard 100 kHz. Pins: PB8 = I2C1_SCL (D15), PB9 = I2C1_SDA (D14)
 *            (click PB8 / PB9 in the pinout and pick I2C1_SCL / I2C1_SDA; the default PB6/PB7 are wrong)
 *   USART1 : 115200 8N1 (was 9600)   PA9 = D8 = TX -> Zybo JE4,  PA10 = D2 = RX <- Zybo JE3
 *   USART2 : 115200 8N1 (PC, ST-LINK virtual COM port)
 * MPU6050 (GY-521): VCC -> 5V, GND -> GND, SCL -> D15, SDA -> D14. AD0 not connected (address 0x68).
 *
 * Protocol (same lines go to the PC and to the Zybo):
 *   "S"  then 100 lines "ax,ay,az,gx,gy,gz" (raw int16, 50 Hz = 2 s)  then "E"
 */

/* ===== 1. Between  USER CODE BEGIN Includes  and  USER CODE END Includes ===== */
#include <string.h>
#include <stdio.h>

/* ===== 2. Between  USER CODE BEGIN 0  and  USER CODE END 0 ===== */
#define MPU_ADDR   (0x68 << 1)
#define N_SAMPLES  100
#define PERIOD_MS  20          // 50 Hz

// send the same text to the PC (USART2) and to the Zybo (USART1)
static void both_print(const char *s)
{
  HAL_UART_Transmit(&huart2, (uint8_t *)s, strlen(s), 100);
  HAL_UART_Transmit(&huart1, (uint8_t *)s, strlen(s), 100);
}

static void pc_print(const char *s)
{
  HAL_UART_Transmit(&huart2, (uint8_t *)s, strlen(s), 100);
}

static int mpu_write(uint8_t reg, uint8_t val)
{
  return HAL_I2C_Mem_Write(&hi2c1, MPU_ADDR, reg, 1, &val, 1, 50) == HAL_OK;
}

// returns the WHO_AM_I value (0x68 on a real MPU6050, clones may say 0x70/0x72/0x98), or -1 if no answer
static int mpu_init(void)
{
  uint8_t who = 0;
  if (HAL_I2C_Mem_Read(&hi2c1, MPU_ADDR, 0x75, 1, &who, 1, 50) != HAL_OK) return -1;
  mpu_write(0x6B, 0x00);   // PWR_MGMT_1: wake up
  HAL_Delay(100);
  mpu_write(0x19, 0x04);   // SMPLRT_DIV: 1 kHz / 5 = 200 Hz internal rate
  mpu_write(0x1A, 0x03);   // CONFIG: low-pass filter 44 Hz
  mpu_write(0x1B, 0x08);   // GYRO_CONFIG: +-500 deg/s
  mpu_write(0x1C, 0x08);   // ACCEL_CONFIG: +-4 g
  return who;
}

// v = ax, ay, az, gx, gy, gz (raw int16)
static int mpu_read(int16_t v[6])
{
  uint8_t b[14];
  if (HAL_I2C_Mem_Read(&hi2c1, MPU_ADDR, 0x3B, 1, b, 14, 50) != HAL_OK) return 0;
  for (int i = 0; i < 3; i++) {
    v[i]     = (int16_t)((b[2 * i] << 8) | b[2 * i + 1]);        // accel: bytes 0..5
    v[i + 3] = (int16_t)((b[8 + 2 * i] << 8) | b[9 + 2 * i]);    // gyro: bytes 8..13 (6..7 = temperature)
  }
  return 1;
}

// green LED on for 2 s while recording
static void record_gesture(void)
{
  char line[64];
  int16_t v[6] = {0};
  HAL_GPIO_WritePin(LD2_GPIO_Port, LD2_Pin, GPIO_PIN_SET);
  both_print("S\r\n");
  uint32_t t = HAL_GetTick();
  for (int i = 0; i < N_SAMPLES; i++) {
    while ((HAL_GetTick() - t) < PERIOD_MS) {}
    t += PERIOD_MS;
    mpu_read(v);
    snprintf(line, sizeof(line), "%d,%d,%d,%d,%d,%d\r\n", v[0], v[1], v[2], v[3], v[4], v[5]);
    both_print(line);
  }
  both_print("E\r\n");
  HAL_GPIO_WritePin(LD2_GPIO_Port, LD2_Pin, GPIO_PIN_RESET);
}

/* ===== 3. Between  USER CODE BEGIN 2  and  USER CODE END 2  (runs once) ===== */
  {
    char msg[64];
    pc_print("\r\n=== Nucleo gesture streamer ===\r\n");
    int who = mpu_init();
    if (who < 0) pc_print("MPU6050 NOT FOUND: check SDA/SCL/VCC/GND\r\n");
    else { snprintf(msg, sizeof(msg), "MPU6050 found, WHO_AM_I = 0x%02X\r\n", who); pc_print(msg); }
    pc_print("Press the blue button, then draw the shape within 2 s.\r\n");
  }

/* ===== 4. Between  USER CODE BEGIN 3  and  USER CODE END 3  (inside while(1)) ===== */
    if (HAL_GPIO_ReadPin(B1_GPIO_Port, B1_Pin) == GPIO_PIN_RESET) {   // blue button pressed
      record_gesture();
      while (HAL_GPIO_ReadPin(B1_GPIO_Port, B1_Pin) == GPIO_PIN_RESET) {}
      HAL_Delay(50);
    }
