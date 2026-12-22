#!/bin/bash
# Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
# AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

# run_fft_sims.sh: tests fpr_fft (in fpr_fft_top) with Icarus Verilog, every combination of 1 or 2 butterflies, FUSED,
# REG_STAGES and MEM_RD_LAT, plus LOGN_MAX = 9.
#   bash run_fft_sims.sh [-j JOBS] [NAME_FILTER]       (default 3 jobs; run from anywhere)
# Needs fpr_fft_vectors.hex in sim/ (python3 ../scripts/fpr_fft_gen_vectors.py). Build outputs go to sim/work_fft/.
cd "$(dirname "$0")" || exit 1
JOBS=3
if [ "$1" = "-j" ]; then JOBS=$2; shift 2; fi
FILTER=${1:-.}
R=../rtl
SRC="$R/fpr_fft_top.sv $R/fpr_fft.sv $R/fpr_fft_ram.sv $R/fpr_fft_twiddle_rom.sv $R/fpr_mul_pow2.sv $R/fpr_butterfly.sv
     $R/fpr_fma.sv $R/fpr_mul.sv $R/fpr_add.sv $R/fpr_add_norm.sv $R/fpr_mcp_ctrl.sv $R/leading_one_calc.sv
     $R/uint_mul_core.sv $R/karatsuba_mul.sv $R/comba_mul.sv $R/dsp_tiled_mul.sv"
export SRC R
[ -f fpr_fft_vectors.hex ] || { echo "fpr_fft_vectors.hex not found: run python3 ../scripts/fpr_fft_gen_vectors.py here"; exit 1; }
mkdir -p work_fft

one() { # LOGN_MAX NUM_BF FUSED REG_STAGES MEM_RD_LAT
  local n="L$1_B$2_F$3_R$4_M$5" o
  o=work_fft/$n
  if iverilog -g2012 -I $R -P fpr_fft_tb.LOGN_MAX=$1 -P fpr_fft_tb.NUM_BF=$2 -P fpr_fft_tb.FUSED=$3 \
       -P fpr_fft_tb.REG_STAGES=$4 -P fpr_fft_tb.MEM_RD_LAT=$5 -o $o.vvp fpr_fft_tb.sv $SRC > $o.log 2>&1; then
    vvp -n $o.vvp >> $o.log 2>&1
  fi
  if grep -q "PASS$" $o.log && ! grep -q "ERROR" $o.log; then grep "PASS$" $o.log
  else echo "FAIL $n (see sim/$o.log)"; fi
}
export -f one

{ for B in 1 2; do for F in 0 1; do for S in 1 2; do for M in 1 2; do echo "10 $B $F $S $M"; done; done; done; done
  echo "9 1 0 1 1"; echo "9 2 0 2 2"; } |
  awk '{print "L" $1 "_B" $2 "_F" $3 "_R" $4 "_M" $5, $0}' | grep -E "$FILTER" | cut -d' ' -f2- |
  xargs -P "$JOBS" -L 1 bash -c 'one "$@"' _ | tee work_fft/summary.txt
P=$(grep -c "PASS$" work_fft/summary.txt); T=$(wc -l < work_fft/summary.txt)
echo "$P of $((T)) configurations passed"
[ "$P" -gt 0 ] && [ "$P" -eq "$((T))" ]
