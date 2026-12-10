`timescale 1ns/1ps
// Whole MIDI synth against a scripted byte stream.  Writes "<frame> <sample>" per I2S frame to midi_samples.txt;
// model/check_midi.py then checks the pitches heard in each part of the script.  Also checks the parser/allocator
// directly (running status, note-on velocity 0, sysex and real-time bytes ignored, steal, sustain).
module midi_tb;
    parameter DIV = 20;
    reg clk = 0;
    always #18.5 clk = ~clk;          // 27 MHz
    reg rx = 1;
    wire bclk, lrck, din, pa_en; wire [5:0] leds;
    fm1_midi_top #(.N(4), .DIV(DIV), .CH(16)) dut (.clk(clk), .rx(rx), .bclk(bclk), .lrck(lrck), .din(din), .pa_en(pa_en), .leds(leds));

    task sendb(input [7:0] v); integer i; begin
        rx <= 0; repeat (DIV) @(posedge clk);
        for (i = 0; i < 8; i = i + 1) begin rx <= v[i]; repeat (DIV) @(posedge clk); end
        rx <= 1; repeat (DIV) @(posedge clk);
    end endtask
    task wait_frames(input integer n); begin repeat (n * 640) @(posedge clk); end endtask

    integer f, frame = 0, errors = 0;
    always @(posedge clk) if (dut.tick) begin $fdisplay(f, "%0d %0d", frame, $signed(dut.samp)); frame = frame + 1; end

    task expect_gate(input [3:0] want, input [255:0] what); begin
        if (dut.gate !== want) begin errors = errors + 1; $display("FAIL %0s: gate=%b want %b", what, dut.gate, want); end
    end endtask
    task expect_note(input integer v, input [6:0] want); begin
        if (dut.note[7*v +: 7] !== want) begin errors = errors + 1; $display("FAIL voice %0d note=%0d want %0d", v, dut.note[7*v +: 7], want); end
    end endtask

    initial begin
        f = $fopen("midi_samples.txt", "w");
        repeat (50) @(posedge clk);
        // part A (frames 0..): C4 alone
        sendb(8'hF8);                                   // real-time byte before anything: ignored
        sendb(8'h90); sendb(8'd60); sendb(8'd100);
        wait_frames(1); expect_gate(4'b0001, "C4 on"); expect_note(0, 60);
        wait_frames(1000);                              // ~24 ms
        // part B: E4 joins, using running status, with a real-time byte inside the message
        sendb(8'd64); sendb(8'hFE); sendb(8'd100);
        wait_frames(1); expect_gate(4'b0011, "E4 on (running status)"); expect_note(1, 64);
        wait_frames(1000);
        // part C: C4 off as note-on velocity 0 (running status), E4 keeps sounding
        sendb(8'd60); sendb(8'd0);
        wait_frames(1); expect_gate(4'b0010, "C4 off via vel 0");
        wait_frames(1000);
        // a SysEx blob and a channel-2 message are skipped / heard by omni; program change swallowed
        sendb(8'hF0); sendb(8'h7D); sendb(8'h01); sendb(8'h02); sendb(8'hF7);
        sendb(8'hC0); sendb(8'd5);
        sendb(8'h91); sendb(8'd67); sendb(8'd90);       // channel 2, omni listens: G4 on
        wait_frames(1); expect_gate(4'b0011, "G4 on ch2"); expect_note(0, 67);   // voice 0 is the longest-silent one
        // fill the voices, then steal the oldest
        sendb(8'h90); sendb(8'd72); sendb(8'd90); sendb(8'd74); sendb(8'd90);
        wait_frames(1); expect_gate(4'b1111, "voices full");
        sendb(8'd76); sendb(8'd90);                     // 5th note: steals the oldest (E4, voice 1)
        wait_frames(1); expect_gate(4'b1111, "after steal"); expect_note(1, 76);
        // sustain: pedal down, release G4, it must keep sounding until the pedal comes up
        sendb(8'hB0); sendb(8'd64); sendb(8'd127);
        sendb(8'h80); sendb(8'd67); sendb(8'd0);
        wait_frames(1); expect_gate(4'b1111, "G4 held by pedal");
        sendb(8'hB0); sendb(8'd64); sendb(8'd0);
        wait_frames(1); expect_gate(4'b1110, "pedal up releases G4");
        wait_frames(800);
        // all notes off
        sendb(8'hB0); sendb(8'd123); sendb(8'd0);
        wait_frames(1); expect_gate(4'b0000, "all notes off");
        wait_frames(600);                               // let the voices fade: the last frames must be silent
        $display("missed=%b frames=%0d errors=%0d", dut.vmiss, frame, errors);
        $fclose(f);
        if (errors == 0) $display("PASS: midi_tb protocol checks"); else $display("FAIL: midi_tb");
        $finish;
    end
endmodule
