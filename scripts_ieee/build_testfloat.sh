#!/bin/bash
# Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
# AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

# build_testfloat.sh: build Berkeley SoftFloat and TestFloat (the git submodules in third_party/) and the sf_ref
# harness (scripts_ieee/sf_ref.c), for the TestFloat checks of the IEEE units (sim_ieee/run_sims.sh --tf).
#
#   git submodule update --init                 # once, to fetch third_party/berkeley-softfloat-3 and -testfloat-3
#   scripts_ieee/build_testfloat.sh             # build into sim_ieee/work/testfloat/
#   scripts_ieee/build_testfloat.sh --clean     # remove sim_ieee/work/testfloat/ first
#
# Needs make and gcc (on macOS, Apple's gcc is clang), Linux or macOS, 64-bit little-endian. The submodules are not
# changed: each library is built in its own folder under sim_ieee/work/testfloat/ (ignored by git) from a copy of the
# Linux-x86_64-GCC build Makefile, which is plain C and also builds on macOS and on arm64.
# SoftFloat is built with SPECIALIZE_TYPE=RISCV: its NaN results are the canonical 0x7FF8_0000_0000_0000 and a NaN
# converts to INT64_MAX, the choices of rtl_ieee/ (see rtl_ieee/README.md).
# Writes sim_ieee/work/testfloat/testfloat/testfloat_gen and sim_ieee/work/testfloat/sf_ref.
# Prints "build_testfloat: ok" and exits 0 on success.
#
# SoftFloat and TestFloat are by John R. Hauser (The Regents of the University of California) and keep their own
# BSD-style licenses (COPYING.txt in each submodule); they are not part of FalconFloat (see LICENSE, section 7).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
sf_src="$root/third_party/berkeley-softfloat-3"
tf_src="$root/third_party/berkeley-testfloat-3"
out="$root/sim_ieee/work/testfloat"
jobs=${JOBS:-4}

if [ "${1:-}" = "--clean" ]; then
  rm -rf "$out"
fi
for d in "$sf_src" "$tf_src"; do
  if [ ! -f "$d/COPYING.txt" ]; then
    echo "build_testfloat: $d is empty; run: git submodule update --init"
    exit 1
  fi
done

mkdir -p "$out/softfloat" "$out/testfloat"
cp "$sf_src/build/Linux-x86_64-GCC/Makefile" "$sf_src/build/Linux-x86_64-GCC/platform.h" "$out/softfloat/"
cp "$tf_src/build/Linux-x86_64-GCC/Makefile" "$tf_src/build/Linux-x86_64-GCC/platform.h" "$out/testfloat/"

make -s -C "$out/softfloat" -j "$jobs" SOURCE_DIR="$sf_src/source" SPECIALIZE_TYPE=RISCV softfloat.a
make -s -C "$out/testfloat" -j "$jobs" SOURCE_DIR="$tf_src/source" SOFTFLOAT_DIR="$sf_src" \
  SOFTFLOAT_LIB="$out/softfloat/softfloat.a" SPECIALIZE_TYPE=RISCV testfloat_gen
gcc -O2 -Wall -I "$sf_src/source/include" -o "$out/sf_ref" "$root/scripts_ieee/sf_ref.c" "$out/softfloat/softfloat.a"

# Smoke test: 2^-1022 * 0.5 flushes to +0, 0 * Inf is the canonical NaN, floor(-0.3) = -1 with residue 0.7
got=$(printf "mul 0010000000000000 3fe0000000000000\nfma 7ff0000000000000 0000000000000000 3ff0000000000000\ntoint 0 0 0 bfd3333333333333\n" | "$out/sf_ref" | tr '\n' ' ')
want="0000000000000000 7ff8000000000000 7ff8000000000000 ffffffffffffffff bff0000000000000 3fe6666666666666 "
if [ "$got" != "$want" ]; then
  echo "build_testfloat: sf_ref smoke test failed: got '$got'"
  exit 1
fi
"$out/testfloat/testfloat_gen" -level 1 f64 1 | head -1 > /dev/null
echo "build_testfloat: ok ($out/testfloat/testfloat_gen, $out/sf_ref)"
