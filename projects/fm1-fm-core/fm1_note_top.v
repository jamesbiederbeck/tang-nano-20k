// HDMI audio, one FM note: S1 (pin 88) toggles a held note on and off, S2 (pin 87) steps the FM depth
// (sine -> soft -> medium -> bright -> sine ...).  Starts silent, at 'soft'.
//   720p60 video (a solid colour) plus 48 kHz mono audio in the HDMI data islands, everything on the 74.25 MHz pixel
//   clock.  The voice runs with PIPE = 3 (register stages after the sine and voice multipliers): without them the
//   voice computed wrong samples on the chip at this clock (see EXPERIMENTS.md).
//   leds (active low): [0] PLL locked, [1] note on, [2] a sample tick arrived while the voice was busy
//   (should stay dark), [4:3] depth (0 = sine .. 3 = bright), [5] frame heartbeat
//   DEMO = 1 (fm1_notedemo_top) ignores the buttons and plays a fixed 10 second loop for recording: 1 s silence,
//   2 s each of sine, soft, medium, bright, then 1 s silence.
`ifdef SYNTHESIZE   // uses Gowin primitives the simulator does not have
module fm1_note_top #(parameter DEMO = 0) (
    input  wire       clk27,
    input  wire [1:0] btn,            // S1 (note), S2 (depth)
    output wire       tmds_clk_p,
    output wire       tmds_clk_n,
    output wire [2:0] tmds_d_p,
    output wire [2:0] tmds_d_n,
    output wire [5:0] leds
);
    // ---- clocks (same as projects/hdmi-test) ----
    wire fclk, lock, pclk;
    rPLL #(
        .FCLKIN("27"), .IDIV_SEL(3), .FBDIV_SEL(54), .ODIV_SEL(2), .DEVICE("GW2A-18C")
    ) pll (
        .CLKIN(clk27), .CLKFB(1'b0), .RESET(1'b0), .RESET_P(1'b0),
        .FBDSEL(6'b0), .IDSEL(6'b0), .ODSEL(6'b0),
        .PSDA(4'b0), .DUTYDA(4'b0), .FDLY(4'b0),
        .CLKOUT(fclk), .LOCK(lock), .CLKOUTP(), .CLKOUTD(), .CLKOUTD3()
    );
    CLKDIV #(.DIV_MODE("5")) pixel_div (.HCLKIN(fclk), .RESETN(lock), .CALIB(1'b0), .CLKOUT(pclk));

    // ---- video timing ----
    wire [10:0] x;
    wire [9:0]  y;
    wire        de, hsync, vsync, frame_start;
    video_timing timing (.clk(pclk), .x(x), .y(y), .de(de), .hsync(hsync), .vsync(vsync), .frame_start(frame_start));
    reg [7:0] frames = 0;
    always @(posedge pclk) if (frame_start) frames <= frames + 8'd1;

    // ---- buttons (or the demo loop), then the note ----
    wire press1, press2;
    button_pulse b1 (.clk(pclk), .raw(btn[0]), .pulse(press1));
    button_pulse b2 (.clk(pclk), .raw(btn[1]), .pulse(press2));
    reg       gate_b  = 0;
    reg [1:0] depth_b = 2'd1;
    always @(posedge pclk) begin
        if (press1) gate_b  <= ~gate_b;
        if (press2) depth_b <= depth_b + 2'd1;
    end
    reg [26:0] sec_cnt = 0;                      // demo loop: one step per second, ten steps
    reg [3:0]  sec = 0;
    always @(posedge pclk) begin
        if (sec_cnt == 27'd74_249_999) begin sec_cnt <= 0; sec <= (sec == 4'd9) ? 4'd0 : sec + 4'd1; end
        else sec_cnt <= sec_cnt + 27'd1;
    end
    wire       gate  = DEMO ? (sec >= 4'd1 && sec <= 4'd8) : gate_b;
    wire [1:0] depth = DEMO ? ((sec <= 4'd2) ? 2'd0 : (sec <= 4'd4) ? 2'd1 : (sec <= 4'd6) ? 2'd2 : 2'd3) : depth_b;

    wire               av, missed;
    wire signed [15:0] as;
    note_src #(.TICK_WRAP(74250), .PIPE(3'd3)) src (.clk(pclk), .gate(gate), .depth(depth), .a_valid(av), .a_s(as), .missed(missed));

    // ---- HDMI core: solid colour + audio ----
    wire [9:0] sym_b, sym_g, sym_r;
    wire [10:0] xo; wire [9:0] yo;
    hdmi_audio_core core (.clk(pclk), .x(x), .y(y), .de(de), .hsync(hsync), .vsync(vsync), .rgb(24'h101828),
                          .a_valid(av), .a_l(as), .a_r(as),
                          .sym0(sym_b), .sym1(sym_g), .sym2(sym_r), .xo(xo), .yo(yo));

    // ---- serializers and differential outputs (as in hdmi-test) ----
    wire [9:0] sym [0:3];
    assign sym[0] = sym_b;
    assign sym[1] = sym_g;
    assign sym[2] = sym_r;
    assign sym[3] = 10'b0000011111;           // clock channel
    wire [3:0] ser;
    genvar i;
    generate
        for (i = 0; i < 4; i = i + 1) begin : lane
            OSER10 #(.GSREN("false"), .LSREN("true")) oser (
                .Q(ser[i]), .FCLK(fclk), .PCLK(pclk), .RESET(~lock),
                .D0(sym[i][0]), .D1(sym[i][1]), .D2(sym[i][2]), .D3(sym[i][3]), .D4(sym[i][4]),
                .D5(sym[i][5]), .D6(sym[i][6]), .D7(sym[i][7]), .D8(sym[i][8]), .D9(sym[i][9])
            );
        end
    endgenerate
    TLVDS_OBUF ob_clk (.I(ser[3]), .O(tmds_clk_p),  .OB(tmds_clk_n));
    TLVDS_OBUF ob_d0  (.I(ser[0]), .O(tmds_d_p[0]), .OB(tmds_d_n[0]));
    TLVDS_OBUF ob_d1  (.I(ser[1]), .O(tmds_d_p[1]), .OB(tmds_d_n[1]));
    TLVDS_OBUF ob_d2  (.I(ser[2]), .O(tmds_d_p[2]), .OB(tmds_d_n[2]));
    assign leds = ~{frames[5], depth, missed, gate, lock};
endmodule

// The same design playing its fixed 10 second loop by itself (for recording the sound without pressing buttons).
module fm1_notedemo_top (
    input  wire       clk27,
    input  wire [1:0] btn,            // unused
    output wire       tmds_clk_p,
    output wire       tmds_clk_n,
    output wire [2:0] tmds_d_p,
    output wire [2:0] tmds_d_n,
    output wire [5:0] leds
);
    fm1_note_top #(.DEMO(1)) t (.clk27(clk27), .btn(btn), .tmds_clk_p(tmds_clk_p), .tmds_clk_n(tmds_clk_n),
                                .tmds_d_p(tmds_d_p), .tmds_d_n(tmds_d_n), .leds(leds));
endmodule
`endif
