`timescale 1ns/1ps
// Runs hdmi_audio_core for 2 video frames with a known audio sample stream and dumps, per pixel,
// the position and the three TMDS symbols (10 bytes: x, y, s0, s1, s2 as 16-bit little endian) to
// my_stream.bin, and the samples fed in to my_samples.txt.  Judged by check_my_stream.py.
module core_dump;
    parameter D3_MODE = 0;
    parameter FRAMES = 2;
    parameter BURST = 1;
    reg clk = 0;
    always #6.734 clk = ~clk;
    wire [10:0] x; wire [9:0] y; wire de, hsync, vsync, frame_start;
    video_timing t (.clk(clk), .x(x), .y(y), .de(de), .hsync(hsync), .vsync(vsync), .frame_start(frame_start));

    // Sample source: a 48 kHz stream whose delivery can be held back (BURST), so the core's FIFO builds up
    // and sample packets carry 4 samples; without a burst every packet carries only 1 or 2.
    integer acc = 0, n = 0, fa, fb, frames = 0, clocks = 0;
    reg a_valid = 0;
    reg signed [15:0] a_l = 0, a_r = 0;
    integer lv, rv;
    integer ql [0:63]; integer qr [0:63]; integer qh = 0, qt = 0, rel = 0;    // queue of generated samples
    wire hold = (BURST != 0) && (y >= 100) && (y < 110);             // lines 100..109: hold samples back
    always @(posedge clk) begin
        a_valid <= 0;
        rel = rel + 1;
        acc = acc + 48;
        if (acc >= 74250) begin                                       // a 48 kHz sample is generated
            acc = acc - 74250;
            lv = (n * 7919) % 61000 - 30500;
            rv = (n * 104729) % 52000 - 26000;
            if (n % 97 == 0) lv = -32768;
            if (n % 89 == 0) rv = 32767;
            ql[qt % 64] = lv; qr[qt % 64] = rv; qt = qt + 1; n = n + 1;
        end
        if (qh != qt && !hold && (BURST == 0 || (rel % 12) == 0)) begin   // deliver (fast after a hold)
            a_l <= ql[qh % 64]; a_r <= qr[qh % 64]; a_valid <= 1;
            $fdisplay(fa, "%0d %0d %0d", qh, ql[qh % 64], qr[qh % 64]);
            qh = qh + 1;
        end
    end

    wire [9:0] s0, s1, s2; wire [10:0] xo; wire [9:0] yo;
    hdmi_audio_core #(.D3_MODE(D3_MODE)) dut (.clk(clk), .x(x), .y(y), .de(de), .hsync(hsync), .vsync(vsync),
        .rgb(24'h204060), .a_valid(a_valid), .a_l(a_l), .a_r(a_r), .sym0(s0), .sym1(s1), .sym2(s2), .xo(xo), .yo(yo));

    initial begin
        fa = $fopen("my_samples.txt", "w");
        fb = $fopen("my_stream.bin", "wb");
    end
    always @(posedge clk) begin
        clocks = clocks + 1;
        if (clocks > 4) $fwrite(fb, "%c%c%c%c%c%c%c%c%c%c", xo[7:0], {5'b0, xo[10:8]}, yo[7:0], {6'b0, yo[9:8]},
                                s0[7:0], {6'b0, s0[9:8]}, s1[7:0], {6'b0, s1[9:8]}, s2[7:0], {6'b0, s2[9:8]});
        if (frame_start) begin
            frames = frames + 1;
            if (frames == FRAMES + 1) begin $fclose(fb); $fclose(fa); $finish; end
        end
    end
endmodule
