// One DX7-style voice: 6 operators + algorithm routing + feedback, evaluated
// sequentially (one operator at a time, one sample per `smp_req`).
// Matches msfa FmCore::render bit for bit: that code works on 64-sample blocks,
// but each operator only reads the same sample index from the buses (and its
// own previous outputs for feedback), so evaluating sample by sample in
// operator order gives identical results.  The block-level decisions (which
// operators run, add or overwrite, feedback or pure) are made once per block.
//
// Use: pulse `init` once (initial phases and gain_out), then per block pulse
// `blk_start` with alg, fb_shift, level_in[6], freq[6]; wait for `blk_ready`;
// then pulse `smp_req` 64 times, taking `smp_out` at each `smp_valid`.
// Domain (as tested): level_in in [0, 16<<24], gains below 2^27.
// PIPE adds register stages for timing (results identical, more clocks): bit 0 registers the operands and the
// product of the 26 x 28 multiplier (S_MUL, S_ACC), bit 1 pipelines the sine lookup, bit 2 the exp2 lookup.
module msfa_voice #(parameter [2:0] PIPE = 3'b000) (
    input  wire         clk,
    input  wire         init,
    input  wire [191:0] init_phase,
    input  wire [191:0] init_gain,
    input  wire         blk_start,
    input  wire [4:0]   alg,
    input  wire [4:0]   fb_shift,
    input  wire [191:0] level_in,
    input  wire [191:0] freq,
    input  wire         smp_req,
    output reg          blk_ready = 0,
    output reg          smp_valid = 0,
    output reg signed [31:0] smp_out = 0
);
    localparam [3:0] IDLE = 0, P_ISSUE = 1, P_WAIT = 2, S_OP = 3, S_WAIT = 4, S_DONE = 5, S_MUL = 6, S_ACC = 7;
    localparam signed [31:0] LEVEL_THRESH = 32'sd1120;

    reg [3:0] state = IDLE;
    reg [2:0] idx = 0;

    // per-operator state
    reg        [31:0] phase [0:5];
    reg signed [31:0] gout  [0:5];   // gain_out: last block's target gain
    reg signed [27:0] gcur  [0:5];   // current ramped gain
    reg signed [27:0] dg    [0:5];
    reg        [31:0] frq   [0:5];
    reg        [1:0]  mode  [0:5];   // 0 skip, 1 pure, 2 modulated, 3 feedback
    reg               addf  [0:5];
    reg        [1:0]  inb   [0:5];
    reg        [1:0]  outb  [0:5];
    reg signed [31:0] fb0 = 0, fb1 = 0;
    reg signed [31:0] bus1 = 0, bus2 = 0, outacc = 0;
    reg        [2:0]  hc;            // has_contents[2:0]
    reg        [4:0]  fbs_r;

    // algorithm flags for the operator being prepared
    wire [7:0] flags;
    msfa_alg_rom alg_u (.alg(alg), .op(idx), .flags(flags));

    // exp2 for gain2
    reg               ev_in = 0;
    reg signed [31:0] ex = 0;
    wire              ev;
    wire       [30:0] ey;
    msfa_exp2 #(.PIPE(PIPE[2])) exp_u (.clk(clk), .in_valid(ev_in), .x(ex), .out_valid(ev), .y(ey));

    // sine
    reg               sv_in = 0;
    reg        [31:0] sph = 0;
    wire              sv;
    wire signed [31:0] sy;
    msfa_sin #(.PIPE(PIPE[1])) sin_u (.clk(clk), .in_valid(sv_in), .phase(sph), .out_valid(sv), .y(sy));

    // ---- combinational helpers for the sample step
    wire signed [31:0] scaled_fb = (fb0 + fb1) >>> (fbs_r + 5'd1);
    reg  signed [25:0] ma = 0;                // PIPE[0]: multiplier operands and product, registered
    reg  signed [27:0] mb = 0;
    reg  signed [63:0] prod_r = 0;
    wire signed [63:0] prod_c = $signed(sy[25:0]) * gcur[idx];
    wire signed [63:0] prod_m = ma * mb;
    wire signed [63:0] prod   = PIPE[0] ? prod_r : prod_c;
    wire signed [31:0] yw   = prod >>> 24;
    wire signed [31:0] tgt  = (outb[idx] == 2'd0) ? outacc : (outb[idx] == 2'd1) ? bus1 : bus2;
    wire signed [31:0] newv = addf[idx] ? tgt + yw : yw;

    // take one operator's result into the bus it feeds and move on to the next operator
    task accumulate;
        begin
            case (outb[idx])
                2'd0: outacc <= newv;
                2'd1: bus1   <= newv;
                default: bus2 <= newv;
            endcase
            if (mode[idx] == 2'd3) begin fb0 <= fb1; fb1 <= yw; end
            phase[idx] <= phase[idx] + frq[idx];
            if (idx == 3'd5) state <= S_DONE;
            else begin idx <= idx + 3'd1; state <= S_OP; end
        end
    endtask

    reg signed [31:0] g1, g2, modin;
    reg               add_e;
    reg        [1:0]  m_e;
    integer i;

    always @(posedge clk) begin
        ev_in <= 0; sv_in <= 0; smp_valid <= 0;
        if (init) begin
            for (i = 0; i < 6; i = i + 1) begin
                phase[i] <= init_phase[32*i +: 32];
                gout[i]  <= init_gain[32*i +: 32];
                gcur[i]  <= 0; dg[i] <= 0; mode[i] <= 0;
            end
            fb0 <= 0; fb1 <= 0;
            state <= IDLE; blk_ready <= 0;
        end else case (state)
            IDLE: begin
                if (blk_start) begin
                    blk_ready <= 0; idx <= 0; hc <= 3'b001; fbs_r <= fb_shift;
                    state <= P_ISSUE;
                end else if (smp_req && blk_ready) begin
                    idx <= 0; outacc <= 0; state <= S_OP;
                end
            end
            // ---- block preparation: one operator at a time
            P_ISSUE: begin
                ex    <= level_in[32*idx +: 32] - (32'sd14 <<< 24);
                ev_in <= 1;
                state <= P_WAIT;
            end
            P_WAIT: if (ev) begin
                g1 = gout[idx];
                g2 = {1'b0, ey};
                add_e = flags[2];
                m_e = 2'd0;
                if (g1 >= LEVEL_THRESH || g2 >= LEVEL_THRESH) begin
                    if (!hc[flags[1:0]]) add_e = 1'b0;
                    if (flags[5:4] == 2'd0 || !hc[flags[5:4]])
                        m_e = (flags[7:6] == 2'b11 && fbs_r < 5'd16) ? 2'd3 : 2'd1;
                    else
                        m_e = 2'd2;
                    hc[flags[1:0]] <= 1'b1;
                end else if (!flags[2])
                    hc[flags[1:0]] <= 1'b0;
                mode[idx] <= m_e;
                addf[idx] <= add_e;
                inb[idx]  <= flags[5:4];
                outb[idx] <= flags[1:0];
                gcur[idx] <= g1[27:0];
                dg[idx]   <= (g2 - g1 + 32'sd32) >>> 6;
                gout[idx] <= g2;
                frq[idx]  <= freq[32*idx +: 32];
                if (idx == 3'd5) begin blk_ready <= 1; state <= IDLE; end
                else begin idx <= idx + 3'd1; state <= P_ISSUE; end
            end
            // ---- one sample: operators in order
            S_OP: begin
                if (mode[idx] == 2'd0) begin
                    phase[idx] <= phase[idx] + frq[idx];
                    if (idx == 3'd5) state <= S_DONE; else idx <= idx + 3'd1;
                end else begin
                    gcur[idx] <= gcur[idx] + dg[idx];
                    modin = (mode[idx] == 2'd2) ? ((inb[idx] == 2'd1) ? bus1 : bus2)
                          : (mode[idx] == 2'd3) ? scaled_fb : 32'sd0;
                    sph   <= phase[idx] + modin;
                    sv_in <= 1;
                    state <= S_WAIT;
                end
            end
            S_WAIT: if (sv) begin
                if (PIPE[0]) begin ma <= sy[25:0]; mb <= gcur[idx]; state <= S_MUL; end
                else accumulate;
            end
            S_MUL: begin prod_r <= prod_m; state <= S_ACC; end
            S_ACC: accumulate;
            S_DONE: begin
                smp_out <= outacc; smp_valid <= 1; state <= IDLE;
            end
            default: state <= IDLE;
        endcase
    end
endmodule
