# CMTZ streaming FM experiment (draft)

Compare operator-major, interleaved six-operator FM against the existing sequential MSFA core. This is an isolated BIST, not a playable synthesizer or a DX7-compatible replacement. It uses the actual CMTZ compiler, not the reusable ISA core. The generated graph sums three 8-bit limbs in F_521 (no wrap because each sum <=510); external carry reconstruction gives the same 24-bit phase sum used by MSFA. The sine lookup and signed gain multiply are the existing MSFA arithmetic. The native control swaps only the phase adder, retaining identical scheduling and latency. No catalytic storage savings are claimed.

The scheduler issues one operator per clock across independent voices, drains at each of six operator boundaries, retains per-operator phase and per-voice modulation, and uses a single PIPE=1 sine ROM. Six serial operators, all active, fixed gains and frequencies, no feedback, block preparation, envelope, allocator, mix or audio transport. Only the low 24 phase bits matter to sine. State arrays are inferred; BRAM mapping is not guaranteed.

## Reproduce

Use sibling checkouts of tang-nano-20k and catalytic_computing; from this directory:
```sh
CMTZ=/absolute/path/to/catalytic_computing
for v in 16 32 64; do
  for mode in cmtz native; do
    flags=
    [ "$mode" != native ] || flags=--native
    python3 prepare.py --cmtz "$CMTZ" --out "/tmp/fm-$mode-$v" --voices "$v" $flags
    (
      cd "/tmp/fm-$mode-$v"
      iverilog -g2012 -s cmtz_phase_bytes_tb -o /tmp/phase.vvp cmtz_phase_bytes.v cmtz_phase_bytes_tb.v
      vvp /tmp/phase.vvp
      iverilog -g2012 -s fm_stream_top_tb -o /tmp/fm.vvp *.v
      vvp /tmp/fm.vvp
      apio build
    )
  done
done
```
If compiler dependencies are missing use its uv environment to execute prepare.py. Record compiler revision (provenance.txt); use the same for both variants. Build outside project trees to avoid APIO recursive source pickup. The generated compiler testbench must report PASS; the integrated TB exits nonzero on any mismatch, overrun or timeout.

## Physical handoff to Claude Code

1. Run the simulation matrix above first. Fix any generation, elaboration, width, valid/tag or synthesis errors before hardware; preserve the native control. Add randomized phase/gain vectors and bubbles, including carry across both byte boundaries, and compare the operator against msfa_model. Verify intermediate operator outputs as well as final outputs. Mutate a carry, gain delay and tag to ensure the tests fail.
2. Record LUT4, FF, BSRAM, DSP counts and actual clock constraints for every build. Start at 27 MHz on the crystal, with -noalu, and load SRAM only: openFPGALoader -c ft2232 _build/default/hardware.fs (from each generated build directory). Do not flash.
3. LEDs active low: 0 power marker, 1 busy, 2 done, 3 PASS, 4 mismatch, 5 deadline missed. PASS requires done, zero mismatches and <=562 cycles including restart overhead. If UART works, use the existing fm1-fm-core/read_bist.py (115200 8N1). Report N=errors; a=first index, b/c=low 16 bits of actual/expected, d=max frame clocks, e=checked count, f=deadline miss. UART failure is not evidence of arithmetic failure. Run each variant at least three times and record exact board/tool revisions. Repeat with 128 frames if ROM resources permit.
4. Compare at 48 kHz: sequential PIPE=0 measured 26 clocks/sample plus block overhead; PIPE=3 measured 50. The shared streaming engine should be around 6*(V+pipeline drain) cycles/frame, not 26*V. Target 32 then 64 voices within 562 clocks; exact measured numbers take precedence. Compare CMTZ vs native area and timing at same V. Only after a clean 27 MHz BIST, consider a separately constrained 74.25 MHz variant (adjust UART divisor and deadline accordingly), with the existing FM PLL configuration. Do not infer silicon correctness from nextpnr fmax.
5. If this passes, add full algorithm routing/feedback and dynamic gains, per-voice BRAM context, mixer, and then HDMI/I2S using the existing verified transport. Compare full 32 algorithms against the MSFA oracle before claiming DX7 polyphony or audio compatibility.

## Status / limitations

The host-side limb identity was tested independently: all 65,536 byte pairs and 100,005 directed/random 24-bit additions passed. Compiler execution, Verilog simulation, synthesis and board tests were unavailable in the authoring environment (no Icarus/Yosys or GitHub network clone). The generator checks port shape and latency rather than silently assuming them. This is a draft experiment awaiting those tests, not measured performance. Expected ROM is additional test-only resource: report it separately or use a synthesis-only top for fair area measurements.


## Test results (2026-11-27)

The simulation matrix, operator-level tests against `msfa_model`, mutation tests, synthesis, and on-chip BIST runs at 27 MHz (SRAM
only) were carried out; the full write-up with tables is in [RESULTS.md](RESULTS.md) and the raw outputs are in `results/`.  In short:

* Four defects were found and fixed (yosys rejected `engine.v`; a hold violation stopped the 16-voice builds; the checker counted
  unknown values as a pass; a generated constraint file confused APIO).  The native control is preserved.
* All six variants are bit-exact in simulation; every carry, gain-delay and tag mutant is caught.
* On the board, all six variants (CMTZ and native at 16, 32 and 64 voices) read `PASS` in 18 of 18 runs, 64 voices x 128 frames in 6 of 6,
  and a deadline bracket puts the frame time on silicon at 139, 235 and 427 clocks, equal to the simulation.  Deliberately broken
  engines on the same board report a mismatch (or hang).  The UART report was silent, so these are LED readings.
* Throughput against the sequential engine is 3.0x to 4.0x (`PIPE=0`) and 5.8x to 7.6x (`PIPE=3`) at 16 to 64 voices, for this simplified
  workload.  CMTZ shows no throughput benefit over the native adder (identical cycles) and costs 14 to 23 more LUT4.
* Not done: 74.25 MHz, audio output, feedback, algorithm routing, dynamic gains.

The status paragraph above describes the state of the branch when it was drafted; this section supersedes it.  New tooling:
`run_matrix.sh` (generate, simulate, build, resources), `op_tb.v` + `gen_op_vectors.py` + `run_op_tests.sh` (operator tests),
`mutate.py` (mutation tests), `build_bracket.sh` + `build_hw_mutants.py` + `run_board.sh` (board runs), `prepare.py --deadline`.
