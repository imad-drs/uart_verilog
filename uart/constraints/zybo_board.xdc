## Original Zybo (xc7z010clg400-1). Use for project 1 (blink) and projects 2-3 (uart_zybo_top).
## Pins from Digilent's ZYBO_Master.xdc.

## 125 MHz clock
set_property -dict { PACKAGE_PIN L16 IOSTANDARD LVCMOS33 } [get_ports clk]
create_clock -name sys_clk -period 8.000 -waveform {0 4} [get_ports clk]

## Switches
set_property -dict { PACKAGE_PIN G15 IOSTANDARD LVCMOS33 } [get_ports {sw[0]}]
set_property -dict { PACKAGE_PIN P15 IOSTANDARD LVCMOS33 } [get_ports {sw[1]}]
set_property -dict { PACKAGE_PIN W13 IOSTANDARD LVCMOS33 } [get_ports {sw[2]}]
set_property -dict { PACKAGE_PIN T16 IOSTANDARD LVCMOS33 } [get_ports {sw[3]}]

## Buttons
set_property -dict { PACKAGE_PIN R18 IOSTANDARD LVCMOS33 } [get_ports {btn[0]}]
set_property -dict { PACKAGE_PIN P16 IOSTANDARD LVCMOS33 } [get_ports {btn[1]}]
set_property -dict { PACKAGE_PIN V16 IOSTANDARD LVCMOS33 } [get_ports {btn[2]}]
set_property -dict { PACKAGE_PIN Y16 IOSTANDARD LVCMOS33 } [get_ports {btn[3]}]

## LEDs
set_property -dict { PACKAGE_PIN M14 IOSTANDARD LVCMOS33 } [get_ports {led[0]}]
set_property -dict { PACKAGE_PIN M15 IOSTANDARD LVCMOS33 } [get_ports {led[1]}]
set_property -dict { PACKAGE_PIN G14 IOSTANDARD LVCMOS33 } [get_ports {led[2]}]
set_property -dict { PACKAGE_PIN D18 IOSTANDARD LVCMOS33 } [get_ports {led[3]}]

## UART on Pmod JE, the 2 MIDDLE pins of the top row (JE3 and JE4).
## The middle pins are signals whichever way you read the connector, so a jumper there can never short power.
## Project 3: put a jumper wire between the 2 middle pins of the top row.
## Comment these 2 lines out for project 1 (blink has no UART ports).
set_property -dict { PACKAGE_PIN J15 IOSTANDARD LVCMOS33 } [get_ports uart_tx_out]
set_property -dict { PACKAGE_PIN H15 IOSTANDARD LVCMOS33 PULLUP true } [get_ports uart_rx_in]

## Buttons and switches are slow and asynchronous: tell timing not to analyze them.
set_false_path -from [get_ports {sw[*] btn[*]}]
