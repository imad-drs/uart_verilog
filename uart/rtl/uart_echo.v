// Project 4: goes inside the Zynq block design (Add Module).
// Every byte received on rx is sent back on tx.
// SW0 = 1 : letters come back with their case swapped (a -> A), which proves the byte went through YOUR logic.
// LEDs show the lower 4 bits of the last byte received.
module uart_echo #(
    parameter CLK_FREQ = 100_000_000,   // FCLK_CLK0 from the Zynq is 100 MHz
    parameter BAUD     = 9600
)(
    input        clk,
    input        rst,     // BTN3, active high
    input        rx,      // from Zynq UART0 TX (EMIO)
    output       tx,      // to   Zynq UART0 RX (EMIO)
    input  [3:0] sw,
    output [3:0] led
);
    wire       rdy, tx_busy;
    wire [7:0] data_out;
    reg        send = 1'b0;
    reg  [7:0] echo_byte = 8'h00;

    wire is_letter = (data_out >= "a" && data_out <= "z") || (data_out >= "A" && data_out <= "Z");

    always @(posedge clk) begin
        send <= 1'b0;
        if (rdy) begin
            echo_byte <= (sw[0] && is_letter) ? (data_out ^ 8'h20) : data_out;
            send      <= 1'b1;
        end
    end

    uart_system #(.CLK_FREQ(CLK_FREQ), .BAUD(BAUD)) uart (
        .clk(clk), .rst(rst), .wr_enb(send & ~tx_busy), .rx_pin(rx),
        .data_in(echo_byte), .tx_pin(tx), .rdy(rdy), .tx_busy(tx_busy),
        .data_out(data_out)
    );

    assign led = data_out[3:0];
endmodule
