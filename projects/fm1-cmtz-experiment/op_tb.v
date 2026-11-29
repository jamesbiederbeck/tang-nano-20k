`timescale 1ns/1ps
// One fm_stream_op against msfa_model (vectors from gen_op_vectors.py, run in the directory holding op_in.txt/op_exp.txt).
// Checks, for every valid input and in order:
//   - the reconstructed phase sum  dut.sum_phase  when dut.phase_valid        (CMTZ limb sums + carries, or the native adder)
//   - the sine output              dut.sy         when dut.sv
//   - the operator output          sample and out_tag when out_valid
// and the exact latency of each from the cycle in_valid was applied (1, 5 and 6 clocks), and that nothing extra comes out.
// Exits nonzero ($fatal) on any difference.  Parameters: USE_CMTZ (1 CMTZ, 0 native), VW (tag width).
module op_tb;
    parameter USE_CMTZ = 1, VW = 5, NMAX = 80000;
    reg clk = 0;
    always #5 clk = ~clk;
    reg in_valid = 0;
    reg [23:0] phase = 0, mod_phase = 0;
    reg signed [27:0] gain = 0;
    reg [VW-1:0] tag = 0;
    wire out_valid;
    wire signed [31:0] sample;
    wire [VW-1:0] out_tag;
    fm_stream_op #(.VW(VW), .USE_CMTZ(USE_CMTZ)) dut (.clk(clk), .in_valid(in_valid), .phase(phase), .mod_phase(mod_phase),
        .gain(gain), .tag(tag), .out_valid(out_valid), .sample(sample), .out_tag(out_tag));

    reg [VW-1:0] exp_tag [0:NMAX-1];
    reg [23:0]   exp_sum [0:NMAX-1];
    reg [31:0]   exp_sy  [0:NMAX-1];
    reg [31:0]   exp_smp [0:NMAX-1];
    integer      t_in    [0:NMAX-1];
    integer fi, fe, r, cyc = 0, nin = 0, nsum = 0, nsy = 0, nout = 0, nexp = 0, errors = 0, ncycles = 0;
    reg [31:0] v, ph, md, gn, tg, e_tag, e_sum, e_sy, e_smp;

    task bad(input [255:0] what, input integer k, input [31:0] got, input [31:0] exp);
        begin
            errors = errors + 1;
            if (errors <= 8) $display("MISMATCH %0s op %0d: got %h expected %h", what, k, got, exp);
        end
    endtask

    initial begin
        fi = $fopen("op_in.txt", "r"); fe = $fopen("op_exp.txt", "r");
        if (fi == 0 || fe == 0) $fatal(1, "cannot open op_in.txt / op_exp.txt");
        while (!$feof(fe)) begin
            r = $fscanf(fe, "%h %h %h %h\n", e_tag, e_sum, e_sy, e_smp);
            if (r == 4) begin exp_tag[nexp] = e_tag; exp_sum[nexp] = e_sum; exp_sy[nexp] = e_sy; exp_smp[nexp] = e_smp; nexp = nexp + 1; end
        end
        while (!$feof(fi)) begin
            r = $fscanf(fi, "%h %h %h %h %h\n", v, ph, md, gn, tg);
            if (r == 5) begin
                @(negedge clk);
                in_valid = v[0]; phase = ph[23:0]; mod_phase = md[23:0]; gain = gn[27:0]; tag = tg[VW-1:0];
                ncycles = ncycles + 1;
            end
        end
        repeat (20) @(negedge clk);
        if (errors == 0 && nin == nexp && nsum == nexp && nsy == nexp && nout == nexp && nexp > 0)
            $display("PASS: op_tb USE_CMTZ=%0d VW=%0d: %0d operations in %0d clocks, phase sum, sine and sample all match msfa_model, latencies 1/5/6",
                     USE_CMTZ, VW, nexp, ncycles);
        else
            $fatal(1, "FAIL: op_tb USE_CMTZ=%0d VW=%0d: errors=%0d inputs=%0d sums=%0d sines=%0d outputs=%0d expected=%0d",
                   USE_CMTZ, VW, errors, nin, nsum, nsy, nout, nexp);
        $finish;
    end

    always @(posedge clk) begin
        cyc <= cyc + 1;
        if (in_valid) begin t_in[nin] = cyc; nin = nin + 1; end
        if (dut.phase_valid) begin
            if (nsum >= nexp) bad("extra phase_valid", nsum, 0, 0);
            else begin
                if (dut.sum_phase !== exp_sum[nsum]) bad("phase sum", nsum, dut.sum_phase, exp_sum[nsum]);
                if (cyc - t_in[nsum] != 1) bad("phase latency", nsum, cyc - t_in[nsum], 1);
            end
            nsum = nsum + 1;
        end
        if (dut.sv) begin
            if (nsy >= nexp) bad("extra sine", nsy, 0, 0);
            else begin
                if (dut.sy !== exp_sy[nsy]) bad("sine", nsy, dut.sy, exp_sy[nsy]);
                if (cyc - t_in[nsy] != 5) bad("sine latency", nsy, cyc - t_in[nsy], 5);
            end
            nsy = nsy + 1;
        end
        if (out_valid) begin
            if (nout >= nexp) bad("extra output", nout, 0, 0);
            else begin
                if (sample !== exp_smp[nout]) bad("sample", nout, sample, exp_smp[nout]);
                if (out_tag !== exp_tag[nout]) bad("tag", nout, out_tag, exp_tag[nout]);
                if (cyc - t_in[nout] != 6) bad("output latency", nout, cyc - t_in[nout], 6);
            end
            nout = nout + 1;
        end
    end
endmodule
