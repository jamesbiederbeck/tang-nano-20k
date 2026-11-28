#!/bin/sh
# The chip's real chain in simulation (note_src with PIPE=3 and the HDMI core, both on 74.25 MHz), judged two ways:
#   1. note_src output == msfa_model (model/check_note.py)
#   2. the HDMI symbol stream decodes back to exactly those samples, with all the packet checks (check_my_stream.py)
set -eu
cd "$(dirname "$0")"
RTL=../../fm1-fm-core
T=${CLAUDE_JOB_DIR:-/tmp}/tmp; mkdir -p $T
iverilog -g2012 -o $T/n74.vvp note74_dump.v $RTL/note_src.v $RTL/fm_note.v $RTL/msfa_voice.v $RTL/msfa_alg.v \
    $RTL/msfa_exp2.v $RTL/msfa_sin.v $RTL/msfa_roms.v $RTL/hdmi_audio_core.v $RTL/hdmi_tmds_channel.v $RTL/tmds_encoder.v \
    $RTL/hdmi_pkt_rom.v $RTL/video_timing.v
vvp $T/n74.vvp | grep note74_dump
echo "[1] note_src vs model:"; python3 $RTL/model/check_note.py note74_src.txt
echo "[2] HDMI stream:"; python3 check_my_stream.py --d3 all_high | tail -3
rm -f my_stream.bin
