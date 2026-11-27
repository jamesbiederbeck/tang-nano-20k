#!/bin/sh
# Simulate hdmi_audio_core for 2 frames (about a minute) and judge the result with the independent decoder.
# Usage: ./run_core_check.sh [D3_MODE 0|1]
set -eu
cd "$(dirname "$0")"
D3=${1:-0}
RTL=../../fm1-fm-core
[ -f ref_stream.bin ] || ./build_ref.sh 3 >/dev/null
iverilog -g2012 -P core_dump.D3_MODE=$D3 -o core_dump.vvp core_dump.v $RTL/hdmi_audio_core.v $RTL/hdmi_tmds_channel.v $RTL/tmds_encoder.v $RTL/hdmi_pkt_rom.v $RTL/video_timing.v
vvp core_dump.vvp > /dev/null
if [ "$D3" = 0 ]; then python3 check_my_stream.py --d3 all_high; else python3 check_my_stream.py --d3 low_at_start; fi
