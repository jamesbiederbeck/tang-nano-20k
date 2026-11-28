#!/usr/bin/python3
"""Record the webcam's microphone and analyse it: spectrogram, average spectrum, noise floor.

  /usr/bin/python3 micspec.py record out.wav [seconds]   record (default 10 s, 48 kHz mono) and analyse
  /usr/bin/python3 micspec.py analyze in.wav [out.png]   analyse a recording again
  /usr/bin/python3 micspec.py loop out.wav [seconds]     record (default 20 s) the fm1_notedemo_top loop and judge it per depth
  /usr/bin/python3 micspec.py looprec in.wav             the same judgement for a recording you already have

Levels are dBFS of the amplitude spectrum: a full-scale sine reads 0 dB.  The noise floor is the MEDIAN level of the
bins in a band, so narrow lines (hum, a note's harmonics) do not raise it.  Needs numpy and matplotlib
(use /usr/bin/python3, not the APIO one) and ffmpeg.
"""
import subprocess, sys, wave
import numpy as np
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

SOURCE = "alsa_input.usb-Insta360_Insta360_Link_2C-02.mono-fallback"   # the webcam's mic as PipeWire/Pulse names it
RATE = 48000
NFFT = 8192                                                            # 5.86 Hz per bin
BANDS = [(50, 200), (200, 500), (500, 1000), (1000, 2000), (2000, 4000), (4000, 8000), (8000, 16000)]


def record(path, secs):
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-f", "pulse", "-i", SOURCE, "-t", str(secs),
                    "-ac", "1", "-ar", str(RATE), path], check=True)


def load(path):
    with wave.open(path, "rb") as w:
        assert w.getsampwidth() == 2 and w.getnchannels() == 1, "expected 16-bit mono"
        raw = np.frombuffer(w.readframes(w.getnframes()), dtype="<i2").astype(np.float64) / 32768.0
        return raw, w.getframerate()


def spectrogram(x, rate, nfft=NFFT, hop=NFFT // 2):
    win = np.hanning(nfft)
    scale = win.sum() / 2.0                                            # a full-scale sine -> amplitude 1.0
    frames = [np.abs(np.fft.rfft(x[i:i + nfft] * win)) / scale for i in range(0, len(x) - nfft + 1, hop)]
    S = 20 * np.log10(np.maximum(np.array(frames), 1e-12))             # dBFS, frames x bins
    f = np.fft.rfftfreq(nfft, 1.0 / rate)
    t = (np.arange(len(frames)) * hop + nfft / 2) / rate
    return t, f, S


def report(x, rate, t, f, S):
    rms = np.sqrt(np.mean((x - x.mean()) ** 2))
    print("duration %.1f s, rate %d Hz, peak %.4f (%.1f dBFS), RMS %.1f dBFS, DC %.5f" %
          (len(x) / rate, rate, np.abs(x).max(), 20 * np.log10(max(np.abs(x).max(), 1e-12)),
           20 * np.log10(max(rms, 1e-12)), x.mean()))
    if np.abs(x).max() > 0.98:
        print("WARNING: the recording clips")
    avg = 10 * np.log10(np.mean(10 ** (S / 10), axis=0))               # power-average over time, dBFS
    print("noise floor, dBFS: 'average' = median bin of the power-averaged spectrum (speech and clicks raise it);")
    print("                   'quiet'   = the quietest 10% of moments, median bin (what the room does when nobody talks)")
    floors = {}
    for lo, hi in BANDS:
        m = (f >= lo) & (f < hi)
        floors[(lo, hi)] = float(np.median(avg[m]))
        per_frame = np.median(S[:, m], axis=1)                         # band level in each time frame
        quiet = float(np.percentile(per_frame, 10))
        print("  %5d to %5d Hz: average %6.1f dB   quiet %6.1f dB" % (lo, hi, floors[(lo, hi)], quiet))
    # narrow lines well above the local floor (mains hum, whistles, ...)
    lines = []
    for i in range(3, len(f) - 3):
        if avg[i] == avg[i - 3:i + 4].max() and 40 <= f[i] <= 16000:
            band = next(b for b in BANDS if b[0] <= f[i] < b[1]) if any(b[0] <= f[i] < b[1] for b in BANDS) else None
            if band and avg[i] > floors[band] + 12:
                lines.append((avg[i], f[i]))
    lines.sort(reverse=True)
    print("lines more than 12 dB above their band's floor: " +
          (", ".join("%.0f Hz %.0f dB" % (fr, lv) for lv, fr in lines[:12]) or "none"))
    return avg


def plot(t, f, S, avg, png, title):
    fig, ax = plt.subplots(2, 1, figsize=(11, 9), gridspec_kw={"height_ratios": [3, 2]})
    m = f <= 6000
    lo = np.percentile(S[:, m], 5)
    im = ax[0].imshow(S[:, m].T, origin="lower", aspect="auto", cmap="magma", vmin=lo, vmax=lo + 70,
                      extent=[t[0], t[-1], f[0], f[m][-1]])
    ax[0].set_xlabel("time (s)"); ax[0].set_ylabel("Hz"); ax[0].set_title(title)
    fig.colorbar(im, ax=ax[0], label="dBFS")
    ax[1].plot(f[m], avg[m], lw=0.8)
    ax[1].set_xlabel("Hz"); ax[1].set_ylabel("dBFS (power average)"); ax[1].grid(alpha=0.3)
    fig.tight_layout(); fig.savefig(png, dpi=90); plt.close(fig)


# ---------------------------------------------------------------- the notedemo loop
LOOP = [("sine", 0), ("soft", 1), ("medium", 2), ("bright", 3)]          # 2 s each, after 1 s of silence, then 1 s of silence
F0 = 440.0


def model_harmonics():
    """Relative level (dB below the strongest harmonic) of harmonics 1..8 of each depth, from msfa_model."""
    import os
    sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "fm1-fm-core", "model"))
    import msfa_model as m
    out = {}
    for name, d in LOOP:
        p = [m.OpParams(0, 0, 0, 0) for _ in range(6)]
        p[4].freq = p[5].freq = 153791
        p[4].level_in = [0, 10 << 24, 11 << 24, 12 << 24][d]; p[5].level_in = 10 << 24
        fb = [0, 0]; smp = []
        for _ in range(300):
            o = [0] * 64; m.fmcore_render(o, p, 0, fb, 7); smp += [v >> 8 for v in o]
        x = np.array(smp[64 * 20:64 * 20 + 16384], float) / 32768.0
        X = np.abs(np.fft.rfft(x * np.hanning(len(x)))); fr = np.fft.rfftfreq(len(x), 1 / RATE)
        lv = np.array([X[np.argmin(abs(fr - F0 * k))] for k in range(1, 9)])
        out[name] = 20 * np.log10(np.maximum(lv, 1e-9) / lv.max())
    return out


def loop_report(x, rate, png):
    t, f, S = spectrogram(x, rate, NFFT, NFFT // 4)
    k440 = (f > F0 - 12) & (f < F0 + 12)
    line = S[:, k440].max(axis=1)                                      # 440 Hz line level per frame
    floor = np.percentile(line, 10)
    on = line > floor + 25
    # the loop starts where the 440 line comes on after silence (sine segment); take the first such onset with 8 s after it
    onsets = [i for i in range(1, len(on)) if on[i] and not on[i - 1] and t[i] + 8.0 <= t[-1]]
    if not onsets:
        print("no 440 Hz tone found (440 Hz line only %.0f dB above the quietest moments): the board's sound did not reach the mic" %
              (line.max() - floor)); return False
    t0 = t[onsets[0]]
    print("loop onset at %.2f s; 440 Hz line %.1f dBFS at its loudest" % (t0, line.max()))
    expect = model_harmonics()
    ok_all = True
    print("%-7s %7s | harmonic level re strongest, dB: measured (model)                                | noise floor  SNR" % ("depth", "440 Hz"))
    for i, (name, d) in enumerate(LOOP):
        a, b = t0 + 2 * i + 0.4, t0 + 2 * i + 1.8                      # the middle of the 2 s segment
        sel = (t >= a) & (t <= b)
        avg = 10 * np.log10(np.mean(10 ** (S[sel] / 10), axis=0))
        hv = []
        for k in range(1, 9):
            m = (f > F0 * k - 12) & (f < F0 * k + 12)
            hv.append(avg[m].max())
        hv = np.array(hv)
        rel = hv - hv.max()
        mask = (f >= 100) & (f <= 4000)
        for k in range(1, 12):
            mask &= abs(f - F0 * k) > 40                                # leave out the harmonics themselves
        noise = float(np.median(avg[mask]))
        snr = hv.max() - noise
        meas = "  ".join("%5.1f(%5.1f)" % (rel[j], expect[name][j]) for j in range(6))
        print("%-7s %7.1f | %s | %8.1f dB %5.0f dB" % (name, hv[0], meas, noise, snr))
    # silence after the loop for the reference floor
    sil = (t >= t0 + 8.2) & (t <= t0 + 9.8)
    if sil.any():
        avgs = 10 * np.log10(np.mean(10 ** (S[sil] / 10), axis=0)); mk = (f >= 100) & (f <= 4000)
        print("silent gap after the loop: median bin %.1f dBFS (the room and mic)" % np.median(avgs[mk]))
    # plot with the segment boundaries
    fig, ax = plt.subplots(figsize=(12, 6))
    m = f <= 4500
    lo = np.percentile(S[:, m], 5)
    im = ax.imshow(S[:, m].T, origin="lower", aspect="auto", cmap="magma", vmin=lo, vmax=lo + 70,
                   extent=[t[0], t[-1], f[0], f[m][-1]])
    for i, (name, _) in enumerate(LOOP):
        ax.axvline(t0 + 2 * i, color="w", lw=0.6, ls=":"); ax.text(t0 + 2 * i + 0.1, 4200, name, color="w", fontsize=9)
    ax.axvline(t0 + 8, color="w", lw=0.6, ls=":")
    for k in range(1, 11):
        ax.axhline(F0 * k, color="c", lw=0.3, alpha=0.5)
    ax.set_xlabel("time (s)"); ax.set_ylabel("Hz"); ax.set_title("notedemo loop; cyan lines = multiples of 440 Hz")
    fig.colorbar(im, ax=ax, label="dBFS"); fig.tight_layout(); fig.savefig(png, dpi=90); plt.close(fig)
    print("plot: " + png)
    return True


def main():
    if len(sys.argv) < 3 or sys.argv[1] not in ("record", "analyze", "loop", "looprec"):
        sys.exit(__doc__)
    path = sys.argv[2]
    if sys.argv[1] in ("loop", "looprec"):
        if sys.argv[1] == "loop":
            record(path, float(sys.argv[3]) if len(sys.argv) > 3 else 20.0)
        x, rate = load(path)
        sys.exit(0 if loop_report(x, rate, path.rsplit(".", 1)[0] + "_loop.png") else 1)
    if sys.argv[1] == "record":
        secs = float(sys.argv[3]) if len(sys.argv) > 3 else 10.0
        record(path, secs)
        png = path.rsplit(".", 1)[0] + ".png"
    else:
        png = sys.argv[3] if len(sys.argv) > 3 else path.rsplit(".", 1)[0] + ".png"
    x, rate = load(path)
    t, f, S = spectrogram(x, rate)
    avg = report(x, rate, t, f, S)
    plot(t, f, S, avg, png, path)
    print("plot: " + png)


if __name__ == "__main__":
    main()
