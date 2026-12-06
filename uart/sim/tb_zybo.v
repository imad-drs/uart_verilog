`timescale 1ns/1ps
// Fast sim: CLK_FREQ scaled down so it runs in seconds.
module tb_zybo;
    reg clk = 0; always #5 clk = ~clk;
    reg [3:0] sw = 4'b0101, btn = 0;
    wire [3:0] led, led_e; wire txo, etx;
    reg erx = 1;
    uart_zybo_top #(.CLK_FREQ(1_600_000), .BAUD(10_000), .LOOPBACK(1)) dut
        (.clk(clk), .sw(sw), .btn(btn), .led(led), .uart_tx_out(txo), .uart_rx_in(1'b1));
    uart_echo #(.CLK_FREQ(1_600_000), .BAUD(10_000)) echo
        (.clk(clk), .rst(1'b0), .rx(erx), .tx(etx), .sw(4'b0001), .led(led_e));

    task send_byte(input [7:0] b); integer i; begin
        erx = 0; repeat(160) @(posedge clk);
        for (i=0;i<8;i=i+1) begin erx = b[i]; repeat(160) @(posedge clk); end
        erx = 1; repeat(160) @(posedge clk);
    end endtask

    reg [7:0] got; integer k;
    initial begin
        btn[3]=1; repeat(40000) @(posedge clk); btn[3]=0; repeat(40000) @(posedge clk);
        btn[0]=1; repeat(40000) @(posedge clk); btn[0]=0;
        repeat(5000) @(posedge clk);
        $display("loopback low nibble LED=%b (expect 0101)", led);
        btn[1]=1; repeat(40000) @(posedge clk);
        $display("loopback high nibble LED=%b (expect 1010)", led);
        // echo test
        fork
            send_byte("a");
            begin
                @(negedge etx); repeat(80) @(posedge clk);
                for (k=0;k<8;k=k+1) begin repeat(160) @(posedge clk); got[k]=etx; end
                $display("echo sent 'a' got '%c' (expect 'A')", got);
            end
        join
        $finish;
    end
endmodule
