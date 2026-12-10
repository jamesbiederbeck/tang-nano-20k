#!/bin/bash
# Builds, for every mode and voice count, two BIST bitstreams whose frame deadline brackets the simulated frame time:
#   <mode>-<V>-ok    deadline = simulated frame time incl. the restart clock: native 6*(V+7)+1, CMTZ 6*(V+6)+1 (5-stage operator): must PASS
#   <mode>-<V>-miss  deadline one clock lower: the chip must light the deadline-missed LED (101001, with no mismatch)
# Together they measure the real frame time on silicon with LEDs alone.  Each is placed with a 27 MHz constraint (hw27.fs).
#   CMTZ=... TANG_ENV=... ./build_bracket.sh outdir
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=$1; : "${CMTZ:?}" "${TANG_ENV:?}"; mkdir -p "$OUT"
build() {  # mode V deadline name
  local mode=$1 v=$2 dl=$3 name=$4 d="$OUT/$4" flags=
  [ "$mode" = native ] && flags=--native; [ "$mode" = native5 ] && flags=--native5
  rm -rf "$d"
  (cd "$HERE" && uv run --project "$CMTZ" python prepare.py --cmtz "$CMTZ" --out "$d" --voices "$v" --deadline "$dl" $flags) > "$OUT/$name.gen.log" 2>&1 || { echo "$name: GEN FAIL"; return; }
  source "$TANG_ENV" > /dev/null 2>&1
  ( cd "$d" && apio build > apio.log 2>&1 && nextpnr-himbaechel --device GW2AR-LV18QN88C8/I7 --json _build/default/hardware.json \
      --write hw27.pnr.json --report hw27.pnr --vopt family=GW2A-18C --vopt cst=pins.cst --freq 27 -q > pnr27.log 2>&1 \
      && gowin_pack -d GW2A-18C -o hw27.fs hw27.pnr.json > /dev/null 2>&1 && echo "$name: built (deadline $dl)" || echo "$name: BUILD FAILED" )
}
for v in 16 32 64; do
  for mode in ${MODES:-cmtz native}; do
    if [ $mode = cmtz ] || [ $mode = native5 ]; then total=$((6*(v+6)+1)); else total=$((6*(v+7)+1)); fi
    build $mode $v $total "$mode-$v-ok" &
    build $mode $v $((total-1)) "$mode-$v-miss" &
    wait
  done
done
