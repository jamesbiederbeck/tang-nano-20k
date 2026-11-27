`timescale 1ns/1ps
// Checks msfa_exp2 against 8007 vectors from the reference model, over the
// range the C code defines (x>>24 in [-25, 6]).  Back to back, then bubbles.
module msfa_exp2_tb;
    parameter PIPE = 0;
    localparam NV = 8007;
    reg clk = 0;
    always #5 clk = ~clk;

    reg [31:0] vin  [0:NV-1];
    reg [31:0] vexp [0:NV-1];
    reg        in_valid = 0;
    reg signed [31:0] x = 0;
    wire       out_valid;
    wire [30:0] y;

    msfa_exp2 #(.PIPE(PIPE)) dut (.clk(clk), .in_valid(in_valid), .x(x), .out_valid(out_valid), .y(y));

    integer i, pass, errors = 0, got = 0;
    always @(posedge clk) if (out_valid) begin
        if ({1'b0, y} !== vexp[got % NV]) begin
            if (errors < 5) $display("FAIL: pass %0d idx %0d in=%h got=%h exp=%h", pass, got % NV, vin[got % NV], y, vexp[got % NV]);
            errors = errors + 1;
        end
        got = got + 1;
    end

    initial begin
        $readmemh("tb_exp2_in.hex", vin);
        $readmemh("tb_exp2_exp.hex", vexp);
        repeat (4) @(negedge clk);
        for (pass = 0; pass < 2; pass = pass + 1) begin
            for (i = 0; i < NV; i = i + 1) begin
                @(negedge clk);
                x = vin[i]; in_valid = 1;
                if (pass == 1 && (i % 3) == 2) begin
                    @(negedge clk); in_valid = 0; x = 32'h12345678;
                end
            end
            @(negedge clk); in_valid = 0;
        end
        repeat (8) @(negedge clk);
        if (got !== 2 * NV) begin
            $display("FAIL: got %0d results, expected %0d", got, 2 * NV); errors = errors + 1;
        end
        if (errors == 0) $display("PASS: msfa_exp2, %0d results bit-identical", got);
        else             $display("FAIL: msfa_exp2, %0d errors", errors);
        $finish;
    end
endmodule
