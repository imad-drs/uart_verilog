// tb_mlp_accel.v : random weights/inputs, compare the accelerator with a reference.
// Run:  iverilog -g2012 -o t sim/tb_mlp_accel.v rtl/mlp_accel.v && vvp t
`timescale 1ns/1ps
module tb_mlp_accel;
    reg clk = 0, rstn = 0;
    always #5 clk = ~clk;   // 100 MHz

    reg  [15:0] awaddr = 0, araddr = 0;
    reg  [31:0] wdata = 0;
    reg         awvalid = 0, wvalid = 0, bready = 1, arvalid = 0, rready = 1;
    wire        awready, wready, bvalid, arready, rvalid;
    wire [31:0] rdata;
    wire [1:0]  bresp, rresp;
    wire [3:0]  led;

    mlp_accel dut (
        .s_axi_aclk(clk), .s_axi_aresetn(rstn),
        .s_axi_awaddr(awaddr), .s_axi_awprot(3'd0), .s_axi_awvalid(awvalid), .s_axi_awready(awready),
        .s_axi_wdata(wdata), .s_axi_wstrb(4'hF), .s_axi_wvalid(wvalid), .s_axi_wready(wready),
        .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),
        .s_axi_araddr(araddr), .s_axi_arprot(3'd0), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
        .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rvalid(rvalid), .s_axi_rready(rready),
        .led(led));

    // AXI write; 'skew' delays wvalid by one clock to test that case too
    task axi_write(input [15:0] a, input [31:0] d, input skew);
        begin
            @(posedge clk); awaddr <= a; awvalid <= 1; wdata <= d; wvalid <= !skew;
            if (skew) begin @(posedge clk); wvalid <= 1; end
            while (!(awready && awvalid)) @(posedge clk);
            awvalid <= 0; wvalid <= 0;
            while (!bvalid) @(posedge clk);
            @(posedge clk);
        end
    endtask
    task axi_read(input [15:0] a, output [31:0] d);
        begin
            @(posedge clk); araddr <= a; arvalid <= 1;
            @(posedge clk); while (!arready) @(posedge clk);
            arvalid <= 0;
            @(posedge clk); while (!rvalid) @(posedge clk);
            d = rdata;
        end
    endtask

    reg signed [7:0] W [0:16383];   // byte image of the weight RAM
    reg signed [7:0] X [0:127];
    integer i, r, c, errors = 0;
    reg [31:0] d;
    reg signed [31:0] ref_y;

    task run_layer(input integer nblk, input integer nout, input integer wbase);
        begin
            axi_write(16'h0008, nblk, 0);
            axi_write(16'h000C, nout, 0);
            axi_write(16'h0010, wbase, 0);
            axi_write(16'h0000, 1, 0);
            d = 1; while (d[0]) axi_read(16'h0004, d);
            axi_read(16'h0014, d);
            $display("layer n_in=%0d n_out=%0d: %0d cycles", nblk*16, nout, d);
            for (r = 0; r < nout; r = r + 1) begin
                ref_y = 0;
                for (c = 0; c < nblk*16; c = c + 1) ref_y = ref_y + W[(wbase*16) + r*nblk*16 + c] * X[c];
                axi_read(16'h2000 + 4*r, d);
                if ($signed(d) !== ref_y) begin
                    errors = errors + 1;
                    if (errors < 5) $display("  row %0d: got %0d expected %0d", r, $signed(d), ref_y);
                end
            end
        end
    endtask

    initial begin
        repeat (5) @(posedge clk); rstn = 1;
        axi_read(16'h001C, d); $display("ID = %h", d);
        for (i = 0; i < 16384; i = i + 1) W[i] = $random;
        W[0] = -128; X[0] = -128;   // extreme values
        for (i = 0; i < 10368/4; i = i + 1)
            axi_write(16'h4000 + 4*i, {W[4*i+3], W[4*i+2], W[4*i+1], W[4*i]}, i[0]);
        for (i = 0; i < 128; i = i + 1) X[i] = $random;
        X[0] = -128;
        for (i = 0; i < 32; i = i + 1)
            axi_write(16'h1000 + 4*i, {X[4*i+3], X[4*i+2], X[4*i+1], X[4*i]}, 0);
        run_layer(8, 64, 0);     // layer 1: 128 -> 64
        run_layer(4, 32, 512);   // layer 2:  64 -> 32 (uses the first 64 inputs)
        run_layer(2, 4, 640);    // layer 3:  32 -> 4
        run_layer(1, 1, 7);      // tiny case
        axi_write(16'h0018, 4'b1010, 0);
        $display("LED = %b", led);
        if (errors == 0) $display("PASS"); else $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
