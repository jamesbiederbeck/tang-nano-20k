#!/usr/bin/env python3
"""Check midi_samples.txt (from midi_tb) for the pitches the script should have produced.
Parts: A C4 alone, B C4+E4, C E4 alone, end: silent after all-notes-off.  Frame rate 42,187.5 Hz."""
import sys
import numpy as np
FS = 27_000_000 / 640
f = sys.argv[1] if len(sys.argv) > 1 else "midi_samples.txt"
x = np.array([int(l.split()[1]) for l in open(f)], float)
def spec(a, b):
    w = x[a:b] * np.hanning(b - a)
    n = 1 << 17
    X = np.abs(np.fft.rfft(w, n)); fr = np.fft.rfftfreq(n, 1 / FS)
    return fr, X
def level(fr, X, hz):   # peak magnitude within +-3% of hz, relative to the spectrum's maximum
    m = (fr > hz * 0.97) & (fr < hz * 1.03)
    return X[m].max() / X.max()
def top_peaks(fr, X, lo=100, hi=1000):
    m = (fr > lo) & (fr < hi); return fr[m][X[m].argmax()]
C4, E4 = 440 * 2 ** (-9 / 12), 440 * 2 ** (-5 / 12)
ok = True
def check(name, cond, detail):
    global ok; ok &= bool(cond); print(("PASS" if cond else "FAIL"), name, detail)
# velocity 100 picks the brightest patch, so a harmonic can be the biggest peak: look at the fundamentals.  The 20 ms
# windows are 50 Hz wide, so a note leaks into its neighbour's band; judge presence by comparing the same band across parts.
def lv(a, b_, hz):
    fr, X = spec(a, b_); return level(fr, X, hz)
cA, eA = lv(100, 950, C4), lv(100, 950, E4)
cB, eB = lv(1150, 1950, C4), lv(1150, 1950, E4)
cC, eC = lv(2150, 2950, C4), lv(2150, 2950, E4)
print(f"levels of the C4 / E4 bands (fraction of each window's maximum): A {cA:.2f}/{eA:.2f}  B {cB:.2f}/{eB:.2f}  C {cC:.2f}/{eC:.2f}")
check("A: C4 present, E4 absent", cA > 0.3 and eB > 3 * eA, f"C4 {cA:.2f}; E4 {eA:.2f} before it is played, {eB:.2f} after")
check("B: C4 and E4 both present", cB > 0.3 and eB > 0.3, f"C4 {cB:.2f}, E4 {eB:.2f}")
check("C: C4 gone, E4 remains", eC > 0.3 and cB > 3 * cC, f"E4 {eC:.2f}; C4 {cB:.2f} while held, {cC:.2f} after its note-off")
tail = np.abs(x[-300:]).max(); peak = np.abs(x).max()
check("end: silent after all notes off", tail <= 2, f"last 300 frames max |sample| {tail:.0f}")
check("headroom", peak < 32767, f"loudest sample {peak:.0f} of 32767")
print("PASS: midi pitch checks" if ok else "FAIL: midi pitch checks"); sys.exit(0 if ok else 1)
