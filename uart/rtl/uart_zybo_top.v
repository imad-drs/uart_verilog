// Projects 2 and 3: your UART on the Zybo, no PC needed.
//   SW3..SW0 -> byte to send = {~SW, SW}  (e.g. SW=0101 sends 8'b1010_0101 = 0xA5)
//   BTN0     -> send the byte
//   BTN1     -> hold to show the upper 4 bits on the LEDs
//   BTN3     -> reset
//   LD3..LD0 -> last received byte (lower 4 bits, or upper 4 while BTN1 held)
// LOOPBACK = 1 : TX wired to RX inside the chip (project 2)
// LOOPBACK = 0 : TX goes out on Pmod JE1, RX comes in on JE2 (project 3, jumper JE1-JE2)
// ECHO     = 1 : every received byte is sent back (project 3b, PC via Nucleo).
//                SW0 up = letters come back with case swapped (a -> A). BTN0 still sends {~SW,SW}.
module uart_zybo_top #(
    parameter CLK_FREQ = 125_000_000,
    parameter BAUD     = 9600,
    parameter LOOPBACK = 1,
    parameter ECHO     = 0
)(
    input        clk,
    input  [3:0] sw,
    input  [3:0] btn,
    output [3:0] led,
    output       uart_tx_out,  // Pmod JE1
    input        uart_rx_in    // Pmod JE2
);
    wire send, rst, show_high, unused0, unused1;

    debounce_pulse #(.CLK_FREQ(CLK_FREQ)) db_send (.clk(clk), .btn(btn[0]), .level(unused0),   .pulse(send));
    debounce_pulse #(.CLK_FREQ(CLK_FREQ)) db_high (.clk(clk), .btn(btn[1]), .level(show_high), .pulse(unused1));
    debounce_pulse #(.CLK_FREQ(CLK_FREQ)) db_rst  (.clk(clk), .btn(btn[3]), .level(rst),       .pulse());

    (* mark_debug = "true" *) wire       tx;
    (* mark_debug = "true" *) wire       rx;
    (* mark_debug = "true" *) wire       rdy;
    (* mark_debug = "true" *) wire [7:0] data_out;
    wire tx_busy;

    assign rx = LOOPBACK ? tx : uart_rx_in;

    // Echo logic: register the byte to send back, then pulse 'echo_send'.
    reg       echo_send = 1'b0;
    reg [7:0] echo_byte = 8'h00;
    wire is_letter = (data_out >= "a" && data_out <= "z") || (data_out >= "A" && data_out <= "Z");
    always @(posedge clk) begin
        echo_send <= 1'b0;
        if (ECHO && rdy) begin
            echo_byte <= (sw[0] && is_letter) ? (data_out ^ 8'h20) : data_out;
            echo_send <= 1'b1;
        end
    end
    wire [7:0] tx_byte = echo_send ? echo_byte : {~sw, sw};

    uart_system #(.CLK_FREQ(CLK_FREQ), .BAUD(BAUD)) uart (
        .clk(clk), .rst(rst),
        .wr_enb((send | echo_send) & ~tx_busy),
        .rx_pin(rx),
        .data_in(tx_byte),
        .tx_pin(tx), .rdy(rdy), .tx_busy(tx_busy),
        .data_out(data_out)
    );

    assign uart_tx_out = tx;
    assign led = show_high ? data_out[7:4] : data_out[3:0];
endmodule
