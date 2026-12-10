#!/usr/bin/env python3
"""Stimulus and expected values for op_tb.v (one fm_stream_op), from msfa_model.

Writes two files:
  op_in.txt   one line per clock: valid phase mod gain tag   (hex).  Invalid cycles carry random garbage on the buses.
  op_exp.txt  one line per VALID input, in order: tag phase_sum sine sample entry interp (hex), where
                phase_sum = (phase + mod) & 0xFFFFFF           (what the CMTZ limb sums plus carries must reproduce)
                sine      = msfa_model.sin_lookup(phase_sum)   (the existing MSFA sine, as a 32-bit value)
                sample    = w32((sine * gain) >> 24)           (the operator output)
                entry     = packed sine-table word {dy[17:0], y0[25:0]} for address phase_sum>>14   (44 bits)
                interp    = (dy * (phase_sum & 0x3FFF)) >> 14, wrapped to 26 bits
              (entry/interp are internal points of the generated CMTZ operator; the native control is not checked there.)

Stimulus: every combination of the byte patterns {00, 01, 7F, 80, FF} in each of the three bytes of both phase and mod
(15,625 pairs: carry out of the low byte alone, out of the middle byte alone, through both boundaries, wrap past 2^24),
then random 24-bit phases and mods, random gains in [0, 2^27), and random idle cycles.  Whole-operator additions
(2026-11, DSP dialect): every one of the 1024 table addresses x fractions {0, 1, 0x3FFF, random} (mod = 0); 6000 operations
with gains over the full signed 28-bit range (outside MSFA's tested non-negative domain: checked against the same formula);
and 256 blocks of 64 samples taken from msfa_model.kernel_compute itself (random phase0, freq, gain1, gain2 in [0, 2^26),
modulation input; the per-sample ramped gain is computed outside the operator, as the model does).  Block outputs are the
model's own `out[]`, not the test's formula.
"""
import argparse, pathlib, random, sys

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "fm1-fm-core" / "model"))
import msfa_model as m

MASK = (1 << 24) - 1
BYTES = (0x00, 0x01, 0x7F, 0x80, 0xFF)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", type=pathlib.Path, required=True)
    ap.add_argument("--vw", type=int, default=5, help="tag width")
    ap.add_argument("--random", type=int, default=30000, help="random valid operations")
    ap.add_argument("--seed", type=int, default=1)
    args = ap.parse_args()
    rnd = random.Random(args.seed)
    ops = []
    pats = [(a << 16) | (b << 8) | c for a in BYTES for b in BYTES for c in BYTES]
    for p in pats:
        for q in pats:
            ops.append((p, q, rnd.randrange(1 << 27), rnd.randrange(1 << args.vw)))
    for _ in range(args.random):
        ops.append((rnd.randrange(1 << 24), rnd.randrange(1 << 24), rnd.choice((0, 1, (1 << 27) - 1, rnd.randrange(1 << 27))),
                    rnd.randrange(1 << args.vw)))
    for a in range(1024):
        for f in (0, 1, 0x3FFF, rnd.randrange(1 << 14)):
            ops.append(((a << 14) | f, 0, rnd.choice((0, 1, (1 << 27) - 1, rnd.randrange(1 << 27))), rnd.randrange(1 << args.vw)))
    for _ in range(6000):
        ops.append((rnd.randrange(1 << 24), rnd.randrange(1 << 24), rnd.randrange(1 << 28), rnd.randrange(1 << args.vw)))
    rnd.shuffle(ops)
    # model-driven blocks: appended unshuffled and in order; expected sample is kernel_compute's own output
    kblocks = []
    for _ in range(256):
        p0, fr = rnd.randrange(1 << 24), rnd.randrange(1 << 24)
        g1, g2 = rnd.randrange(1 << 26), rnd.randrange(1 << 26)
        inp = [rnd.randrange(1 << 32) for _ in range(m.N)]
        out = [0] * m.N
        m.kernel_compute(out, inp, p0, fr, g1, g2, False)
        dgain = (g2 - g1 + (m.N >> 1)) >> m.LG_N
        for i in range(m.N):
            ph = m.w32(p0 + i * fr)
            kblocks.append(((ph & MASK, inp[i] & MASK, m.w32(g1 + (i + 1) * dgain), rnd.randrange(1 << args.vw)), out[i]))
    nrand = len(ops)
    ops += [k[0] for k in kblocks]
    kexp = {nrand + i: k[1] for i, k in enumerate(kblocks)}
    cover = {"carry_lo": 0, "carry_mid": 0, "carry_both": 0, "wrap": 0}
    with open(args.out / "op_in.txt", "w") as fi, open(args.out / "op_exp.txt", "w") as fe:
        cycles = 0
        for oi, (ph, md, gn, tg) in enumerate(ops):
            for _ in range(rnd.choice((0, 0, 0, 1, 1, 2, 5))):                    # idle cycles with garbage on the buses
                fi.write("0 %06x %06x %07x %x\n" % (rnd.randrange(1 << 24), rnd.randrange(1 << 24),
                                                      rnd.randrange(1 << 28), rnd.randrange(1 << args.vw)))
                cycles += 1
            fi.write("1 %06x %06x %07x %x\n" % (ph, md, gn, tg)); cycles += 1
            s = (ph + md) & MASK
            sy = m.sin_lookup(s)
            gs = gn - (1 << 28) if gn >> 27 else gn          # 28-bit signed
            smp = m.w32((sy * gs) >> 24)
            if oi in kexp:
                assert smp == kexp[oi], ("model kernel disagrees with formula", oi)
            pi = (s >> 13) & 0x7FE
            dy, y0 = m.SINTAB[pi], m.SINTAB[pi + 1]
            entry = ((dy & 0x3FFFF) << 26) | (y0 & 0x3FFFFFF)
            interp = ((dy * (s & 0x3FFF)) >> 14) & 0x3FFFFFF
            fe.write("%x %06x %08x %08x %011x %07x\n" % (tg, s, sy & 0xFFFFFFFF, smp & 0xFFFFFFFF, entry, interp))
            lo = (ph & 0xFF) + (md & 0xFF) > 0xFF
            mid = ((ph >> 8) & 0xFF) + ((md >> 8) & 0xFF) + lo > 0xFF
            cover["carry_lo"] += lo and not mid
            cover["carry_mid"] += mid and not lo
            cover["carry_both"] += lo and mid
            cover["wrap"] += (((ph >> 16) & 0xFF) + ((md >> 16) & 0xFF) + mid) > 0xFF
        for _ in range(40):                                                         # drain
            fi.write("0 000000 000000 0000000 0\n"); cycles += 1
    print("%d operations, %d clocks; coverage: %s" % (len(ops), cycles, cover))


if __name__ == "__main__":
    main()
