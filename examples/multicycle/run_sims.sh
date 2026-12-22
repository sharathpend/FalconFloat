#!/bin/bash
# Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
# AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

# run_sims.sh: simulate the multicycle examples with Icarus Verilog (version 11 or newer).
#
#   ./run_sims.sh                  # all four examples
#   ./run_sims.sh fma mac          # some of them (basic, fma, mac, butterfly)
#   DEFINES="-DDSP_TILED_MUL" ./run_sims.sh    # with another multiplier (see rtl/defines.vh)
#
# Each testbench prints a short cycle-by-cycle trace, then "<n> results, <e> errors: PASS" (or FAIL).
# Build files go to ./work/.
set -u
here=$(cd "$(dirname "$0")" && pwd)
rtl="$here/../../rtl"
cd "$here" || exit 1
mkdir -p work
[ $# -eq 0 ] && set -- basic fma mac butterfly
fail=0
for ex in "$@"; do
  case "$ex" in
    basic)     d=basic_units; top=basic_mcp_example ;;
    fma)       d=fma;         top=fma_mcp_example ;;
    mac)       d=mac;         top=mac_mcp_example ;;
    butterfly) d=butterfly;   top=butterfly_mcp_example ;;
    *) echo "unknown example: $ex (use basic, fma, mac, butterfly)"; exit 2 ;;
  esac
  echo "=== $ex"
  # shellcheck disable=SC2086
  if ! iverilog -g2012 ${DEFINES:-} -I "$rtl" -s "${top}_tb" -o "work/$ex.vvp" \
        "$d/${top}_tb.sv" "$d/$top.sv" "$rtl"/*.sv; then
    echo "$ex: COMPILE FAIL"; fail=1; continue
  fi
  vvp -n "work/$ex.vvp" | tee "work/$ex.log"
  grep -q ": PASS" "work/$ex.log" || fail=1
done
[ $fail -eq 0 ] && echo "run_sims: all PASS" || echo "run_sims: FAIL"
exit $fail
