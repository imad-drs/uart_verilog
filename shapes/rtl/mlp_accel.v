// mlp_accel.v : int8 matrix x vector accelerator for the gesture network.
// AXI4-Lite slave (add it to the block design with "Add Module"). 16 multiply-accumulates per clock.
//
// Register map (byte offsets from the base address, e.g. 0x43C0_0000):
//   0x0000 CTRL    W  bit0 = 1 starts a run (ignored while busy)
//   0x0004 STATUS  R  bit0 = busy, bit1 = done (last run finished)
//   0x0008 N_BLK   RW number of 16-input blocks per row (n_in / 16, 1..8)
//   0x000C N_OUT   RW number of output rows (1..64)
//   0x0010 W_BASE  RW first weight row (in 16-byte rows) of this layer
//   0x0014 CYCLES  R  clock cycles the last run took
//   0x0018 LED     RW 4 board LEDs
//   0x001C ID      R  0x4D4C5031 ("MLP1"), to check the address is right
//   0x1000..0x107F X  W  input vector, 32 words = 128 int8 (byte 0 of word 0 = x[0])
//   0x2000..0x20FF Y  R  64 outputs, int32 dot products (no bias)
//   0x4000..0x7FFF W  W  weight RAM, 4096 words = 16 KB int8, row-major, rows of n_in
// Writes are always full 32-bit words (wstrb is ignored).
module mlp_accel (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 s_axi_aclk CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF s_axi, ASSOCIATED_RESET s_axi_aresetn" *)
    input  wire        s_axi_aclk,
    input  wire        s_axi_aresetn,
    input  wire [15:0] s_axi_awaddr,
    input  wire [2:0]  s_axi_awprot,
    input  wire        s_axi_awvalid,
    output reg         s_axi_awready,
    input  wire [31:0] s_axi_wdata,
    input  wire [3:0]  s_axi_wstrb,
    input  wire        s_axi_wvalid,
    output reg         s_axi_wready,
    output wire [1:0]  s_axi_bresp,
    output reg         s_axi_bvalid,
    input  wire        s_axi_bready,
    input  wire [15:0] s_axi_araddr,
    input  wire [2:0]  s_axi_arprot,
    input  wire        s_axi_arvalid,
    output reg         s_axi_arready,
    output reg  [31:0] s_axi_rdata,
    output wire [1:0]  s_axi_rresp,
    output reg         s_axi_rvalid,
    input  wire        s_axi_rready,
    output reg  [3:0]  led
);
    wire clk  = s_axi_aclk;
    wire rstn = s_axi_aresetn;
    assign s_axi_bresp = 2'b00;
    assign s_axi_rresp = 2'b00;

    // ---------------- memories ----------------
    // Weight RAM: 1024 rows x 128 bit, split in 4 lanes of 32 bit (each lane infers block RAM).
    reg [31:0] w0 [0:1023], w1 [0:1023], w2 [0:1023], w3 [0:1023];
    // Input vector: 8 rows x 128 bit (4 lanes). Output vector: 64 x int32.
    reg [31:0] x0 [0:7], x1 [0:7], x2 [0:7], x3 [0:7];
    reg [31:0] ymem [0:63];

    // ---------------- registers ----------------
    reg  [3:0]  n_blk  = 4'd8;
    reg  [6:0]  n_out  = 7'd64;
    reg  [9:0]  w_base = 10'd0;
    reg         busy = 1'b0, done = 1'b0;
    reg  [31:0] cycles = 32'd0;

    // ---------------- AXI write channel ----------------
    // Wait until address and data are both valid, accept both in the same cycle.
    always @(posedge clk) begin
        if (!rstn) begin
            s_axi_awready <= 1'b0;
            s_axi_wready  <= 1'b0;
            s_axi_bvalid  <= 1'b0;
        end else begin
            if (!s_axi_awready && s_axi_awvalid && s_axi_wvalid && !s_axi_bvalid) begin
                s_axi_awready <= 1'b1;
                s_axi_wready  <= 1'b1;
            end else begin
                s_axi_awready <= 1'b0;
                s_axi_wready  <= 1'b0;
            end
            if (s_axi_awready)                     s_axi_bvalid <= 1'b1;   // write happens this cycle
            else if (s_axi_bvalid && s_axi_bready) s_axi_bvalid <= 1'b0;
        end
    end

    wire        wr_en   = s_axi_awready;           // address and data are on the bus this cycle
    wire [15:0] wa      = s_axi_awaddr;
    wire [31:0] wd      = s_axi_wdata;
    wire        wr_reg  = wr_en && (wa[15:12] == 4'h0);
    wire        wr_x    = wr_en && (wa[15:12] == 4'h1);
    wire        wr_w    = wr_en && (wa[15:14] == 2'b01);
    wire [11:0] w_idx   = wa[13:2];                // weight word 0..4095
    wire [4:0]  x_idx   = wa[6:2];                 // input word 0..31

    // weight RAM writes, one always block per lane so Vivado infers block RAM
    reg  [9:0]  rd_row;                            // read address, driven by the compute engine
    reg  [31:0] wr0, wr1, wr2, wr3;                // registered read data
    always @(posedge clk) begin if (wr_w && w_idx[1:0] == 2'd0) w0[w_idx[11:2]] <= wd; wr0 <= w0[rd_row]; end
    always @(posedge clk) begin if (wr_w && w_idx[1:0] == 2'd1) w1[w_idx[11:2]] <= wd; wr1 <= w1[rd_row]; end
    always @(posedge clk) begin if (wr_w && w_idx[1:0] == 2'd2) w2[w_idx[11:2]] <= wd; wr2 <= w2[rd_row]; end
    always @(posedge clk) begin if (wr_w && w_idx[1:0] == 2'd3) w3[w_idx[11:2]] <= wd; wr3 <= w3[rd_row]; end

    // input vector writes (only while idle)
    always @(posedge clk) begin
        if (wr_x && !busy) begin
            case (x_idx[1:0])
                2'd0: x0[x_idx[4:2]] <= wd;
                2'd1: x1[x_idx[4:2]] <= wd;
                2'd2: x2[x_idx[4:2]] <= wd;
                2'd3: x3[x_idx[4:2]] <= wd;
            endcase
        end
    end

    // ---------------- AXI read channel ----------------
    reg [31:0] rd_mux;
    always @(*) begin
        rd_mux = 32'd0;
        if (s_axi_araddr[15:12] == 4'h2)
            rd_mux = ymem[s_axi_araddr[7:2]];
        else if (s_axi_araddr[15:12] == 4'h0) begin
            case (s_axi_araddr[7:2])
                6'd1: rd_mux = {30'd0, done, busy};
                6'd2: rd_mux = {28'd0, n_blk};
                6'd3: rd_mux = {25'd0, n_out};
                6'd4: rd_mux = {22'd0, w_base};
                6'd5: rd_mux = cycles;
                6'd6: rd_mux = {28'd0, led};
                6'd7: rd_mux = 32'h4D4C5031;
                default: rd_mux = 32'd0;
            endcase
        end
    end

    always @(posedge clk) begin
        if (!rstn) begin
            s_axi_arready <= 1'b0;
            s_axi_rvalid  <= 1'b0;
            s_axi_rdata   <= 32'd0;
        end else begin
            if (!s_axi_arready && s_axi_arvalid && !s_axi_rvalid) s_axi_arready <= 1'b1;
            else                                                  s_axi_arready <= 1'b0;
            if (s_axi_arready) begin
                s_axi_rvalid <= 1'b1;
                s_axi_rdata  <= rd_mux;
            end else if (s_axi_rvalid && s_axi_rready)
                s_axi_rvalid <= 1'b0;
        end
    end

    // ---------------- compute engine ----------------
    // Stage 0: issue (row r, block k).  Stage 1: RAM data.  Stage 2: 16 products.
    // Stage 3: 4 sums of 4.  Stage 4: sum of 16.  Stage 5: accumulate, store row result.
    reg        run = 1'b0;
    reg  [6:0] r;
    reg  [3:0] k;
    reg [31:0] xr0, xr1, xr2, xr3;
    reg        v1 = 0, v2 = 0, v3 = 0, v4 = 0;
    reg        l1, l2, l3, l4;                     // last block of a row
    reg  [6:0] q1, q2, q3, q4;                     // row number
    wire       start = wr_reg && (wa[7:2] == 6'd0) && wd[0] && !busy;

    reg  [9:0] wptr;                               // weight row being read (rows of a layer are contiguous)
    always @(*) rd_row = wptr;

    always @(posedge clk) begin
        if (!rstn) begin
            run <= 1'b0; busy <= 1'b0; done <= 1'b0; led <= 4'd0;
            n_blk <= 4'd8; n_out <= 7'd64; w_base <= 10'd0;
        end else begin
            // register writes
            if (wr_reg && !busy) begin
                case (wa[7:2])
                    6'd2: n_blk  <= wd[3:0];
                    6'd3: n_out  <= wd[6:0];
                    6'd4: w_base <= wd[9:0];
                    default: ;
                endcase
            end
            if (wr_reg && wa[7:2] == 6'd6) led <= wd[3:0];

            if (start) begin
                run <= 1'b1; busy <= 1'b1; done <= 1'b0;
                r <= 7'd0; k <= 4'd0; cycles <= 32'd0; wptr <= w_base;
            end else begin
                if (busy) cycles <= cycles + 1'b1;
                // stage 0: step through rows and blocks
                if (run) begin
                    wptr <= wptr + 1'b1;
                    if (k == n_blk - 1'b1) begin
                        k <= 4'd0;
                        if (r == n_out - 1'b1) run <= 1'b0;
                        else                   r   <= r + 1'b1;
                    end else
                        k <= k + 1'b1;
                end
                // last stage finished the last row
                if (v4 && l4 && q4 == n_out - 1'b1) begin
                    busy <= 1'b0;
                    done <= 1'b1;
                end
            end
        end
    end

    // stage 1: block RAM gives the weight row (issued with rd_row), input block read here
    always @(posedge clk) begin
        v1  <= run && !start && rstn;
        l1  <= (k == n_blk - 1'b1);
        q1  <= r;
        xr0 <= x0[k[2:0]]; xr1 <= x1[k[2:0]]; xr2 <= x2[k[2:0]]; xr3 <= x3[k[2:0]];
    end

    // stage 2: 16 signed 8x8 products
    wire [127:0] wv = {wr3, wr2, wr1, wr0};
    wire [127:0] xv = {xr3, xr2, xr1, xr0};
    wire [255:0] prod;
    genvar j;
    generate
        for (j = 0; j < 16; j = j + 1) begin : mul
            wire signed [15:0] p = $signed(wv[8*j +: 8]) * $signed(xv[8*j +: 8]);
            assign prod[16*j +: 16] = p;
        end
    endgenerate
    reg [255:0] p2;
    always @(posedge clk) begin
        v2 <= v1 && rstn; l2 <= l1; q2 <= q1;
        p2 <= prod;
    end

    // stage 3: 4 partial sums
    reg signed [17:0] s3 [0:3];
    integer g;
    always @(posedge clk) begin
        v3 <= v2 && rstn; l3 <= l2; q3 <= q2;
        for (g = 0; g < 4; g = g + 1)
            s3[g] <= $signed(p2[64*g +: 16]) + $signed(p2[64*g+16 +: 16])
                   + $signed(p2[64*g+32 +: 16]) + $signed(p2[64*g+48 +: 16]);
    end

    // stage 4: sum of 16
    reg signed [19:0] s4;
    always @(posedge clk) begin
        v4 <= v3 && rstn; l4 <= l3; q4 <= q3;
        s4 <= s3[0] + s3[1] + s3[2] + s3[3];
    end

    // stage 5: accumulate over the blocks of a row
    reg signed [31:0] acc = 32'sd0;
    always @(posedge clk) begin
        if (v4) begin
            if (l4) begin
                ymem[q4] <= acc + s4;
                acc      <= 32'sd0;
            end else
                acc <= acc + s4;
        end
        if (start) acc <= 32'sd0;
    end
endmodule
