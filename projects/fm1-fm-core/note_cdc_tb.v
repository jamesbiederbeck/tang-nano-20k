`timescale 1ns/1ps
// note_cdc alone: 3000 random samples from a 27 MHz clock to a 74.25 MHz clock, one per 562 or 563 cycles
// (the real spacing), at a drifting phase.  Every sample must come out once, in order, unchanged.
module note_cdc_tb;
    reg ca = 0, cb = 0;
    always #18.5185 ca = ~ca;
    always #6.734   cb = ~cb;
    reg av = 0; reg signed [15:0] as = 0;
    wire bv; wire signed [15:0] bs;
    note_cdc dut (.clk_a(ca), .a_valid(av), .a_s(as), .clk_b(cb), .b_valid(bv), .b_s(bs));
    reg signed [15:0] sent [0:3999]; integer ns = 0, nr = 0, errors = 0, i, gap;
    initial begin
        repeat (20) @(posedge ca);
        for (i = 0; i < 3000; i = i + 1) begin
            @(posedge ca); av <= 1; as <= $random; sent[ns] = $random; as <= sent[ns]; ns = ns + 1;
            @(posedge ca); av <= 0;
            gap = 560 + ($random & 1);
            repeat (gap) @(posedge ca);
        end
        repeat (50) @(posedge cb);
        if (nr == 3000 && errors == 0) $display("PASS: note_cdc, 3000 samples, all delivered once, in order");
        else $display("FAIL: note_cdc, received %0d of 3000, %0d wrong", nr, errors);
        $finish;
    end
    always @(posedge cb) if (bv) begin
        if (nr < 4000 && bs !== sent[nr]) errors = errors + 1;
        nr = nr + 1;
    end
endmodule
