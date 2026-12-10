#!/usr/bin/env python3
"""Mutation test of engine.v: break one thing at a time in a copy and check that the tests notice.
  TANG_ENV=.../env.sh python3 mutate.py GENDIR_CMTZ16 GENDIR_NATIVE16
GENDIR_* are prepare.py output directories with --voices 16 (cmtz and native).  Mutants edit engine.v or the generated cmtz_fm_operator.v.  Each mutant is run through
  op   run_op_tests.sh (operator vs msfa_model, intermediate points, latencies) for the mode it applies to, tag width 5
  top  the integrated testbench (final samples, tags, overrun) for the 16-voice cmtz or native directory
A mutant is CAUGHT if a test fails.  A mutant that nothing catches is reported, not hidden.
The WITNESS mutant is expected to SURVIVE: it restores the original `!=` compare (blind to X) together with a fault that
only produces X, which shows the original checker would have missed it; the same fault alone must be caught."""
import os, pathlib, shutil, subprocess, sys, tempfile

HERE = pathlib.Path(__file__).resolve().parent
ENGINE = (HERE / "engine.v").read_text()
ENV = os.environ["TANG_ENV"]

import re
def _flip_rom(addr):
    return ("RE:(10'd%d: n_entry <= 44'h)([0-9a-f]+)" % addr, lambda m: m.group(1) + "%x" % (int(m.group(2), 16) ^ 1))

# (name, mode it applies to, target file, edits)   edits: list of (old, new); old "RE:<regex>" with callable new = regex substitution
# Whole-operator version (2026-11): the generated cmtz_fm_operator.v is itself mutated; the phase-adder mutants of the earlier
# experiment no longer apply (that module no longer exists).
G, E = "gen", "engine"
MUTANTS = [
    # --- the compiler-generated operator (CMTZ only)
    ("gen: ROM address slice shifted [22:13]",      "cmtz", G, [("n_angle[23:14]", "n_angle[22:13]")]),
    ("gen: fraction slice shifted [14:1]",           "cmtz", G, [("n_angle[13:0]", "n_angle[14:1]")]),
    ("gen: angle adder is xor",                      "cmtz", G, [("n_angle <= in_phase + in_modulation", "n_angle <= in_phase ^ in_modulation")]),
    ("gen: angle adder carry-in 1",                  "cmtz", G, [("n_angle <= in_phase + in_modulation", "n_angle <= in_phase + in_modulation + 24'd1")]),
    ("gen: ROM entry 0 bit0 flipped",                "cmtz", G, [_flip_rom(0)]),
    ("gen: ROM entry 513 bit0 flipped",              "cmtz", G, [_flip_rom(513)]),
    ("gen: ROM entry 1023 bit0 flipped",             "cmtz", G, [_flip_rom(1023)]),
    ("gen: delta sign lost (zero-extended)",         "cmtz", G, [("$signed(n_delta)", "$signed({1'b0,n_delta})")]),
    ("gen: delta slice off by one bit",              "cmtz", G, [("n_entry[43:26]", "n_entry[42:25]")]),
    ("gen: base slice off by one bit",               "cmtz", G, [("n_entry[25:0];", "n_entry[26:1];")]),
    ("gen: fraction not delayed (misaligned)",       "cmtz", G, [("$signed({1'b0,d_fraction_2})", "$signed({1'b0,n_fraction})")]),
    ("gen: fraction treated as signed",              "cmtz", G, [("$signed({1'b0,d_fraction_2})", "$signed(d_fraction_2)")]),
    ("gen: interpolation shift 13",                  "cmtz", G, [("prod_interp >>> 14", "prod_interp >>> 13")]),
    ("gen: interpolation shift 15",                  "cmtz", G, [("prod_interp >>> 14", "prod_interp >>> 15")]),
    ("gen: base not delayed (misaligned)",           "cmtz", G, [("d_base_3 + n_interp", "n_base + n_interp")]),
    ("gen: sine = base - interp",                    "cmtz", G, [("d_base_3 + n_interp", "d_base_3 - n_interp")]),
    ("gen: gain one stage early",                    "cmtz", G, [("$signed(d_gain_4)", "$signed(d_gain_3)")]),
    ("gen: gain delay chain cut (stage 2 from input)", "cmtz", G, [("d_gain_2 <= d_gain_1", "d_gain_2 <= in_gain")]),
    ("gen: gain treated unsigned (negative gain only)", "cmtz", G, [("$signed(d_gain_4)", "$signed({1'b0,d_gain_4})")]),
    ("gen: output shift 23",                         "cmtz", G, [("prod_sample >>> 24", "prod_sample >>> 23")]),
    ("gen: valid one stage early",                   "cmtz", G, [("valid_pipe[4];", "valid_pipe[3];")]),
    # --- the handwritten MSFA-sine control (native only)
    ("native adder: xor instead of add",   "native", E, [("sum_phase <= phase + mod_phase;", "sum_phase <= phase ^ mod_phase;")]),
    ("native adder: carry-in of 1",        "native", E, [("sum_phase <= phase + mod_phase;", "sum_phase <= phase + mod_phase + 24'd1;")]),
    ("native: gain delay one stage early", "native", E, [("$signed(sy[25:0]) * $signed(gp[3])", "$signed(sy[25:0]) * $signed(gp[2])")]),
    ("native: gain delay one stage late",  "native", E, [("wire sv;", "wire sv; reg signed [27:0] gx; always @(posedge clk) gx <= gp[3];"),
                                                      ("$signed(sy[25:0]) * $signed(gp[3])", "$signed(sy[25:0]) * $signed(gx)")]),
    ("native: gain delay chain cut short", "native", E, [("for(j=1;j<4;j=j+1) begin", "for(j=1;j<3;j=j+1) begin")]),
    ("native: tag one stage early",        "native", E, [("tag_out <= tp[3];", "tag_out <= tp[2];")]),
    ("native: tag one stage late",         "native", E, [("wire sv;", "wire sv; reg [VW-1:0] tx; always @(posedge clk) tx <= tp[3];"),
                                                      ("tag_out <= tp[3];", "tag_out <= tx;")]),
    ("native: tag dropped at lane output", "native", E, [("tag_out <= tp[3];", "tag_out <= {VW{1'b0}};")]),
    # --- tag path of the generated variant lives in engine.v
    ("cmtz tag: one stage early",          "cmtz", E, [("assign out_tag=tags[4];", "assign out_tag=tags[3];")]),
    ("cmtz tag: one stage late",           "cmtz", E, [("assign out_tag=tags[4];", "reg [VW-1:0] tl; always @(posedge clk) tl <= tags[4]; assign out_tag=tl;")]),
    ("cmtz tag: dropped at lane output",   "cmtz", E, [("assign out_tag=tags[4];", "assign out_tag={VW{1'b0}};")]),
    # --- scheduler/state/BIST, shared by both variants
    ("engine: context tag issued wrong",   "both", E, [("addr_q <= addr; tag_q <= voice;", "addr_q <= addr; tag_q <= voice ^ 1;")]),
    ("engine: modulation filed under wrong context", "both", E, [("mods[sample_tag] <= sample[23:0];", "mods[voice] <= sample[23:0];")]),
    ("engine: modulation not carried (op>0 gets 0)", "both", E, [("mod_q <= op==0 ? 24'b0 : mods[voice];", "mod_q <= 24'b0;")]),
    ("engine: gain constant (wrong gain per voice)", "both", E, [("step_q <= step; gain_q <= gain;", "step_q <= step; gain_q <= 28'sd2097152;")]),
    ("engine: phase step wrong",           "both", E, [("step_q <= step; gain_q <= gain;", "step_q <= step ^ 24'd1; gain_q <= gain;")]),
    ("BIST: tag check removed (redundant?)", "both", E, [("tag_bad <= tag !== address[VW-1:0];", "tag_bad <= 1'b0;")]),
    ("BIST: tag check expects the wrong tag", "both", E, [("tag_bad <= tag !== address[VW-1:0];", "tag_bad <= tag !== (address[VW-1:0] ^ 1);")]),
    ("WITNESS: old X-blind compare + misfiled modulation", "both", E,
     [("if(got!==expected || tag_bad!==1'b0) begin", "if(got!=expected || tag_bad) begin"),
      ("mods[sample_tag] <= sample[23:0];", "mods[voice] <= sample[23:0];")]),
]


def apply(text, edits):
    for a, b in edits:
        if a.startswith("RE:"):
            text, n = re.subn(a[3:], b, text)
            if n != 1:
                return None, "regex matched %d times" % n
        else:
            if text.count(a) != 1:
                return None, "'%s' found %d times" % (a[:30], text.count(a))
            text = text.replace(a, b)
    return text, None


def run(cmd, env=None, cwd=None, timeout=900):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True, env=env, cwd=cwd, timeout=timeout, executable="/bin/bash")


def main():
    gens = {"cmtz": pathlib.Path(sys.argv[1]).resolve(), "native": pathlib.Path(sys.argv[2]).resolve()}
    work = pathlib.Path(tempfile.mkdtemp(prefix="mut."))
    # baseline: both must pass unmutated, or the table means nothing
    print("%-48s %-10s %-22s %s" % ("mutant", "applies to", "operator tests", "integrated testbench (V=16)"))
    rows = []
    GENF = "cmtz_fm_operator.v"
    for name, mode, target, edits in [("(unmutated)", "both", E, [])] + MUTANTS:
        res = {}
        for m in ("cmtz", "native"):
            if mode not in ("both", m):
                continue
            eng_text = ENGINE
            gen_text = (gens[m] / GENF).read_text()
            if edits:
                if target == E:
                    eng_text, err = apply(ENGINE, edits)
                else:
                    gen_text, err = apply(gen_text, edits)
                if err:
                    print("%-48s MUTATION DID NOT APPLY (%s)" % (name, err)); break
            g = work / ("gen-" + m)
            shutil.rmtree(g, ignore_errors=True)
            shutil.copytree(gens[m], g, ignore=shutil.ignore_patterns("_build", "*.vvp", "*.pnr*", "*.fs", "*.json", "*.log", "*.err"))
            (g / GENF).write_text(gen_text); (g / "engine.v").write_text(eng_text)
            op = run("TANG_ENV=%s MODES=%d VWS=5 %s/run_op_tests.sh %s %s" % (ENV, 1 if m == "cmtz" else 0, HERE, g, g / "engine.v"))
            op_ok = op.returncode == 0
            top = run("source %s >/dev/null 2>&1; cd %s && iverilog -g2012 -s fm_stream_top_tb -o t.vvp *.v 2>t.err && timeout 300 vvp t.vvp 2>&1 | grep -E 'PASS|FAIL|fatal|timeout' | head -1" % (ENV, g))
            top_txt = top.stdout.strip() or "NO RESULT (elaboration error)"
            res[m] = (op_ok, "PASS" in top_txt, top_txt)
        for m, (op_ok, top_ok, top_txt) in res.items():
            verdict_op = "pass" if op_ok else "FAIL (caught)"
            verdict_top = "pass" if top_ok else "FAIL (caught)"
            print("%-48s %-10s %-22s %s" % (name if len(res) == 1 or m == "cmtz" else "", m, verdict_op, verdict_top), flush=True)
            rows.append((name, m, op_ok, top_ok))
    base = [r for r in rows if r[0] == "(unmutated)"]
    survivors = [r for r in rows if r[0] != "(unmutated)" and r[2] and r[3]]
    print("\nbaseline passes: %s" % all(r[2] and r[3] for r in base))
    print("mutants that NO test caught: %s" % (", ".join("%s [%s]" % (r[0], r[1]) for r in survivors) or "none"))
    shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    main()
