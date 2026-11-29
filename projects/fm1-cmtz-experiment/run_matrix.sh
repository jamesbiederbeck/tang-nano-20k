#!/bin/bash
# The README's matrix in one go: generate, simulate, synthesise and place (at an explicit 27 MHz constraint) every
# variant, for the full BIST top and for the engine alone.  No board access.
#   CMTZ=/path/to/catalytic_computing  TANG_ENV=/path/to/tang-nano-20k/env.sh  ./run_matrix.sh [outdir]
# Writes outdir/results.csv.  Needs uv (compiler environment), iverilog and the APIO toolchain from TANG_ENV.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=${1:-${TMPDIR:-/tmp}/fm-matrix}
: "${CMTZ:?set CMTZ to the catalytic_computing checkout}" "${TANG_ENV:?set TANG_ENV to the tang-nano-20k env.sh}"
mkdir -p "$OUT"
echo "label,LUT4,DFF,BSRAM,MULT18X18,MULT36X36,fmax_MHz,constraint_MHz,timing" > "$OUT/results.csv"
echo "mode,V,compiler_tb,integrated_tb" > "$OUT/sim.csv"
for v in 16 32 64; do
  for mode in cmtz native; do
    d="$OUT/fm-$mode-$v"; flags=; [ $mode = native ] && flags=--native
    rm -rf "$d"
    (cd "$HERE" && uv run --project "$CMTZ" python prepare.py --cmtz "$CMTZ" --out "$d" --voices $v $flags) > "$OUT/gen-$mode-$v.log" 2>&1 || { echo "GEN FAIL $mode $v"; continue; }
    source "$TANG_ENV" > /dev/null 2>&1
    (
      cd "$d"
      iverilog -g2012 -s cmtz_phase_bytes_tb -o ph.vvp cmtz_phase_bytes.v cmtz_phase_bytes_tb.v 2> ph.err
      ctb=$(vvp ph.vvp 2>&1 | grep -E 'PASS|FAIL|ERROR' | head -1)
      iverilog -g2012 -s fm_stream_top_tb -o fm.vvp *.v 2> fm.err
      itb=$(vvp fm.vvp 2>&1 | grep -E 'PASS|FAIL|fatal|timeout' | head -1)
      echo "$mode,$v,${ctb:-NONE},${itb:-NONE}" >> "$OUT/sim.csv"
      # full BIST top: the README's apio build, then the same netlist placed with a real 27 MHz constraint
      apio build > apio.log 2>&1 || { echo "$mode V=$v: apio build FAILED (see $d/apio.log)"; }
      if [ -f _build/default/hardware.json ]; then
        nextpnr-himbaechel --device GW2AR-LV18QN88C8/I7 --json _build/default/hardware.json --write hw27.pnr.json \
          --report hw27.pnr --vopt family=GW2A-18C --vopt cst=pins.cst --freq 27 -q > pnr27.log 2>&1 \
          && gowin_pack -d GW2A-18C -o hw27.fs hw27.pnr.json > /dev/null 2>&1 \
          && python3 "$HERE/report.py" "$mode V=$v full-bist" hw27.pnr >> "$OUT/results.csv"
      fi
      # engine alone (no expected ROM, no UART)
      yosys -q -DSYNTHESIZE -p "read_verilog -sv engine.v cmtz_phase_bytes.v msfa_sin.v msfa_roms.v area_top.v; synth_gowin -top fm_area_top -family gw2a -json area.json -noalu" > area_syn.log 2>&1 \
        && nextpnr-himbaechel --device GW2AR-LV18QN88C8/I7 --json area.json --write area.pnr.json --report area.pnr \
             --vopt family=GW2A-18C --vopt cst=area_pins.cst --freq 27 -q > area_pnr.log 2>&1 \
        && python3 "$HERE/report.py" "$mode V=$v engine-only" area.pnr >> "$OUT/results.csv"
    )
  done
done
echo "--- sim"; column -s, -t "$OUT/sim.csv"; echo "--- resources and timing at a 27 MHz constraint"; column -s, -t "$OUT/results.csv"
