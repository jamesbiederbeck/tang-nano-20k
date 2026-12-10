`timescale 1ns/1ps
// One fm_stream_op against msfa_model (vectors from gen_op_vectors.py, run in the directory holding op_in.txt/op_exp.txt).
// Checks, for every valid input and in order:
//   - the phase sum        CMTZ: generated.u.n_angle   native: native.sum_phase     (latency 1)
//   - [CMTZ only] the packed ROM entry n_entry (latency 2) and the interpolation product n_interp (latency 3)
//   - the sine output      CMTZ: generated.u.n_sine (sign-extended)  native: native.sy   (latency 4 CMTZ, 5 native)
//   - the operator output  sample and out_tag when out_valid                              (latency 5 CMTZ, 6 native)
// and the exact latency of each from the cycle in_valid was applied, and that nothing extra comes out.
// Exits nonzero ($fatal) on any difference.  Parameters: USE_CMTZ (1 CMTZ, 0 native), VW (tag width).
module op_tb;
    parameter USE_CMTZ = 1, VW = 5, NMAX = 90000;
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

    localparam LAT_SY = USE_CMTZ ? 4 : 5, LAT_OUT = USE_CMTZ ? 5 : 6;   // USE_CMTZ=2: handwritten 5-stage control
    wire [23:0] m_sum; wire m_pv; wire [31:0] m_sy; wire m_sv;
    wire [43:0] m_entry; wire m_ev; wire [25:0] m_interp; wire m_iv;
    generate if (USE_CMTZ==1) begin : mon
        assign m_sum = dut.generated.u.n_angle;  assign m_pv = dut.generated.u.valid_pipe[0];
        assign m_entry = dut.generated.u.n_entry; assign m_ev = dut.generated.u.valid_pipe[1];
        assign m_interp = dut.generated.u.n_interp; assign m_iv = dut.generated.u.valid_pipe[2];
        assign m_sy = {{6{dut.generated.u.n_sine[25]}}, dut.generated.u.n_sine}; assign m_sv = dut.generated.u.valid_pipe[3];
    end else if (USE_CMTZ == 2) begin : mon
        assign m_sum = dut.native5.sum_phase; assign m_pv = dut.native5.v1;
        assign m_entry = {dut.native5.dy, dut.native5.y0}; assign m_ev = dut.native5.v2;
        assign m_interp = dut.native5.interp; assign m_iv = dut.native5.v3;
        assign m_sy = {{6{dut.native5.sine[25]}}, dut.native5.sine}; assign m_sv = dut.native5.v4;
    end else begin : mon
        assign m_sum = dut.native.sum_phase; assign m_pv = dut.native.phase_valid;
        assign m_entry = 44'd0; assign m_ev = 1'b0; assign m_interp = 26'd0; assign m_iv = 1'b0;
        assign m_sy = dut.native.sy; assign m_sv = dut.native.sv;
    end endgenerate
    reg [43:0] exp_entry [0:NMAX-1];
    reg [25:0] exp_interp [0:NMAX-1];
    integer nent = 0, nint = 0;
    reg [63:0] e_entry, e_interp;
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
            r = $fscanf(fe, "%h %h %h %h %h %h\n", e_tag, e_sum, e_sy, e_smp, e_entry, e_interp);
            if (r == 6) begin exp_entry[nexp] = e_entry[43:0]; exp_interp[nexp] = e_interp[25:0]; exp_tag[nexp] = e_tag; exp_sum[nexp] = e_sum; exp_sy[nexp] = e_sy; exp_smp[nexp] = e_smp; nexp = nexp + 1; end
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
        if (errors == 0 && nin == nexp && nsum == nexp && nsy == nexp && (USE_CMTZ==0 || (nent == nexp && nint == nexp)) && nout == nexp && nexp > 0)
            $display("PASS: op_tb USE_CMTZ=%0d VW=%0d: %0d operations in %0d clocks, phase sum, %0s sine and sample all match msfa_model, latencies 1/%0d/%0d",
                     USE_CMTZ, VW, nexp, ncycles, USE_CMTZ != 0 ? "ROM entry, interpolation," : "", LAT_SY, LAT_OUT);
        else
            $fatal(1, "FAIL: op_tb USE_CMTZ=%0d VW=%0d: errors=%0d inputs=%0d sums=%0d sines=%0d outputs=%0d expected=%0d",
                   USE_CMTZ, VW, errors, nin, nsum, nsy, nout, nexp);
        $finish;
    end

    always @(posedge clk) begin
        cyc <= cyc + 1;
        if (in_valid) begin t_in[nin] = cyc; nin = nin + 1; end
        if (m_ev) begin
            if (nent >= nexp) bad("extra entry", nent, 0, 0);
            else begin
                if (m_entry !== exp_entry[nent]) bad("ROM entry", nent, m_entry[31:0], exp_entry[nent][31:0]);
                if (cyc - t_in[nent] != 2) bad("entry latency", nent, cyc - t_in[nent], 2);
            end
            nent = nent + 1;
        end
        if (m_iv) begin
            if (nint >= nexp) bad("extra interp", nint, 0, 0);
            else begin
                if (m_interp !== exp_interp[nint]) bad("interp", nint, m_interp, exp_interp[nint]);
                if (cyc - t_in[nint] != 3) bad("interp latency", nint, cyc - t_in[nint], 3);
            end
            nint = nint + 1;
        end
        if (m_pv) begin
            if (nsum >= nexp) bad("extra phase_valid", nsum, 0, 0);
            else begin
                if (m_sum !== exp_sum[nsum]) bad("phase sum", nsum, m_sum, exp_sum[nsum]);
                if (cyc - t_in[nsum] != 1) bad("phase latency", nsum, cyc - t_in[nsum], 1);
            end
            nsum = nsum + 1;
        end
        if (m_sv) begin
            if (nsy >= nexp) bad("extra sine", nsy, 0, 0);
            else begin
                if (m_sy !== exp_sy[nsy]) bad("sine", nsy, m_sy, exp_sy[nsy]);
                if (cyc - t_in[nsy] != LAT_SY) bad("sine latency", nsy, cyc - t_in[nsy], LAT_SY);
            end
            nsy = nsy + 1;
        end
        if (out_valid) begin
            if (nout >= nexp) bad("extra output", nout, 0, 0);
            else begin
                if (sample !== exp_smp[nout]) bad("sample", nout, sample, exp_smp[nout]);
                if (out_tag !== exp_tag[nout]) bad("tag", nout, out_tag, exp_tag[nout]);
                if (cyc - t_in[nout] != LAT_OUT) bad("output latency", nout, cyc - t_in[nout], LAT_OUT);
            end
            nout = nout + 1;
        end
    end
endmodule
