#!/usr/bin/env python3
"""Judge fm_note: read note_samples.txt (written by fm_note_tb) and compare every sample, bit for bit,
with msfa_model.fmcore_render driven the way fm_note is meant to drive it."""
import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import msfa_model as m

FREQ_C = FREQ_M = 153791
LEVEL_C, LEVEL_M = 10 << 24, [0, 10 << 24, 11 << 24, 12 << 24]   # replaced by the testbench's "P" line
ALG, FBS = 0, 7

toggles, depths, got = [], [], []
for line in open(sys.argv[1] if len(sys.argv) > 1 else "note_samples.txt"):
    t = line.split()
    if t[0] == "G": toggles.append((int(t[1]), int(t[2])))
    elif t[0] == "S": got.append(int(t[1]))
    elif t[0] == "D": depths.append((int(t[1]), int(t[2])))
    elif t[0] == "P": LEVEL_C, LEVEL_M = int(t[1]), [0, int(t[2]), int(t[3]), int(t[4])]

nblk = len(got) // 64
if nblk < 8:
    sys.exit("FAIL: only %d samples, too few" % len(got))
got = got[:nblk * 64]               # a run that stops mid-block: compare the whole blocks

params = [m.OpParams(level_in=0, gain_out=0, freq=0, phase=0) for _ in range(6)]
params[4].freq, params[5].freq = FREQ_M, FREQ_C
fb = [0, 0]
exp, gates, dseen = [], [], []
for k in range(nblk):
    g = 0
    for (t, v) in toggles:
        if t <= 64 * k: g = v           # gate as it stands when the block's first tick arrives
    gates.append(g)
    d = 0
    for (t, v) in depths:
        if t <= 64 * k: d = v
    dseen.append(d)
    params[4].level_in = LEVEL_M[d] if g else 0
    params[5].level_in = LEVEL_C if g else 0
    out = [0] * 64
    m.fmcore_render(out, params, ALG, fb, FBS)
    exp += [max(-32768, min(32767, v >> 8)) for v in out]

bad = [i for i in range(len(exp)) if exp[i] != got[i]]
on_blocks = sum(gates)
peak_on = max((abs(v) for i, v in enumerate(got) if gates[i // 64]), default=0)
silent_off = all(v == 0 for i, v in enumerate(got) if not gates[i // 64] and i // 64 > 0
                 and not gates[i // 64 - 1])
if len({d for d, g in zip(dseen, gates) if g}) < 4:
    sys.exit("FAIL: test is vacuous: not every depth was heard with the gate on")
print("blocks %d (gate on in %d), samples %d, peak while on %d" % (nblk, on_blocks, len(got), peak_on))
if bad:
    i = bad[0]
    sys.exit("FAIL: %d of %d samples differ; first at sample %d (block %d): got %d, expected %d"
             % (len(bad), len(exp), i, i // 64, got[i], exp[i]))
if on_blocks < 10 or peak_on < 3000 or (LEVEL_C >= 14 << 24 and peak_on != 32767 and peak_on != 32768):
    sys.exit("FAIL: test is vacuous (gate on in %d blocks, peak %d)" % (on_blocks, peak_on))
if not silent_off:
    sys.exit("FAIL: not silent after the gate has been off for a whole block")
print("PASS: fm_note, %d samples bit-identical to the model across %d gate and %d depth changes" % (len(got), len(toggles), len(depths)))
