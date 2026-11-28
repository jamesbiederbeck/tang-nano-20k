#!/usr/bin/env python3
"""Read the Tang Nano's six LEDs with the webcam (/dev/video0), by comparing the picture with calibrated patterns.

  ledcam.py read        grab frames now and say which LED pattern the board shows
  ledcam.py calibrate   load each led-cal pattern onto the board, photograph it, write library.json
  ledcam.py validate    re-load every pattern in random order, take ONE fresh frame, check it is recognised
  ledcam.py shot FILE   save one full frame

Method: per-LED brightness of the BLUE channel against a threshold per LED.  The LEDs saturate the red channel and
bleed into their neighbours (a lit LED raises the reading of the unlit one beside it), but blue only rises when the LED
itself is lit: across the nine calibration patterns the gap between the dimmest "on" and the brightest "off" is 48 to 80
counts for every LED, and the threshold sits in the middle of that gap.  As a cross-check the frame is also matched
against the whole calibrated patterns (all 18 patch numbers), nearest wins; the two must agree.  Valid only for the
current camera mounting and lighting; recalibrate if either changes.  Needs ffmpeg, numpy and Pillow (no OpenCV).
"""
import fcntl, glob, json, os, random, struct, subprocess, sys, tempfile
import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
LIB = os.path.join(HERE, "library.json")
DEV = "/dev/video0"
SIZE = "3840x2160"
# LED patches in the 4K frame, LED0..LED5 (left to right): centre x, shared y, half-width, half-height
# measured 2026-11-27 after the board was moved: the row is tilted (about 6 px up per LED), so each LED has its own y
CX = [998.4, 1036.2, 1076.9, 1118.1, 1155.0, 1196.3]; CY = [1343.7, 1338.2, 1332.7, 1326.2, 1321.4, 1315.4]; HW, HH = 14, 22
PATTERNS = {"on": "111111", "off": "000000", "a": "101010", "b": "010101", "pass": "111000",
            "f0": "110100", "f1": "110110", "f2": "110101", "f3": "110111",
            "cpass": "101100", "cdead": "101001", "cboth": "101011", "cbusy": "110000"}

def set_camera():
    """Fixed settings so frames are comparable: low brightness (the LEDs saturate), autofocus on."""
    try:
        fd = os.open(DEV, os.O_RDWR)
        for cid, val in ((0x00980900, 5), (0x009a090c, 1)):
            fcntl.ioctl(fd, 0xC008561C, struct.pack("Ii", cid, val))
        os.close(fd)
    except OSError as e:
        print("warning: could not set camera controls:", e, file=sys.stderr)

def grab(n=5, skip=30):
    """Average of n frames (skipping the first `skip` while the exposure settles)."""
    set_camera()
    with tempfile.TemporaryDirectory() as d:
        subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-f", "v4l2", "-input_format", "mjpeg",
                        "-video_size", SIZE, "-i", DEV, "-vf", "select=gte(n\\,%d)" % skip, "-frames:v", str(n),
                        os.path.join(d, "f_%d.jpg")], check=True, timeout=90)
        files = sorted(glob.glob(os.path.join(d, "f_*.jpg")))
        return np.mean([np.asarray(Image.open(f).convert("RGB"), dtype=float) for f in files], 0)

def feats(im):
    out = []
    for x, y in zip(CX, CY):
        out += list(im[int(y - HH):int(y + HH), int(x - HW):int(x + HW)].reshape(-1, 3).mean(0))
    return np.array(out)

def classify(f, lib):
    names = list(lib); D = np.array([np.sqrt(((np.array(lib[n]) - f) ** 2).sum()) for n in names])
    o = np.argsort(D)
    return names[o[0]], D[o[0]], names[o[1]], D[o[1]]

def describe(name, dist, other, odist, lib_scale):
    pat = PATTERNS.get(name, "?")
    known = dist <= 0.5 * lib_scale and dist < 0.5 * odist
    s = "LEDs 0..5 = %s (matches '%s', distance %.0f; next '%s' %.0f)" % (pat, name, dist, other, odist)
    if not known: s = "UNKNOWN pattern. Closest is " + s
    if name == "pass" and known: s += "  -> self-test PASS"
    cm = {"cpass": "CMTZ BIST PASS (done, no mismatch, deadline kept)", "a": "or CMTZ BIST: mismatch, deadline kept",
          "cdead": "CMTZ BIST: deadline missed, no mismatch", "cboth": "CMTZ BIST: mismatch and deadline missed",
          "cbusy": "CMTZ BIST: still running"}
    if name in cm and known: s += "  -> " + cm[name]
    if name.startswith("f") and name[1:].isdigit() and known: s += "  -> self-test FAIL, mismatch count = %s mod 4" % name[1]
    return s

def lib_scale(lib):
    v = [np.array(x) for x in lib.values()]
    return min(np.sqrt(((a - b) ** 2).sum()) for i, a in enumerate(v) for b in v[i + 1:])

def thresholds(lib):
    """Per-LED blue threshold: midway between the dimmest 'on' and the brightest 'off' blue reading in the library."""
    th = []
    for i in range(6):
        on  = [lib[n][3 * i + 2] for n in lib if PATTERNS[n][i] == "1"]
        off = [lib[n][3 * i + 2] for n in lib if PATTERNS[n][i] == "0"]
        th.append((min(on) + max(off)) / 2)
    return th

def states(f, lib):
    th = thresholds(lib)
    return "".join("1" if f[3 * i + 2] > th[i] else "0" for i in range(6)), [f[3 * i + 2] - th[i] for i in range(6)]

def decode(pat):
    if pat == "111000": return "self-test PASS"
    cm = {"101100": "CMTZ BIST PASS", "101010": "CMTZ BIST mismatch (or pattern a)", "101001": "CMTZ BIST deadline missed",
          "101011": "CMTZ BIST mismatch and deadline missed", "110000": "CMTZ BIST still running"}
    if pat in cm: return cm[pat]
    if pat[:2] == "11" and pat[3] == "1" and pat[2] == "0": return "self-test FAIL, mismatch count = %d mod 4" % (int(pat[4]) + 2 * int(pat[5]))
    return ""

def load_pattern(name):
    env = os.path.join(HERE, "..", "..", "env.sh")
    r = subprocess.run(["bash", "-c", "source %s >/dev/null 2>&1; openFPGALoader -c ft2232 %s/_build/%s/hardware.fs" %
                        (env, HERE, name)], capture_output=True, text=True, timeout=120)
    if "DONE" not in r.stdout: raise SystemExit("loading %s failed:\n%s" % (name, r.stdout + r.stderr))

def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else "read"
    if cmd == "shot":
        set_camera(); Image.fromarray(grab(1).astype("uint8")).save(sys.argv[2]); return
    if cmd == "calibrate":
        lib = {}
        for n in PATTERNS:
            load_pattern(n); import time; time.sleep(3)
            lib[n] = feats(grab()).tolist(); print("measured", n, PATTERNS[n])
        json.dump(lib, open(LIB, "w"), indent=1); print("wrote", LIB, "(smallest distance between patterns: %.0f)" % lib_scale(lib)); return
    lib = json.load(open(LIB))
    if cmd == "validate":
        import time; names = list(PATTERNS); random.shuffle(names); good = 0
        for n in names:
            load_pattern(n); time.sleep(3)
            f = feats(grab(1)); got, d, other, od = classify(f, lib); pat, margin = states(f, lib)
            ok = pat == PATTERNS[n] and got == n; good += ok
            print("%-5s true %s | thresholds say %s (smallest margin %3.0f) | nearest pattern %-5s | %s" %
                  (n, PATTERNS[n], pat, min(abs(m) for m in margin), got, "OK" if ok else "WRONG"))
        print("%d of %d recognised from a single fresh frame" % (good, len(names))); return
    f = feats(grab()); got, d, other, od = classify(f, lib); pat, margin = states(f, lib)
    print("LEDs 0..5 by blue thresholds: %s   (margins from threshold: %s)" % (pat, " ".join("%+.0f" % m for m in margin)))
    print("nearest calibrated pattern:   %s = %s (distance %.0f, next '%s' %.0f)" % (got, PATTERNS[got], d, other, od))
    print("methods agree" if pat == PATTERNS[got] else "METHODS DISAGREE: treat the reading as unreliable")
    if decode(pat): print(decode(pat))

if __name__ == "__main__": main()
