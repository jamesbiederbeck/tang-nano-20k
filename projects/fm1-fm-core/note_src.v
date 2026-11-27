// The FM note on the 27 MHz crystal clock: an exact 48 kHz tick plus fm_note.
// (On the chip the voice made wrong samples at 74.25 MHz and none at 27 MHz; see README, "HDMI note".)
// 27 MHz / 48 kHz = 562.5 clocks, so the tick comes from an accumulator: +48 per clock, one tick per 27000.
// The 74.25 MHz HDMI clock comes from the same crystal through the PLL, so the average rates stay locked.
module note_src (
    input  wire              clk,       // 27 MHz
    input  wire              gate,
    input  wire [1:0]        depth,
    output wire              a_valid,
    output wire signed [15:0] a_s,
    output wire              missed
);
    reg [14:0] acc = 0;
    reg        tick = 0;
    always @(posedge clk) begin
        tick <= 1'b0;
        if (acc + 15'd48 >= 15'd27000) begin acc <= acc + 15'd48 - 15'd27000; tick <= 1'b1; end
        else                           acc <= acc + 15'd48;
    end
    fm_note note (.clk(clk), .tick(tick), .gate(gate), .depth(depth), .a_valid(a_valid), .a_s(a_s), .missed(missed));
endmodule
