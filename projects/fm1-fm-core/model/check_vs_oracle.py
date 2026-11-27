#!/usr/bin/env python3
"""Check msfa_model.py against the real msfa C++ (oracle/), bit for bit.

    ./oracle/build.sh && python3 check_vs_oracle.py [seed]

Generates seeded random vectors, runs the oracle binary and the Python model
on them, and reports every mismatch.  Exit status 0 only if everything matches.
"""
import random
import subprocess
import sys
import tempfile
import os

import msfa_model as m

HERE = os.path.dirname(os.path.abspath(__file__))
ORACLE = os.path.join(HERE, "oracle", "oracle")
N = m.N


def i32(rng):
    return rng.randint(-(1 << 31), (1 << 31) - 1)


def gen(seed):
    """Yield (tokens, expected_lines) records.  expected_lines come from the model."""
    rng = random.Random(seed)
    recs = []

    # ---- tables
    recs.append(("TABLES", [], [("SINTAB", m.SINTAB), ("EXP2TAB", m.EXP2TAB),
                                ("FREQLUT", m.FREQLUT)]))

    # ---- scalar lookups
    edge = [0, 1, -1, 1 << 23, -(1 << 23), (1 << 24) - 1, (1 << 31) - 1, -(1 << 31)]
    xs = edge + [i32(rng) for _ in range(4000)]
    recs.append(("SIN", [len(xs)] + xs, [("SIN", [m.sin_lookup(x) for x in xs])]))
    xs = [rng.randint(-25 << 24, (7 << 24) - 1) for _ in range(4000)] + [-25 << 24, (7 << 24) - 1, 0]
    recs.append(("EXP2", [len(xs)] + xs, [("EXP2", [m.exp2_lookup(x) for x in xs])]))
    xs = [rng.randint(-8 << 24, (21 << 24) - 1) for _ in range(4000)] + [0, 20 << 24, (20 << 24) + 12345]
    recs.append(("FREQ", [len(xs)] + xs, [("FREQ", [m.freqlut_lookup(x) for x in xs])]))

    # ---- op kernels
    def rand_out():
        base = rng.choice([1 << 20, 1 << 26, 1 << 30, 1 << 31])
        return [max(-(1 << 31), min((1 << 31) - 1, rng.randint(-base, base))) for _ in range(N)]

    for _ in range(60):
        phase, freq = i32(rng), rng.choice([rng.randint(0, 1 << 23), i32(rng)])
        g1, g2 = rng.randint(0, 1 << 26), rng.randint(0, 1 << 26)
        add = rng.randint(0, 1)
        out0 = rand_out()
        out = list(out0)
        m.kernel_pure(out, phase, freq, g1, g2, add)
        recs.append(("PURE", [phase, freq, g1, g2, add] + out0, [("PURE", out)]))

        inp = [rng.randint(-(1 << 24), 1 << 24) for _ in range(N)]
        out = list(out0)
        m.kernel_compute(out, inp, phase, freq, g1, g2, add)
        recs.append(("NORM", [phase, freq, g1, g2, add] + inp + out0, [("NORM", out)]))

        fbs, fb0, fb1 = rng.randint(0, 7), rng.randint(-(1 << 24), 1 << 24), rng.randint(-(1 << 24), 1 << 24)
        out = list(out0)
        fb = [fb0, fb1]
        m.kernel_fb(out, phase, freq, g1, g2, fb, fbs, add)
        recs.append(("FB", [phase, freq, g1, g2, add, fbs, fb0, fb1] + out0,
                     [("FB", out), ("FBBUF", fb)]))

    # ---- envelopes
    def env_case(nblocks):
        rates = [rng.randint(0, 99) for _ in range(4)]
        levels = [rng.randint(0, 99) for _ in range(4)]
        outlevel = rng.randint(0, 127) << 5
        outlevel = max(0, outlevel + rng.randint(-200, 200))
        rs = rng.randint(0, 31)
        keyup = rng.randint(1, nblocks)
        e = m.Env()
        e.init(rates, levels, outlevel, rs)
        res = []
        for b in range(nblocks):
            if b == keyup:
                e.keydown(False)
            res.append(e.getsample())
        recs.append(("ENV", rates + levels + [outlevel, rs, nblocks, keyup], [("ENV", res)]))

    # Directed: every rate through the "static" (timed hold) path.  Random
    # envelopes almost never hit it: it needs L1 == 0 (static attack) or two
    # equal consecutive levels (static hold at stage 3).  Found by mutation
    # testing.  (Mutations must be >= one 64-sample block, e.g. += 2000: the
    # countdown runs in blocks, so a +1 mutation is invisible by construction.)
    def env_directed(rates, levels, outlevel, rs, nblocks, keyup):
        e = m.Env()
        e.init(rates, levels, outlevel, rs)
        res = []
        for b in range(nblocks):
            if b == keyup:
                e.keydown(False)
            res.append(e.getsample())
        recs.append(("ENV", rates + levels + [outlevel, rs, nblocks, keyup], [("ENV", res)]))

    for r in range(100):
        for rs in (0, 9):
            n = 32000 if r < 40 else 6000
            env_directed([r, 99, r, 99], [0, 80, 80, 0], 99 << 5, rs, n, n - 1000)
            env_directed([r, r, r, r], [99, 50, 50, 10], 70 << 5, rs, 4000, 3000)

    for _ in range(150):
        env_case(4000)
    for _ in range(12):
        env_case(40000)

    # ---- full 6-op render, all algorithms
    for alg in range(32):
        for _ in range(3):
            fbs = rng.choice([0, 1, 2, 3, 4, 5, 6, 7, 16])
            nblocks = 6
            params = [m.OpParams(0, rng.choice([0, rng.randint(0, 1 << 24)]),
                                 rng.randint(0, 1 << 23), i32(rng)) for _ in range(6)]
            head = [alg, fbs, nblocks]
            for p in params:
                head += [p.gain_out, p.freq, p.phase]
            lv = []
            outs = []
            fb = [0, 0]
            for b in range(nblocks):
                levels = [rng.choice([0, rng.randint(0, 1 << 20), rng.randint(8 << 24, 15 << 24),
                                      rng.randint(0, 16 << 24)]) for _ in range(6)]
                lv += levels
                for p, l in zip(params, levels):
                    p.level_in = l
                out = [0] * N
                m.fmcore_render(out, params, alg, fb, fbs)
                outs.append(("RENDER", out))
            outs.append(("RSTATE", [p.gain_out for p in params] + [p.phase for p in params] + fb))
            # tokens: header, then per block 6 levels (reader reads them lazily)
            recs.append(("RENDER", head + lv, outs))
    return recs


def run(seed):
    recs = gen(seed)
    with tempfile.TemporaryDirectory() as d:
        vf = os.path.join(d, "vectors.txt")
        with open(vf, "w") as f:
            for cmd, toks, _ in recs:
                f.write(cmd + " " + " ".join(str(t) for t in toks) + "\n")
        res = subprocess.run([ORACLE, vf], capture_output=True, text=True, check=True).stdout
    got = res.splitlines()
    exp = []
    for _, _, lines in recs:
        for tag, vals in lines:
            exp.append((tag, vals))
    if len(got) != len(exp):
        print("FAIL: oracle produced %d lines, model %d" % (len(got), len(exp)))
        return 1
    bad = {}
    n_ok = 0
    for idx, (line, (tag, vals)) in enumerate(zip(got, exp)):
        parts = line.split()
        gtag, gvals = parts[0], [int(x) for x in parts[1:]]
        if gtag == tag and gvals == vals:
            n_ok += 1
            continue
        first = next((i for i, (a, b) in enumerate(zip(gvals, vals)) if a != b), None)
        bad.setdefault(tag, []).append((idx, first, gvals[first] if first is not None else None,
                                        vals[first] if first is not None else None, len(gvals), len(vals)))
    kinds = {}
    for tag, _ in exp:
        kinds[tag] = kinds.get(tag, 0) + 1
    for tag in sorted(kinds):
        nbad = len(bad.get(tag, []))
        print("%-8s %5d records  %s" % (tag, kinds[tag], "ok" if not nbad else "%d MISMATCH" % nbad))
        for b in bad.get(tag, [])[:3]:
            print("   record %d: first diff at sample %s: oracle=%s model=%s (len %d vs %d)" % b)
    if bad:
        print("FAIL")
        return 1
    print("PASS: %d records bit-identical (seed %d)" % (n_ok, seed))
    return 0


if __name__ == "__main__":
    sys.exit(run(int(sys.argv[1]) if len(sys.argv) > 1 else 1))
