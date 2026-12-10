#!/bin/bash
# On-chip BIST runs.  SRAM only (openFPGALoader without -f/-m): a power cycle restores the flash design.
#   TANG_ENV=/path/to/tang-nano-20k/env.sh LEDCAM=/path/to/led-cal/ledcam.py OFFFS=/path/to/led-cal/_build/off/hardware.fs \
#     ./run_board.sh RUNS label=path/to/hardware.fs [label=path ...]
#
# For every run: load the all-LEDs-off pattern first (so a FAILED load cannot leave the previous run's PASS on the LEDs and
# be read as a result), load the BIST, wait, then read the six LEDs twice with the webcam reader (ledcam.py read; needs
# /usr/bin/python3 with numpy and Pillow, ffmpeg and the camera calibration) and try the UART (read_bist.py, which often
# stays silent: a silent UART is not evidence about the arithmetic).
# LEDs, LED0 first, for these BISTs: 1 power marker, 2 busy, 3 done, 4 PASS, 5 mismatch, 6 deadline missed
# i.e. PASS = 101100, mismatch 101010, deadline missed 101001, both 101011, still running 110000.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
: "${TANG_ENV:?}" "${LEDCAM:?}" "${OFFFS:?}"
RUNS=$1; shift
source "$TANG_ENV" > /dev/null 2>&1
READBIST="$HERE/../fm1-fm-core/read_bist.py"
printf "%-26s %-3s %-5s %-8s %-8s %-8s %s\n" label run load read1 read2 agree "verdict / UART"
for spec in "$@"; do
  label=${spec%%=*}; fs=${spec#*=}
  for r in $(seq "$RUNS"); do
    openFPGALoader -c ft2232 "$OFFFS" > /dev/null 2>&1
    # Capture the loader's whole output first: it prints DONE early (after the erase), so `| grep -q DONE` would end the pipe
    # at once and kill the loader mid-load, leaving the FPGA unconfigured.  Success = SRAM loaded to 100% and a final DONE.
    lo=$(openFPGALoader -c ft2232 "$fs" 2>&1)
    if echo "$lo" | grep -q "Load SRAM.*100.00%" && [ "$(echo "$lo" | tail -1)" = DONE ]; then load=ok; else load=FAILED; fi
    sleep 3
    o1=$(/usr/bin/python3 "$LEDCAM" read 2>&1); o2=$(/usr/bin/python3 "$LEDCAM" read 2>&1)
    p1=$(echo "$o1" | sed -n 's/.*by blue thresholds: \([01]*\).*/\1/p' | head -1); p2=$(echo "$o2" | sed -n 's/.*by blue thresholds: \([01]*\).*/\1/p' | head -1)
    ag=$(echo "$o1" | grep -c "methods agree")
    v=$(echo "$o1" | tail -1)
    u=$(python3 "$READBIST" 3 2>/dev/null | head -1)
    printf "%-26s %-3s %-5s %-8s %-8s %-8s %s | UART: %s\n" "$label" "$r" "$load" "${p1:-?}" "${p2:-?}" "$([ "$ag" = 1 ] && echo yes || echo NO)" "$v" "${u:0:70}"
  done
done
