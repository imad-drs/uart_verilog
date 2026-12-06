// Your original top, plus: parameters, a 2-flop synchronizer on rx_pin, and tx_busy.
module uart_system #(
    parameter CLK_FREQ = 125_000_000,
    parameter BAUD     = 9600
)(
    input        clk, rst, wr_enb, rx_pin,
    input  [7:0] data_in,
    output       tx_pin, rdy, tx_busy,
    output [7:0] data_out
);
    wire tx_tick, rx_tick;

    // rx_pin comes from outside the chip: pass it through 2 flip-flops first.
    (* ASYNC_REG = "TRUE" *) reg rx_meta = 1'b1, rx_sync = 1'b1;
    always @(posedge clk) begin
        rx_meta <= rx_pin;
        rx_sync <= rx_meta;
    end

    baud_rate_generator #(.CLK_FREQ(CLK_FREQ), .BAUD(BAUD)) baud_gen_inst (
        .clk(clk), .rx_enb(rx_tick), .tx_enb(tx_tick)
    );

    transmitter tx_inst (
        .clk(clk), .wr_enb(wr_enb), .rst(rst), .data_in(data_in),
        .tx(tx_pin), .enb(tx_tick), .busy(tx_busy)
    );

    receiver rx_inst (
        .clk(clk), .rst(rst), .rx(rx_sync), .rx_enb(rx_tick),
        .data_out(data_out), .rdy(rdy)
    );
endmodule
