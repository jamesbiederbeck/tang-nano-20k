#!/bin/sh
# Build and run the reference hdl-util/hdmi core under Verilator; writes ref_stream.bin + ref_samples.txt
set -eu
cd "$(dirname "$0")"
[ -d ./ref ] || git clone --depth 1 https://github.com/hdl-util/hdmi.git ./ref
S=./ref/src
# Verilator cannot constant-fold one real->int cast in the reference's ACR module; build from a copy
# with those two localparams written out (74.25e6 * 6144 / 128 / 48000 = 74250; clog2(int(74250*1.1)) = 17).
python3 - <<'PY'
import re
s = open("./ref/src/audio_clock_regeneration_packet.sv").read()
s = re.sub(r"localparam bit \[19:0\] CYCLE_TIME_STAMP_COUNTER_IDEAL = .*;", "localparam bit [19:0] CYCLE_TIME_STAMP_COUNTER_IDEAL = 20'd74250;", s)
s = re.sub(r"localparam int CYCLE_TIME_STAMP_COUNTER_WIDTH = .*;", "localparam int CYCLE_TIME_STAMP_COUNTER_WIDTH = 17;", s)
open("acr_patched.sv", "w").write(s)
PY
verilator --cc --exe --build -Wno-fatal -Wno-lint -Wno-style -Wno-WIDTH --top-module ref_top \
  ref_top.sv $S/hdmi.sv $S/packet_picker.sv $S/packet_assembler.sv $S/tmds_channel.sv $S/serializer.sv \
  acr_patched.sv $S/audio_sample_packet.sv $S/audio_info_frame.sv \
  $S/auxiliary_video_information_info_frame.sv $S/source_product_description_info_frame.sv \
  ref_main.cpp -o ref_sim > build.log 2>&1 || { tail -30 build.log; exit 1; }
./obj_dir/ref_sim "${1:-3}"
ls -l ref_stream.bin ref_samples.txt
