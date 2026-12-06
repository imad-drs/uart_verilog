// Project 1: first design on the board.
// LD0 blinks at 1 Hz, LD1 follows SW0, LD2 follows BTN0, LD3 = SW1 AND SW2.
module blink (
    input        clk,      // 125 MHz
    input  [3:0] sw,
    input  [3:0] btn,
    output [3:0] led
);
    reg [26:0] cnt = 0;
    reg        tog = 0;
    always @(posedge clk) begin
        if (cnt == 62_500_000 - 1) begin   // 0.5 s at 125 MHz
            cnt <= 0;
            tog <= ~tog;
        end else
            cnt <= cnt + 1'b1;
    end
    assign led = {sw[1] & sw[2], btn[0], sw[0], tog};
endmodule
