#!/usr/bin/env python3
"""Validate hdmi_decode.py against the reference core's stream (ref_stream.bin).

If our independent decoder agrees with a known-good source about ECC, framing, packet
contents and the audio samples, we can trust it as the judge for our own RTL."""
import collections
import sys
import hdmi_decode as d

pk, problems = d.decode("ref_stream.bin")
print("packets:", len(pk), " framing problems:", len(problems))
for p in problems[:5]:
    print("  ", p)
types = collections.Counter(p.type for p in pk)
print("types:", {hex(k): v for k, v in sorted(types.items())})
bad_ecc = [p for p in pk if not p.ecc_ok]
print("ECC failures:", len(bad_ecc), "of", len(pk))
flag_bad = sum(not p.first_flag_ok for p in pk)
print("packets whose channel-0 D3 pattern is 'low at first pixel, high after':", len(pk) - flag_bad, "of", len(pk))
for t in (0x82, 0x83, 0x84):
    ps = [p for p in pk if p.type == t]
    if ps:
        print("InfoFrame %#x: %d sent, checksum ok: %s" % (t, len(ps), all(d.infoframe_ok(p) for p in ps)))
a = [d.acr(p) for p in pk if p.type == 1]
print("ACR packets:", len(a), " N values:", set(n for n, _ in a), " CTS range:", min(c for _, c in a), "-", max(c for _, c in a))
# audio: compare decoded samples with what the harness fed in
fed = [tuple(map(int, l.split())) for l in open("ref_samples.txt")]
got = [(l, r) for p in pk if p.type == 2 for (l, r, _) in d.audio_samples(p)]
print("audio samples decoded:", len(got), " fed:", len(fed))
fed_lr = [(l, r) for _, l, r in fed]
# the stream starts mid-flight, so find where the decoded sequence begins in the fed sequence
off = next((k for k in range(len(fed_lr) - 8) if fed_lr[k:k + 8] == got[:8]), None)
print("decoded sequence starts at fed index:", off)
if off is not None:
    n = min(len(got), len(fed_lr) - off)
    mism = [k for k in range(n) if got[k] != fed_lr[off + k]]
    print("compared %d samples, mismatches: %d" % (n, len(mism)))
