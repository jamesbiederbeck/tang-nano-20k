// Wrapper around the reference hdl-util/hdmi core (720p60, 48 kHz 16-bit audio) that
// exposes the 3 TMDS symbols it produces each pixel.
module ref_top (
    input  logic        clk_pixel,
    input  logic        clk_audio,
    input  logic        reset,
    input  logic [15:0] audio_l,
    input  logic [15:0] audio_r,
    output logic [9:0]  s0, s1, s2
);
    logic [15:0] aw [1:0];
    assign aw[0] = audio_l;
    assign aw[1] = audio_r;
    logic [10:0] cx, fw, sw;
    logic [9:0]  cy, fh, sh;
    logic [2:0]  tmds;
    logic        tmds_clock;
    hdmi #(.VIDEO_ID_CODE(4), .VIDEO_REFRESH_RATE(60), .AUDIO_RATE(48000), .AUDIO_BIT_WIDTH(16))
        dut (.clk_pixel_x5(clk_pixel), .clk_pixel(clk_pixel), .clk_audio(clk_audio), .reset(reset),
             .rgb(24'h204060), .audio_sample_word(aw), .tmds(tmds), .tmds_clock(tmds_clock),
             .cx(cx), .cy(cy), .frame_width(fw), .frame_height(fh), .screen_width(sw), .screen_height(sh));
    assign s0 = dut.tmds_internal[0];
    assign s1 = dut.tmds_internal[1];
    assign s2 = dut.tmds_internal[2];
endmodule
