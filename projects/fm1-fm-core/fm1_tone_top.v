// First hardware test: a 440 Hz tone from the msfa operator, out of the
// on-board I2S amplifier.  Exercises msfa_exp2 (gain from a level), msfa_op
// (sine + gain ramp, flat here) and the block-RAM ROMs on the real chip.
// The sample rate is 42,187.5 Hz (27 MHz / 640), not 44.1 kHz, so the phase
// step is scaled to keep the tone at 440 Hz; a PLL comes later.
// Volume is low on purpose: peak +-4096 of 32768 (-18 dBFS).
module fm1_tone_top #(parameter DROP = 14) (  // DROP octaves below level 10 -> peak 4096<<(14-DROP)

    input  wire       clk,       // 27 MHz
    output wire       bclk,
    output wire       lrck,
    output wire       din,
    output wire       pa_en,
    output wire [5:0] leds       // active low
);
    // keep in sync with FREQ, PH0, LEVEL in model/gen_rtl.py
    localparam [31:0] FREQ  = 32'd174980;            // 440 Hz in 2^24-per-cycle phase units
    localparam [31:0] PH0   = 32'h00200000;
    localparam signed [31:0] LEVEL_X = (32'sd10 - DROP) <<< 24;   // level 10 - 14 octaves

    assign pa_en = 1'b1;

    // ---- gain: exp2 of a constant, settles after 3 clocks
    wire        gv;
    wire [30:0] gain31;
    msfa_exp2 gain_u (.clk(clk), .in_valid(1'b1), .x(LEVEL_X), .out_valid(gv), .y(gain31));
    wire signed [26:0] gain = gain31[26:0];

    // ---- I2S and the sample sequencer
    wire [15:0] samp_w;
    wire tick;
    reg  [15:0] samp = 0;
    i2s_tx tx (.clk(clk), .sample(samp), .bclk(bclk), .ws(lrck), .din(din), .tick(tick));

    reg  [5:0]  blk = 0;
    reg  [31:0] ph_next = PH0, phase0 = 0;
    reg         start = 0, inv = 0, st = 0;
    always @(posedge clk) begin
        start <= 0;
        inv   <= 0;
        st    <= 0;
        if (tick) begin
            blk <= blk + 6'd1;
            if (blk == 6'd0) begin          // new 64-sample block: load, then sample next clock
                start   <= 1;
                phase0  <= ph_next;
                ph_next <= ph_next + (FREQ << 6);
                st      <= 1;
            end else
                inv <= 1;
        end
        if (st) inv <= 1;
    end

    wire               opv;
    wire signed [31:0] opy;
    msfa_op op_u (.clk(clk), .start(start), .phase0(phase0), .freq(FREQ), .g1(gain), .g2(gain),
                  .in_valid(inv), .mod(32'sd0), .out_valid(opv), .y(opy));
    always @(posedge clk) if (opv) samp <= opy[23:8];

    // ---- heartbeat so you can see the bitstream is alive
    reg [24:0] beat = 0;
    always @(posedge clk) beat <= beat + 25'd1;
    assign leds = ~{5'b0, beat[24]};
endmodule

// Louder copy: 2 octaves up, peak +-16384 (-6 dBFS).
module fm1_toneloud_top (input wire clk, output wire bclk, output wire lrck, output wire din, output wire pa_en, output wire [5:0] leds);
    fm1_tone_top #(.DROP(12)) t (.clk(clk), .bclk(bclk), .lrck(lrck), .din(din), .pa_en(pa_en), .leds(leds));
endmodule
