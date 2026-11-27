#!/bin/sh
# Fetch the pinned Dexed msfa sources (Apache-2.0) used as the bit-exact oracle.
# Not vendored: they are downloaded into oracle/msfa/ (git-ignored).
set -eu
cd "$(dirname "$0")"
COMMIT=eebb748b70c5a1338afa3945e8b1ea783c9c02fe   # same pin as m-vave/fm1_open THIRD_PARTY.md
mkdir -p msfa debugger
for f in synth.h sin.h sin.cc exp2.h exp2.cc env.h env.cc fm_core.h fm_core.cc \
         fm_op_kernel.h fm_op_kernel.cc freqlut.h freqlut.cc aligned_buf.h controllers.h; do
  curl -sfL -o "msfa/$f" "https://raw.githubusercontent.com/asb2m10/dexed/$COMMIT/source/msfa/$f"
done
# msfa includes "../debugger/Logger.h" from the Dexed plugin; stub it out.
cat > debugger/Logger.h <<'H'
#pragma once
#define TRACE(...) ((void)0)
H
echo "fetched msfa @ $COMMIT"
