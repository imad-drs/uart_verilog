// Baud tick generator, now parameterized.
// Zybo PL clock = 125 MHz. Change CLK_FREQ / BAUD from the top module, never here.
module baud_rate_generator #(
    parameter CLK_FREQ = 125_000_000,
    parameter BAUD     = 9600
)(
    input  clk,
    output rx_enb,  // 1-cycle pulse at 16 x BAUD
    output tx_enb   // 1-cycle pulse at BAUD
);
    localparam TX_DIV = CLK_FREQ / BAUD;          // 13020 at 125 MHz / 9600
    localparam RX_DIV = CLK_FREQ / (BAUD * 16);   // 813   at 125 MHz / 9600

    reg [$clog2(TX_DIV)-1:0] tx_counter = 0;
    reg [$clog2(RX_DIV)-1:0] rx_counter = 0;

    always @(posedge clk)
        tx_counter <= (tx_counter == TX_DIV - 1) ? 0 : tx_counter + 1'b1;

    always @(posedge clk)
        rx_counter <= (rx_counter == RX_DIV - 1) ? 0 : rx_counter + 1'b1;

    assign tx_enb = (tx_counter == 0);
    assign rx_enb = (rx_counter == 0);
endmodule
