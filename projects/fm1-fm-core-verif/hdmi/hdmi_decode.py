#!/usr/bin/env python3
"""Independent decoder for an HDMI symbol stream (3 x 10-bit TMDS symbols per pixel).

Decodes TERC4 data islands, checks guard bands and preambles, rebuilds packets,
verifies the BCH(64,56)/BCH(32,24) ECC and the InfoFrame checksums, and
interprets Audio Clock Regeneration and Audio Sample packets.

It is written from the HDMI 1.4 packet structure (5.2.3, 5.3) and checked against
the reference core's output (check_decoder_on_ref.py) before being used on our RTL.
Stream file: uint16 little endian, 3 per pixel (ch0, ch1, ch2).
"""
import struct
import sys

CTRL = {0b1101010100: 0, 0b0010101011: 1, 0b0101010100: 2, 0b1010101011: 3}
TERC4 = [0b1010011100, 0b1001100011, 0b1011100100, 0b1011100010, 0b0101110001, 0b0100011110,
         0b0110001110, 0b0100111100, 0b1011001100, 0b0100111001, 0b0110011100, 0b1011000110,
         0b1010001110, 0b1001110001, 0b0101100011, 0b1011000011]
TERC4_REV = {c: i for i, c in enumerate(TERC4)}
DI_GUARD_12 = 0b0100110011                       # data-island guard, channels 1 and 2
DI_GUARD_0 = {0b1010001110: 0, 0b1001110001: 1, 0b0101100011: 2, 0b1011000011: 3}  # ch0: per {vsync,hsync}
VG_02, VG_1 = 0b1011001100, 0b0100110011         # video guard: ch0/ch2, ch1


def bch_parity(bits):
    """8 parity bits for `bits` (list, in transmission order), generator x^8+x^7+x^6+1.
    Returns the parity as a list of 8 bits in transmission order."""
    reg = 0
    for b in bits:
        fb = ((reg >> 7) & 1) ^ b
        reg = (reg << 1) & 0xFF
        if fb:
            reg ^= 0xC1
    return [(reg >> (7 - i)) & 1 for i in range(8)]


class Packet:
    def __init__(self, pixel, hdr, subs, ecc_ok, first_flag_ok):
        self.pixel = pixel                  # index of the packet's first pixel
        self.hdr = hdr                      # 3 header bytes HB0..HB2
        self.subs = subs                    # 4 lists of 7 bytes
        self.ecc_ok = ecc_ok
        self.first_flag_ok = first_flag_ok  # channel-0 bit 3 pattern (see decode())

    @property
    def type(self):
        return self.hdr[0]


def read_stream(path):
    data = open(path, "rb").read()
    n = len(data) // 6
    return struct.unpack("<%dH" % (n * 3), data[: n * 6 ])


def decode(path_or_syms, first_flag_mode="low_at_start"):
    """Returns (packets, problems).  problems is a list of strings (framing errors etc.)."""
    syms = read_stream(path_or_syms) if isinstance(path_or_syms, str) else path_or_syms
    n = len(syms) // 3
    s0, s1, s2 = syms[0::3], syms[1::3], syms[2::3]
    packets, problems = [], []
    i = 1
    while i < n:
        lead = (s1[i] == DI_GUARD_12 and s2[i] == DI_GUARD_12 and s0[i] in DI_GUARD_0
                and s1[i + 1] == DI_GUARD_12 and s2[i + 1] == DI_GUARD_12 if i + 1 < n else False)
        if not lead:
            i += 1
            continue
        # preamble: the 8 pixels before the guard must be control codes ch1=01, ch2=01
        pre_ok = all(s1[i - 1 - k] == 0b0010101011 and s2[i - 1 - k] == 0b0010101011 for k in range(8)) if i >= 8 else False
        if not pre_ok:
            problems.append("pixel %d: data island leading guard without a data-island preamble" % i)
        j = i + 2
        nib = []
        while j < n and s0[j] in TERC4_REV and s1[j] in TERC4_REV and s2[j] in TERC4_REV and not (
                s1[j] == DI_GUARD_12 and s2[j] == DI_GUARD_12):
            nib.append((TERC4_REV[s0[j]], TERC4_REV[s1[j]], TERC4_REV[s2[j]]))
            j += 1
        # trailing guard (2 pixels)
        if not (j + 1 < n and s1[j] == DI_GUARD_12 and s2[j] == DI_GUARD_12 and s1[j + 1] == DI_GUARD_12
                and s2[j + 1] == DI_GUARD_12):
            problems.append("pixel %d: data island not closed by a 2-pixel guard band" % j)
        if len(nib) % 32:
            problems.append("pixel %d: data island of %d pixels is not a multiple of 32" % (i, len(nib)))
        for p0 in range(0, len(nib) - len(nib) % 32, 32):
            blk = nib[p0:p0 + 32]
            hdr_bits = [(c0 >> 2) & 1 for c0, _, _ in blk]
            sub_bits = [[0] * 64 for _ in range(4)]
            for p, (_, c1, c2) in enumerate(blk):
                for k in range(4):
                    sub_bits[k][2 * p] = (c1 >> k) & 1
                    sub_bits[k][2 * p + 1] = (c2 >> k) & 1
            ok = hdr_bits[24:] == bch_parity(hdr_bits[:24])
            for k in range(4):
                ok = ok and sub_bits[k][56:] == bch_parity(sub_bits[k][:56])
            # channel 0 bit 3: HDMI marks the first pixel of a packet (D3 = 0 there, 1 elsewhere)
            d3 = [(c0 >> 3) & 1 for c0, _, _ in blk]
            if first_flag_mode == "low_at_start":
                flag_ok = d3 == [0] + [1] * 31
            else:
                flag_ok = all(d3)
            def bytes_of(bits):   # bits in transmission order, LSB first within each byte
                return [sum(bits[8 * b + t] << t for t in range(8)) for b in range(len(bits) // 8)]
            hdr = bytes_of(hdr_bits[:24])
            subs = [bytes_of(sub_bits[k][:56]) for k in range(4)]
            packets.append(Packet(i + 2 + p0, hdr, subs, ok, flag_ok))
        i = j + 2
    return packets, problems


# ---------------------------------------------------------------- interpretation
def infoframe_ok(p):
    body = list(p.hdr) + [b for s in p.subs for b in s]
    length = p.hdr[2] & 0x1F
    return sum(body[: 3 + 1 + length]) & 0xFF == 0


def acr(p):
    s = p.subs[0]
    cts = (s[1] << 16) | (s[2] << 8) | s[3]
    n = (s[4] << 16) | (s[5] << 8) | s[6]
    return n, cts


def audio_samples(p):
    """Audio Sample packet -> list of (left16, right16, flags dict) for present subpackets."""
    out = []
    for k in range(4):
        if (p.hdr[1] >> k) & 1:
            s = p.subs[k]
            left = s[0] | (s[1] << 8) | (s[2] << 16)
            right = s[3] | (s[4] << 8) | (s[5] << 16)
            f = s[6]
            def s16(v):
                v >>= 8
                return v - 65536 if v & 0x8000 else v
            out.append((s16(left), s16(right), {
                "vL": f & 1, "uL": (f >> 1) & 1, "cL": (f >> 2) & 1, "pL": (f >> 3) & 1,
                "vR": (f >> 4) & 1, "uR": (f >> 5) & 1, "cR": (f >> 6) & 1, "pR": (f >> 7) & 1,
                "left24": left, "right24": right, "b": (p.hdr[2] >> (4 + k)) & 1}))
    return out


if __name__ == "__main__":
    pk, pr = decode(sys.argv[1] if len(sys.argv) > 1 else "ref_stream.bin")
    print(len(pk), "packets,", len(pr), "problems")
