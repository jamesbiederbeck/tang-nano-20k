// Self-test (bist_core + UART report) on a PLL-derived clock (default 371.25 MHz / DIV_MODE = 74.25 MHz), to find the speed at which
// the chip starts to get samples wrong.  UDIV = clock / 115200 for the UART.  LEDs as fm1_bist_top.
`ifdef SYNTHESIZE
module bist_div_top #(parameter DIV_MODE = "5", parameter UDIV = 645, parameter IDIV = 3, parameter FBDIV = 54, parameter ODIV = 2, parameter [2:0] PIPE = 3'b000) (
    input  wire       clk27,
    output wire       tx,
    output wire [5:0] leds
);
    wire fclk, lock, pclk;
    rPLL #(
        .FCLKIN("27"), .IDIV_SEL(IDIV), .FBDIV_SEL(FBDIV), .ODIV_SEL(ODIV), .DEVICE("GW2A-18C")
    ) pll (
        .CLKIN(clk27), .CLKFB(1'b0), .RESET(1'b0), .RESET_P(1'b0),
        .FBDSEL(6'b0), .IDSEL(6'b0), .ODSEL(6'b0),
        .PSDA(4'b0), .DUTYDA(4'b0), .FDLY(4'b0),
        .CLKOUT(fclk), .LOCK(lock), .CLKOUTP(), .CLKOUTD(), .CLKOUTD3()
    );
    CLKDIV #(.DIV_MODE(DIV_MODE)) pixel_div (.HCLKIN(fclk), .RESETN(lock), .CALIB(1'b0), .CLKOUT(pclk));
    wire done, bad; wire [15:0] nbad, mi0, mg0, me0, mi1, mg1, me1, mi2, mg2, me2;
    bist_core #(.PIPE(PIPE)) core (.clk(pclk), .done(done), .bad(bad), .nbad(nbad),
                    .mi0(mi0), .mg0(mg0), .me0(me0), .mi1(mi1), .mg1(mg1), .me1(me1), .mi2(mi2), .mg2(mg2), .me2(me2));
    bist_uart #(.DIV(UDIV)) rep (.clk(pclk), .done(done), .nbad(nbad), .mi0(mi0), .mg0(mg0), .me0(me0),
                   .mi1(mi1), .mg1(mg1), .me1(me1), .mi2(mi2), .mg2(mg2), .me2(me2), .tx(tx));
    assign leds = ~{nbad[1:0], bad, done & ~bad, done, lock};
endmodule
`endif
