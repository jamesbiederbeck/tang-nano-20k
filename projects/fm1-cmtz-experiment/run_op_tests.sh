#!/bin/bash
# Operator-level tests: op_tb.v against msfa_model for CMTZ and native, tag widths 4, 5, 6.
#   TANG_ENV=/path/to/tang-nano-20k/env.sh ./run_op_tests.sh GENDIR [engine.v]
# GENDIR is any prepare.py output directory (it supplies the generated cmtz_fm_operator.v); engine.v defaults to the
# one beside this script, and can be a mutated copy.  Prints one line per run and exits nonzero if any run fails.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
GEN=$(cd "$1" && pwd); ENGINE=$(readlink -f "${2:-$HERE/engine.v}")
: "${TANG_ENV:?set TANG_ENV}"
W=$(mktemp -d "${TMPDIR:-/tmp}/optest.XXXXXX")
source "$TANG_ENV" > /dev/null 2>&1
MSFA="$HERE/../fm1-fm-core"
rc=0
for vw in ${VWS:-4 5 6}; do
  d="$W/vw$vw"; mkdir -p "$d"
  /usr/bin/python3 "$HERE/gen_op_vectors.py" --out "$d" --vw $vw > "$d/gen.log" 2>&1 || { echo "vector generation failed"; cat "$d/gen.log"; exit 2; }
  for cm in ${MODES:-1 0}; do
    ( cd "$d" && iverilog -g2012 -s op_tb -P op_tb.USE_CMTZ=$cm -P op_tb.VW=$vw -o op$cm.vvp "$HERE/op_tb.v" "$ENGINE" \
        "$GEN/cmtz_fm_operator.v" "$MSFA/msfa_sin.v" "$MSFA/msfa_roms.v" 2> comp$cm.err \
      && vvp op$cm.vvp > run$cm.log 2>&1 ) 
    line=$(grep -E "PASS|FAIL|MISMATCH|fatal" "$d/run$cm.log" 2>/dev/null | head -2 | tr '\n' ' ')
    [ -n "$line" ] || line="NO RESULT: $(head -c 200 "$d/comp$cm.err")"
    case "$line" in *PASS*) ;; *) rc=1;; esac
    echo "[CMTZ=$cm VW=$vw] ${line:0:200}"
  done
done
[ $rc = 0 ] && echo "ALL OPERATOR TESTS PASS" || echo "SOME OPERATOR TESTS FAILED"
rm -rf "$W"
exit $rc
