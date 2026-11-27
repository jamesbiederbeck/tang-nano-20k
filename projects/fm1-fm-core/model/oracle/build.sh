#!/bin/sh
# Build the oracle against the fetched msfa sources.
set -eu
cd "$(dirname "$0")"
[ -d msfa ] || ./fetch_msfa.sh
g++ -std=c++14 -O1 -fwrapv -w -Imsfa -o oracle oracle.cc msfa/sin.cc msfa/exp2.cc msfa/freqlut.cc msfa/env.cc msfa/fm_op_kernel.cc msfa/fm_core.cc
