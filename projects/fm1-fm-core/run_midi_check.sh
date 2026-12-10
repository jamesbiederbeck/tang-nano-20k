#!/bin/bash
# MIDI synth: protocol/allocator checks (midi_tb) and a pitch check of the audio it produces (model/check_midi.py).  ~1 minute.
cd "$(dirname "$0")"
T=${CLAUDE_JOB_DIR:-/tmp}/tmp; mkdir -p $T
iverilog -g2012 -o $T/midi_$$.vvp midi_tb.v fm1_midi_top.v midi_uart_rx.v midi_parse.v voice_alloc.v midi_freq_rom.v fm_note.v msfa_voice.v msfa_alg.v msfa_exp2.v msfa_sin.v msfa_roms.v i2s_tx.v || exit 2
out=$(vvp $T/midi_$$.vvp); echo "$out" | grep -E "FAIL|PASS|missed"; rm -f $T/midi_$$.vvp
echo "$out" | grep -q "PASS: midi_tb" || exit 1
echo "$out" | grep -q "missed=0000" || { echo "FAIL: a voice missed a tick"; exit 1; }
/usr/bin/python3 model/check_midi.py   # needs numpy (the APIO python has none)
