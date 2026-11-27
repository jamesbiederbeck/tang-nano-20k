// MSFA exp2 lookup, fully pipelined (one per clock, latency 3; PIPE=1: latency 5, one of ROM / multiply / add /
// shift per stage).
// Matches msfa Exp2::lookup bit for bit for x>>24 in [-25, 6] (the range the
// C code defines; outside it the C shift is undefined):
//   y = (y0 + ((dy * x[13:0]) >> 14)) >> (6 - (x >> 24)),  entry = x[23:14]
module msfa_exp2 #(parameter PIPE = 0) (
    input  wire               clk,
    input  wire               in_valid,
    input  wire signed [31:0] x,
    output reg                out_valid,
    output reg         [30:0] y
);
    wire        [20:0] dy;
    wire signed [30:0] y0;
    reg  [13:0] low1;
    reg  [4:0]  sh1, sh2;
    reg         v1, v2;

    msfa_exp2_rom rom (.clk(clk), .addr(x[23:14]), .dy(dy), .y0(y0));

    // shift = 6 - x[31:24] (signed); 0..31 in the defined range
    wire signed [8:0] shs = 9'sd6 - $signed(x[31:24]);
    always @(posedge clk) begin           // stage 1: ROM read in flight
        low1 <= x[13:0];
        sh1  <= shs[4:0];
        v1   <= in_valid;
    end

    generate if (PIPE) begin : piped
        reg  [20:0] dy_r;  reg signed [30:0] y0_r, y0_s;  reg [13:0] low2;  reg [4:0] sh2a, sh3, sh4;
        reg  [34:0] prod_r;  reg [30:0] yi;
        reg  v2a, v3, v4;
        always @(posedge clk) begin           // stage 2: register the ROM data
            dy_r <= dy; y0_r <= y0; low2 <= low1; sh2a <= sh1; v2a <= v1;
        end
        wire [34:0] prod2 = dy_r * low2;
        always @(posedge clk) begin           // stage 3: multiply
            prod_r <= prod2; y0_s <= y0_r; sh3 <= sh2a; v3 <= v2a;
        end
        always @(posedge clk) begin           // stage 4: interpolate
            yi <= y0_s + (prod_r >> 14); sh4 <= sh3; v4 <= v3;
        end
        always @(posedge clk) begin           // stage 5: shift
            y         <= yi >> sh4;
            out_valid <= v4;
        end
    end else begin : plain
        wire [34:0] prod = dy * low1;         // 21 x 14 unsigned
        reg  [30:0] yi;
        always @(posedge clk) begin           // stage 2: interpolate
            yi  <= y0 + (prod >> 14);
            sh2 <= sh1;
            v2  <= v1;
        end
        always @(posedge clk) begin           // stage 3: shift
            y         <= yi >> sh2;
            out_valid <= v2;
        end
    end endgenerate
endmodule
