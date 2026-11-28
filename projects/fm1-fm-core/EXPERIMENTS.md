# FM note on HDMI audio: experiments and findings (2026-11-25 to 2026-11-27)

Goal: play one held FM note (DX7 engine, `msfa_voice`) through the board's HDMI audio, toggled by a button,
and find out why the first version sounded noisy. Target hardware: Tang Nano 20K (GW2AR-18, 27 MHz crystal,
HDMI pixel clock 74.25 MHz from the PLL). Target product: the M-VAVE FM-1 (44.1 kHz; 20 shared voices on firmware
V16, 12 on V15 and at launch; figures supplied by the project owner, not checked against the product page).

**Result in one paragraph.** The voice is bit-exact against the Python model in every simulation, but on the chip at
74.25 MHz it produced 6 wrong samples out of 8,192 (deterministic, same six on every reload). At 27 MHz it produced
none. Adding register stages after the multipliers made the chip match the model at 74.25 MHz, but it takes both the
voice's multiplier stage and the sine-interpolation stage (`PIPE=3`, the smallest setting that works; `PIPE=7` also
works); either one alone (`PIPE=1`, `PIPE=2`) still fails. The cause is therefore most likely paths that are too slow on
the real silicon although nextpnr reports 74 to 127 MHz; that is an inference from the fix, not something I measured directly.

## What was built

| File | What |
|---|---|
| `fm_note.v` | One held note on `msfa_voice`: sequencing, gate and FM depth latched at block boundaries, 16-bit saturation. Algorithm 1, operator 4 modulates operator 5 (carrier level 10, -18 dBFS). `PIPE` parameter passed to the voice. |
| `note_src.v` | `fm_note` with an exact 48 kHz tick on the 27 MHz clock (accumulator, +48 per clock, 27000 per tick). |
| `note_cdc.v` | Sample hand-off between two clocks (toggle flag + two-flop synchroniser, data held until read). |
| `fm1_note_top.v` | HDMI top. Buttons and the voice on 27 MHz, samples cross to the 74.25 MHz HDMI clock. S1 toggles the note, S2 steps FM depth (sine, soft, medium, bright). `apio build -e note`. |
| `bist_core.v`, `bist_rom.v` | On-chip self-test: runs the note for 8,192 samples (depth 3, 2, 1, 0, 32 blocks each) and compares every sample with a ROM generated from the model (`model/gen_bist_rom.py`). |
| `bist_uart.v`, `read_bist.py` | Reports the mismatch count and the first three mismatches over the UART as one line of hex. |
| `fm1_bist_top.v`, `fm1_bist27_top.v`, `bist_div_top.v`, `fm1_bistp{1,3,7}_top.v` | Self-test tops: 74.25 MHz, 27 MHz crystal, and 74.25 MHz with `PIPE` = 1, 3, 7. |
| `msfa_{voice,sin,exp2}.v` | New `PIPE` parameter (default 0 = unchanged). Bit 0: registered operands and product of the voice's 26 x 28 multiplier. Bit 1: pipelined sine interpolation. Bit 2: pipelined exp2. |
| `../fm1-fm-core-verif/hdmi/note27_dump.v`, `run_note27_check.sh` | Whole chain in simulation: 27 MHz note, clock crossing, 74.25 MHz HDMI core, decoded back with the independent HDMI decoder. |

LED legend for the self-test tops (an LED is on when lit): 0 PLL locked (always on at 27 MHz), 1 finished,
2 PASS, 3 FAIL, 4 and 5 the two low bits of the mismatch count.

## Experiments

### 1. Does the HDMI audio core carry the note correctly? Yes (simulation)

`run_note27_check.sh` (about 75 s): the 27 MHz note equals `msfa_model` bit for bit across gate and depth changes;
every sample entering the HDMI core equals the note output, in order (1,599 of 1,599); the HDMI symbol stream decodes
back to exactly those samples with all packet checks clean. `note_cdc_tb.v` passes 3,000 random samples across the
two clocks; deliberate faults (no edge detection, data written after the flag) are caught. A "one flop fewer"
synchroniser is not caught because simulation cannot model metastability, so the real design keeps two flops.

### 2. First hearing test: noisy

The first note design ran the voice at 74.25 MHz with a bright patch (modulator level 12, ratio 1:1). A phone
spectrum analyser at the monitor showed a strong line near 880 Hz, a weak 440 Hz and a smeared band around 1300 to
1500 Hz. The model says that patch has harmonics at 440 Hz -9.4 dB, 880 Hz 0 dB, 1320 Hz -8.2 dB, 1760 Hz -19.7 dB, and
nothing non-harmonic above -61 dB, so the 880 Hz line is expected but a smeared 1320 Hz is not. S2 (depth) was added so the
FM amount can be switched off: with depth 0 the 440 Hz line is thin and continuous; harmonics appear as depth rises.
The owner described the result as "real noisy". The earlier two-tone HDMI test (440 and 660 Hz, no voice) was clean.

### 3. On-chip self-test finds the cause

`bist_core` compares 8,192 samples with the model on the chip.

| Clock | Multipliers | Result |
|---|---|---|
| 74.25 MHz | hardware | **6 mismatches**, identical on every reload |
| 27 MHz crystal | hardware | **0 mismatches** (PASS) |
| 92.8 and 59.4 MHz | hardware | no UART output; inconclusive (see 5) |
| 50 and 46 MHz | - | builds invalid (PLL VCO and CLKDIV limits); not run |
| 27 MHz | in logic (`bist27-nodsp`) | built, never loaded |

The first three mismatches at 74.25 MHz (sample, chip, model): 300: 0x0259 vs 0x0000; 2946: 0x0148 vs 0x00e4;
3289: 0x15ff vs 0x0fff. The last is 5631 against a carrier that cannot exceed about 4096, so something extra is being added.
Offline checks that ruled things out: the self-test ROM matches the model file at those addresses; the sine-table index
at the bad samples (511, 9, 255) is used by 27, 4 and 6 samples, so it is not a single bad table word; the chip's value is
not the carrier computed with a neighbouring or zero modulator; the interpolation fraction and slope at the bad samples
share nothing. RTL simulation, including the real 1,547-clock tick spacing for the first 2,048 samples, shows 0 mismatches.
A gate-level simulation was not possible: yosys ships only empty declarations for the Gowin multipliers.
Note that nextpnr gets no clock constraint from APIO (default 12 MHz), so its fmax is not evidence the design works at 74.25 MHz.

### 4. Extra pipeline stages fix it on the chip

Same self-test at 74.25 MHz, new `PIPE` stages (results identical in simulation: `msfa_voice_tb` 73,728 samples over all
32 algorithms for `PIPE` = 0, 1, 2, 4, 7; sine and exp2 unit tests for 0 and 1):

| `PIPE` | Stages | nextpnr fmax | On the chip |
|---|---|---|---|
| 0 | none | 94 to 127 MHz (varies by build) | 6 wrong |
| 7 | voice multiplier, sine, exp2 | 92.1 MHz | PASS |
| 3 | voice multiplier, sine | 74.5 MHz | PASS |
| 1 | voice multiplier only | 86.3 MHz | **FAIL**, mismatch count 1 mod 4 |
| 2 | sine only | 77.3 MHz | **FAIL**, mismatch count 1 mod 4 (same LED pattern as `PIPE=1`) |

nextpnr's fmax differs by placement luck between builds and is not a predictor (`PIPE=3` passed on the chip at an
estimated 74.5 MHz, `PIPE=2` failed at an estimated 77.3 MHz). `PIPE=3` is therefore the smallest fix found: 50 clocks per
sample, about 33 voices from one engine (the cheaper `PIPE=1` and `PIPE=2` would have allowed 43). `PIPE=4` (exp2 only)
was not tried. The `PIPE=1` result was read by eye, the `PIPE=2` result by the camera (next section); the camera
reproduces the by-eye readings of `PIPE=0`, 1, 3 and 7.

### 5. The board's UART is unreliable

The USB UART (`/dev/ttyUSB1`) delivered the self-test report for the first load after a USB replug and was silent
afterwards, on all designs and at every baud rate tried (9,600 to 921,600), although loading still worked. A software USB reset did not
help; replugging did. Use the LEDs when the UART is silent. Not understood.

## Reading the LEDs with a webcam (`../led-cal/`)

A webcam on `/dev/video0` looks at the board, so LED readouts no longer need a person (the USB UART is unreliable).
`../led-cal/ledcam.py read` grabs five 4K frames and prints the six LED states and the decoded self-test result.
The LEDs saturate the camera and bleed into their neighbours: an unlit LED next to a lit one read 163 in luma against 193
when lit, so overall brightness cannot be thresholded. The red channel is saturated for every LED (margins of 0 to 20 counts).
The **blue** channel works: across nine calibration patterns (`all on`, `all off`, `101010`, `010101`, and the five states
the self-test can show) the dimmest "on" patch and the brightest "off" patch differ by 48 to 80 counts for every LED, and a
per-LED threshold midway between them classified every pattern. As a cross-check the frame is also matched against all nine
whole-LED-row patterns, and the two methods must agree. `ledcam.py validate` reloads the patterns in random order and
takes one fresh frame of each: 9 of 9 recognised by both methods (smallest margin 23 counts from a threshold).
`ledcam.py calibrate` rebuilds `library.json`. Valid only for the present camera mounting and lighting.

## Cost in clocks and voices

Measured in simulation, all six operators active, identical for every algorithm:

| `PIPE` | clocks per sample | block prep (64 samples) | voices at 74.25 MHz | voices at 27 MHz |
|---|---|---|---|---|
| 0 | 26 | 31 | 63 | 23 |
| 1 | 38 | 31 | 43 | 16 |
| 3 | 50 | 31 | 33 | 12 |
| 7 | 50 | 43 | 33 | 12 |

Voices = clocks per 64-sample block at 44.1 kHz / (64 x per-sample + prep + 20 clocks to swap one voice's state), for one
engine shared across voices block by block. Not included: envelopes, LFO, pitch, key scaling, mixing, the voice
allocator, effects, the other FM-1 sound engines. The FM-1 needs 20 (V16), so 74.25 MHz with `PIPE` 1, 3 or 7 leaves 1.65 to 2 times the target before those costs.

## Open items

- Move the note design back to 74.25 MHz with `PIPE=3`; that removes `note_cdc.v`. Run the self-test on that exact build
  and listen to it (the listening test has not been repeated since the fix).
- Why both stages are needed is unknown; the mismatch count changes with a single stage (1 mod 4 against 2 mod 4 before)
  but is not zero. The exact counts are unknown because the UART was silent (only the count modulo 4 is visible on the LEDs).
- Root cause is not confirmed (path delay is inferred from the fix). `bist27-nodsp` is built and would test whether the hardware multipliers are involved.
- Multi-voice engine (per-voice state in block RAM, allocator, mix buffer), envelopes, HDMI at 44.1 kHz (the HDMI path is 48 kHz, N=6144), and a listening test of the final sound are not done.
- The FM-1's own arithmetic may differ from upstream msfa; nothing here is compared with the FM-1.

## Reproduce

```
./run_note_check.sh                                # fm_note vs the model, plus overload and overrun runs
../fm1-fm-core-verif/hdmi/run_note27_check.sh      # 27 MHz note -> crossing -> HDMI core -> decoder (about 75 s)
apio build -e bistp7 && openFPGALoader -c ft2232 _build/bistp7/hardware.fs   # self-test on the chip, read the LEDs
python3 read_bist.py                               # the same result over the UART, when it works
../led-cal/ledcam.py read                          # the same result read by the webcam
apio build -e note                                 # the note design (S1 note, S2 depth)
```
