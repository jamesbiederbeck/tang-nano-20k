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
MUT = [  # name, variant, file, old, new   (whole-operator version: the generated operator itself is broken for the cmtz cases)
    ("hwmut-gen-address-slice", "cmtz",   "cmtz_fm_operator.v", "n_angle[23:14]", "n_angle[22:13]"),
    ("hwmut-gen-gain-early",    "cmtz",   "cmtz_fm_operator.v", "$signed(d_gain_4)", "$signed(d_gain_3)"),
    ("hwmut-cmtz-tag-dropped",  "cmtz",   "engine.v", "assign out_tag=tags[4];", "assign out_tag={VW{1'b0}};"),
    ("hwmut-native-xor",        "native", "engine.v", "sum_phase <= phase + mod_phase;", "sum_phase <= phase ^ mod_phase;"),
]
for name, var, fname, old, new in MUT:
    d = out / name; shutil.rmtree(d, ignore_errors=True)
    shutil.copytree(gens[var], d, ignore=shutil.ignore_patterns("_build", "*.vvp", "*.pnr*", "*.fs", "*.json", "*.log", "*.err"))
    txt = (d / fname).read_text(); assert txt.count(old) == 1, name
    (d / fname).write_text(txt.replace(old, new))
    r = subprocess.run("source %s >/dev/null 2>&1; cd %s && apio build > apio.log 2>&1" % (os.environ["TANG_ENV"], d), shell=True, executable="/bin/bash")
    fs = d / "_build/default/hardware.fs"
    print(("%s: %s" % (name, fs)) if fs.exists() else ("%s: BUILD FAILED" % name), flush=True)
