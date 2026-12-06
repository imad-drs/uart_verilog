/* Malek step 1: first program. Paste inside while(1), between USER CODE BEGIN 3 and USER CODE END 3.
   Green LED LD2 blinks and PuTTY prints "hello" every second. */
    HAL_GPIO_TogglePin(LD2_GPIO_Port, LD2_Pin);
    HAL_UART_Transmit(&huart2, (uint8_t *)"hello\r\n", 7, 100);
    HAL_Delay(1000);
