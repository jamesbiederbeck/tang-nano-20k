// 8N1 UART receiver.  DIV = clk / baud (27 MHz: 234 for 115200, 864 for MIDI's 31250).
// `valid` pulses one clock per byte; a bad stop bit sets `frame_err` (sticky pulse for one clock).
module midi_uart_rx #(parameter DIV = 234) (
    input  wire       clk,
    input  wire       rx,
    output reg  [7:0] data = 0,
    output reg        valid = 0,
    output reg        frame_err = 0
);
    reg [1:0] s = 2'b11;                 // synchroniser
    always @(posedge clk) s <= {s[0], rx};
    wire line = s[1];

    reg        busy = 0;
    reg [15:0] cnt = 0;
    reg [3:0]  nb = 0;
    reg [7:0]  sh = 0;
    always @(posedge clk) begin
        valid <= 0; frame_err <= 0;
        if (!busy) begin
            if (!line) begin busy <= 1; cnt <= DIV / 2; nb <= 0; end      // start edge: look again mid start bit
        end else if (cnt != 0) cnt <= cnt - 16'd1;
        else begin
            cnt <= DIV - 1;
            if (nb == 0) begin
                if (line) busy <= 0;                                       // glitch, not a start bit
                else nb <= 1;
            end else if (nb <= 8) begin sh <= {line, sh[7:1]}; nb <= nb + 4'd1; end
            else begin                                                      // stop bit
                if (line) begin data <= sh; valid <= 1; end else frame_err <= 1;
                busy <= 0;
            end
        end
    end
endmodule
