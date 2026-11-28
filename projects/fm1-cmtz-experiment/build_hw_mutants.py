#!/usr/bin/env python3
"""Hardware negative controls: build BIST bitstreams whose engine is deliberately broken, so the board can be shown to
report a mismatch (LED4, pattern 101010) and not a PASS.  Each mutant is built from a 32-voice prepare.py directory.
  TANG_ENV=.../env.sh python3 build_hw_mutants.py OUTDIR GEN_CMTZ32 GEN_NATIVE32
Prints OUTDIR/<name>/_build/default/hardware.fs for each built mutant."""
import os, pathlib, shutil, subprocess, sys
HERE = pathlib.Path(__file__).resolve().parent
ENGINE = (HERE / "engine.v").read_text()
out = pathlib.Path(sys.argv[1]).resolve(); out.mkdir(parents=True, exist_ok=True)
gens = {"cmtz": pathlib.Path(sys.argv[2]).resolve(), "native": pathlib.Path(sys.argv[3]).resolve()}
MUT = [  # name, variant, old, new
    ("hwmut-carry-low-mid",  "cmtz",   "wire [9:0] m = s1 + {9'b0,s0[8]};", "wire [9:0] m = s1;"),
    ("hwmut-gain-early",     "cmtz",   "$signed(sy[25:0]) * $signed(gp[3])", "$signed(sy[25:0]) * $signed(gp[2])"),
    ("hwmut-tag-dropped",    "cmtz",   "out_tag <= tp[3];", "out_tag <= {VW{1'b0}};"),
    ("hwmut-native-xor",     "native", "s <= phase + mod_phase;", "s <= phase ^ mod_phase;"),
]
for name, var, old, new in MUT:
    assert ENGINE.count(old) == 1, name
    d = out / name; shutil.rmtree(d, ignore_errors=True)
    shutil.copytree(gens[var], d, ignore=shutil.ignore_patterns("_build", "*.vvp", "*.pnr*", "*.fs", "*.json", "*.log", "*.err"))
    (d / "engine.v").write_text(ENGINE.replace(old, new))
    r = subprocess.run("source %s >/dev/null 2>&1; cd %s && apio build > apio.log 2>&1" % (os.environ["TANG_ENV"], d), shell=True, executable="/bin/bash")
    fs = d / "_build/default/hardware.fs"
    print(("%s: %s" % (name, fs)) if fs.exists() else ("%s: BUILD FAILED" % name), flush=True)
