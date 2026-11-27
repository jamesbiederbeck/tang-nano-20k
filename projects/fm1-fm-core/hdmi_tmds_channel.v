// One TMDS channel for HDMI: video (via tmds_encoder), control, data-island (TERC4) and
// guard-band symbols.  Two clocks of latency.  Symbol tables are from HDMI 1.4 5.2, 5.4.
//   mode: 0 control, 1 video, 2 video guard, 3 data island, 4 data-island guard
//   ctrl: 2-bit control value (ch0: {vsync, hsync}; ch1: {CTL1, CTL0}; ch2: {CTL3, CTL2})
//   nib:  4-bit TERC4 data (data island)
module hdmi_tmds_channel #(parameter CH = 0) (
    input  wire       clk,
    input  wire [2:0] mode,
    input  wire [7:0] vdata,
    input  wire [3:0] nib,
    input  wire [1:0] ctrl,
    output reg  [9:0] sym = 10'b1101010100
);
    wire [9:0] vq;
    tmds_encoder enc (.clk(clk), .d(vdata), .c0(1'b0), .c1(1'b0), .de(mode == 3'd1), .q(vq));

    reg [2:0] mode_d = 0;
    reg [3:0] nib_d = 0;
    reg [1:0] ctrl_d = 0;
    always @(posedge clk) begin
        mode_d <= mode; nib_d <= nib; ctrl_d <= ctrl;
    end

    function [9:0] terc4_code(input [3:0] n);
        case (n)
            4'h0: terc4_code = 10'b1010011100;  4'h1: terc4_code = 10'b1001100011;
            4'h2: terc4_code = 10'b1011100100;  4'h3: terc4_code = 10'b1011100010;
            4'h4: terc4_code = 10'b0101110001;  4'h5: terc4_code = 10'b0100011110;
            4'h6: terc4_code = 10'b0110001110;  4'h7: terc4_code = 10'b0100111100;
            4'h8: terc4_code = 10'b1011001100;  4'h9: terc4_code = 10'b0100111001;
            4'hA: terc4_code = 10'b0110011100;  4'hB: terc4_code = 10'b1011000110;
            4'hC: terc4_code = 10'b1010001110;  4'hD: terc4_code = 10'b1001110001;
            4'hE: terc4_code = 10'b0101100011;  default: terc4_code = 10'b1011000011;
        endcase
    endfunction
    function [9:0] ctl_code(input [1:0] c);       // control period symbols, HDMI 1.4 5.4.2
        case (c)
            2'b00: ctl_code = 10'b1101010100;  2'b01: ctl_code = 10'b0010101011;
            2'b10: ctl_code = 10'b0101010100;  default: ctl_code = 10'b1010101011;
        endcase
    endfunction
    function [9:0] dg0_code(input [1:0] c);       // channel-0 data-island guard band: TERC4 codes of {vsync, hsync}
        case (c)
            2'b00: dg0_code = 10'b1010001110;  2'b01: dg0_code = 10'b1001110001;
            2'b10: dg0_code = 10'b0101100011;  default: dg0_code = 10'b1011000011;
        endcase
    endfunction
    // (functions + assigns, not always @*: iverilog does not run an always @* at time 0)
    wire [9:0] terc4  = terc4_code(nib_d);
    wire [9:0] ctl    = ctl_code(ctrl_d);
    // video guard: channels 0 and 2 share a code; data-island guard: channels 1 and 2 share a code
    wire [9:0] vguard = (CH == 1) ? 10'b0100110011 : 10'b1011001100;
    wire [9:0] dguard = (CH == 0) ? dg0_code(ctrl_d) : 10'b0100110011;

    always @(posedge clk) case (mode_d)
        3'd1:    sym <= vq;
        3'd2:    sym <= vguard;
        3'd3:    sym <= terc4;
        3'd4:    sym <= dguard;
        default: sym <= ctl;
    endcase
endmodule
