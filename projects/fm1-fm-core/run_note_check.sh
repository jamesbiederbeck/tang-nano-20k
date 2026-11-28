#!/bin/bash
# Judge fm_note against the model, for PIPE 0 and 3: normal level, then an overloaded carrier that must saturate.
# Usage: ./run_note_check.sh [path/to/fm_note.v]     (the optional argument is for the mutation runs)
cd "$(dirname "$0")"
DUT=${1:-fm_note.v}
SRC="fm_note_tb.v $DUT msfa_voice.v msfa_alg.v msfa_exp2.v msfa_sin.v msfa_roms.v"
T=${CLAUDE_JOB_DIR:-/tmp}/tmp; mkdir -p $T
rc=0
# PIPE 0 = the plain voice; PIPE 3 = the setting the chip needs at 74.25 MHz (slower per sample, so a longer tick spacing)
for pipe in 0 3; do
  tp=100; [ $pipe != 0 ] && tp=200
  for lc in 10 14; do
    iverilog -g2012 -P fm_note_tb.LC=$((lc<<24)) -P fm_note_tb.PIPE=$pipe -P fm_note_tb.TICKP=$tp -o $T/note_$$.vvp $SRC || exit 2
    vvp $T/note_$$.vvp | grep -q "missed=0" || { echo "FAIL: a tick arrived while the voice was busy (PIPE $pipe, carrier $lc)"; rc=1; }
    python3 model/check_note.py note_samples.txt | tail -1 | sed "s/^/[PIPE $pipe, carrier level $lc] /"
    python3 model/check_note.py note_samples.txt >/dev/null 2>&1 || rc=1
  done
done
# ticks packed closer than a sample takes: the driver must notice and raise `missed`
iverilog -g2012 -P fm_note_tb.TICKP=20 -P fm_note_tb.NBLK=4 -o $T/note_$$.vvp $SRC || exit 2
if vvp $T/note_$$.vvp | grep -q "missed=1"; then echo "[overrun] PASS: a tick arriving while busy sets missed"
else echo "[overrun] FAIL: missed did not fire when ticks came too fast"; rc=1; fi
rm -f $T/note_$$.vvp note_samples.txt
exit $rc
