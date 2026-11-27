"""Bit-exact Python model of the Dexed/MSFA FM core (the "reference model").

Ported from asb2m10/dexed @ eebb748b70c5a1338afa3945e8b1ea783c9c02fe,
source/msfa/ (Apache-2.0, (c) 2012-2013 Google Inc., Pascal Gauthier).
This is the same upstream M-VAVE credits for the FM1 engine (THIRD_PARTY.md
in m-vave/fm1_open). The FM1's own engine is an adaptation with "FM1
arithmetic", so this is a reference for the *algorithm*, not a claim of
bit-equality with the FM1 binary.

Covers: sine/exp2/freq tables, op kernels (pure/normal/feedback), the 32
algorithms (FmCore.render), the 4-stage envelope (ACCURATE_ENVELOPE on).
Not yet covered: Dx7Note (patch -> params), LFO, pitch envelope, portamento.

All C int32 wraparound is emulated with w32().  Python ints are exact, so
every int64 intermediate in the C code is simply the exact product.
"""
import math

LG_N = 6
N = 1 << LG_N


def w32(x):
    """Wrap to signed 32 bit, as C int32_t assignment does."""
    return ((x + 0x80000000) & 0xFFFFFFFF) - 0x80000000


# ---------------------------------------------------------------- Sin
SIN_LG_N = 10
SIN_N = 1 << SIN_LG_N


def _init_sintab():
    # SIN_DELTA layout: [2i] = delta to next, [2i+1] = value
    tab = [0] * (SIN_N << 1)
    dphase = 2 * math.pi / SIN_N
    c = w32(int(math.floor(math.cos(dphase) * (1 << 30) + 0.5)))
    s = w32(int(math.floor(math.sin(dphase) * (1 << 30) + 0.5)))
    u = 1 << 30
    v = 0
    R = 1 << 29
    for i in range(SIN_N // 2):
        tab[(i << 1) + 1] = w32((v + 32) >> 6)
        tab[((i + SIN_N // 2) << 1) + 1] = w32(-((v + 32) >> 6))
        t = w32((u * s + v * c + R) >> 30)
        u = w32((u * c - v * s + R) >> 30)
        v = t
    for i in range(SIN_N - 1):
        tab[i << 1] = w32(tab[(i << 1) + 3] - tab[(i << 1) + 1])
    tab[(SIN_N << 1) - 2] = w32(-tab[(SIN_N << 1) - 1])
    return tab


SINTAB = _init_sintab()


def sin_lookup(phase):
    SHIFT = 24 - SIN_LG_N  # 14
    lowbits = phase & ((1 << SHIFT) - 1)
    phase_int = (phase >> (SHIFT - 1)) & ((SIN_N - 1) << 1)
    dy = SINTAB[phase_int]
    y0 = SINTAB[phase_int + 1]
    return w32(y0 + ((dy * lowbits) >> SHIFT))


# ---------------------------------------------------------------- Exp2
EXP2_LG_N = 10
EXP2_N = 1 << EXP2_LG_N


def _init_exp2tab():
    tab = [0] * (EXP2_N << 1)
    inc = math.exp2(1.0 / EXP2_N)
    y = float(1 << 30)
    for i in range(EXP2_N):
        tab[(i << 1) + 1] = w32(int(math.floor(y + 0.5)))
        y *= inc
    for i in range(EXP2_N - 1):
        tab[i << 1] = w32(tab[(i << 1) + 3] - tab[(i << 1) + 1])
    tab[(EXP2_N << 1) - 2] = w32((1 << 31) - tab[(EXP2_N << 1) - 1])
    return tab


EXP2TAB = _init_exp2tab()


def exp2_lookup(x):
    SHIFT = 24 - EXP2_LG_N
    lowbits = x & ((1 << SHIFT) - 1)
    x_int = (x >> (SHIFT - 1)) & ((EXP2_N - 1) << 1)
    dy = EXP2TAB[x_int]
    y0 = EXP2TAB[x_int + 1]
    y = w32(y0 + ((dy * lowbits) >> SHIFT))
    sh = 6 - (x >> 24)
    assert 0 <= sh < 32, "exp2 shift out of defined range: %d" % sh
    return y >> sh


# ---------------------------------------------------------------- Freqlut
FL_LG_N = 10
FL_N = 1 << FL_LG_N
FL_SHIFT = 24 - FL_LG_N
MAX_LOGFREQ_INT = 20


def make_freqlut(sample_rate=44100.0):
    y = float(1 << (24 + MAX_LOGFREQ_INT)) / sample_rate
    inc = math.pow(2, 1.0 / FL_N)
    lut = []
    for _ in range(FL_N + 1):
        lut.append(w32(int(math.floor(y + 0.5))))
        y *= inc
    return lut


FREQLUT = make_freqlut(44100.0)


def freqlut_lookup(logfreq):
    ix = (logfreq & 0xFFFFFF) >> FL_SHIFT
    y0 = FREQLUT[ix]
    y1 = FREQLUT[ix + 1]
    lowbits = logfreq & ((1 << FL_SHIFT) - 1)
    y = w32(y0 + (((y1 - y0) * lowbits) >> FL_SHIFT))
    hibits = logfreq >> 24
    return y >> (MAX_LOGFREQ_INT - hibits)


# ---------------------------------------------------------------- Op kernels
def kernel_compute(out, inp, phase0, freq, gain1, gain2, add):
    """FmOpKernel::compute (modulated by inp[]).  Mutates out."""
    dgain = (gain2 - gain1 + (N >> 1)) >> LG_N
    gain = gain1
    phase = phase0
    for i in range(N):
        gain = w32(gain + dgain)
        y = sin_lookup(w32(phase + inp[i]))
        y1 = w32((y * gain) >> 24)
        out[i] = w32(out[i] + y1) if add else y1
        phase = w32(phase + freq)


def kernel_pure(out, phase0, freq, gain1, gain2, add):
    dgain = (gain2 - gain1 + (N >> 1)) >> LG_N
    gain = gain1
    phase = phase0
    for i in range(N):
        gain = w32(gain + dgain)
        y = sin_lookup(phase)
        y1 = w32((y * gain) >> 24)
        out[i] = w32(out[i] + y1) if add else y1
        phase = w32(phase + freq)


def kernel_fb(out, phase0, freq, gain1, gain2, fb_buf, fb_shift, add):
    dgain = (gain2 - gain1 + (N >> 1)) >> LG_N
    gain = gain1
    phase = phase0
    y0 = fb_buf[0]
    y = fb_buf[1]
    for i in range(N):
        gain = w32(gain + dgain)
        scaled_fb = (y0 + y) >> (fb_shift + 1)
        y0 = y
        y = sin_lookup(w32(phase + scaled_fb))
        y = w32((y * gain) >> 24)
        out[i] = w32(out[i] + y) if add else y
        phase = w32(phase + freq)
    fb_buf[0] = y0
    fb_buf[1] = y


# ---------------------------------------------------------------- Algorithms
OUT_BUS_ONE = 1 << 0
OUT_BUS_TWO = 1 << 1
OUT_BUS_ADD = 1 << 2
IN_BUS_ONE = 1 << 4
IN_BUS_TWO = 1 << 5
FB_IN = 1 << 6
FB_OUT = 1 << 7

ALGORITHMS = [
    [0xc1, 0x11, 0x11, 0x14, 0x01, 0x14],  # 1
    [0x01, 0x11, 0x11, 0x14, 0xc1, 0x14],  # 2
    [0xc1, 0x11, 0x14, 0x01, 0x11, 0x14],  # 3
    [0xc1, 0x11, 0x94, 0x01, 0x11, 0x14],  # 4
    [0xc1, 0x14, 0x01, 0x14, 0x01, 0x14],  # 5
    [0xc1, 0x94, 0x01, 0x14, 0x01, 0x14],  # 6
    [0xc1, 0x11, 0x05, 0x14, 0x01, 0x14],  # 7
    [0x01, 0x11, 0xc5, 0x14, 0x01, 0x14],  # 8
    [0x01, 0x11, 0x05, 0x14, 0xc1, 0x14],  # 9
    [0x01, 0x05, 0x14, 0xc1, 0x11, 0x14],  # 10
    [0xc1, 0x05, 0x14, 0x01, 0x11, 0x14],  # 11
    [0x01, 0x05, 0x05, 0x14, 0xc1, 0x14],  # 12
    [0xc1, 0x05, 0x05, 0x14, 0x01, 0x14],  # 13
    [0xc1, 0x05, 0x11, 0x14, 0x01, 0x14],  # 14
    [0x01, 0x05, 0x11, 0x14, 0xc1, 0x14],  # 15
    [0xc1, 0x11, 0x02, 0x25, 0x05, 0x14],  # 16
    [0x01, 0x11, 0x02, 0x25, 0xc5, 0x14],  # 17
    [0x01, 0x11, 0x11, 0xc5, 0x05, 0x14],  # 18
    [0xc1, 0x14, 0x14, 0x01, 0x11, 0x14],  # 19
    [0x01, 0x05, 0x14, 0xc1, 0x14, 0x14],  # 20
    [0x01, 0x14, 0x14, 0xc1, 0x14, 0x14],  # 21
    [0xc1, 0x14, 0x14, 0x14, 0x01, 0x14],  # 22
    [0xc1, 0x14, 0x14, 0x01, 0x14, 0x04],  # 23
    [0xc1, 0x14, 0x14, 0x14, 0x04, 0x04],  # 24
    [0xc1, 0x14, 0x14, 0x04, 0x04, 0x04],  # 25
    [0xc1, 0x05, 0x14, 0x01, 0x14, 0x04],  # 26
    [0x01, 0x05, 0x14, 0xc1, 0x14, 0x04],  # 27
    [0x04, 0xc1, 0x11, 0x14, 0x01, 0x14],  # 28
    [0xc1, 0x14, 0x01, 0x14, 0x04, 0x04],  # 29
    [0x04, 0xc1, 0x11, 0x14, 0x04, 0x04],  # 30
    [0xc1, 0x14, 0x04, 0x04, 0x04, 0x04],  # 31
    [0xc4, 0x04, 0x04, 0x04, 0x04, 0x04],  # 32
]

LEVEL_THRESH = 1120


class OpParams:
    """FmOpParams."""
    __slots__ = ("level_in", "gain_out", "freq", "phase")

    def __init__(self, level_in=0, gain_out=0, freq=0, phase=0):
        self.level_in = level_in
        self.gain_out = gain_out
        self.freq = freq
        self.phase = phase


def fmcore_render(output, params, algorithm, fb_buf, feedback_shift):
    """FmCore::render.  output: list of N ints (caller zeroes it).
    params: 6 OpParams (mutated: gain_out, phase).  fb_buf: [y0, y]."""
    bufs = [[0] * N, [0] * N]
    has_contents = [True, False, False]
    alg = ALGORITHMS[algorithm]
    for op in range(6):
        flags = alg[op]
        add = (flags & OUT_BUS_ADD) != 0
        p = params[op]
        inbus = (flags >> 4) & 3
        outbus = flags & 3
        outptr = output if outbus == 0 else bufs[outbus - 1]
        gain1 = p.gain_out
        gain2 = exp2_lookup(w32(p.level_in - (14 * (1 << 24))))
        p.gain_out = gain2
        if gain1 >= LEVEL_THRESH or gain2 >= LEVEL_THRESH:
            if not has_contents[outbus]:
                add = False
            if inbus == 0 or not has_contents[inbus]:
                if (flags & 0xc0) == 0xc0 and feedback_shift < 16:
                    kernel_fb(outptr, p.phase, p.freq, gain1, gain2,
                              fb_buf, feedback_shift, add)
                else:
                    kernel_pure(outptr, p.phase, p.freq, gain1, gain2, add)
            else:
                kernel_compute(outptr, bufs[inbus - 1], p.phase, p.freq,
                               gain1, gain2, add)
            has_contents[outbus] = True
        elif not add:
            has_contents[outbus] = False
        p.phase = w32(p.phase + (p.freq << LG_N))


# ---------------------------------------------------------------- Envelope
LEVELLUT = [0, 5, 9, 13, 17, 20, 23, 25, 27, 29, 31, 33, 35, 37, 39, 41,
            42, 43, 45, 46]

# ACCURATE_ENVELOPE table (indices 0..76 are used)
STATICS = [
    1764000, 1764000, 1411200, 1411200, 1190700, 1014300, 992250,
    882000, 705600, 705600, 584325, 507150, 502740, 441000, 418950,
    352800, 308700, 286650, 253575, 220500, 220500, 176400, 145530,
    145530, 125685, 110250, 110250, 88200, 88200, 74970, 61740,
    61740, 55125, 48510, 44100, 37485, 31311, 30870, 27562, 27562,
    22050, 18522, 17640, 15435, 14112, 13230, 11025, 9261, 9261, 7717,
    6615, 6615, 5512, 5512, 4410, 3969, 3969, 3439, 2866, 2690, 2249,
    1984, 1896, 1808, 1411, 1367, 1234, 1146, 926, 837, 837, 705,
    573, 573, 529, 441, 441,
]
assert len(STATICS) >= 77

SR_MULTIPLIER = 1 << 24  # 44100 Hz


class Env:
    def __init__(self):
        self.initialised = False

    def init(self, rates, levels, outlevel, rate_scaling):
        self.initialised = True
        self.rates = list(rates)
        self.levels = list(levels)
        self.outlevel = outlevel
        self.rate_scaling = rate_scaling
        self.level = 0
        self.down = True
        self.targetlevel = 0
        self.rising = False
        self.inc = 0
        self.staticcount = 0
        self.ix = 0
        self.advance(0)

    @staticmethod
    def scaleoutlevel(outlevel):
        return 28 + outlevel if outlevel >= 20 else LEVELLUT[outlevel]

    def advance(self, newix):
        self.ix = newix
        if self.ix < 4:
            newlevel = self.levels[self.ix]
            actuallevel = self.scaleoutlevel(newlevel) >> 1
            actuallevel = (actuallevel << 6) + self.outlevel - 4256
            actuallevel = 16 if actuallevel < 16 else actuallevel
            self.targetlevel = w32(actuallevel << 16)
            self.rising = self.targetlevel > self.level

            qrate = (self.rates[self.ix] * 41) >> 6
            qrate += self.rate_scaling
            qrate = min(qrate, 63)

            if self.targetlevel == self.level or (self.ix == 0 and newlevel == 0):
                staticrate = self.rates[self.ix]
                staticrate += self.rate_scaling
                staticrate = min(staticrate, 99)
                self.staticcount = (STATICS[staticrate] if staticrate < 77
                                    else 20 * (99 - staticrate))
                if staticrate < 77 and (self.ix == 0 and newlevel == 0):
                    # C: staticcount_ /= 20  (positive, truncating)
                    self.staticcount //= 20
                self.staticcount = w32((self.staticcount * SR_MULTIPLIER) >> 24)
            else:
                self.staticcount = 0
            inc = (4 + (qrate & 3)) << (2 + LG_N + (qrate >> 2))
            self.inc = w32((w32(inc) * SR_MULTIPLIER) >> 24)

    def getsample(self):
        if self.staticcount:
            self.staticcount -= N
            if self.staticcount <= 0:
                self.staticcount = 0
                self.advance(self.ix + 1)
        if self.ix < 3 or (self.ix < 4 and not self.down):
            if self.staticcount:
                pass
            elif self.rising:
                jumptarget = 1716
                if self.level < (jumptarget << 16):
                    self.level = jumptarget << 16
                self.level = w32(self.level +
                                 ((((17 << 24) - self.level) >> 24) * self.inc))
                if self.level >= self.targetlevel:
                    self.level = self.targetlevel
                    self.advance(self.ix + 1)
            else:
                self.level = w32(self.level - self.inc)
                if self.level <= self.targetlevel:
                    self.level = self.targetlevel
                    self.advance(self.ix + 1)
        return self.level

    def keydown(self, d):
        if self.down != d:
            self.down = d
            self.advance(0 if d else 3)
