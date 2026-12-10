#!/bin/bash
# Builds the V=16 BIST (deadline = simulated frame time, so it is independent of the clock) clocked from an rPLL at each target rate,
# placed with an explicit nextpnr --freq of that rate.  CLKOUT = 27*(FBDIV+1)/(IDIV+1), VCO = CLKOUT*ODIV (500..1250 MHz).
#   CMTZ=... TANG_ENV=... [MODES="cmtz native5"] ./build_pll_sweep.sh OUTDIR "40.5:1:2:16 54:0:1:16 ..."   (MHz:IDIV:FBDIV:ODIV)
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=$1; PLAN=$2; : "${CMTZ:?}" "${TANG_ENV:?}"; mkdir -p "$OUT"
one() {
  local mode=$1 spec=$2 f=${2%%:*} rest=${2#*:} flags=; local dl=133
  [ $mode = native5 ] && flags=--native5; [ $mode = native ] && { flags=--native; dl=139; }
  local d="$OUT/$mode-$f"; rm -rf "$d"
  (cd "$HERE" && uv run --project "$CMTZ" python prepare.py --cmtz "$CMTZ" --out "$d" --voices 16 --deadline $dl --pll "$rest" ${NOUART:+--no-uart} $flags) > "$OUT/$mode-$f.gen.log" 2>&1 || { echo "$mode $f GEN FAIL"; return; }
  source "$TANG_ENV" > /dev/null 2>&1
  ( cd "$d" && apio build > apio.log 2>&1 && nextpnr-himbaechel --device GW2AR-LV18QN88C8/I7 --json _build/default/hardware.json \
      --write p.pnr.json --report p.pnr --vopt family=GW2A-18C --vopt cst=pins.cst --freq "$f" ${ALLOWFAIL:+--timing-allow-fail} -q > pnr.log 2>&1 \
      && gowin_pack -d GW2A-18C -o pll.fs p.pnr.json > /dev/null 2>&1 \
      && python3 - "$mode" "$f" <<'PY'
import json,sys
r=json.load(open("p.pnr.json" if False else "p.pnr")); u=r["utilization"]; g=lambda k:u.get(k,{}).get("used",0)
fm=";".join("%s:%.1f/%.1f" % (k,v["achieved"],v["constraint"]) for k,v in r["fmax"].items())
print("%s,%s,%d,%d,%d,%s" % (sys.argv[1],sys.argv[2],g("LUT4"),g("DFF"),g("BSRAM"),fm))
PY
  ) || echo "$mode $f BUILD FAILED"
}
for spec in $PLAN; do
  for mode in ${MODES:-cmtz native5}; do one $mode $spec & done; wait
done
