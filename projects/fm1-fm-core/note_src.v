// The FM note: an exact 48 kHz tick plus fm_note.  The tick comes from an accumulator, +48 per clock and one tick
// per TICK_WRAP: TICK_WRAP = 27000 for the 27 MHz crystal (562.5 clocks per sample), 74250 for the 74.25 MHz HDMI clock
// (1546.875 clocks).  On the chip the voice needs PIPE = 3 at 74.25 MHz (EXPERIMENTS.md).
module note_src #(parameter TICK_WRAP = 27000, parameter [2:0] PIPE = 3'b000) (
    input  wire              clk,       // 27 MHz
    input  wire              gate,
    input  wire [1:0]        depth,
    output wire              a_valid,
    output wire signed [15:0] a_s,
    output wire              missed
);
    localparam [16:0] W = TICK_WRAP;
    reg [16:0] acc = 0;
    reg        tick = 0;
    always @(posedge clk) begin
        tick <= 1'b0;
        if (acc + 17'd48 >= W) begin acc <= acc + 17'd48 - W; tick <= 1'b1; end
        else                    acc <= acc + 17'd48;
    end
    fm_note #(.PIPE(PIPE)) note (.clk(clk), .tick(tick), .gate(gate), .depth(depth), .a_valid(a_valid), .a_s(a_s), .missed(missed));
endmodule
