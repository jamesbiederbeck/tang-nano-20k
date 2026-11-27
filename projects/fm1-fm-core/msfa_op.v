// One FM operator, one sample per clock, matching msfa FmOpKernel::compute
// (no accumulate; the mixer adds).  Per 64-sample block:
//   pulse `start` (in_valid low) with phase0, freq, g1, g2, then give 64
//   in_valid samples of `mod` (the phase modulation input, Q24-phase units).
//   y = (sin(phase + mod) * gain) >>> 24, gain ramping linearly g1 -> g2:
//   dgain = (g2 - g1 + 32) >>> 6, gain += dgain BEFORE each sample.
// Gains are limited to 27-bit signed (the model's tested domain: 0..2^26).
// Latency from in_valid to out_valid: 3 clocks.
module msfa_op (
    input  wire               clk,
    input  wire               start,
    input  wire        [31:0] phase0,
    input  wire        [31:0] freq,
    input  wire signed [26:0] g1,
    input  wire signed [26:0] g2,
    input  wire               in_valid,
    input  wire signed [31:0] mod,
    output reg                out_valid,
    output reg  signed [31:0] y
);
    reg  [31:0]        phase, freq_r;
    reg  signed [26:0] gain, dgain;

    wire signed [27:0] dsum = g2 - g1 + 28'sd32;
    wire signed [26:0] gain_n = gain + dgain;

    // sine lookup, 2 clocks; keep gain in step beside it
    wire               sv;
    wire signed [31:0] sy;
    msfa_sin sin_u (.clk(clk), .in_valid(in_valid), .phase(phase + mod), .out_valid(sv), .y(sy));

    reg signed [26:0] gq1, gq2;
    always @(posedge clk) begin
        if (start) begin
            phase  <= phase0;
            freq_r <= freq;
            gain   <= g1;
            dgain  <= dsum >>> 6;
        end else if (in_valid) begin
            phase <= phase + freq_r;
            gain  <= gain_n;
        end
        gq1 <= gain_n;      // the gain that goes with the sample entering the sine now
        gq2 <= gq1;
    end

    wire signed [58:0] prod = sy * gq2;   // 32 x 27 (sine fits 26 bits)
    always @(posedge clk) begin
        out_valid <= sv;
        y         <= prod >>> 24;
    end
endmodule
