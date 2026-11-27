// Sends the self-test result over the UART (115200 8N1 at 74.25 MHz), once `done`, again and again:
//   "N=hhhh a=hhhh b=hhhh c=hhhh d=hhhh e=hhhh f=hhhh g=hhhh h=hhhh i=hhhh\r\n"
// N = number of mismatches; (a,b,c) = sample index, chip output, model value of the first mismatch,
// (d,e,f) the second, (g,h,i) the third.  All hex.
module bist_uart #(parameter DIV = 645) (
    input  wire        clk,
    input  wire        done,
    input  wire [15:0] nbad,
    input  wire [15:0] mi0,
    input  wire [15:0] mg0,
    input  wire [15:0] me0,
    input  wire [15:0] mi1,
    input  wire [15:0] mg1,
    input  wire [15:0] me1,
    input  wire [15:0] mi2,
    input  wire [15:0] mg2,
    input  wire [15:0] me2,
    output reg         tx = 1
);
    function [15:0] value(input [3:0] f);
        case (f)
            4'd0: value = nbad;
            4'd1: value = mi0; 4'd2: value = mg0; 4'd3: value = me0;
            4'd4: value = mi1; 4'd5: value = mg1; 4'd6: value = me1;
            4'd7: value = mi2; 4'd8: value = mg2; default: value = me2;
        endcase
    endfunction
    function [7:0] label(input [3:0] f);
        label = (f == 4'd0) ? "N" : ("a" + {4'd0, f} - 8'd1);
    endfunction
    function [7:0] hexc(input [3:0] n);
        hexc = (n < 4'd10) ? ("0" + {4'd0, n}) : ("a" + {4'd0, n} - 8'd10);
    endfunction

    reg [6:0] pos = 0;                         // character 0..71 of the line
    wire [3:0]  fld = pos / 7;
    wire [2:0]  k   = pos % 7;
    wire [15:0] v   = value(fld);
    wire [3:0]  nib = (k == 3'd2) ? v[15:12] : (k == 3'd3) ? v[11:8] : (k == 3'd4) ? v[7:4] : v[3:0];
    wire [7:0]  ch  = (pos == 7'd70) ? 8'h0D : (pos == 7'd71) ? 8'h0A
                    : (k == 3'd0) ? label(fld) : (k == 3'd1) ? "=" : (k == 3'd6) ? " " : hexc(nib);

    reg [9:0]  shifter = 10'h3FF;
    reg [3:0]  nbit = 0;
    reg [9:0]  cnt = 0;
    reg        busy = 0;
    always @(posedge clk) begin
        if (!busy) begin
            tx <= 1'b1;
            if (done) begin shifter <= {1'b1, ch, 1'b0}; busy <= 1; nbit <= 0; cnt <= 0; end
        end else begin
            tx <= shifter[0];
            if (cnt == DIV - 1) begin
                cnt <= 0; shifter <= {1'b1, shifter[9:1]};
                if (nbit == 4'd9) begin busy <= 0; pos <= (pos == 7'd71) ? 7'd0 : pos + 7'd1; end
                else nbit <= nbit + 4'd1;
            end else cnt <= cnt + 10'd1;
        end
    end
endmodule
