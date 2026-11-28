#!/usr/bin/env python3
"""Stimulus and expected values for op_tb.v (one fm_stream_op), from msfa_model.

Writes two files:
  op_in.txt   one line per clock: valid phase mod gain tag   (hex).  Invalid cycles carry random garbage on the buses.
  op_exp.txt  one line per VALID input, in order: tag phase_sum sine sample (hex), where
                phase_sum = (phase + mod) & 0xFFFFFF           (what the CMTZ limb sums plus carries must reproduce)
                sine      = msfa_model.sin_lookup(phase_sum)   (the existing MSFA sine, as a 32-bit value)
                sample    = w32((sine * gain) >> 24)           (the operator output)

Stimulus: every combination of the byte patterns {00, 01, 7F, 80, FF} in each of the three bytes of both phase and mod
(15,625 pairs: carry out of the low byte alone, out of the middle byte alone, through both boundaries, wrap past 2^24),
then random 24-bit phases and mods, random gains in [0, 2^27), and random idle cycles.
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
    rnd.shuffle(ops)
    cover = {"carry_lo": 0, "carry_mid": 0, "carry_both": 0, "wrap": 0}
    with open(args.out / "op_in.txt", "w") as fi, open(args.out / "op_exp.txt", "w") as fe:
        cycles = 0
        for (ph, md, gn, tg) in ops:
            for _ in range(rnd.choice((0, 0, 0, 1, 1, 2, 5))):                    # idle cycles with garbage on the buses
                fi.write("0 %06x %06x %07x %x\n" % (rnd.randrange(1 << 24), rnd.randrange(1 << 24),
                                                      rnd.randrange(1 << 28), rnd.randrange(1 << args.vw)))
                cycles += 1
            fi.write("1 %06x %06x %07x %x\n" % (ph, md, gn, tg)); cycles += 1
            s = (ph + md) & MASK
            sy = m.sin_lookup(s)
            smp = m.w32((sy * gn) >> 24)
            fe.write("%x %06x %08x %08x\n" % (tg, s, sy & 0xFFFFFFFF, smp & 0xFFFFFFFF))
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
