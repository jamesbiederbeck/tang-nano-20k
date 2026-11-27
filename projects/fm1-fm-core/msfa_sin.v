// MSFA sine lookup, fully pipelined (one result per clock, latency 2; PIPE=1: latency 4, with registers between the
// ROM, the multiplier and the adder so no path has more than one of them).
// Matches msfa Sin::lookup (SIN_DELTA layout) bit for bit:
//   y = y0 + ((dy * phase[13:0]) >>> 14), entry = phase[23:14]
module msfa_sin #(parameter PIPE = 0) (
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

    generate if (PIPE) begin : piped
        reg signed [17:0] dy_r;  reg signed [25:0] y0_r, y0_s;  reg [13:0] low2;
        reg signed [32:0] prod_r;
        reg v2, v3;
        always @(posedge clk) begin           // stage 2: register the ROM data
            dy_r <= dy; y0_r <= y0; low2 <= low1; v2 <= v1;
        end
        wire signed [32:0] prod2 = dy_r * $signed({1'b0, low2});
        always @(posedge clk) begin           // stage 3: multiply
            prod_r <= prod2; y0_s <= y0_r; v3 <= v2;
        end
        always @(posedge clk) begin           // stage 4: interpolate
            y         <= y0_s + (prod_r >>> 14);
            out_valid <= v3;
        end
    end else begin : plain
        wire signed [32:0] prod = dy * $signed({1'b0, low1});   // 18 x 15 signed
        always @(posedge clk) begin           // stage 2: interpolate
            y         <= y0 + (prod >>> 14);
            out_valid <= v1;
        end
    end endgenerate
endmodule
