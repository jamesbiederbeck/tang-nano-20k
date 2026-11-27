`timescale 1ns/1ps
// Checks msfa_sin against 8013 vectors from the reference model (which is
// bit-identical to the real msfa C++).  Two passes: back to back, then with
// bubbles, to test the valid pipeline.  Prints PASS or FAIL.
module msfa_sin_tb;
    parameter PIPE = 0;
    localparam NV = 8013;
    reg clk = 0;
    always #5 clk = ~clk;

    reg [31:0] vin  [0:NV-1];
    reg [31:0] vexp [0:NV-1];
    reg        in_valid = 0;
    reg [31:0] phase = 0;
    wire       out_valid;
    wire signed [31:0] y;

    msfa_sin #(.PIPE(PIPE)) dut (.clk(clk), .in_valid(in_valid), .phase(phase), .out_valid(out_valid), .y(y));

    integer i, pass, errors = 0, got = 0, expect_n;
    // checker: results come out in order
    always @(posedge clk) if (out_valid) begin
        if (y !== vexp[got % NV]) begin
            if (errors < 5) $display("FAIL: pass %0d idx %0d in=%h got=%h exp=%h", pass, got % NV, vin[got % NV], y, vexp[got % NV]);
            errors = errors + 1;
        end
        got = got + 1;
    end

    initial begin
        $readmemh("tb_sin_in.hex", vin);
        $readmemh("tb_sin_exp.hex", vexp);
        repeat (4) @(negedge clk);
        for (pass = 0; pass < 2; pass = pass + 1) begin
            for (i = 0; i < NV; i = i + 1) begin
                @(negedge clk);
                phase = vin[i]; in_valid = 1;
                if (pass == 1 && (i % 3) == 2) begin   // bubbles
                    @(negedge clk); in_valid = 0; phase = 32'hDEADBEEF;
                end
            end
            @(negedge clk); in_valid = 0;
        end
        repeat (8) @(negedge clk);
        if (got !== 2 * NV) begin
            $display("FAIL: got %0d results, expected %0d", got, 2 * NV); errors = errors + 1;
        end
        if (errors == 0) $display("PASS: msfa_sin, %0d results bit-identical", got);
        else             $display("FAIL: msfa_sin, %0d errors", errors);
        $finish;
    end
endmodule
