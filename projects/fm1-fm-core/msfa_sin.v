// MSFA sine lookup, fully pipelined (one result per clock, latency 2).
// Matches msfa Sin::lookup (SIN_DELTA layout) bit for bit:
//   y = y0 + ((dy * phase[13:0]) >>> 14), entry = phase[23:14]
module msfa_sin (
    input  wire               clk,
    input  wire               in_valid,
    input  wire        [31:0] phase,
    output reg                out_valid,
    output reg  signed [31:0] y
);
    wire signed [17:0] dy;
    wire signed [25:0] y0;
    reg  [13:0] low1;
    reg         v1;

    msfa_sin_rom rom (.clk(clk), .addr(phase[23:14]), .dy(dy), .y0(y0));

    always @(posedge clk) begin           // stage 1: ROM read in flight
        low1 <= phase[13:0];
        v1   <= in_valid;
    end

    wire signed [32:0] prod = dy * $signed({1'b0, low1});   // 18 x 15 signed
    always @(posedge clk) begin           // stage 2: interpolate
        y         <= y0 + (prod >>> 14);
        out_valid <= v1;
    end
endmodule
