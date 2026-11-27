`timescale 1ns/1ps
// bist_uart with fixed values: decode the serial line and compare it with the expected text (two lines).
module bist_uart_tb;
    reg clk = 0; always #5 clk = ~clk;
    wire tx;
    bist_uart #(.DIV(20)) dut (.clk(clk), .done(1'b1), .nbad(16'h0003),
        .mi0(16'h0123), .mg0(16'hFFFE), .me0(16'h0001), .mi1(16'h0abc), .mg1(16'h8000), .me1(16'h7fff),
        .mi2(16'h1fff), .mg2(16'h00ff), .me2(16'hff00), .tx(tx));
    reg [8*74-1:0] got = 0; integer n = 0, i, errors = 0;
    reg [7:0] b;
    localparam [8*72-1:0] EXP = "N=0003 a=0123 b=fffe c=0001 d=0abc e=8000 f=7fff g=1fff h=00ff i=ff00 \015\012";
    initial begin
        for (n = 0; n < 144; n = n + 1) begin
            wait (!tx); #300;   // falling edge of the start bit, then to the middle of data bit 0 (bit = 200 ns)
            for (i = 0; i < 8; i = i + 1) begin b[i] = tx; #200; end
            if (n < 72 && b !== EXP[8*(71-n) +: 8]) begin errors = errors + 1; if (errors < 4) $display("char %0d: got %02x expected %02x", n, b, EXP[8*(71-n) +: 8]); end
            if (n >= 72 && b !== EXP[8*(143-n) +: 8]) begin errors = errors + 1; if (errors < 4) $display("2nd line char %0d: got %02x", n-72, b); end
        end
        if (errors == 0) $display("PASS: bist_uart sends two identical, correct lines"); else $display("FAIL: bist_uart, %0d wrong characters", errors);
        $finish;
    end
    initial begin #20000000; $display("FAIL: bist_uart timeout"); $finish; end
endmodule
