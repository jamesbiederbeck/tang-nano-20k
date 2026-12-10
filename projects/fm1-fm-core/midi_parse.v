// MIDI byte stream -> events.  Handles running status, real-time bytes (0xF8..0xFF: ignored, do not disturb
// running status), system common (0xF0..0xF7: cancel running status; SysEx data skipped until 0xF7), note on/off
// (note on with velocity 0 is a note off) and control change.  Everything else (aftertouch, program change, pitch
// bend, ...) is consumed and ignored.  CH = channel 0..15 to listen on, or 16 for omni.
//   ev_kind: 0 note off, 1 note on, 2 control change.   d1 = note / controller,  d2 = velocity / value.
module midi_parse #(parameter CH = 16) (
    input  wire       clk,
    input  wire [7:0] b,
    input  wire       b_valid,
    output reg        ev_valid = 0,
    output reg  [1:0] ev_kind = 0,
    output reg  [6:0] d1 = 0,
    output reg  [6:0] d2 = 0
);
    reg [7:0] status = 0;           // 0 = none
    reg       have1 = 0;
    reg [6:0] first = 0;
    wire [3:0] hi = status[7:4];
    wire       mine = (CH == 16) || (status[3:0] == CH[3:0]);
    always @(posedge clk) begin
        ev_valid <= 0;
        if (b_valid) begin
            if (b[7]) begin
                if (b >= 8'hF8) ;                                          // real time: ignore
                else if (b >= 8'hF0) begin status <= 0; have1 <= 0; end    // system common / sysex: running status cancelled
                else begin status <= b; have1 <= 0; end
            end else if (status != 0) begin
                if (hi == 4'hC || hi == 4'hD) have1 <= 0;                  // one data byte, ignored
                else if (!have1) begin first <= b[6:0]; have1 <= 1; end
                else begin
                    have1 <= 0;
                    if (mine) case (hi)
                        4'h8: begin ev_valid <= 1; ev_kind <= 0; d1 <= first; d2 <= b[6:0]; end
                        4'h9: begin ev_valid <= 1; ev_kind <= (b[6:0] == 0) ? 2'd0 : 2'd1; d1 <= first; d2 <= b[6:0]; end
                        4'hB: begin ev_valid <= 1; ev_kind <= 2; d1 <= first; d2 <= b[6:0]; end
                        default: ;
                    endcase
                end
            end
        end
    end
endmodule
