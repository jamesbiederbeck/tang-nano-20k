// HDMI audio test for the Tang Nano 20K: 720p60 video (a solid colour) carrying 48 kHz stereo audio:
// a 440 Hz tone on the left channel and a 660 Hz tone on the right, from the msfa operator.
//   27 MHz crystal -> rPLL -> 371.25 MHz bit clock -> CLKDIV /5 -> 74.25 MHz pixel clock.
//   The 48 kHz sample clock comes from the pixel clock (74.25 MHz * 48 / 74250 = 48 kHz exactly), which is
//   also what the sink reconstructs from the N/CTS values the core sends (N = 6144, CTS = 74250).
//   leds (active low): leds[0] lit when the PLL is locked, leds[5:1] count frames
`ifdef SYNTHESIZE   // uses Gowin primitives the simulator does not have
module fm1_hdmi_top (
    input  wire       clk27,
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

    // ---- 48 kHz sample strobe from the pixel clock ----
    reg [16:0] acc = 0;
    reg        tick = 0;
    always @(posedge pclk) begin
        tick <= 1'b0;
        if (acc + 17'd48 >= 17'd74250) begin acc <= acc + 17'd48 - 17'd74250; tick <= 1'b1; end
        else                           acc <= acc + 17'd48;
    end

    // ---- tone: two msfa operators (440 Hz left, 660 Hz right), gain from msfa_exp2 ----
    // phase units are 2^24 per cycle: step = f / 48000 * 2^24
    localparam [31:0] FREQ_L = 32'd153791;           // 440 Hz
    localparam [31:0] FREQ_R = 32'd230687;           // 660 Hz
    localparam [31:0] PH0    = 32'h00200000;
    localparam signed [31:0] LEVEL_X = (32'sd10 - 32'sd14) <<< 24;
    wire        gv;
    wire [30:0] gain31;
    msfa_exp2 gain_u (.clk(pclk), .in_valid(1'b1), .x(LEVEL_X), .out_valid(gv), .y(gain31));
    wire signed [26:0] gain = gain31[26:0];

    reg  [5:0]  blk = 0;
    reg  [31:0] phl_next = PH0, phr_next = PH0, phase0_l = 0, phase0_r = 0;
    reg         start = 0, inv = 0, st = 0;
    always @(posedge pclk) begin
        start <= 0; inv <= 0; st <= 0;
        if (tick) begin
            blk <= blk + 6'd1;
            if (blk == 6'd0) begin                   // new 64-sample block: load, then sample next clock
                start    <= 1;
                phase0_l <= phl_next;  phl_next <= phl_next + (FREQ_L << 6);
                phase0_r <= phr_next;  phr_next <= phr_next + (FREQ_R << 6);
                st       <= 1;
            end else
                inv <= 1;
        end
        if (st) inv <= 1;
    end
    wire               opv_l, opv_r;
    wire signed [31:0] opy_l, opy_r;
    msfa_op op_l (.clk(pclk), .start(start), .phase0(phase0_l), .freq(FREQ_L), .g1(gain), .g2(gain),
                  .in_valid(inv), .mod(32'sd0), .out_valid(opv_l), .y(opy_l));
    msfa_op op_r (.clk(pclk), .start(start), .phase0(phase0_r), .freq(FREQ_R), .g1(gain), .g2(gain),
                  .in_valid(inv), .mod(32'sd0), .out_valid(opv_r), .y(opy_r));

    // ---- HDMI core: solid colour + audio ----
    wire [9:0] sym_b, sym_g, sym_r;
    wire [10:0] xo; wire [9:0] yo;
    hdmi_audio_core core (.clk(pclk), .x(x), .y(y), .de(de), .hsync(hsync), .vsync(vsync), .rgb(24'h101828),
                          .a_valid(opv_l), .a_l(opy_l[23:8]), .a_r(opy_r[23:8]),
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
    assign leds = ~{frames[4:0], lock};
endmodule
`endif
