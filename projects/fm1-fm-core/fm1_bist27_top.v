// fm1_bist_top at 27 MHz straight from the crystal (no PLL), to tell speed-related faults from logic faults.
// The self-test works on clock counts only, so it runs unchanged (the tick is 17.5 kHz instead of 48 kHz).
// leds as fm1_bist_top: [0] always on, [1] done, [2] PASS, [3] FAIL, [5:4] low bits of the mismatch count.
`ifdef SYNTHESIZE
module fm1_bist27_top (
    input  wire       clk27,
    output wire       tx,
    output wire [5:0] leds
);
    wire done, bad; wire [15:0] nbad, mi0, mg0, me0, mi1, mg1, me1, mi2, mg2, me2;
    bist_core core (.clk(clk27), .done(done), .bad(bad), .nbad(nbad),
                    .mi0(mi0), .mg0(mg0), .me0(me0), .mi1(mi1), .mg1(mg1), .me1(me1), .mi2(mi2), .mg2(mg2), .me2(me2));
    bist_uart #(.DIV(234)) rep (.clk(clk27), .done(done), .nbad(nbad), .mi0(mi0), .mg0(mg0), .me0(me0),
                   .mi1(mi1), .mg1(mg1), .me1(me1), .mi2(mi2), .mg2(mg2), .me2(me2), .tx(tx));
    assign leds = ~{nbad[1:0], bad, done & ~bad, done, 1'b1};
endmodule
`endif
