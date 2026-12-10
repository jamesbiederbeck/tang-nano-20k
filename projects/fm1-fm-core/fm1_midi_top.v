// MIDI-controlled FM synth: bytes in on the BL616 UART's RX pin (115200 baud by default; 31250 for a DIN opto input),
// N parallel fm_note voices (PIPE 0 is the setting verified on the chip at 27 MHz), mixed and sent out over I2S to the
// MAX98357A at 42,187.5 Hz.  Pitch from a note-number ROM at that frame rate.
// LEDs (active low), left to right: 0 heartbeat, 1 byte received (stretched), 2 any voice gated, 3 a voice missed a tick
// (should never light), 4 UART framing error (sticky), 5 note-on seen (stretched).
module fm1_midi_top #(parameter N = 4, parameter DIV = 234, parameter CH = 16) (
    input  wire       clk,
    input  wire       rx,
    output wire       bclk,
    output wire       lrck,
    output wire       din,
    output wire       pa_en,
    output wire [5:0] leds
);
    assign pa_en = 1'b1;

    wire [7:0] rb; wire rv, ferr;
    midi_uart_rx #(.DIV(DIV)) u_rx (.clk(clk), .rx(rx), .data(rb), .valid(rv), .frame_err(ferr));

    wire ev_valid; wire [1:0] ev_kind; wire [6:0] d1, d2;
    midi_parse #(.CH(CH)) u_parse (.clk(clk), .b(rb), .b_valid(rv), .ev_valid(ev_valid), .ev_kind(ev_kind), .d1(d1), .d2(d2));

    wire [N-1:0] gate; wire [7*N-1:0] note; wire [2*N-1:0] depth;
    voice_alloc #(.N(N)) u_alloc (.clk(clk), .ev_valid(ev_valid), .ev_kind(ev_kind), .d1(d1), .d2(d2),
                                  .gate(gate), .note(note), .depth(depth));

    // ---- audio
    wire tick; reg [15:0] samp = 0;
    i2s_tx u_i2s (.clk(clk), .sample(samp), .bclk(bclk), .ws(lrck), .din(din), .tick(tick));

    wire signed [15:0] vs [0:N-1];
    wire [N-1:0] vmiss;
    // the mix: a chain of continuous adds (an `always @*` loop over the array is not re-evaluated in simulation when every voice is 0)
    wire signed [19:0] acc [0:N];
    assign acc[0] = 20'sd0;
    genvar g;
    generate for (g = 0; g < N; g = g + 1) begin : v
        wire [31:0] step;
        midi_freq_rom rom (.note(note[7*g +: 7]), .step(step));
        fm_note #(.PIPE(3'b000), .RT(1)) fn (.clk(clk), .tick(tick), .gate(gate[g]), .depth(depth[2*g +: 2]),
                                              .freq_in(step), .a_valid(), .a_s(vs[g]), .missed(vmiss[g]));
        assign acc[g+1] = acc[g] + vs[g];
    end endgenerate
    wire signed [19:0] sum = acc[N];
    always @(posedge clk) if (tick)
        samp <= (sum > 20'sd32767) ? 16'sd32767 : (sum < -20'sd32768) ? -16'sd32768 : sum[15:0];

    // ---- indicators
    reg [24:0] beat = 0;
    reg [20:0] rxs = 0, ons = 0;
    reg        ferr_s = 0;
    always @(posedge clk) begin
        beat <= beat + 25'd1;
        if (rv) rxs <= 21'h1FFFFF; else if (rxs != 0) rxs <= rxs - 21'd1;
        if (ev_valid && ev_kind == 2'd1) ons <= 21'h1FFFFF; else if (ons != 0) ons <= ons - 21'd1;
        if (ferr) ferr_s <= 1;
    end
    assign leds = ~{ons != 0, ferr_s, |vmiss, |gate, rxs != 0, beat[24]};
endmodule
