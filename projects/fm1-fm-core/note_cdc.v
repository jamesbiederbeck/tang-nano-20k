// Hands one 16-bit sample at a time from clock A to clock B (any ratio, as long as samples come far apart:
// here one per 562 clock-A cycles, so the data is stable for hundreds of clock-B cycles).
// Clock A writes the sample into `hold` and flips `tog`; clock B sees the flip through a 2-flop synchroniser,
// then (a third flop later) copies `hold`.  `hold` never changes while B is looking at it.
module note_cdc (
    input  wire               clk_a,
    input  wire               a_valid,
    input  wire signed [15:0] a_s,
    input  wire               clk_b,
    output reg                b_valid = 0,
    output reg  signed [15:0] b_s = 0
);
    reg tog = 0;
    reg signed [15:0] hold = 0;
    always @(posedge clk_a) if (a_valid) begin hold <= a_s; tog <= ~tog; end

    reg s1 = 0, s2 = 0, s3 = 0;
    always @(posedge clk_b) begin
        s1 <= tog; s2 <= s1; s3 <= s2;
        b_valid <= (s2 != s3);
        if (s2 != s3) b_s <= hold;
    end
endmodule
