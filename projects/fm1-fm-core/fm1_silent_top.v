// Silence: I2S lines held low (no BCLK, so the MAX98357A mutes), on-board amp disabled, LED0 heartbeat only.
module fm1_silent_top (input wire clk, output wire bclk, output wire lrck, output wire din, output wire pa_en, output wire [5:0] leds);
    assign bclk = 1'b0;
    assign lrck = 1'b0;
    assign din  = 1'b0;
    assign pa_en = 1'b0;
    reg [24:0] beat = 0;
    always @(posedge clk) beat <= beat + 25'd1;
    assign leds = ~{5'b0, beat[24]};
endmodule
