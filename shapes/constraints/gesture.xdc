## Project 5: gesture recognizer. The clock comes from the Zynq (FCLK_CLK0 = 100 MHz), so no clock pin here.
## Port names must match the external ports in the block design: UART_0 (renamed from UART_0_0) and led (renamed from led_0).
## If Vivado says "port not found", open the HDL wrapper and copy the real port names here.

## UART0 of the Zynq, same wires as the UART project: JE3 = J15 = Zybo TX -> Nucleo D2, JE4 = H15 = Zybo RX <- Nucleo D8
set_property -dict { PACKAGE_PIN J15 IOSTANDARD LVCMOS33 } [get_ports UART_0_txd]
set_property -dict { PACKAGE_PIN H15 IOSTANDARD LVCMOS33 PULLUP true } [get_ports UART_0_rxd]

## 4 LEDs show the recognised shape
set_property -dict { PACKAGE_PIN M14 IOSTANDARD LVCMOS33 } [get_ports {led[0]}]
set_property -dict { PACKAGE_PIN M15 IOSTANDARD LVCMOS33 } [get_ports {led[1]}]
set_property -dict { PACKAGE_PIN G14 IOSTANDARD LVCMOS33 } [get_ports {led[2]}]
set_property -dict { PACKAGE_PIN D18 IOSTANDARD LVCMOS33 } [get_ports {led[3]}]
