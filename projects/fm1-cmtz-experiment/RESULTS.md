# CMTZ streaming FM experiment: test results (2026-11-27)

Everything here was run on the branch `experiment/cmtz-fm-pipeline` of PR #1 with the fixes listed below.  Raw outputs are in
`results/`; revisions and tool versions are in `results/versions.txt`.  This is an isolated BIST, not a synthesizer: fixed
gains and frequencies, six serial operators, no feedback, algorithm routing, envelopes or audio output.

## Scope: what CMTZ does in this design (read this first)

CMTZ generates exactly one thing here: the 24-bit phase adder of each operator.  `phase_bytes.cmtz` is 15 lines (six inputs, three
byte additions in F_521, three outputs, one pipeline stage) and the generated module synthesizes to 122 LUT4 and 31 flip-flops, out of an
engine of 716 to 904 LUT4.  Everything else is hand-written Verilog: the sine lookup (the existing `msfa_sin`), the signed gain
multiply, the interleaving scheduler, the per-voice state, the modulation path and the BIST.  The native control replaces only the
adder.  So this experiment compares two phase adders inside a hand-written FM engine; it is **not** FM synthesis expressed in CMTZ,
and its CMTZ result says nothing about expressing the sine lookup, the gain multiply or the scheduling in CMTZ.

## Summary

| Claim | Established by | Status |
|---|---|---|
| The generated CMTZ datapath and the native control are bit-exact against `msfa_model` | simulation: compiler TB, integrated TB, 45,625-operation operator test x 6 configurations | yes |
| The tests can fail (carry, gain delay, tag) | 19 software mutants (one is the X-blind witness), 4 hardware mutants | yes, see the survivors below |
| 16, 32 and 64 voice builds, CMTZ and native, work on the chip at 27 MHz (SRAM only) | 18 board runs (3 per variant) + 6 runs at 64 voices x 128 frames, all `PASS` | yes, as read by the LEDs |
| The frame time on silicon equals the simulated one | deadline bracket, 12 builds x 2 runs: 139 / 235 / 427 clocks pass, one clock less fails | yes, to the clock |
| Interleaved scheduling is faster than the sequential engine | simulated clocks per frame; on-chip frame time as above | yes for this simplified workload (see the caveat) |
| CMTZ arithmetic helps | native and CMTZ have identical cycle counts; CMTZ costs 14 to 23 more LUT4 | **no benefit seen** |
| 74.25 MHz operation, audio output, 32 DX7 algorithms, feedback, dynamic gains | not attempted | **not claimed** |

The UART report path never delivered a line (silent on all 56 board loads, see "On the chip"), so no on-chip number came from it.
Nothing here is concluded from nextpnr fmax.

## Defects found and fixed

1. **`engine.v` did not synthesize.**  `output reg busy=0, frame_done=0,` (two ports in one declaration with initial values) is
   accepted by iverilog and rejected by yosys (`SystemVerilog interface in module port list cannot have a default value`).  One
   port per declaration now.
2. **Hold-time violation at 16 voices (both variants).**  nextpnr refuses to place the design (`Hold/min time violation`): the
   expected-value ROM's address registers sit two tiles from the block-RAM address pins, so the data arrives (0.58 ns) before the
   RAM's hold window ends.  32 and 64 voices passed only because the ROM maps differently at that size.  The ROM address is now
   `address & {AW{~done}}`, which puts a LUT in the path and is harmless because checking stops at `done`.  The engine itself was not involved.
3. **The checker treated an unknown value as a pass.**  `if(got != expected || tag_bad)` is X when `got` is X, so the `if` is skipped.
   A fault that only produced X (modulation filed under the wrong context, which leaves unwritten slots unknown) passed all
   tests.  Found because that mutant survived.  Now `!==` and `tag_bad !== 1'b0`; yosys accepts it.  The `WITNESS` mutant in
   `mutate.py` keeps the old compare to show the old checker is blind.
4. `prepare.py` now names `constraint-file = pins.cst` in the generated `apio.ini` (an extra constraint file for the engine-only area
   top made APIO refuse to choose).  Also added: `--deadline` (see the bracket), `area_top.v`/`area_pins.cst` (engine alone,
   no ROM/UART, for fair area numbers).
5. The README's generation step prints NumPy/torch warnings when run with an unrelated Python; use the compiler repo's own
   environment: `uv run --project $CMTZ python prepare.py ...` (the scripts here do).  Not an RTL defect.

## Simulation

* README matrix: compiler testbench `PASS` and integrated testbench `PASS` for all six variants (`results/sim.csv`).
* Operator test (`op_tb.v`, vectors from `gen_op_vectors.py`): for CMTZ and native, tag width 4, 5 and 6, each 45,625 operations in
  104,664 clocks, with random idle cycles carrying garbage on the buses.  Stimulus: every combination of the byte patterns 00, 01,
  7F, 80, FF in the three bytes of both phase and modulation (15,625 pairs) plus 30,000 random pairs; of the 45,625,
  10,109 carry out of the low byte only, 10,873 out of the middle byte only, 9,891 through both byte boundaries, 20,924 past 2^24.
  Gains in [0, 2^27).  Checked in order against `msfa_model`: the reconstructed phase sum (`sum_phase`), the sine output (`sy`) and the
  final sample with its tag, each with its exact latency (1, 5 and 6 clocks).  All 6 runs pass.
* Latency and initiation interval (measured): one operator evaluation per clock (II = 1); an operator takes 6 clocks from `in_valid`
  to `out_valid` plus 1 issue clock, so each of the six operator boundaries costs a drain of 7.  A frame takes 6 x (V + 7) clocks
  (138, 234, 426 at V = 16, 32, 64) and 6 x (V + 7) + 1 including the restart clock (139, 235, 427).  Native and CMTZ are identical.

## Mutation tests (`mutate.py`, `results/mutation_software.txt`)

Each mutant breaks one thing in a copy of `engine.v` and is run through the operator tests and the 16-voice integrated testbench.
Caught by both: low-to-mid carry dropped, mid-to-high carry dropped, wrong carry bit, high byte taking the low carry, wrong limb
wiring, native adder as XOR, native adder with carry-in, gain delay one stage early / one stage late / chain cut short, tag one stage
early / one stage late / dropped.  Caught by the integrated testbench only (the operator test does not contain the engine):
context tag issued wrong, modulation filed under the wrong context, modulation not carried.  "BIST expects the wrong tag" is caught
(the tag check is live).  Survivors, both explained: *tag check removed* cannot change a correct design's outcome (the value
comparison already catches every tag fault), and the `WITNESS` mutant survives by design.

## Synthesis and timing (`results/resources_27MHz.csv`)

Placed with an explicit 27 MHz constraint (APIO gives nextpnr none, so its default is 12 MHz), `-noalu`.  fmax is the tool's
estimate, listed for completeness only: 121 to 190 MHz against 27 MHz.

| | V=16 | V=32 | V=64 |
|---|---|---|---|
| engine alone, CMTZ: LUT4 / FF | 716 / 423 | 767 / 437 | 904 / 451 |
| engine alone, native: LUT4 / FF | 702 / 421 | 744 / 435 | 887 / 449 |
| CMTZ overhead | +14 LUT4, +2 FF | +23 LUT4, +2 FF | +17 LUT4, +2 FF |
| engine alone, estimated fmax CMTZ / native (MHz) | 169 / 189 | 169 / 187 | 171 / 190 |
| full BIST top, CMTZ: LUT4 / FF / BSRAM | 1416 / 592 / 5 | 1361 / 607 / 6 | 1529 / 622 / 8 |
| full BIST top, native: LUT4 / FF / BSRAM | 1227 / 590 / 5 | 1301 / 605 / 6 | 1393 / 620 / 8 |

Every build: 1 MULT18X18 (sine interpolation) and 1 MULT36X36 (gain multiply).  The engine alone uses 4 BSRAM, all for the sine
table.  The `phases` and `mods` state arrays were **not** put in block RAM: they became distributed LUT RAM (`RAM16SDP4`: 6, 12, 24
cells at V = 16, 32, 64), which is why LUTs grow with V while flip-flops barely move.  The full BIST top adds the expected-value
ROM (extra BSRAM, and 19 of 46 at 64 voices x 128 frames) and the UART logic, which is test-only.

## On the chip (SRAM only, 27 MHz crystal, no PLL)

Method: for every run the all-LEDs-off pattern is loaded first, then the BIST (success = SRAM loaded to 100% and a final `DONE`),
3 s, then the six LEDs are read twice by the webcam reader and both reads must agree (`run_board.sh`).  Loading the dark
pattern first means a failed load shows as dark and cannot leave a previous run's PASS on the LEDs.  (My first version of this
check, `| grep -q DONE`, killed the loader mid-load and produced a dark board for every run; it was caught because dark was not
accepted as a result, and fixed.)  LEDs, LED0 first: `101100` PASS, `101010` mismatch, `101001` deadline missed, `110000` still running.

| Test | Runs | Result |
|---|---|---|
| Main BIST, deadline 562 clocks: CMTZ and native x 16, 32, 64 voices x 32 frames | 18 (3 per variant) | 18/18 `101100` PASS (`results/board_main_bist_3x.txt`) |
| 64 voices x 128 frames (8,192 samples): CMTZ and native (not repeated at 16 or 32 voices) | 6 | 6/6 PASS (`results/board_64x128.txt`) |
| Deadline = simulated frame time (139 / 235 / 427) | 12 | 12/12 PASS |
| Deadline one clock lower (138 / 234 / 426) | 12 | 12/12 `101001`: deadline missed, **no mismatch** |
| Broken engine on the chip: carry low to mid dropped; gain one stage early; native adder as XOR | 6 | 6/6 `101010` mismatch |
| Broken engine on the chip: tag dropped at the lane output | 2 | 2/2 `110000`: the engine hangs (it advances on the last voice's tag), no PASS |

Reading these together: the BIST reports PASS for the intended designs and visibly fails for broken ones on the same board with the same
readout, so the PASS readings are not vacuous.  The bracket pins the real frame time to the clock: it is 139, 235 and 427 clocks
at 16, 32 and 64 voices, equal to the simulated value, for both CMTZ and native.

Not established by the board: the UART report (silent on all 56 loads; `read_bist.py` was tried on every one; a silent UART is not
evidence about the arithmetic), so `N`, the first mismatch and `max_cycles` were not read; the bracket replaces `max_cycles`.  The
expected values come from `msfa_model` through `prepare.py`'s schedule: if the RTL and that schedule shared the same wrong constant
they would agree, but the sine and multiply arithmetic is `msfa_model`'s.  Only 27 MHz was tested.

## Throughput against the existing sequential MSFA engine

Sequential engine, measured in simulation with all six operators active: 26 clocks per sample (`PIPE=0`) or 50 (`PIPE=3`, the setting
the sequential voice needed to be correct on the chip at 74.25 MHz), plus 31 (`PIPE=0`) clocks of block preparation per 64-sample block.
Per frame of V voices, including that overhead, and the streaming engine's measured total:

| V | sequential `PIPE=0` | sequential `PIPE=3` | streaming (this PR) | speed-up vs `PIPE=0` / `PIPE=3` |
|---|---|---|---|---|
| 16 | 424 | 808 | 139 | 3.0x / 5.8x |
| 32 | 848 | 1,616 | 235 | 3.6x / 6.9x |
| 64 | 1,695 | 3,231 | 427 | 4.0x / 7.6x |

Voices that fit in 562 clocks (27 MHz / 48 kHz), not counting the cost of swapping one voice's state: sequential `PIPE=0` 21, `PIPE=3` 11, streaming 6 x (V + 7) + 1 <= 562 gives V <= 86
(the largest measured on the chip is 64).

**Caveat on the comparison.**  The streaming benchmark does less per sample than the sequential voice: constant gains, no feedback,
no algorithm routing, no per-block gain ramp, no block preparation, and the arithmetic per operator is the same sine and gain
multiply.  It also needs per-voice state arrays (here LUT RAM).  The comparison shows what the interleaved schedule can do for the same
operator arithmetic, not a drop-in replacement for the sequential voice.  Interleaving is the cause of the speed-up: native has the
same cycle counts as CMTZ.

## What this does and does not say about CMTZ

The CMTZ-generated datapath is exact: three byte sums in F_521 plus an external carry reconstruction reproduce the 24-bit phase sum,
including carries across both byte boundaries (over 9,800 of the test cases), and it works on the chip.  In this experiment it
brings no throughput (identical cycles) and costs 14 to 23 more LUT4 and about 10% lower estimated fmax at the same V.  No
catalytic storage saving is claimed or measured.

## Open items

* Add the algorithm routing, feedback and dynamic gains, then compare all 32 algorithms with the MSFA oracle, before claiming DX7
  polyphony.
* A 74.25 MHz variant is untried.  The sequential voice computed wrong samples on the chip at that clock until register stages were
  added after its multipliers (projects/fm1-fm-core/EXPERIMENTS.md); this engine has a single registered product and a carry
  reconstruction after the CMTZ stage, so do not assume it is fine.
* Make the UART report work (or add a second serial path) so `N`, `max_cycles` and the first mismatch can be read.
* Per-voice state is in LUT RAM; check what block RAM mapping would cost in clocks before adding envelopes and a mixer.

## Reproduce

```
CMTZ=/path/to/catalytic_computing TANG_ENV=/path/to/tang-nano-20k/env.sh ./run_matrix.sh /tmp/fm-matrix   # sim + build + resources
TANG_ENV=... ./run_op_tests.sh /tmp/fm-matrix/fm-cmtz-16                                                    # operator tests
TANG_ENV=... python3 mutate.py /tmp/fm-matrix/fm-cmtz-16 /tmp/fm-matrix/fm-native-16                        # mutation tests
CMTZ=... TANG_ENV=... ./build_bracket.sh /tmp/fm-bracket                                                    # deadline bracket builds
TANG_ENV=... python3 build_hw_mutants.py /tmp/hwmut /tmp/fm-matrix/fm-cmtz-32 /tmp/fm-matrix/fm-native-32   # broken engines for the board
TANG_ENV=... LEDCAM=.../led-cal/ledcam.py OFFFS=.../led-cal/_build/off/hardware.fs ./run_board.sh 3 label=path/hw27.fs ...
```
`run_board.sh` needs the webcam LED reader (`projects/led-cal` on main) calibrated with the four BIST patterns (`cpass`, `cdead`,
`cboth`, `cbusy`) added to its library.
