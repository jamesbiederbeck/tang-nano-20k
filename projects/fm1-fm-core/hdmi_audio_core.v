// HDMI audio transmitter core for 1280x720 @ 60 Hz (74.25 MHz pixel clock), 48 kHz stereo 16-bit.
// Takes the pixel position and sync signals from video_timing, a solid video colour and a stream of
// audio samples (one `a_valid` pulse per sample), and produces the three TMDS symbols per pixel.
//
// Every line carries one data island of two packets, in horizontal blanking:
//   packet 0: AVI InfoFrame on line 0, Audio InfoFrame on line 1, Audio Clock Regeneration
//             (N = 6144, CTS = 74250) on every line y with y % 32 == 2, else a null packet
//   packet 1: an Audio Sample packet with up to 4 queued samples, else a null packet
// Each video line is preceded by a video preamble and guard band (required in HDMI mode).
//
// Packet bit order and ECC follow HDMI 1.4 5.2.3; parity is the BCH code with generator
// x^8 + x^7 + x^6 + 1.  D3_MODE 0 holds channel-0 bit 3 high through the island, as the
// reference hdl-util/hdmi core does; 1 drives it low on the first pixel of each packet.
module hdmi_audio_core #(parameter D3_MODE = 0) (
    input  wire        clk,
    input  wire [10:0] x,
    input  wire [9:0]  y,
    input  wire        de,
    input  wire        hsync,
    input  wire        vsync,
    input  wire [23:0] rgb,
    input  wire        a_valid,
    input  wire signed [15:0] a_l,
    input  wire signed [15:0] a_r,
    output wire [9:0]  sym0,      // channel 0 (blue)
    output wire [9:0]  sym1,      // channel 1 (green)
    output wire [9:0]  sym2,      // channel 2 (red)
    output wire [10:0] xo,        // pixel position the symbols belong to (for testbenches)
    output wire [9:0]  yo
);
    localparam H_ACTIVE = 1280, H_TOTAL = 1650;
    localparam DI_PRE = 1284, DI_G1 = 1292, DI_DATA = 1294, DI_G2 = 1294 + 64;
    localparam BUILD_X = 1190, PREPARE_X = 1200;

    // ---------------------------------------------------------------- audio FIFO
    reg [31:0] fifo [0:15];
    reg [4:0]  wp = 0, rp = 0;
    wire [4:0] count = wp - rp;
    wire       full = count == 5'd16;
    always @(posedge clk) if (a_valid && !full) begin
        fifo[wp[3:0]] <= {a_r, a_l};
        wp <= wp + 5'd1;
    end

    // ---------------------------------------------------------------- packet bit-level helpers
    function [7:0] bch24(input [23:0] bits);          // parity in transmission order
        integer i; reg [7:0] r; reg fb;
        begin
            r = 8'd0;
            for (i = 0; i < 24; i = i + 1) begin
                fb = r[7] ^ bits[i];
                r = {r[6:0], 1'b0};
                if (fb) r = r ^ 8'hC1;
            end
            bch24 = {r[0], r[1], r[2], r[3], r[4], r[5], r[6], r[7]};
        end
    endfunction
    function [7:0] bch56(input [55:0] bits);
        integer i; reg [7:0] r; reg fb;
        begin
            r = 8'd0;
            for (i = 0; i < 56; i = i + 1) begin
                fb = r[7] ^ bits[i];
                r = {r[6:0], 1'b0};
                if (fb) r = r ^ 8'hC1;
            end
            bch56 = {r[0], r[1], r[2], r[3], r[4], r[5], r[6], r[7]};
        end
    endfunction

    // ---------------------------------------------------------------- packet registers
    reg [23:0]  hdr0 = 0, hdr1 = 0;
    reg [223:0] subs0 = 0, subs1 = 0;
    reg [7:0]   hpar0 = 0, hpar1 = 0;
    reg [31:0]  spar0 = 0, spar1 = 0;           // 4 x 8 parity bits, packet 0 and 1

    // static packet for slot 0
    wire [1:0] sel = (y == 10'd0)          ? 2'd2 :
                     (y == 10'd1)          ? 2'd3 :
                     (y[4:0] == 5'd2)      ? 2'd1 : 2'd0;
    wire [23:0]  rom_hdr;
    wire [223:0] rom_subs;
    hdmi_pkt_rom rom (.sel(sel), .hdr(rom_hdr), .subs(rom_subs));

    // audio sample packet for slot 1, built from up to 4 FIFO entries
    reg  [7:0] fcnt = 0;                         // IEC 60958 frame index of the next sample (0..191)
    wire [2:0] n = (count >= 5'd4) ? 3'd4 : count[2:0];
    wire [7:0] idx0 = fcnt;
    wire [7:0] idx1 = (fcnt + 8'd1) >= 8'd192 ? fcnt + 8'd1 - 8'd192 : fcnt + 8'd1;
    wire [7:0] idx2 = (fcnt + 8'd2) >= 8'd192 ? fcnt + 8'd2 - 8'd192 : fcnt + 8'd2;
    wire [7:0] idx3 = (fcnt + 8'd3) >= 8'd192 ? fcnt + 8'd3 - 8'd192 : fcnt + 8'd3;
    wire [3:0] csl, csr;
    hdmi_iec_status st0 (.idx(idx0), .csl(csl[0]), .csr(csr[0]));
    hdmi_iec_status st1 (.idx(idx1), .csl(csl[1]), .csr(csr[1]));
    hdmi_iec_status st2 (.idx(idx2), .csl(csl[2]), .csr(csr[2]));
    hdmi_iec_status st3 (.idx(idx3), .csl(csl[3]), .csr(csr[3]));
    wire [7:0] idxv [0:3];
    assign idxv[0] = idx0; assign idxv[1] = idx1; assign idxv[2] = idx2; assign idxv[3] = idx3;

    // Sample packet, built from the FIFO head a few clocks before the island (BUILD_X); the number of
    // samples n_r it took is what PREPARE_X later pops, so a sample arriving in between stays queued.
    reg [223:0] asub = 0;
    reg [23:0]  ahdr = 0;
    reg [2:0]   n_r = 0;
    reg [3:0]   present, bflag;
    reg [23:0]  wl, wr;
    reg         pl, pr;
    integer     k;
    always @(posedge clk) if (x == BUILD_X) begin
        asub = 224'd0; present = 4'd0; bflag = 4'd0;
        for (k = 0; k < 4; k = k + 1) begin
            if (k < n) begin
                present[k] = 1'b1;
                bflag[k]   = (idxv[k] == 8'd0);
                wl = {fifo[(rp[3:0] + k) & 4'hF][15:0], 8'd0};
                wr = {fifo[(rp[3:0] + k) & 4'hF][31:16], 8'd0};
                pl = ^{csl[k], wl};                      // even parity over C, U(0), V(0) and the word
                pr = ^{csr[k], wr};
                // sub = {flags, right24, left24}; flags = {pR, cR, uR, vR, pL, cL, uL, vL}
                asub[56*k +: 56] = {pr, csr[k], 1'b0, 1'b0, pl, csl[k], 1'b0, 1'b0, wr, wl};
            end
        end
        ahdr <= {bflag, 4'd0, 3'd0, 1'b0, present, 8'h02};   // HB2 = {B3..B0, 0000}, HB1 = {000, layout, present}
        n_r  <= n;
    end
    wire [223:0] asub_w = asub;

    // ---------------------------------------------------------------- prepare, then parity
    reg prep_d = 0;
    always @(posedge clk) begin
        prep_d <= 1'b0;
        if (x == PREPARE_X) begin
            hdr0  <= rom_hdr;  subs0 <= rom_subs;
            hdr1  <= (n_r == 0) ? 24'd0 : ahdr;
            subs1 <= (n_r == 0) ? 224'd0 : asub_w;
            rp    <= rp + {2'b0, n_r};
            if (n_r != 0) fcnt <= (fcnt + n_r >= 8'd192) ? fcnt + n_r - 8'd192 : fcnt + n_r;
            prep_d <= 1'b1;
        end
        if (prep_d) begin
            hpar0 <= bch24(hdr0);
            hpar1 <= bch24(hdr1);
            spar0 <= {bch56(subs0[168 +: 56]), bch56(subs0[112 +: 56]), bch56(subs0[56 +: 56]), bch56(subs0[0 +: 56])};
            spar1 <= {bch56(subs1[168 +: 56]), bch56(subs1[112 +: 56]), bch56(subs1[56 +: 56]), bch56(subs1[0 +: 56])};
        end
    end

    // ---------------------------------------------------------------- pixel-level timing
    wire next_active = (y == 10'd749) || (y < 10'd719);   // a line with video follows this line
    wire vpre = next_active && x >= 11'd1640 && x < 11'd1648;
    wire vgd  = next_active && x >= 11'd1648;
    wire dpre = x >= DI_PRE  && x < DI_G1;
    wire dgd  = (x >= DI_G1 && x < DI_DATA) || (x >= DI_G2 && x < DI_G2 + 2);
    wire ddat = x >= DI_DATA && x < DI_G2;
    wire [6:0] p  = x - DI_DATA;
    wire       pk = p[5];                         // packet 0 or 1 within the island
    wire [4:0] q  = p[4:0];                       // pixel within the packet

    wire [2:0] mode = de ? 3'd1 : vgd ? 3'd2 : dgd ? 3'd4 : ddat ? 3'd3 : 3'd0;
    wire [1:0] ctrl0 = {vsync, hsync};
    wire [1:0] ctrl1 = (vpre || dpre) ? 2'b01 : 2'b00;
    wire [1:0] ctrl2 = dpre ? 2'b01 : 2'b00;

    function bitat(input [55:0] sub, input [7:0] par, input [6:0] i);   // 64-bit stream: 56 data, 8 parity
        bitat = (i < 7'd56) ? sub[i[5:0]] : par[i - 7'd56];
    endfunction

    wire [23:0]  hdr   = pk ? hdr1 : hdr0;
    wire [7:0]   hpar  = pk ? hpar1 : hpar0;
    wire [223:0] subs  = pk ? subs1 : subs0;
    wire [31:0]  spar  = pk ? spar1 : spar0;
    wire hb = (q < 5'd24) ? hdr[q] : hpar[q - 5'd24];
    wire d3 = (D3_MODE == 0) ? 1'b1 : (q != 5'd0);
    wire [6:0] e = {q, 1'b0};
    wire [6:0] o = {q, 1'b1};
    wire [3:0] nib0 = {d3, hb, vsync, hsync};
    wire [3:0] nib1 = {bitat(subs[168 +: 56], spar[24 +: 8], e), bitat(subs[112 +: 56], spar[16 +: 8], e),
                       bitat(subs[56 +: 56],  spar[8 +: 8],  e), bitat(subs[0 +: 56],   spar[0 +: 8],  e)};
    wire [3:0] nib2 = {bitat(subs[168 +: 56], spar[24 +: 8], o), bitat(subs[112 +: 56], spar[16 +: 8], o),
                       bitat(subs[56 +: 56],  spar[8 +: 8],  o), bitat(subs[0 +: 56],   spar[0 +: 8],  o)};

    hdmi_tmds_channel #(.CH(0)) ch0 (.clk(clk), .mode(mode), .vdata(rgb[7:0]),   .nib(nib0), .ctrl(ctrl0), .sym(sym0));
    hdmi_tmds_channel #(.CH(1)) ch1 (.clk(clk), .mode(mode), .vdata(rgb[15:8]),  .nib(nib1), .ctrl(ctrl1), .sym(sym1));
    hdmi_tmds_channel #(.CH(2)) ch2 (.clk(clk), .mode(mode), .vdata(rgb[23:16]), .nib(nib2), .ctrl(ctrl2), .sym(sym2));

    // position the output symbols belong to (two clocks of channel latency)
    reg [10:0] x1 = 0, x2 = 0;
    reg [9:0]  y1 = 0, y2 = 0;
    always @(posedge clk) begin x1 <= x; x2 <= x1; y1 <= y; y2 <= y1; end
    assign xo = x2;
    assign yo = y2;
endmodule
