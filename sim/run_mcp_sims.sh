#!/bin/bash
# Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
# AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

# run_mcp_sims.sh: the multicycle-option tests (MODULE_INTERFACES.md) of fpr_fma, fpr_mac and fpr_butterfly in rtl/,
# with Icarus Verilog, on the vectors in sim/ (generate them first: python3 ../scripts/fpr_fma_gen_vectors.py etc.,
# or the "Run everything" block of HOW_TO_USE_README.md). The IEEE versions run in sim_ieee/run_sims.sh -k mcp_.
#
#   sim/run_mcp_sims.sh            # all 33 tests, 4 at a time
#   sim/run_mcp_sims.sh -j 2 -k mac
#
# Each test streams the vectors through the unit with random idle cycles, waits for in_tready, checks every
# result in order, and checks at every multicycle register load that the register's sources were stable for its
# whole window (mcp_stable_check). Logs: sim/work_mcp/<test>.log; ends with "run_mcp_sims: N tests, F failed".
set -u
here=$(cd "$(dirname "$0")" && pwd)
jobs=4
filter=""
while [ $# -gt 0 ]; do
  case "$1" in
    -j) jobs=$2; shift 2 ;;
    -k) filter=$2; shift 2 ;;
    -h|--help) sed -n '2,11p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1"; exit 2 ;;
  esac
done

tests=()
mcp_tests() {   # $1 = testbench suffix ("" for sim/, "_ieee" for sim_ieee/)
  local x=$1 f c
  for f in 0 1; do
    for c in 2 3; do
      tests+=("mcp_fma_f${f}_r1_im1_F$c|fpr_fma${x}_tb|-P fpr_fma${x}_tb.FUSED=$f -P fpr_fma${x}_tb.REG_STAGES=1 -P fpr_fma${x}_tb.INTERNAL_MULT=1 -P fpr_fma${x}_tb.FMA_CYCLES=$c")
      tests+=("mcp_fma_f${f}_r1_im0_F$c|fpr_fma${x}_tb|-P fpr_fma${x}_tb.FUSED=$f -P fpr_fma${x}_tb.REG_STAGES=1 -P fpr_fma${x}_tb.INTERNAL_MULT=0 -P fpr_fma${x}_tb.FMA_CYCLES=$c")
      tests+=("mcp_mac_f${f}_r1_F$c|fpr_mac${x}_tb|-P fpr_mac${x}_tb.FUSED=$f -P fpr_mac${x}_tb.REG_STAGES=1 -P fpr_mac${x}_tb.INTERNAL_MULT=1 -P fpr_mac${x}_tb.FMA_CYCLES=$c")
    done
    for c in "2 1" "1 2" "2 2" "3 2"; do
      set -- $c
      tests+=("mcp_fma_f${f}_r2_im1_D$1E$2|fpr_fma${x}_tb|-P fpr_fma${x}_tb.FUSED=$f -P fpr_fma${x}_tb.REG_STAGES=2 -P fpr_fma${x}_tb.INTERNAL_MULT=1 -P fpr_fma${x}_tb.MUL_CYCLES=$1 -P fpr_fma${x}_tb.ADD_CYCLES=$2")
    done
  done
  tests+=("mcp_fma_f1_r2_im0_D2E2|fpr_fma${x}_tb|-P fpr_fma${x}_tb.FUSED=1 -P fpr_fma${x}_tb.REG_STAGES=2 -P fpr_fma${x}_tb.INTERNAL_MULT=0 -P fpr_fma${x}_tb.MUL_CYCLES=2 -P fpr_fma${x}_tb.ADD_CYCLES=2")
  for c in "2 1" "1 2" "2 2"; do
    set -- $c
    tests+=("mcp_mac_f1_r2_D$1E$2|fpr_mac${x}_tb|-P fpr_mac${x}_tb.FUSED=1 -P fpr_mac${x}_tb.REG_STAGES=2 -P fpr_mac${x}_tb.INTERNAL_MULT=1 -P fpr_mac${x}_tb.MUL_CYCLES=$1 -P fpr_mac${x}_tb.ADD_CYCLES=$2")
  done
  tests+=("mcp_mac_f0_r2_im0_D2E2|fpr_mac${x}_tb|-P fpr_mac${x}_tb.FUSED=0 -P fpr_mac${x}_tb.REG_STAGES=2 -P fpr_mac${x}_tb.INTERNAL_MULT=0 -P fpr_mac${x}_tb.MUL_CYCLES=2 -P fpr_mac${x}_tb.ADD_CYCLES=2")
  for c in "0 1 2 2 2 1" "1 1 2 2 2 1" "0 1 1 2 3 1" "0 1 3 1 2 1" "0 2 2 2 2 2" "1 2 2 2 2 2" "0 2 1 2 1 3" "0 2 3 1 2 1"; do
    set -- $c
    tests+=("mcp_butterfly_f$1_r$2_C$3$4$5$6|fpr_butterfly${x}_tb|-P fpr_butterfly${x}_tb.FUSED=$1 -P fpr_butterfly${x}_tb.REG_STAGES=$2 -P fpr_butterfly${x}_tb.STAGE1_CYCLES=$3 -P fpr_butterfly${x}_tb.STAGE2_CYCLES=$4 -P fpr_butterfly${x}_tb.STAGE3_CYCLES=$5 -P fpr_butterfly${x}_tb.STAGE4_CYCLES=$6")
  done
}
mcp_tests ""

cd "$here" || exit 1
mkdir -p work_mcp
: > work_mcp/summary.txt
run_one() {
  local name=$1 top=$2 flags=$3 log="work_mcp/$1.log"
  # shellcheck disable=SC2086
  if ! iverilog -g2012 -I ../rtl -s "$top" $flags -o "work_mcp/$name.vvp" "$top.sv" ../rtl/*.sv > "$log" 2>&1; then
    echo "$name: COMPILE FAIL"
    return
  fi
  vvp -n "work_mcp/$name.vvp" >> "$log" 2>&1
  local res
  res=$(grep -E "\-> (PASS|FAIL)" "$log" | tail -1)
  echo "$name: ${res:-NO RESULT (see $log)}"
}
for t in "${tests[@]}"; do
  case "${t%%|*}" in *"$filter"*) ;; *) continue ;; esac
  IFS='|' read -r name top flags <<< "$t"
  while [ "$(jobs -rp | wc -l | tr -d ' ')" -ge "$jobs" ]; do
    sleep 1
  done
  run_one "$name" "$top" "$flags" >> work_mcp/summary.txt &
done
wait
sort work_mcp/summary.txt -o work_mcp/summary.txt
cat work_mcp/summary.txt
total=$(wc -l < work_mcp/summary.txt | tr -d ' ')
passed=$(grep -c -- "-> PASS" work_mcp/summary.txt)
echo "run_mcp_sims: $total tests, $((total - passed)) failed"
[ "$total" = "$passed" ]
