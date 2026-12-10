# Whole CMTZ FM operator experiment (draft)

This supersedes the phase-limb-only prototype. The companion compiler branch
[jamesbiederbeck/catalytic_computing:experiment/dsp-operator-ir](https://github.com/jamesbiederbeck/catalytic_computing/tree/experiment/dsp-operator-ir)
adds an opt-in typed bit-vector DAG dialect. The entire operator is one
`examples/fm_operator.cmtz` program: wrapped phase addition, address/fraction
slices, immutable packed sine ROM read, signed interpolation and signed gain
multiply/shift. No handwritten sine or gain arithmetic is used by the CMTZ
variant. The native control reuses the existing MSFA sine module. The generated
operator has five stages; native six. Both accept one transaction per clock.
State, operator-major scheduling and BIST remain external RTL.

No claim of finite-field or catalytic-space improvement: this is a compiler
extension for exact fixed-point DSP. Six active serial operators per voice,
fixed gains, no feedback/envelopes/mix/audio transport.

Results: [RESULTS_WHOLE_OPERATOR.md](RESULTS_WHOLE_OPERATOR.md) (whole operator) and [RESULTS.md](RESULTS.md) (phase-adder baseline). All benchmark numbers in one place, with sources and limitations: [`docs/fm-synth-benchmarks.md`](../../docs/fm-synth-benchmarks.md).

## Reproduce

Use sibling checkouts and the compiler PR branch above (record its commit).
From this directory:

```sh
CMTZ=/absolute/path/to/catalytic_computing
(cd "$CMTZ" && git switch experiment/dsp-operator-ir && uv run pytest cmtz/tests/test_dsp_operator.py)
for v in 16 32 64; do
  for mode in cmtz native; do
    flags=
    [ "$mode" != native ] || flags=--native
    python3 prepare.py --cmtz "$CMTZ" --out "/tmp/fm-$mode-$v" --voices "$v" $flags
    (
      cd "/tmp/fm-$mode-$v"
      iverilog -g2012 -s fm_stream_top_tb -o /tmp/fm.vvp *.v
      vvp /tmp/fm.vvp
      apio build
    )
  done
done
```

If needed use the compiler's uv Python environment. prepare.py compares 4099
operator vectors against the actual MSFA Python model before emitting RTL.
The packed table comes directly from MSFA SINTAB, not an approximate sine.
The compiler's separate regression tests use synthetic ROM entries and bubbles
to validate signed arithmetic and pipeline timing. Build outside project trees.

## Physical handoff

1. Run compiler tests (including legacy CMTZ suite), generate both variants,
   and run integrated simulation. Fix any generator, width, pipeline alignment
   or synthesis problems before loading. Add actual MSFA operator streaming
   directed/random tests and mutation tests (address, delta sign, gain delay).
2. Record LUT4, FF, BSRAM, DSP and timing constraints. Start at 27 MHz with
   -noalu. Load SRAM only: openFPGALoader -c ft2232 _build/default/hardware.fs.
3. LEDs active low: 0 power, 1 busy, 2 done, 3 PASS, 4 mismatch, 5 deadline.
   UART via existing read_bist.py: N=errors, a=first index, b/c=actual/expected
   low 16 bits, d=max frame cycles, e=checked, f=overrun. UART failure is not
   arithmetic failure. Repeat loads, record board/tool versions.
4. Target 32/64 contexts within 562 clocks at 48 kHz. Compare sequential
   26/50 cycles per voice/sample plus block overhead. Compare generated vs
   native area/timing (different operator depths; also add a latency-matched
   control if attributing differences to compiler). Separate BIST ROM area.
5. Only after a clean 27 MHz result consider constrained 74.25 MHz builds
   (adjust UART divisor/deadline). Register multiplier outputs separately if
   required. Add all DX7 routing/feedback, envelope state and audio later.

## Status

Draft: compiler tests and physical build are not yet executed in the authoring
environment. No synthesis/board results claimed. The new DSP path bypasses the
finite-field optimizer and catalytic verifier intentionally. Existing dialects
are unaffected by design, but regression tests must confirm this. ROM inference
and DSP mapping require actual synthesis.
