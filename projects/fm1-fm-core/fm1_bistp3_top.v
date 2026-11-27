// bist_div_top at 74.25 MHz with PIPE = 3 (extra pipeline stages in the voice, see msfa_voice).
`ifdef SYNTHESIZE
module fm1_bistp3_top (input wire clk27, output wire tx, output wire [5:0] leds);
    bist_div_top #(.DIV_MODE("5"), .UDIV(645), .PIPE(3'd3)) t (.clk27(clk27), .tx(tx), .leds(leds));
endmodule
`endif
