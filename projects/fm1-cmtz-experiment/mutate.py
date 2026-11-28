#!/usr/bin/env python3
"""Mutation test of engine.v: break one thing at a time in a copy and check that the tests notice.
  TANG_ENV=.../env.sh python3 mutate.py GENDIR_CMTZ16 GENDIR_NATIVE16
GENDIR_* are prepare.py output directories with --voices 16 (cmtz and native).  Each mutant is run through
  op   run_op_tests.sh (operator vs msfa_model, intermediate points, latencies) for the mode it applies to, tag width 5
  top  the integrated testbench (final samples, tags, overrun) for the 16-voice cmtz or native directory
A mutant is CAUGHT if a test fails.  A mutant that nothing catches is reported, not hidden.
The WITNESS mutant is expected to SURVIVE: it restores the original `!=` compare (blind to X) together with a fault that
only produces X, which shows the original checker would have missed it; the same fault alone must be caught."""
import os, pathlib, shutil, subprocess, sys, tempfile

HERE = pathlib.Path(__file__).resolve().parent
ENGINE = (HERE / "engine.v").read_text()
ENV = os.environ["TANG_ENV"]

# (name, mode it applies to, exact old text, new text)
MUTANTS = [
    ("carry: low->mid carry dropped",      "cmtz",   "wire [9:0] m = s1 + {9'b0,s0[8]};", "wire [9:0] m = s1;"),
    ("carry: mid->high carry dropped",     "cmtz",   "wire [9:0] h = s2 + {9'b0,m[8]};", "wire [9:0] h = s2;"),
    ("carry: wrong bit (s0[7]) used",      "cmtz",   "wire [9:0] m = s1 + {9'b0,s0[8]};", "wire [9:0] m = s1 + {9'b0,s0[7]};"),
    ("carry: high takes low's carry",      "cmtz",   "wire [9:0] h = s2 + {9'b0,m[8]};", "wire [9:0] h = s2 + {9'b0,s0[8]};"),
    ("limb wiring: high mod byte wrong",   "cmtz",   ".in_embed_5({2'b0,mod_phase[23:16]})", ".in_embed_5({2'b0,mod_phase[15:8]})"),
    ("native adder: xor instead of add",   "native", "s <= phase + mod_phase;", "s <= phase ^ mod_phase;"),
    ("native adder: carry-in of 1",        "native", "s <= phase + mod_phase;", "s <= phase + mod_phase + 24'd1;"),
    ("gain delay one stage early",         "both",   "$signed(sy[25:0]) * $signed(gp[3])", "$signed(sy[25:0]) * $signed(gp[2])"),
    ("gain delay one stage late",          "both",   [("wire sv;", "wire sv; reg signed [27:0] gx; always @(posedge clk) gx <= gp[3];"),
                                                      ("$signed(sy[25:0]) * $signed(gp[3])", "$signed(sy[25:0]) * $signed(gx)")], None),
    ("gain delay chain cut short",         "both",   "for(j=1;j<4;j=j+1) begin", "for(j=1;j<3;j=j+1) begin"),
    ("tag one stage early",                "both",   "out_tag <= tp[3];", "out_tag <= tp[2];"),
    ("tag one stage late",                "both",   [("wire sv;", "wire sv; reg [VW-1:0] tx; always @(posedge clk) tx <= tp[3];"),
                                                      ("out_tag <= tp[3];", "out_tag <= tx;")], None),
    ("tag dropped at the lane output",     "both",   "out_tag <= tp[3];", "out_tag <= {VW{1'b0}};"),
    ("engine: context tag issued wrong",   "both",   "addr_q <= addr; tag_q <= voice;", "addr_q <= addr; tag_q <= voice ^ 1;"),
    ("engine: modulation filed under wrong context", "both", "mods[sample_tag] <= sample[23:0];", "mods[voice] <= sample[23:0];"),
    ("engine: modulation not carried (op>0 gets 0)", "both", "mod_q <= op==0 ? 24'b0 : mods[voice];", "mod_q <= 24'b0;"),
    ("BIST: tag check removed (redundant?)", "both", "tag_bad <= tag !== address[VW-1:0];", "tag_bad <= 1'b0;"),
    ("BIST: tag check expects the wrong tag", "both", "tag_bad <= tag !== address[VW-1:0];", "tag_bad <= tag !== (address[VW-1:0] ^ 1);"),
    ("WITNESS: old X-blind compare + misfiled modulation", "both",
     [("if(got!==expected || tag_bad!==1'b0) begin", "if(got!=expected || tag_bad) begin"),
      ("mods[sample_tag] <= sample[23:0];", "mods[voice] <= sample[23:0];")], None),
]


def run(cmd, env=None, cwd=None, timeout=900):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True, env=env, cwd=cwd, timeout=timeout, executable="/bin/bash")


def main():
    gens = {"cmtz": pathlib.Path(sys.argv[1]).resolve(), "native": pathlib.Path(sys.argv[2]).resolve()}
    work = pathlib.Path(tempfile.mkdtemp(prefix="mut."))
    # baseline: both must pass unmutated, or the table means nothing
    print("%-48s %-10s %-22s %s" % ("mutant", "applies to", "operator tests", "integrated testbench (V=16)"))
    rows = []
    for name, mode, old, new in [("(unmutated)", "both", "", "")] + MUTANTS:
        edits = old if isinstance(old, list) else ([(old, new)] if old else [])
        text = ENGINE
        applied = True
        for a, b in edits:
            if text.count(a) != 1:
                print("%-48s MUTATION DID NOT APPLY ('%s' found %d times)" % (name, a[:30], text.count(a))); applied = False; break
            text = text.replace(a, b)
        if not applied:
            continue
        eng = work / "engine.v"; eng.write_text(text)
        res = {}
        for m in ("cmtz", "native"):
            if mode not in ("both", m):
                continue
            op = run("TANG_ENV=%s MODES=%d VWS=5 %s/run_op_tests.sh %s %s" % (ENV, 1 if m == "cmtz" else 0, HERE, gens[m], eng))
            op_ok = op.returncode == 0
            d = work / ("top-" + m); shutil.rmtree(d, ignore_errors=True); shutil.copytree(gens[m], d, ignore=shutil.ignore_patterns("_build", "*.vvp", "*.pnr*", "*.fs", "*.json", "*.log"))
            shutil.copyfile(eng, d / "engine.v")
            top = run("source %s >/dev/null 2>&1; cd %s && iverilog -g2012 -s fm_stream_top_tb -o t.vvp *.v 2>t.err && timeout 300 vvp t.vvp 2>&1 | grep -E 'PASS|FAIL|fatal|timeout' | head -1" % (ENV, d))
            top_txt = top.stdout.strip() or "NO RESULT (elaboration error)"
            top_ok = "PASS" in top_txt
            res[m] = (op_ok, top_ok, top_txt)
        for m, (op_ok, top_ok, top_txt) in res.items():
            verdict_op = "pass" if op_ok else "FAIL (caught)"
            verdict_top = "pass" if top_ok else "FAIL (caught)"
            print("%-48s %-10s %-22s %s" % (name if len(res) == 1 or m == "cmtz" else "", m, verdict_op, verdict_top))
            rows.append((name, m, op_ok, top_ok))
    base = [r for r in rows if r[0] == "(unmutated)"]
    survivors = [r for r in rows if r[0] != "(unmutated)" and r[2] and r[3]]
    print("\nbaseline passes: %s" % all(r[2] and r[3] for r in base))
    print("mutants that NO test caught: %s" % (", ".join("%s [%s]" % (r[0], r[1]) for r in survivors) or "none"))
    shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    main()
