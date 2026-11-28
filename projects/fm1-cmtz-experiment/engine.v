// Experimental streaming MSFA operator. CMTZ is used for three independent
// byte sums in F_521; carry reconstruction yields exact modulo-2^24 phase.
// Native variant has identical register boundaries and operator scheduling.
module fm_stream_op #(parameter VW=5, USE_CMTZ=1) (
    input clk, input in_valid,
    input [23:0] phase, mod_phase,
    input signed [27:0] gain,
    input [VW-1:0] tag,
    output reg out_valid=0,
    output signed [31:0] sample,
    output reg [VW-1:0] out_tag
);
    wire phase_valid;
    wire [23:0] sum_phase;
    generate if (USE_CMTZ) begin: algebra
        wire [9:0] s0,s1,s2;
        cmtz_phase_bytes u (.clk(clk), .in_valid(in_valid), .out_valid(phase_valid),
            .in_embed_0({2'b0,phase[7:0]}), .in_embed_1({2'b0,mod_phase[7:0]}),
            .in_embed_2({2'b0,phase[15:8]}), .in_embed_3({2'b0,mod_phase[15:8]}),
            .in_embed_4({2'b0,phase[23:16]}), .in_embed_5({2'b0,mod_phase[23:16]}),
            .out_lo(s0), .out_mid(s1), .out_hi(s2));
        wire [9:0] m = s1 + {9'b0,s0[8]};
        wire [9:0] h = s2 + {9'b0,m[8]};
        assign sum_phase = {h[7:0],m[7:0],s0[7:0]};
    end else begin: native
        reg [23:0] s;
        reg valid=0;
        always @(posedge clk) begin
            s <= phase + mod_phase;
            valid <= in_valid;
        end
        assign sum_phase=s;
        assign phase_valid=valid;
    end endgenerate

    reg signed [27:0] g0, gp[0:3];
    reg [VW-1:0] t0, tp[0:3];
    integer j;
    // Align metadata with the generated 1-stage phase graph and the existing
    // four-stage MSFA sine pipeline (PIPE=1).
    always @(posedge clk) begin
        g0 <= gain; t0 <= tag;
        gp[0] <= g0; tp[0] <= t0;
        for(j=1;j<4;j=j+1) begin
            gp[j] <= gp[j-1]; tp[j] <= tp[j-1];
        end
    end
    wire sv;
    wire signed [31:0] sy;
    msfa_sin #(.PIPE(1)) sin_u (.clk(clk),.in_valid(phase_valid),
        .phase({8'b0,sum_phase}),.out_valid(sv),.y(sy));
    reg signed [53:0] product;
    always @(posedge clk) begin
        product <= $signed(sy[25:0]) * $signed(gp[3]);
        out_tag <= tp[3];
        out_valid <= sv;
    end
    assign sample = product >>> 24;
endmodule

// One six-operator serial cascade per voice, constant gain, no feedback or
// envelopes. Operator-major scheduling issues V contexts on consecutive
// clocks, drains, then advances to the next operator. This is a controlled
// six-active-operator benchmark, not a replacement for all 32 DX7 algorithms.
module fm_stream_engine #(parameter V=32, VW=$clog2(V), USE_CMTZ=1) (
    input clk, input start,
    output reg busy=0,
    output reg frame_done=0,
    output reg [15:0] frame_cycles=0,
    output wire sample_valid,
    output wire [VW-1:0] sample_tag,
    output wire signed [31:0] sample
);
    localparam AW=$clog2(6*V);
    reg [23:0] phases[0:6*V-1];
    reg [23:0] mods[0:V-1];
    reg [2:0] op=0;
    reg [VW-1:0] voice=0;
    reg issuing=0;
    reg [15:0] cycles=0;
    integer i;
    initial for(i=0;i<6*V;i=i+1) phases[i]=0;
    wire issue=busy && issuing;
    wire [AW-1:0] addr=op*V+voice;
    wire [23:0] voice24={{(24-VW){1'b0}},voice};
    wire [27:0] voice28={{(28-VW){1'b0}},voice};
    wire [23:0] step_base=24'd120000+(voice24<<10);
    wire [23:0] step=(op==1 || op==4) ? (step_base<<1) :
                     (op==2 || op==5) ? (step_base<<2) : step_base;
    wire signed [27:0] gain=(op==5) ? 28'sd4194304 :
                             (28'sd2097152+(voice28<<15));
    reg issue_q=0;
    reg [AW-1:0] addr_q;
    reg [VW-1:0] tag_q;
    reg [23:0] phase_q, mod_q, step_q;
    reg signed [27:0] gain_q;
    always @(posedge clk) begin
        issue_q <= issue;
        if(issue) begin
            phase_q <= phases[addr];
            mod_q <= op==0 ? 24'b0 : mods[voice];
            addr_q <= addr; tag_q <= voice;
            step_q <= step; gain_q <= gain;
        end
        if(issue_q) phases[addr_q] <= phase_q + step_q;
    end
    wire out_valid;
    fm_stream_op #(.VW(VW),.USE_CMTZ(USE_CMTZ)) lane (
        .clk(clk),.in_valid(issue_q),.phase(phase_q),.mod_phase(mod_q),
        .gain(gain_q),.tag(tag_q),.out_valid(out_valid),
        .sample(sample),.out_tag(sample_tag));
    assign sample_valid=out_valid && op==5;
    always @(posedge clk) begin
        frame_done <= 0;
        if(busy) cycles <= cycles+1'b1;
        if(start && !busy) begin
            busy <= 1; issuing <= 1; op <= 0; voice <= 0; cycles <= 0;
        end
        if(issue) begin
            if(voice==V-1) issuing <= 0;
            else voice <= voice+1'b1;
        end
        if(out_valid) begin
            mods[sample_tag] <= sample[23:0];
            if(sample_tag==V-1) begin
                if(op==5) begin
                    busy <= 0; frame_done <= 1; frame_cycles <= cycles+1'b1;
                end else begin
                    op <= op+1'b1; voice <= 0; issuing <= 1;
                end
            end
        end
    end
endmodule

// Independent expected-value ROM generated by prepare.py using msfa_model.
// Compare every final voice sample at full engine rate, including tag order.
// No UART dependency for the pass indication.
module fm_stream_bist #(parameter V=32, FRAMES=64, USE_CMTZ=1, DEADLINE=562,
                        VW=$clog2(V), AW=$clog2(V*FRAMES)) (
    input clk, output [5:0] leds, output tx
);
    reg [15:0] launched=0, checked=0, errors=0, max_cycles=0;
    reg done=0, overrun=0;
    wire busy, frame_done, valid;
    wire [15:0] frame_cycles;
    wire [VW-1:0] tag;
    wire signed [31:0] sample;
    wire start=!busy && launched<FRAMES;
    fm_stream_engine #(.V(V),.USE_CMTZ(USE_CMTZ)) engine (
        .clk(clk),.start(start),.busy(busy),.frame_done(frame_done),
        .frame_cycles(frame_cycles),.sample_valid(valid),
        .sample_tag(tag),.sample(sample));
    reg [AW-1:0] address=0;
    wire [31:0] expected;
    // The address is gated with ~done only to put a LUT between the address registers and the block RAM address pins:
    // with a direct register-to-pin path nextpnr reports a hold violation at some sizes (V=16). Checking has stopped
    // by the time `done` rises, so the masked address is never used.
    fm_expected_rom rom (.clk(clk),.addr(address & {AW{~done}}),.data(expected));
    reg pending=0, tag_bad=0;
    reg [31:0] got;
    reg [15:0] first_index=0, first_got=0, first_expected=0;
    always @(posedge clk) begin
        if(start) launched <= launched+1'b1;
        if(frame_done) begin
            if(frame_cycles>max_cycles) max_cycles <= frame_cycles;
            if(frame_cycles+1>DEADLINE) overrun <= 1;    // frame_cycles+1 includes the restart cycle; 562 = 27 MHz / 48 kHz
        end
        pending <= valid;
        if(valid) begin
            got <= sample;
            tag_bad <= tag !== address[VW-1:0];
            address <= address+1'b1;
        end
        if(pending && !done) begin
            checked <= checked+1'b1;
            // !== so that an unknown (X) sample or tag counts as an error: with != the comparison is X and the if is skipped
            if(got!==expected || tag_bad!==1'b0) begin
                if(errors==0) begin
                    first_index <= checked;
                    first_got <= got[15:0]; first_expected <= expected[15:0];
                end
                errors <= errors+1'b1;
            end
            if(checked==V*FRAMES-1) done <= 1;
        end
    end
    bist_uart #(.DIV(234)) report (.clk(clk),.done(done),.nbad(errors),
        .mi0(first_index),.mg0(first_got),.me0(first_expected),
        .mi1(max_cycles),.mg1(checked),.me1({15'b0,overrun}),
        .mi2(16'd0),.mg2(16'd0),.me2(16'd0),.tx(tx));
    assign leds=~{overrun,errors!=0,done && errors==0 && !overrun,done,busy,1'b1};
endmodule
