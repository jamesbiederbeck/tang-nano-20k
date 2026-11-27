// On-chip self-test for fm_note: runs the note with the real 48 kHz tick (74.25 MHz clock) from reset,
// gate on, FM depth 3, 2, 1, 0 for 32 blocks each, and compares each of the 8192 output samples with
// bist_rom (what msfa_model says).  `done` goes high after the last compare; `bad` stays low if every sample
// matched; `nbad` counts mismatches.  TICK_M is 48 on hardware; the testbench raises it to run faster.
module bist_core #(parameter TICK_M = 48, parameter [2:0] PIPE = 3'b000) (
    input  wire        clk,
    output reg         done = 0,
    output reg         bad  = 0,
    output reg  [15:0] nbad = 0,
    // the first three mismatches: sample index, what the chip produced, what the model says
    output reg  [15:0] mi0 = 0,
    output reg  [15:0] mg0 = 0,
    output reg  [15:0] me0 = 0,
    output reg  [15:0] mi1 = 0,
    output reg  [15:0] mg1 = 0,
    output reg  [15:0] me1 = 0,
    output reg  [15:0] mi2 = 0,
    output reg  [15:0] mg2 = 0,
    output reg  [15:0] me2 = 0
);
    reg [16:0] acc = 0;
    reg        tick = 0;
    always @(posedge clk) begin
        tick <= 1'b0;
        if (acc + TICK_M >= 74250) begin acc <= acc + TICK_M - 74250; tick <= 1'b1; end
        else                       acc <= acc + TICK_M;
    end

    reg [12:0] tk = 0;                                   // ticks so far = index of the next tick
    always @(posedge clk) if (tick) tk <= tk + 13'd1;
    wire [1:0] depth = (tk[12:11] == 2'd0) ? 2'd3 : (tk[12:11] == 2'd1) ? 2'd2 : (tk[12:11] == 2'd2) ? 2'd1 : 2'd0;

    wire               av, missed;
    wire signed [15:0] as;
    fm_note #(.PIPE(PIPE)) note (.clk(clk), .tick(tick), .gate(1'b1), .depth(depth), .a_valid(av), .a_s(as), .missed(missed));

    reg [12:0] n = 0;                                    // index of the next sample
    reg [12:0] addr = 0;
    reg [15:0] h1 = 0, h2 = 0;
    reg        v1 = 0, v2 = 0;
    wire [15:0] rd;
    bist_rom rom (.clk(clk), .a(addr), .d(rd));
    reg [13:0] checked = 0;
    always @(posedge clk) begin
        v1 <= 0; v2 <= v1; h2 <= h1;
        if (av && !done) begin addr <= n; h1 <= as; v1 <= 1; n <= n + 13'd1; end
        if (v2) begin
            checked <= checked + 14'd1;
            if (rd != h2) begin
                bad <= 1; if (nbad != 16'hFFFF) nbad <= nbad + 16'd1;
                if (nbad == 16'd0) begin mi0 <= {2'b0, checked}; mg0 <= h2; me0 <= rd; end
                if (nbad == 16'd1) begin mi1 <= {2'b0, checked}; mg1 <= h2; me1 <= rd; end
                if (nbad == 16'd2) begin mi2 <= {2'b0, checked}; mg2 <= h2; me2 <= rd; end
            end
            if (checked == 14'd8191) done <= 1;
        end
        if (missed) bad <= 1;                            // a late tick also fails the test
    end
endmodule
