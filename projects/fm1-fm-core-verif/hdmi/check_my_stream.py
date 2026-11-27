#!/usr/bin/env python3
"""Judge hdmi_audio_core's output (my_stream.bin) with the independent decoder.

    python3 check_my_stream.py [--d3 low_at_start|all_high]

Checks, per frame and line: packet framing and ECC; packet types and schedule; ACR values; InfoFrame
checksums and bytes (equal to the reference core's); every audio sample, in order, against what was fed
in, with IEC 60958 flags (block-start marker, channel-status bits, parity); video preambles and guard
bands; sync bits inside data islands; and the video colour.  Prints PASS only if every check passes."""
import struct
import sys
import hdmi_decode as d

d3_mode = "all_high"
if "--d3" in sys.argv:
    d3_mode = sys.argv[sys.argv.index("--d3") + 1]

raw = open("my_stream.bin", "rb").read()
npx = len(raw) // 10
X, Y, S0, S1, S2 = [], [], [], [], []
for i in range(npx):
    x, y, a, b, c = struct.unpack_from("<5H", raw, 10 * i)
    X.append(x); Y.append(y); S0.append(a); S1.append(b); S2.append(c)
syms = []
for i in range(npx):
    syms += [S0[i], S1[i], S2[i]]
print("pixels:", npx)

fails = []
def fail(msg):
    if len(fails) < 25:
        fails.append(msg)
    else:
        fails.append(None)

# ---------------------------------------------------------------- packets
pk, problems = d.decode(syms, first_flag_mode=d3_mode)
for p in problems:
    fail("framing: " + p)
print("packets:", len(pk))
for p in pk:
    if not p.ecc_ok:
        fail("ECC failure in packet at pixel %d (type %#x)" % (p.pixel, p.type))
    if not p.first_flag_ok:
        fail("channel-0 D3 pattern (%s) wrong in packet at pixel %d" % (d3_mode, p.pixel))

# schedule: every line has exactly two packets, at the expected places
lines = {}
for p in pk:
    lines.setdefault((p.pixel // 1650 if False else None), None)
by_line = {}
for p in pk:
    by_line.setdefault((Y[p.pixel], p.pixel // 1650), []).append(p)   # (y, running line index)
# use true line occurrence: group by position in stream via (y, frame) where frame = pixel // (1650*750) estimate
frame_len = 1650 * 750
first_y_index = next(i for i in range(npx) if X[i] == 0)           # first complete line start
groups = {}
for p in pk:
    groups.setdefault((p.pixel - first_y_index) // 1650, []).append(p)
nlines = (npx - first_y_index) // 1650
bad_sched = 0
infos = {0x82: [], 0x84: []}
for li in range(nlines):
    ps = groups.get(li, [])
    y = Y[first_y_index + li * 1650]
    if len(ps) != 2:
        fail("line %d (y=%d): %d packets, expected 2" % (li, y, len(ps))); continue
    want0 = 0x82 if y == 0 else 0x84 if y == 1 else 0x01 if y % 32 == 2 else 0x00
    if ps[0].type != want0:
        fail("line %d (y=%d): slot 0 type %#x, expected %#x" % (li, y, ps[0].type, want0))
    if ps[1].type not in (0x00, 0x02):
        fail("line %d (y=%d): slot 1 type %#x" % (li, y, ps[1].type))
    xs = [X[p.pixel] for p in ps]
    if xs != [1294, 1326]:
        fail("line %d: packets start at x=%s, expected [1294, 1326]" % (li, xs))
    for p in ps:
        if p.type in infos:
            infos[p.type].append(p)

acrs = [d.acr(p) for p in pk if p.type == 1]
print("ACR packets: %d, values: %s" % (len(acrs), sorted(set(acrs))))
if not acrs or set(acrs) != {(6144, 74250)}:
    fail("ACR values %s, expected N=6144 CTS=74250" % sorted(set(acrs)))

# InfoFrames: checksum and identical to the reference core's
ref_pk, _ = d.decode("ref_stream.bin", first_flag_mode="all_high")
for t in (0x82, 0x84):
    r = next(p for p in ref_pk if p.type == t)
    mine = infos[t]
    print("InfoFrame %#x: %d sent" % (t, len(mine)))
    if not mine:
        fail("no InfoFrame %#x" % t)
    for p in mine:
        if not d.infoframe_ok(p):
            fail("InfoFrame %#x checksum bad" % t)
        if p.hdr != r.hdr or p.subs != r.subs:
            fail("InfoFrame %#x differs from the reference core's" % t)

# ---------------------------------------------------------------- audio samples
fed = [tuple(map(int, l.split())) for l in open("my_samples.txt")]
got = []
flags = []
for p in pk:
    if p.type == 2:
        for (l, r, f) in d.audio_samples(p):
            got.append((l, r)); flags.append(f)
print("audio samples: %d decoded, %d fed" % (len(got), len(fed)))
fed_lr = [(l, r) for _, l, r in fed]
if len(fed) < 1000 or len(got) < 1000:
    fail("audio test is vacuous: %d samples fed, %d decoded (need >= 1000)" % (len(fed), len(got)))
if got != fed_lr[:len(got)]:
    k = next(i for i in range(len(got)) if got[i] != fed_lr[i])
    fail("audio sample %d: decoded %s, fed %s" % (k, got[k], fed_lr[k]))
if len(got) < len(fed) - 12:
    fail("only %d of %d samples reached the stream" % (len(got), len(fed)))

# IEC 60958 flags: block-start marker every 192 frames, channel-status bits, parity, V = U = 0
def cs_block(channel):
    return (1 << 2) | (channel << 20) | (0b0010 << 24) | (0b0010 << 32)
CSL, CSR = cs_block(1), cs_block(2)
idx = 0
for i, ((l, r), f) in enumerate(zip(got, flags)):
    if f["b"] != (1 if idx == 0 else 0):
        fail("sample %d: B flag %d at IEC frame %d" % (i, f["b"], idx))
    if f["cL"] != (CSL >> idx) & 1 or f["cR"] != (CSR >> idx) & 1:
        fail("sample %d: channel-status bit wrong at IEC frame %d" % (i, idx))
    if f["vL"] or f["uL"] or f["vR"] or f["uR"]:
        fail("sample %d: V/U bit set" % i)
    pl = bin(f["left24"]).count("1") + f["cL"] + f["uL"] + f["vL"]
    pr = bin(f["right24"]).count("1") + f["cR"] + f["uR"] + f["vR"]
    if (pl + f["pL"]) % 2 or (pr + f["pR"]) % 2:
        fail("sample %d: IEC parity wrong" % i)
    if (f["left24"] & 0xFF) or (f["right24"] & 0xFF):
        fail("sample %d: low byte of the 24-bit word not zero" % i)
    idx = (idx + 1) % 192

# ---------------------------------------------------------------- per-pixel structure
CTRL = {0: 0b1101010100, 1: 0b0010101011, 2: 0b0101010100, 3: 0b1010101011}
def tmds_decode(q):
    dd = [(q >> i) & 1 for i in range(8)]
    if (q >> 9) & 1:
        dd = [1 - b for b in dd]
    out = [dd[0]]
    for i in range(1, 8):
        out.append(dd[i] ^ dd[i - 1] if (q >> 8) & 1 else 1 - (dd[i] ^ dd[i - 1]))
    return sum(b << i for i, b in enumerate(out))

bad_video = 0
for i in range(npx):
    x, y = X[i], Y[i]
    hs = 1 if 1390 <= x < 1430 else 0
    vs = 1 if 725 <= y < 730 else 0
    if x < 1280 and y < 720:
        if (tmds_decode(S0[i]), tmds_decode(S1[i]), tmds_decode(S2[i])) != (0x60, 0x40, 0x20):
            bad_video += 1
            if bad_video <= 3: fail("video pixel (%d,%d) does not decode to the colour" % (x, y))
        continue
    nxt = (y == 749) or (y < 719)
    if 1640 <= x < 1648 and nxt:
        if (S0[i], S1[i], S2[i]) != (CTRL[(vs << 1) | hs], CTRL[1], CTRL[0]):
            fail("video preamble wrong at (%d,%d)" % (x, y))
    elif 1648 <= x < 1650 and nxt:
        if (S0[i], S1[i], S2[i]) != (0b1011001100, 0b0100110011, 0b1011001100):
            fail("video guard band wrong at (%d,%d)" % (x, y))
    elif 1284 <= x < 1292:
        if (S0[i], S1[i], S2[i]) != (CTRL[(vs << 1) | hs], CTRL[1], CTRL[1]):
            fail("data island preamble wrong at (%d,%d)" % (x, y))
    elif 1294 <= x < 1358:
        # sync bits ride in channel 0 bits [1:0] inside the island
        if S0[i] in d.TERC4_REV:
            nb = d.TERC4_REV[S0[i]]
            if (nb & 3) != ((vs << 1) | hs):
                fail("sync bits wrong inside island at (%d,%d)" % (x, y))
    elif (1292 <= x < 1294) or (1358 <= x < 1360):
        if S1[i] != 0b0100110011 or S2[i] != 0b0100110011 or S0[i] != [0b1010001110, 0b1001110001, 0b0101100011, 0b1011000011][(vs << 1) | hs]:
            fail("data island guard wrong at (%d,%d)" % (x, y))
    else:
        # plain control period elsewhere (not within a video-preamble/guard or island window)
        if (S0[i], S1[i], S2[i]) != (CTRL[(vs << 1) | hs], CTRL[0], CTRL[0]):
            if not (x >= 1280 and (1640 <= x) and not nxt) and not (1280 <= x < 1284) and not (1360 <= x < 1640):
                pass
            if x < 1284 or 1360 <= x < 1640 or (x >= 1640 and not nxt):
                fail("expected a plain control symbol at (%d,%d)" % (x, y))
print("video pixels not matching colour:", bad_video)

n_fail = len([f for f in fails if f])
for f in fails:
    if f:
        print("FAIL:", f)
if len(fails) > 25:
    print("... and %d more" % (len(fails) - 25))
if fails:
    print("FAIL: hdmi_audio_core, %d problems" % len(fails))
    sys.exit(1)
print("PASS: hdmi_audio_core, %d packets over %d lines, %d audio samples, all checks passed" % (len(pk), nlines, len(got)))
