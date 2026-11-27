`timescale 1ns/1ps
// Decodes the I2S stream from fm1_tone_top (as the amplifier would: sample on
// BCLK rising edges, a WS edge marks the slot before the MSB) and checks the
// samples against the reference model: 150 consecutive frames, both channels.
module fm1_tone_top_tb;
    reg clk = 0;
    always #18.5 clk = ~clk;                 // ~27 MHz
    wire bclk, lrck, din, pa_en;
    wire [5:0] leds;
    fm1_tone_top dut (.clk(clk), .bclk(bclk), .lrck(lrck), .din(din), .pa_en(pa_en), .leds(leds));

    reg [15:0] expv [0:191];
    reg [15:0] lw [0:255];
    reg [15:0] rw [0:255];
    integer nl = 0, nr = 0, cnt = 0, i, j, errors = 0;
    reg ws_prev = 1, collecting = 0, chan = 0;
    reg [15:0] sh = 0;

    always @(posedge bclk) begin
        if (lrck !== ws_prev) begin          // slot boundary: next 16 bits are data
            collecting = 1; cnt = 0; chan = lrck; sh = 0;
        end else if (collecting) begin
            sh = {sh[14:0], din}; cnt = cnt + 1;
            if (cnt == 16) begin
                collecting = 0;
                if (chan == 0) begin if (nl < 256) lw[nl] = sh; nl = nl + 1; end
                else           begin if (nr < 256) rw[nr] = sh; nr = nr + 1; end
            end
        end
        ws_prev = lrck;
    end

    initial begin
        $readmemh("tb_tone_exp.hex", expv);
        #4_500_000;                          // 4.5 ms is ~190 frames
        j = -1;
        for (i = 0; i < nl && j < 0; i = i + 1) if (lw[i] !== 16'h0000) j = i;
        if (j < 0) begin $display("FAIL: no nonzero samples received (%0d left words)", nl); errors = errors + 1; end
        else if (nl - j < 150) begin $display("FAIL: only %0d samples after start", nl - j); errors = errors + 1; end
        else begin
            for (i = 0; i < 150; i = i + 1) begin
                if (lw[j+i] !== expv[i]) begin
                    if (errors < 5) $display("FAIL: left frame %0d got=%h exp=%h", i, lw[j+i], expv[i]);
                    errors = errors + 1;
                end
                if (rw[j+i] !== lw[j+i]) begin
                    if (errors < 5) $display("FAIL: right != left at frame %0d", i);
                    errors = errors + 1;
                end
            end
        end
        if (pa_en !== 1'b1) begin $display("FAIL: pa_en not high"); errors = errors + 1; end
        if (errors == 0) $display("PASS: fm1_tone_top, 150 I2S frames match the model (first at word %0d)", j);
        else             $display("FAIL: fm1_tone_top, %0d errors", errors);
        $finish;
    end
endmodule
