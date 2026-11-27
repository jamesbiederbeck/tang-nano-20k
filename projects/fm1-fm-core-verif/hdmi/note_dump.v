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

    // Sample source: the real fm_note (a held FM note), gated on/off at fixed times, ticked at 48 kHz from the
    // pixel clock exactly as fm1_note_top does it.
    integer acc = 0, fa, fb, frames = 0, clocks = 0, n = 0;
    reg tick = 0, gate = 0;
    wire a_valid, missed;
    wire signed [15:0] a_s;
    always @(posedge clk) begin
        tick <= 0;
        if (acc + 48 >= 74250) begin acc = acc + 48 - 74250; tick <= 1; end else acc = acc + 48;
        if (clocks == 150000)  gate <= 1;      // note on  (~2 ms)
        if (clocks == 1700000) gate <= 0;      // note off (~23 ms)
        if (clocks == 1900000) gate <= 1;      // on again (~26 ms)
    end
    reg [1:0] depth = 1;
    always @(posedge clk) begin if (clocks == 1000000) depth <= 3; if (clocks == 1500000) depth <= 0; end
    fm_note note (.clk(clk), .tick(tick), .gate(gate), .depth(depth), .a_valid(a_valid), .a_s(a_s), .missed(missed));
    always @(posedge clk) if (a_valid) begin
        $fdisplay(fa, "%0d %0d %0d", n, a_s, a_s); n = n + 1;
    end

    wire [9:0] s0, s1, s2; wire [10:0] xo; wire [9:0] yo;
    hdmi_audio_core #(.D3_MODE(D3_MODE)) dut (.clk(clk), .x(x), .y(y), .de(de), .hsync(hsync), .vsync(vsync),
        .rgb(24'h204060), .a_valid(a_valid), .a_l(a_s), .a_r(a_s), .sym0(s0), .sym1(s1), .sym2(s2), .xo(xo), .yo(yo));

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
            if (frames == FRAMES + 1) begin $fclose(fb); $fclose(fa); $display("note_dump: %0d samples fed, missed=%0d", n, missed); $finish; end
        end
    end
endmodule
