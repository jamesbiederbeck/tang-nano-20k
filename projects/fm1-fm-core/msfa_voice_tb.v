`timescale 1ns/1ps
// msfa_voice against the reference model: 192 cases (all 32 algorithms x 6
// random parameter sets, incl. feedback), 6 blocks x 64 samples each, state
// carried across blocks (phase, ramped gain, feedback).  Prints PASS or FAIL.
module msfa_voice_tb;
    parameter PIPE = 0;
    localparam NC = 192, CW = 2 + 18 + 6*70;
    reg clk = 0;
    always #5 clk = ~clk;

    reg [31:0] vec [0:NC*CW-1];
    reg         init = 0, blk_start = 0, smp_req = 0;
    reg [191:0] init_phase = 0, init_gain = 0, level_in = 0, freq = 0;
    reg [4:0]   alg = 0, fb_shift = 0;
    wire        blk_ready, smp_valid;
    wire signed [31:0] smp_out;

    msfa_voice #(.PIPE(PIPE)) dut (.clk(clk), .init(init), .init_phase(init_phase), .init_gain(init_gain),
                    .blk_start(blk_start), .alg(alg), .fb_shift(fb_shift), .level_in(level_in),
                    .freq(freq), .smp_req(smp_req), .blk_ready(blk_ready),
                    .smp_valid(smp_valid), .smp_out(smp_out));

    integer c, b, i, s, base, errors = 0, checked = 0, bad_cases = 0, case_err;

    initial begin
        $readmemh("tb_voice_vec.hex", vec);
        repeat (4) @(negedge clk);
        for (c = 0; c < NC; c = c + 1) begin
            base = c * CW; case_err = 0;
            alg = vec[base]; fb_shift = vec[base+1];
            for (i = 0; i < 6; i = i + 1) begin
                init_gain [32*i +: 32] = vec[base+2+3*i];
                freq      [32*i +: 32] = vec[base+2+3*i+1];
                init_phase[32*i +: 32] = vec[base+2+3*i+2];
            end
            @(negedge clk); init = 1; @(negedge clk); init = 0;
            for (b = 0; b < 6; b = b + 1) begin
                for (i = 0; i < 6; i = i + 1) level_in[32*i +: 32] = vec[base+20+b*70+i];
                @(negedge clk); blk_start = 1; @(negedge clk); blk_start = 0;
                while (!blk_ready) @(negedge clk);
                for (s = 0; s < 64; s = s + 1) begin
                    @(negedge clk); smp_req = 1; @(negedge clk); smp_req = 0;
                    while (!smp_valid) @(negedge clk);
                    checked = checked + 1;
                    if (smp_out !== vec[base+20+b*70+6+s]) begin
                        if (errors < 5) $display("FAIL: case %0d (alg %0d fb %0d) block %0d sample %0d got=%h exp=%h",
                                                 c, alg+1, fb_shift, b, s, smp_out, vec[base+20+b*70+6+s]);
                        errors = errors + 1; case_err = case_err + 1;
                    end
                end
            end
            if (case_err) bad_cases = bad_cases + 1;
        end
        if (errors == 0) $display("PASS: msfa_voice, %0d samples, %0d cases (all 32 algorithms) bit-identical", checked, NC);
        else             $display("FAIL: msfa_voice, %0d errors in %0d cases", errors, bad_cases);
        $finish;
    end
endmodule
