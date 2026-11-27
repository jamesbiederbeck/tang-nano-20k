#!/bin/sh
# The chip's real chain in simulation (27 MHz note -> clock crossing -> 74.25 MHz HDMI core), judged three ways:
#   1. note_src output == msfa_model (model/check_note.py)
#   2. every sample entering the HDMI core == note_src output, in order (nothing lost or doubled by the crossing)
#   3. the HDMI symbol stream decodes back to exactly those samples, with all the packet checks (check_my_stream.py)
set -eu
cd "$(dirname "$0")"
RTL=../../fm1-fm-core
T=${CLAUDE_JOB_DIR:-/tmp}/tmp; mkdir -p $T
iverilog -g2012 -o $T/n27.vvp note27_dump.v $RTL/note_src.v $RTL/note_cdc.v $RTL/fm_note.v $RTL/msfa_voice.v $RTL/msfa_alg.v \
    $RTL/msfa_exp2.v $RTL/msfa_sin.v $RTL/msfa_roms.v $RTL/hdmi_audio_core.v $RTL/hdmi_tmds_channel.v $RTL/tmds_encoder.v \
    $RTL/hdmi_pkt_rom.v $RTL/video_timing.v
vvp $T/n27.vvp | grep note27_dump
echo "[1] note_src vs model:"; python3 $RTL/model/check_note.py note27_src.txt
echo "[2] crossing lossless:"
python3 - <<'P'
src=[int(l.split()[1]) for l in open("note27_src.txt") if l.startswith("S ")]
fed=[int(l.split()[1]) for l in open("my_samples.txt")]
ok = fed == src[:len(fed)] and len(src) - len(fed) <= 1
print("%s: %d samples out of note_src, %d into the HDMI core, %s" % ("PASS" if ok else "FAIL", len(src), len(fed),
      "identical in order" if fed == src[:len(fed)] else "DIFFERENT"))
raise SystemExit(0 if ok else 1)
P
echo "[3] HDMI stream:"; python3 check_my_stream.py --d3 all_high | tail -3
rm -f my_stream.bin
