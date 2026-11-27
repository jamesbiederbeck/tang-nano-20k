`timescale 1ns/1ps
// The real chain of fm1_note_top without the chip primitives: note_src on a 27 MHz clock, note_cdc, and the
// HDMI core on a 74.25 MHz clock.  Runs 2 video frames and writes:
//   my_stream.bin   per pixel: x, y, three TMDS symbols (as core_dump.v)            -> check_my_stream.py
//   my_samples.txt  "n l r" for every sample that enters the HDMI core (after the crossing)
//   note27_src.txt  the note_src output (before the crossing) in the format model/check_note.py reads
module note27_dump;
    parameter FRAMES = 2;
    reg clk27 = 0, pclk = 0;
    always #18.5185 clk27 = ~clk27;
    always #6.734   pclk  = ~pclk;

    // ---- control: gate and depth change mid-block (blocks are 64 ticks = 1.333 ms)
    reg gate = 0; reg [1:0] depth = 1;
    integer fa, fb, fs, frames = 0, clocks = 0, n = 0, ns = 0;
    wire src_tick = src.tick;
    integer ticks = 0;
    always @(posedge clk27) if (src_tick) ticks <= ticks + 1;
    initial begin
        fs = $fopen("note27_src.txt", "w");
        $fdisplay(fs, "P %0d %0d %0d %0d", src.note.LEVEL_C, src.note.LEVEL_M1, src.note.LEVEL_M2, src.note.LEVEL_M3);
        $fdisplay(fs, "D 0 %0d", depth);
        #3330000;  gate = 1;   $fdisplay(fs, "G %0d 1", ticks);      // 3.33 ms: on
        #6000000;  depth = 2;  $fdisplay(fs, "D %0d 2", ticks);      // 9.33 ms
        #6000000;  depth = 3;  $fdisplay(fs, "D %0d 3", ticks);      // 15.33 ms
        #4000000;  depth = 0;  $fdisplay(fs, "D %0d 0", ticks);      // 19.33 ms: sine
        #4000000;  depth = 1;  $fdisplay(fs, "D %0d 1", ticks);      // 23.33 ms
        #4000000;  gate = 0;   $fdisplay(fs, "G %0d 0", ticks);      // 27.33 ms: off
        #3000000;  gate = 1;   $fdisplay(fs, "G %0d 1", ticks);      // 30.33 ms: on again
    end

    // ---- the chain
    wire        a_valid27, missed;
    wire signed [15:0] a_s27;
    note_src src (.clk(clk27), .gate(gate), .depth(depth), .a_valid(a_valid27), .a_s(a_s27), .missed(missed));
    always @(posedge clk27) if (a_valid27) $fdisplay(fs, "S %0d", a_s27);

    wire        a_valid;
    wire signed [15:0] a_s;
    note_cdc cdc (.clk_a(clk27), .a_valid(a_valid27), .a_s(a_s27), .clk_b(pclk), .b_valid(a_valid), .b_s(a_s));
    always @(posedge pclk) if (a_valid) begin $fdisplay(fa, "%0d %0d %0d", n, a_s, a_s); n = n + 1; end

    wire [10:0] x; wire [9:0] y; wire de, hsync, vsync, frame_start;
    video_timing t (.clk(pclk), .x(x), .y(y), .de(de), .hsync(hsync), .vsync(vsync), .frame_start(frame_start));
    wire [9:0] s0, s1, s2; wire [10:0] xo; wire [9:0] yo;
    hdmi_audio_core dut (.clk(pclk), .x(x), .y(y), .de(de), .hsync(hsync), .vsync(vsync),
        .rgb(24'h204060), .a_valid(a_valid), .a_l(a_s), .a_r(a_s), .sym0(s0), .sym1(s1), .sym2(s2), .xo(xo), .yo(yo));

    initial begin
        fa = $fopen("my_samples.txt", "w");
        fb = $fopen("my_stream.bin", "wb");
    end
    always @(posedge pclk) begin
        clocks = clocks + 1;
        if (clocks > 4) $fwrite(fb, "%c%c%c%c%c%c%c%c%c%c", xo[7:0], {5'b0, xo[10:8]}, yo[7:0], {6'b0, yo[9:8]},
                                s0[7:0], {6'b0, s0[9:8]}, s1[7:0], {6'b0, s1[9:8]}, s2[7:0], {6'b0, s2[9:8]});
        if (frame_start) begin
            frames = frames + 1;
            if (frames == FRAMES + 1) begin
                $fclose(fb); $fclose(fa); $fclose(fs);
                $display("note27_dump: %0d samples into the HDMI core, missed=%0d", n, missed); $finish;
            end
        end
    end
endmodule
