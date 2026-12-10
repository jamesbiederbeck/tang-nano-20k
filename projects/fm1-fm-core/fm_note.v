// One held FM note: msfa_voice plus the sequencing it needs, so the top level only has to give it a
// 48 kHz `tick` and a `gate`.
//
// Patch: DX7 algorithm 1 (index 0), two operators used: operator 4 (index 4) modulates operator 5
// (index 5, the carrier); the other four have level 0 and are skipped.  The carrier is level 10
// (-18 dBFS peak, as the earlier tone tests).  `depth` picks the modulator level, i.e. how bright the
// note is: 0 off (pure sine), 1 soft (10), 2 medium (11), 3 bright (12; modulation index about 1.6 rad,
// close to a sawtooth).  `gate` switches the levels between 0 and those values at 64-sample block
// boundaries; the voice ramps its gain linearly across
// each block, so the note fades in and out over 64 samples (1.33 ms) and does not click.
//
// Handshake (msfa_voice does not latch its inputs, and drops a smp_req it cannot take):
//   - gate and depth are copied into gate_l/depth_l once per block, so level_in/freq stay constant from blk_start to blk_ready;
//   - blk_start, wait for blk_ready to go low and high again, then smp_req;
//   - every other tick: smp_req;
//   - a tick that arrives while a block or sample is still in progress sets `missed` (sticky) and is dropped.
module fm_note #(
    parameter        [2:0]  PIPE    = 3'b000,                 // see msfa_voice
    parameter               RT      = 0,                      // 1: frequency comes from freq_in (latched with the gate at each block start)
    parameter        [31:0] FREQ_C  = 32'd153791,             // carrier 440 Hz: f / 48000 * 2^24
    parameter        [31:0] FREQ_M  = 32'd153791,             // modulator, ratio 1
    parameter signed [31:0] LEVEL_C = 32'sd10 <<< 24,
    parameter signed [31:0] LEVEL_M1 = 32'sd10 <<< 24,
    parameter signed [31:0] LEVEL_M2 = 32'sd11 <<< 24,
    parameter signed [31:0] LEVEL_M3 = 32'sd12 <<< 24
) (
    input  wire               clk,
    input  wire               tick,      // one pulse per sample (48 kHz)
    input  wire               gate,      // note held
    input  wire [1:0]         depth,     // 0 sine, 1 soft, 2 medium, 3 bright
    input  wire [31:0]        freq_in, // RT=1: phase step per sample, 2^24 per cycle (modulator ratio 1)
    output reg                a_valid = 0,
    output reg signed [15:0]  a_s = 0,
    output reg                missed = 0
);
    // ---- one init pulse a few clocks after start
    reg [3:0] boot = 0;
    reg       init = 0;
    always @(posedge clk) begin
        init <= (boot == 4'd3);
        if (boot != 4'd15) boot <= boot + 4'd1;
    end

    // ---- the patch, selected by the gate latched at the block boundary
    reg                gate_l = 0;
    reg  [1:0]         depth_l = 0;
    wire signed [31:0] lm_sel = (depth_l == 2'd0) ? 32'sd0 : (depth_l == 2'd1) ? LEVEL_M1
                              : (depth_l == 2'd2) ? LEVEL_M2 : LEVEL_M3;
    wire signed [31:0] lc = gate_l ? LEVEL_C : 32'sd0;
    wire signed [31:0] lm = gate_l ? lm_sel : 32'sd0;
    wire [191:0] level_in = {lc, lm, 128'd0};             // operator index 5 = bits [191:160], 4 = [159:128]
    reg  [31:0] freq_l = 0;
    wire [31:0] fc = RT ? freq_l : FREQ_C;
    wire [31:0] fm = RT ? freq_l : FREQ_M;
    wire [191:0] freq     = {fc, fm, 128'd0};

    reg         blk_start = 0, smp_req = 0;
    wire        blk_ready, smp_valid;
    wire signed [31:0] smp_out;
    msfa_voice #(.PIPE(PIPE)) voice (.clk(clk), .init(init), .init_phase(192'd0), .init_gain(192'd0),
                      .blk_start(blk_start), .alg(5'd0), .fb_shift(5'd7), .level_in(level_in), .freq(freq),
                      .smp_req(smp_req), .blk_ready(blk_ready), .smp_valid(smp_valid), .smp_out(smp_out));

    // ---- sequencer
    reg [5:0] blk = 0;
    reg       pre = 0;           // gate_l written; blk_start goes out next clock
    reg [1:0] ps = 0;            // 0 idle, 1 voice has not yet taken blk_start, 2 waiting for blk_ready
    reg       sbusy = 0;
    always @(posedge clk) begin
        blk_start <= 0; smp_req <= 0;
        if (smp_valid) sbusy <= 0;
        if (tick) begin
            if (pre || ps != 2'd0 || sbusy) missed <= 1;
            else begin
                blk <= blk + 6'd1;
                if (blk == 6'd0) begin gate_l <= gate; depth_l <= depth; freq_l <= freq_in; pre <= 1; end
                else begin smp_req <= 1; sbusy <= 1; end
            end
        end
        if (pre) begin blk_start <= 1; ps <= 2'd1; pre <= 0; end
        case (ps)
            2'd1: if (!blk_ready) ps <= 2'd2;
            2'd2: if (blk_ready) begin smp_req <= 1; sbusy <= 1; ps <= 2'd0; end
            default: ;
        endcase
    end

    // ---- 16-bit saturated output
    wire signed [23:0] s24 = smp_out[31:8];
    always @(posedge clk) begin
        a_valid <= smp_valid;
        if (smp_valid) a_s <= (s24 > 24'sd32767) ? 16'sd32767 : (s24 < -24'sd32768) ? -16'sd32768 : s24[15:0];
    end
endmodule
