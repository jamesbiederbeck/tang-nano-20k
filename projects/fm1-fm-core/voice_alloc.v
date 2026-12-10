// Voice allocator for N parallel voices.  Note on: re-use the voice already playing that note, else the voice that has
// been silent longest, else steal the oldest sounding voice.  Note off: release the voice holding that note (or, with the
// sustain pedal down, mark it to release when the pedal comes up).  CC64 sustain, CC120 / CC123 all notes off.
// Velocity picks the brightness: depth = velocity[6:5] (0 sine .. 3 bright).
// Outputs are plain registers: gate[i], note[7*i +: 7], depth[2*i +: 2].  A retriggered or stolen voice changes
// pitch at its next 64-sample block (fm_note latches freq/gate/depth there); there is no envelope yet.
module voice_alloc #(parameter N = 4) (
    input  wire         clk,
    input  wire         ev_valid,
    input  wire [1:0]   ev_kind,       // 0 off, 1 on, 2 control change
    input  wire [6:0]   d1,
    input  wire [6:0]   d2,
    output reg  [N-1:0]   gate = 0,
    output reg  [7*N-1:0] note = 0,
    output reg  [2*N-1:0] depth = 0
);
    reg [N-1:0] sus = 0;               // released while the pedal was down
    reg         pedal = 0;
    reg [7:0]   now = 0;               // counts note-ons
    reg [8*N-1:0] stamp = 0;

    integer i;
    integer best, score, bestscore;
    reg     found;
    always @(posedge clk) if (ev_valid) begin
        case (ev_kind)
        2'd1: begin
            now <= now + 8'd1;
            found = 0; best = 0; bestscore = -1;
            for (i = 0; i < N; i = i + 1) begin
                if (gate[i] && note[7*i +: 7] == d1) begin found = 1; best = i; end
            end
            if (!found) begin
                for (i = 0; i < N; i = i + 1) begin
                    score = (now - stamp[8*i +: 8]) & 8'hFF;           // age
                    if (!gate[i]) score = score + 256;                 // prefer a silent voice
                    if (score > bestscore) begin bestscore = score; best = i; end
                end
            end
            gate[best]            <= 1'b1;
            note[7*best +: 7]     <= d1;
            depth[2*best +: 2]    <= d2[6:5];
            stamp[8*best +: 8]    <= now;
            sus[best]             <= 1'b0;
        end
        2'd0: begin
            for (i = 0; i < N; i = i + 1)
                if (gate[i] && note[7*i +: 7] == d1 && !sus[i]) begin
                    if (pedal) sus[i] <= 1'b1; else gate[i] <= 1'b0;
                end
        end
        default: begin
            if (d1 == 7'd64) begin
                pedal <= (d2 >= 7'd64);
                if (d2 < 7'd64) begin gate <= gate & ~sus; sus <= 0; end
            end else if (d1 == 7'd120 || d1 == 7'd123) begin
                gate <= 0; sus <= 0;
            end
        end
        endcase
    end
endmodule
