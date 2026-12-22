#!/bin/bash
# Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
# AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

# run_sims.sh: build the IEEE vectors and run every IEEE testbench (rtl_ieee/) with Icarus Verilog.
#
#   sim_ieee/run_sims.sh                 # all tests, 4 at a time
#   sim_ieee/run_sims.sh -j 8            # 8 at a time
#   sim_ieee/run_sims.sh -k fma          # only the tests whose name contains "fma"
#   sim_ieee/run_sims.sh -k mcp_         # only the multicycle-option tests (FMA, MAC, butterfly)
#   sim_ieee/run_sims.sh --no-gen        # reuse the vectors already in sim_ieee/work/
#   sim_ieee/run_sims.sh -y              # no confirmation (also FALCON_YES=1, or no terminal)
#   sim_ieee/run_sims.sh --tf            # the same tests on Berkeley TestFloat operands with SoftFloat expected values
#                                        # (builds third_party/ with scripts_ieee/build_testfloat.sh if needed, checks
#                                        # our model against SoftFloat, writes the vectors into sim_ieee/work/tf/)
#
# Needs python3 >= 3.9 and Icarus Verilog 12 (source setup.sh first). Vectors and logs go to sim_ieee/work/ (ignored
# by git): one log per test, work/<test>.log (work/tf_<test>.log with --tf), and a summary, work/summary.txt. Prints one line per test and ends with
# "run_sims: N tests, F failed"; the exit status is 0 only when every test passed.
set -u
here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
jobs=4
filter=""
gen=1
tf=0
yes=${FALCON_YES:-0}
while [ $# -gt 0 ]; do
  case "$1" in
    -j) jobs=$2; shift 2 ;;
    -k) filter=$2; shift 2 ;;
    --no-gen) gen=0; shift ;;
    --tf) tf=1; shift ;;
    -y|--yes) yes=1; shift ;;
    -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1"; exit 2 ;;
  esac
done

# test name | testbench top | iverilog flags
tests=()
for d in FLOOR CEIL TRUNC ROUND FLOOR_AND_RESIDUE CEIL_AND_RESIDUE FLOOR_INT_FPR_AND_RESIDUE CEIL_INT_FPR_AND_RESIDUE TO_INT; do
  tests+=("to_int_family_$(echo $d | tr A-Z a-z)|fpr_to_int_family_ieee_tb|-DDUT_$d")
done
tests+=("add|fpr_binop_ieee_tb|-DDUT_ADD")
for m in DEFAULT KARATSUBA COMBA DSP_TILED DSP_TILED_ALL_DSP; do
  case $m in
    DEFAULT) mflag="" ;;
    DSP_TILED_ALL_DSP) mflag="-DDSP_TILED_MUL -DDSP_TILED_ALL_DSP" ;;
    *) mflag="-D${m}_MUL" ;;
  esac
  ml=$(echo $m | tr A-Z a-z)
  tests+=("mul_$ml|fpr_binop_ieee_tb|-DDUT_MUL $mflag")
  tests+=("mul_top_$ml|fpr_binop_ieee_tb|-DDUT_MUL_TOP $mflag")
done
for m in KARATSUBA COMBA DSP_TILED; do
  tests+=("fma_f1_r1_im1_$(echo $m | tr A-Z a-z)|fpr_fma_ieee_tb|-D${m}_MUL -P fpr_fma_ieee_tb.FUSED=1 -P fpr_fma_ieee_tb.REG_STAGES=1 -P fpr_fma_ieee_tb.INTERNAL_MULT=1")
done
for f in 0 1; do
  for rs in 1 2; do
    for im in 0 1; do
      tests+=("fma_f${f}_r${rs}_im${im}|fpr_fma_ieee_tb|-P fpr_fma_ieee_tb.FUSED=$f -P fpr_fma_ieee_tb.REG_STAGES=$rs -P fpr_fma_ieee_tb.INTERNAL_MULT=$im")
    done
    tests+=("mac_f${f}_r${rs}|fpr_mac_ieee_tb|-P fpr_mac_ieee_tb.FUSED=$f -P fpr_mac_ieee_tb.REG_STAGES=$rs -P fpr_mac_ieee_tb.INTERNAL_MULT=1")
    tests+=("butterfly_f${f}_r${rs}|fpr_butterfly_ieee_tb|-P fpr_butterfly_ieee_tb.FUSED=$f -P fpr_butterfly_ieee_tb.REG_STAGES=$rs")
  done
done
# Multicycle options (MODULE_INTERFACES.md): handshake hold, and window checks at every multicycle register load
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
mcp_tests _ieee
for k in 1 2 13 27; do
  for p in 0 1; do
    tests+=("div_k${k}_p${p}|fpr_div_ieee_tb|-P fpr_div_ieee_tb.BITS_PER_CYCLE=$k -P fpr_div_ieee_tb.PIPELINED=$p")
    tests+=("inv_k${k}_p${p}|fpr_div_ieee_tb|-P fpr_div_ieee_tb.INV=1 -P fpr_div_ieee_tb.BITS_PER_CYCLE=$k -P fpr_div_ieee_tb.PIPELINED=$p")
    tests+=("sqrt_k${k}_p${p}|fpr_sqrt_ieee_tb|-P fpr_sqrt_ieee_tb.BITS_PER_CYCLE=$k -P fpr_sqrt_ieee_tb.PIPELINED=$p")
    tests+=("div_sqrt_k${k}_p${p}|fpr_div_sqrt_ieee_tb|-P fpr_div_sqrt_ieee_tb.BITS_PER_CYCLE=$k -P fpr_div_sqrt_ieee_tb.PIPELINED=$p")
  done
done

# FFT unit. No TestFloat vectors: TestFloat tests single operations, and its butterflies are covered above.
if [ $tf = 0 ]; then
  for c in "1 0 1 1" "2 0 1 1" "1 0 2 1" "2 0 2 1" "1 1 1 1" "2 1 2 2"; do
    set -- $c
    tests+=("fft_b$1_f$2_r$3_m$4|fpr_fft_ieee_tb|-P fpr_fft_ieee_tb.NUM_BF=$1 -P fpr_fft_ieee_tb.FUSED=$2 -P fpr_fft_ieee_tb.REG_STAGES=$3 -P fpr_fft_ieee_tb.MEM_RD_LAT=$4")
  done
fi

selected=()
for t in "${tests[@]}"; do
  case "${t%%|*}" in *"$filter"*) selected+=("$t") ;; esac
done

echo "run_sims: ${#selected[@]} tests, $jobs at a time, vectors $([ $tf = 1 ] && echo "TestFloat (work/tf)" || ([ $gen = 1 ] && echo regenerated || echo reused))"
echo "          $(iverilog -V 2>/dev/null | head -1), $(python3 --version 2>&1)"
if [ "$yes" != 1 ] && [ -t 0 ]; then
  printf "Continue? [y/N] "
  read -r ans
  case "$ans" in y|Y) ;; *) echo "run_sims: cancelled"; exit 1 ;; esac
fi
export FALCON_YES=1

mkdir -p "$here/work"
cd "$here" || exit 1
if [ $gen = 1 ]; then
  python3 "$root/scripts_ieee/gen_to_int_ieee_vectors.py" | tail -1 || exit 1
  python3 "$root/scripts_ieee/gen_arith_ieee_vectors.py" all | tail -6 || exit 1
  python3 "$root/scripts_ieee/gen_mac_ieee_vectors.py" | tail -1 || exit 1
  python3 "$root/scripts_ieee/gen_butterfly_ieee_vectors.py" | tail -1 || exit 1
  python3 "$root/scripts_ieee/gen_fft_ieee_vectors.py" | tail -1 || exit 1
fi
if [ $tf = 1 ]; then
  tfb="$here/work/testfloat"
  if [ ! -x "$tfb/sf_ref" ] || [ ! -x "$tfb/testfloat/testfloat_gen" ]; then
    "$root/scripts_ieee/build_testfloat.sh" | tail -1 || exit 1
  fi
  if [ $gen = 1 ]; then
    # our reference model (ieee_ref.py) against SoftFloat on every vector above, then the TestFloat vectors
    python3 "$root/scripts_ieee/testfloat_vectors.py" check --sf-ref "$tfb/sf_ref" | tail -1 || exit 1
    python3 "$root/scripts_ieee/testfloat_vectors.py" gen --tf "$tfb/testfloat" --sf-ref "$tfb/sf_ref" | tail -1 || exit 1
  fi
fi

# --tf: the TestFloat vector file(s) of a test
tf_args() {
  local name=$1 top=$2 d=work/tf
  case $top in
    fpr_to_int_family_ieee_tb) echo "+VECTORS=$d/fpr_to_int_tf_vectors.hex" ;;
    fpr_binop_ieee_tb) case $name in add*) echo "+VECTORS=$d/fpr_add_tf_vectors.hex" ;; *) echo "+VECTORS=$d/fpr_mul_tf_vectors.hex" ;; esac ;;
    fpr_fma_ieee_tb) echo "+VECTORS=$d/fpr_fma_tf_vectors.hex" ;;
    fpr_mac_ieee_tb) echo "+VECTORS=$d/fpr_mac_tf_vectors.hex" ;;
    fpr_butterfly_ieee_tb) echo "+VECTORS=$d/fpr_butterfly_tf_vectors.hex" ;;
    fpr_div_ieee_tb) case $name in inv*) echo "+VECTORS=$d/fpr_inv_tf_vectors.hex" ;; *) echo "+VECTORS=$d/fpr_div_tf_vectors.hex" ;; esac ;;
    fpr_sqrt_ieee_tb) echo "+VECTORS=$d/fpr_sqrt_tf_vectors.hex" ;;
    fpr_div_sqrt_ieee_tb) echo "+DIV_VECTORS=$d/fpr_div_tf_vectors.hex +INV_VECTORS=$d/fpr_inv_tf_vectors.hex +SQRT_VECTORS=$d/fpr_sqrt_tf_vectors.hex" ;;
  esac
}

run_one() {
  local name=$1 top=$2 flags=$3
  local log="work/$name.log" plus=""
  if [ $tf = 1 ]; then
    log="work/tf_$name.log"
    plus=$(tf_args "$name" "$top")
  fi
  # shellcheck disable=SC2086
  if ! iverilog -g2012 -I ../rtl -s "$top" $flags -o "work/$name.vvp" "$top.sv" ../rtl/*.sv ../rtl_ieee/*.sv > "$log" 2>&1; then
    echo "$name: COMPILE FAIL"
    return
  fi
  # shellcheck disable=SC2086
  vvp -n "work/$name.vvp" $plus >> "$log" 2>&1
  local res
  res=$(grep -E "\-> (PASS|FAIL)" "$log" | tail -1)
  echo "$name: ${res:-NO RESULT (see $log)}"
}

: > work/summary.txt
for t in "${selected[@]}"; do
  IFS='|' read -r name top flags <<< "$t"
  # at most $jobs at a time (bash 3.2 on macOS has no wait -n)
  while [ "$(jobs -rp | wc -l | tr -d ' ')" -ge "$jobs" ]; do
    sleep 1
  done
  run_one "$name" "$top" "$flags" >> work/summary.txt &
done
wait
sort work/summary.txt -o work/summary.txt
cat work/summary.txt
total=$(wc -l < work/summary.txt | tr -d ' ')
passed=$(grep -c -- "-> PASS" work/summary.txt)
failed=$((total - passed))
echo "run_sims: $total tests, $failed failed"
[ "$failed" = 0 ]
