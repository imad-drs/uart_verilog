`timescale 1ns/1ps
module tb_echo_top;
    reg clk = 0; always #5 clk = ~clk;
    reg erx = 1; wire etx; wire [3:0] led;
    uart_zybo_top #(.CLK_FREQ(1_600_000), .BAUD(10_000), .LOOPBACK(0), .ECHO(1)) dut
        (.clk(clk), .sw(4'b0001), .btn(4'b0), .led(led), .uart_tx_out(etx), .uart_rx_in(erx));
    reg [7:0] got; integer i,k;
    initial begin
        repeat(1000) @(posedge clk);
        fork
          begin erx=0; repeat(160) @(posedge clk);
            for(i=0;i<8;i=i+1) begin erx="b">>i; repeat(160) @(posedge clk); end
            erx=1; end
          begin @(negedge etx); repeat(80) @(posedge clk);
            for(k=0;k<8;k=k+1) begin repeat(160) @(posedge clk); got[k]=etx; end
            $display("top echo: sent 'b' got '%c' (expect 'B')", got); end
        join
        $finish;
    end
endmodule
