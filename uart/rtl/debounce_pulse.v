// Push-button cleaner: synchronize, wait until stable for ~10 ms,
// then give a 1-clock pulse on the press. 'level' is the clean button state.
module debounce_pulse #(
    parameter CLK_FREQ = 125_000_000
)(
    input  clk,
    input  btn,
    output reg level = 1'b0,
    output reg pulse = 1'b0
);
    localparam N = CLK_FREQ / 100;  // 10 ms
    (* ASYNC_REG = "TRUE" *) reg s0 = 1'b0, s1 = 1'b0;
    reg [$clog2(N)-1:0] cnt = 0;

    always @(posedge clk) begin
        s0 <= btn;
        s1 <= s0;
        pulse <= 1'b0;
        if (s1 == level)
            cnt <= 0;
        else if (cnt == N - 1) begin
            level <= s1;
            cnt   <= 0;
            if (s1) pulse <= 1'b1;   // rising edge = button pressed
        end else
            cnt <= cnt + 1'b1;
    end
endmodule
