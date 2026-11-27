`timescale 1ns/1ps
// bist_core in simulation, ticks every ~100 clocks instead of 1547.  Prints PASS/FAIL.
module bist_core_tb;
    reg clk = 0;
    always #5 clk = ~clk;
    wire done, bad; wire [15:0] nbad;
    bist_core #(.TICK_M(720)) dut (.clk(clk), .done(done), .bad(bad), .nbad(nbad));  // the detail outputs are left open
    initial begin
        wait (done);
        repeat (10) @(posedge clk);
        if (!bad) $display("PASS: bist_core, 8192 samples all match"); else $display("FAIL: bist_core, %0d mismatches", nbad);
        $finish;
    end
    initial begin #2000000000; $display("FAIL: bist_core never finished"); $finish; end
endmodule
