`timescale 1ns/1ps
// Checks msfa_op against 80 blocks (64 samples each) from the reference model,
// including the linear gain ramp.  Blocks run back to back, and with a gap.
module msfa_op_tb;
    localparam NB = 80, BW = 4 + 64 + 64;
    reg clk = 0;
    always #5 clk = ~clk;

    reg [31:0] vec [0:NB*BW-1];
    reg        start = 0, in_valid = 0;
    reg [31:0] phase0 = 0, freq = 0, mod = 0;
    reg signed [26:0] g1 = 0, g2 = 0;
    wire       out_valid;
    wire signed [31:0] y;

    msfa_op dut (.clk(clk), .start(start), .phase0(phase0), .freq(freq), .g1(g1), .g2(g2),
                 .in_valid(in_valid), .mod(mod), .out_valid(out_valid), .y(y));

    integer b, i, errors = 0, got = 0;
    always @(posedge clk) if (out_valid) begin
        // got counts outputs over all blocks, 64 per block, in order
        if (y !== vec[(got / 64) * BW + 4 + 64 + (got % 64)]) begin
            if (errors < 5) $display("FAIL: block %0d sample %0d got=%h exp=%h", got / 64, got % 64, y, vec[(got / 64) * BW + 4 + 64 + (got % 64)]);
            errors = errors + 1;
        end
        got = got + 1;
    end

    initial begin
        $readmemh("tb_op_vec.hex", vec);
        repeat (4) @(negedge clk);
        for (b = 0; b < NB; b = b + 1) begin
            @(negedge clk);
            start = 1; in_valid = 0;
            phase0 = vec[b*BW]; freq = vec[b*BW+1]; g1 = vec[b*BW+2]; g2 = vec[b*BW+3];
            for (i = 0; i < 64; i = i + 1) begin
                @(negedge clk);
                start = 0; in_valid = 1; mod = vec[b*BW + 4 + i];
            end
            @(negedge clk); in_valid = 0; start = 0;
            if (b % 2) repeat (5) @(negedge clk);   // gap between some blocks
        end
        repeat (10) @(negedge clk);
        if (got !== NB * 64) begin $display("FAIL: got %0d outputs, expected %0d", got, NB * 64); errors = errors + 1; end
        if (errors == 0) $display("PASS: msfa_op, %0d samples (%0d blocks) bit-identical", got, NB);
        else             $display("FAIL: msfa_op, %0d errors", errors);
        $finish;
    end
endmodule
