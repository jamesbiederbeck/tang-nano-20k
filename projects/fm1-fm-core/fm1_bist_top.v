// On-chip self-test of the FM note: bist_core runs fm_note on the real 74.25 MHz clock and compares 8192
// samples (FM depth 3, 2, 1, 0) with what the Python model says.  No HDMI, no buttons.  Takes about 0.2 s.
// The result is also sent over the UART (115200 8N1, pin 69) as a line of hex, repeatedly: see bist_uart.v.
//   leds (active low, so "lit" below means the LED is on):
//     [0] PLL locked   [1] done   [2] PASS (done and every sample matched)   [3] FAIL (a sample or tick was wrong)
//     [5:4] low bits of the mismatch count, if it failed
`ifdef SYNTHESIZE
module fm1_bist_top (
    input  wire       clk27,
    output wire       tx,
    output wire [5:0] leds
);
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

    wire done, bad; wire [15:0] nbad, mi0, mg0, me0, mi1, mg1, me1, mi2, mg2, me2;
    bist_core core (.clk(pclk), .done(done), .bad(bad), .nbad(nbad),
                    .mi0(mi0), .mg0(mg0), .me0(me0), .mi1(mi1), .mg1(mg1), .me1(me1), .mi2(mi2), .mg2(mg2), .me2(me2));
    bist_uart rep (.clk(pclk), .done(done), .nbad(nbad), .mi0(mi0), .mg0(mg0), .me0(me0),
                   .mi1(mi1), .mg1(mg1), .me1(me1), .mi2(mi2), .mg2(mg2), .me2(me2), .tx(tx));
    assign leds = ~{nbad[1:0], bad, done & ~bad, done, lock};
endmodule
`endif
