// I2S transmitter for the on-board MAX98357A amplifier.
// BCLK = clk / (2*DIV), 64 BCLK per frame (32 per channel, 16-bit data MSB first,
// left-justified in each slot, same sample sent on both channels).
// With clk = 27 MHz and DIV = 5: BCLK 2.7 MHz, frame rate 42,187.5 Hz.
// `tick` pulses once per frame, as the frame's first bit goes out; `sample`
// is latched at that moment.
module i2s_tx #(parameter DIV = 5) (
    input  wire        clk,
    input  wire [15:0] sample,
    output reg         bclk = 0,
    output reg         ws   = 1,
    output reg         din  = 0,
    output reg         tick = 0
);
    reg [3:0]  dcnt = 0;
    reg [5:0]  k = 63;          // index of the bit slot currently on the wire
    reg [15:0] cur = 0;
    wire [5:0] kn = k + 6'd1;   // next slot (wraps 63 -> 0)
    wire [4:0] pos = kn[4:0];

    always @(posedge clk) begin
        tick <= 0;
        if (dcnt == DIV - 1) begin
            dcnt <= 0;
            bclk <= ~bclk;
            if (bclk) begin                       // falling edge: advance one slot
                k  <= kn;
                // I2S: WS changes one BCLK before the MSB; low = left
                ws <= (kn >= 6'd31) && (kn != 6'd63);
                if (kn == 6'd0) begin
                    cur  <= sample;
                    din  <= sample[15];
                    tick <= 1;
                end else begin
                    din  <= (pos < 5'd16) ? cur[15 - pos] : 1'b0;
                end
            end
        end else
            dcnt <= dcnt + 4'd1;
    end
endmodule
