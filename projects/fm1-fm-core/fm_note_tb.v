`timescale 1ns/1ps
// fm_note with an impatient tick (every TICKP clocks instead of 1547), the gate toggled mid-block at known
// tick counts.  Writes the toggles ("G <tick count> <gate>") and every output sample ("S <value>") to
// note_samples.txt; model/check_note.py compares them against msfa_model.fmcore_render.
module fm_note_tb;
    parameter TICKP = 100;
    parameter NBLK  = 40;
    parameter [2:0] PIPE = 0;
    parameter signed [31:0] LC = 32'sd10 <<< 24;
    reg clk = 0;
    always #5 clk = ~clk;

    reg tick = 0, gate = 0;
    reg [1:0] depth = 1;
    wire a_valid, missed;
    wire signed [15:0] a_s;
    fm_note #(.LEVEL_C(LC), .PIPE(PIPE)) dut (.clk(clk), .tick(tick), .gate(gate), .depth(depth), .a_valid(a_valid), .a_s(a_s), .missed(missed));

    integer f, ti = 0, nsamp = 0, i, off = 0, doff = 0;
    reg nv = 0;
    reg [1:0] dn = 0;
    task toggle(input g); begin gate = g; $fdisplay(f, "G %0d %0d", ti, g); end endtask
    task setdepth(input [1:0] d); begin depth = d; $fdisplay(f, "D %0d %0d", ti, d); end endtask

    always @(posedge clk) if (a_valid) begin
        $fdisplay(f, "S %0d", a_s);
        nsamp = nsamp + 1;
    end

    initial begin
        f = $fopen("note_samples.txt", "w");
        $fdisplay(f, "P %0d %0d %0d %0d", LC, dut.LEVEL_M1, dut.LEVEL_M2, dut.LEVEL_M3);
        $fdisplay(f, "D 0 %0d", depth);
        repeat (TICKP) @(posedge clk);
        for (ti = 0; ti < NBLK * 64; ) begin
            @(posedge clk); tick <= 1; @(posedge clk); tick <= 0;
            ti = ti + 1;
            off = 0; doff = 0;
            case (ti)               // gate changes after this many ticks, mid-block
                150: toggle(1);     // on, picked up at block 3
                800: toggle(0);     // off, block 13
                1000: toggle(1);    // on again
                1100: toggle(0);    // a 2-block blip: on at block 16, off at block 18
                // changes a few clocks after a block's first tick, i.e. while the voice is preparing the
                // block: the block must still use the gate as it was at that tick
                1409: begin off = 8;  nv = 1; end
                1601: begin off = 14; nv = 0; end
                1793: begin off = 20; nv = 1; end
                1985: begin off = 24; nv = 0; end
                2177: begin off = 28; nv = 1; end
                2369: begin off = 34; nv = 0; end
            endcase
            case (ti)               // depth changes: mid-block, and during block preparation
                300: setdepth(2);
                500: setdepth(3);
                700: setdepth(0);
                900: setdepth(1);
                1473: begin doff = 10; dn = 2; end
                1665: begin doff = 16; dn = 3; end
                1857: begin doff = 22; dn = 1; end
                2049: begin doff = 26; dn = 2; end
                2241: begin doff = 32; dn = 3; end
            endcase
            if (doff != 0) begin repeat (doff) @(posedge clk); setdepth(dn); end
            if (off != 0) begin repeat (off) @(posedge clk); toggle(nv); end
            repeat (TICKP - 2 - off - doff) @(posedge clk);
        end
        repeat (TICKP) @(posedge clk);
        $fclose(f);
        $display("fm_note_tb: %0d samples, missed=%0d", nsamp, missed);
        $finish;
    end
endmodule
