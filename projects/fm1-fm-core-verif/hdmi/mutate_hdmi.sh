#!/bin/bash
# Mutation test for hdmi_audio_core: apply one deliberate bug at a time to a private copy of the RTL,
# simulate 2 frames, and require the independent checker to FAIL.  Runs mutations in parallel.
# Usage: ./mutate_hdmi.sh
set -u
cd "$(dirname "$0")"
ROOT=$(pwd)
PROJ=$ROOT/../../fm1-fm-core
# Each run writes a 25 MB symbol dump; /home on this machine is nearly full.  Refuse to start when space
# is short, share the reference stream by symlink, and delete each run's files as soon as it is judged.
FREE_MB=$(df -Pm . | awk 'NR==2{print $4}')
if [ "$FREE_MB" -lt 300 ]; then echo "only ${FREE_MB} MB free; need 300 MB. Free some space first."; exit 1; fi
rm -rf mut && mkdir mut
RTLFILES="hdmi_audio_core.v hdmi_tmds_channel.v tmds_encoder.v hdmi_pkt_rom.v video_timing.v"

# name | file | sed expression
MUTS=(
 "ecc_poly|hdmi_audio_core.v|s/r = r ^ 8'hC1;/r = r ^ 8'hC0;/g"
 "swap_lr|hdmi_audio_core.v|s/{pr, csr\[k\], 1'b0, 1'b0, pl, csl\[k\], 1'b0, 1'b0, wr, wl}/{pl, csl[k], 1'b0, 1'b0, pr, csr[k], 1'b0, 1'b0, wl, wr}/"
 "iec_parity|hdmi_audio_core.v|s/pl = ^{csl\[k\], wl};/pl = 1'b0;/"
 "b_flag|hdmi_audio_core.v|s/bflag\[k\]   = (idxv\[k\] == 8'd0);/bflag[k] = 1'b0;/"
 "fifo_pop|hdmi_audio_core.v|s/rp    <= rp + {2'b0, n_r};/rp <= rp + {2'b0, n_r} - 5'd1;/"
 "present_mask|hdmi_audio_core.v|s/8'h02};   \/\/ HB2/8'h02} \& 24'hFFF7FF;   \/\/ HB2/"
 "acr_cts|hdmi_pkt_rom.v|s/0A2201000018000A2201000018000A2201000018000A220100/0B2201000018000B2201000018000B2201000018000B220100/"
 "island_guard_code|hdmi_tmds_channel.v|s/(CH == 0) ? dg0_code(ctrl_d) : 10'b0100110011/(CH == 0) ? dg0_code(ctrl_d) : 10'b0100110010/"
 "video_preamble_pos|hdmi_audio_core.v|s/x >= 11'd1640 \&\& x < 11'd1648/x >= 11'd1641 \&\& x < 11'd1649/"
 "island_preamble|hdmi_audio_core.v|s/dpre ? 2'b01 : 2'b00;/2'b00;/"
 "island_len|hdmi_audio_core.v|s/DI_G2 = 1294 + 64;/DI_G2 = 1294 + 63;/"
 "sync_in_island|hdmi_audio_core.v|s/{d3, hb, vsync, hsync}/{d3, hb, hsync, vsync}/"
 "header_bit_order|hdmi_audio_core.v|s/hdr\[q\] : hpar\[q - 5'd24\]/hdr[5'd23 - q] : hpar[q - 5'd24]/"
 "avi_checksum|hdmi_pkt_rom.v|s/04800800E3/04800800E4/"
)

run_one() {
  local name=$1 file=$2 expr=$3 d=mut/$1
  mkdir -p $d
  for f in $RTLFILES; do cp "$PROJ/$f" $d/; done; cp core_dump.v $d/
  ln -s "$ROOT/ref_stream.bin" $d/ref_stream.bin
  cp "$ROOT/hdmi_decode.py" "$ROOT/check_my_stream.py" $d/
  cp $d/$file $d/$file.orig
  sed -i "$expr" $d/$file
  if cmp -s $d/$file $d/$file.orig; then echo "$name: MUTATION NOT APPLIED"; return; fi
  rm $d/$file.orig
  ( cd $d && iverilog -g2012 -o m.vvp core_dump.v hdmi_audio_core.v hdmi_tmds_channel.v tmds_encoder.v hdmi_pkt_rom.v video_timing.v 2> build.err \
    && vvp m.vvp > /dev/null && python3 check_my_stream.py > check.out 2>&1 ; true )
  if [ ! -s $d/check.out ]; then echo "$name: BUILD/SIM ERROR ($(head -1 $d/build.err))";
  elif grep -q "^PASS" $d/check.out; then echo "$name: NOT DETECTED !!!";
  elif grep -q "No space left\|Traceback" $d/check.out; then echo "$name: CHECK ERROR ($(tail -1 $d/check.out | cut -c1-80))";
  else echo "$name: detected ($(grep -m1 '^FAIL' $d/check.out | cut -c1-90))"; fi
  rm -rf $d
}
export -f run_one; export ROOT RTLFILES PROJ
for m in "${MUTS[@]}"; do
  IFS='|' read -r name file expr <<< "$m"
  run_one "$name" "$file" "$expr" &
  while [ $(jobs -r | wc -l) -ge 3 ]; do sleep 1; done
done
wait
