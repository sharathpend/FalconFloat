#!/bin/bash
# Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
# AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

# timing_sim.sh: post-route timing simulation of one finished build (impl/run_impl.py), with Vivado's xsim, to check
# the multicycle options against real delays.
#
#   impl/timing_sim.sh <build name> <FMA|BUTTERFLY> <C1> <ISSUE> [scale] [nvec]
#   impl/timing_sim.sh mcp_fma_f1_r1_F2_default_orig FMA 2 2           # clock = the period the build reached
#   impl/timing_sim.sh mcp_fma_f1_r1_F2_default_orig FMA 2 2 0.6       # negative control: 60% of it (must fail)
#
# C1 = cycles of the first stage (FMA_CYCLES, MUL_CYCLES or STAGE1_CYCLES), ISSUE = cycles between inputs
# (the largest stage count). Writes the timesim netlist and SDF (slow corner, max delays) from
# build/<name>/post_route.dcp, then runs impl/timing_sim_tb.sv on the original vectors in sim/ for the first nvec
# inputs (default 3000). The clock period is t_needed of the kept pass (result.txt), times scale (default 1.0).
# TS_DELAY_OPTS adds xelab delay options (default: none, xsim's inertial delays); TS_TAG is added to the run's name.
# CARRY8 workaround (TS_CARRY8=lib turns it off): xsim 2026.1 can apply the delayed updates of CARRY8's 8-bit output
# vector out of order and leave a stale glitch value on it for good, with all inputs settled and at any clock period.
# So the netlist uses a copy of Vivado's own CARRY8 model, made at run time, with O and CO assigned bit by bit: same
# logic, same SDF delays. Every other cell is the library's. Needs Vivado (source setup.sh).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
name=$1; unit=$2; c1=$3; issue=$4; scale=${5:-1.0}; nvec=${6:-3000}
bdir="$root/build/$name"
tdir="$bdir/timesim"
mkdir -p "$tdir"
cd "$tdir"
tneed=$(grep '^t_needed = ' "$bdir/result.txt" | cut -d' ' -f3)   # the period the build reached (build.tcl)
period_ps=$(python3 -c "import math; print(int(math.ceil($tneed * 1000 * $scale)))")
if [ ! -f impl_top_timesim.v ]; then
  cat > write_ts.tcl <<TCL
open_checkpoint $bdir/post_route.dcp
write_verilog -mode timesim -sdf_anno true -sdf_file impl_top_timesim.sdf -force impl_top_timesim.v
write_sdf -mode timesim -process_corner slow -force impl_top_timesim.sdf
TCL
  vivado -mode batch -nojournal -nolog -source write_ts.tcl > write_ts.out 2>&1
fi
tag="p${period_ps}${TS_TAG:-}"
rdir="$tdir/run_$tag"   # one folder per run, so runs of the same build can go in parallel
rm -rf "$rdir"; mkdir -p "$rdir"; cd "$rdir"
if [ "${TS_CARRY8:-split}" = lib ]; then
  cp ../impl_top_timesim.v ../impl_top_timesim.sdf .
  echo "// library CARRY8" > ff_carry8.v
else
  python3 - "$XILINX_VIVADO/data/verilog/src/unisims/CARRY8.v" <<'PY'
import re, sys
s = open(sys.argv[1]).read()
for old, new in (("module CARRY8 ", "module FF_CARRY8 "),
                 ("  assign O = S_in ^ CO_fb;\n",
                  "".join(f"  assign O[{i}] = S_in[{i}] ^ CO_fb[{i}];\n" for i in range(8))),
                 ("  assign CO = (S_in & CO_fb) | (~S_in & DI_in);\n",
                  "".join(f"  assign CO[{i}] = (S_in[{i}] & CO_fb[{i}]) | (~S_in[{i}] & DI_in[{i}]);\n" for i in range(8)))):
    if s.count(old) != 1:
        sys.exit(f"timing_sim: this Vivado's CARRY8.v is not the expected one ({old.strip()}); try TS_CARRY8=lib")
    s = s.replace(old, new)
open("ff_carry8.v", "w").write(s)
v, n = re.subn(r"(?m)^( *)CARRY8(?= |$)", r"\1FF_CARRY8", open("../impl_top_timesim.v").read())
d, m = re.subn(r'"CARRY8"', '"FF_CARRY8"', open("../impl_top_timesim.sdf").read())
if n == 0 or m == 0:
    sys.exit(f"timing_sim: CARRY8 cells not found (netlist {n}, SDF {m})")
open("impl_top_timesim.v", "w").write(v)
open("impl_top_timesim.sdf", "w").write(d)
PY
fi
case $unit in
  FMA) cp "$root/sim/fpr_fma_vectors.hex" vectors.hex; fused=1; drain=16 ;;
  BUTTERFLY) cp "$root/sim/fpr_butterfly_vectors.hex" vectors.hex; fused=0; drain=$((4 * issue + 8)) ;;
  *) echo "unit must be FMA or BUTTERFLY"; exit 2 ;;
esac
{
  xvlog "$XILINX_VIVADO/data/verilog/src/glbl.v"
  xvlog -d XIL_TIMING ff_carry8.v
  xvlog impl_top_timesim.v
  xvlog -sv -d "UNIT_$unit" "$here/timing_sim_tb.sv"
  xelab -L simprims_ver -L secureip -maxdelay ${TS_DELAY_OPTS:-} \
    -generic_top "PERIOD_PS=$period_ps" -generic_top "C1=$c1" -generic_top "ISSUE=$issue" \
    -generic_top "DRAIN=$drain" -generic_top "FUSED=$fused" -generic_top "NVEC=$nvec" \
    --snapshot "ts_$tag" timing_sim_tb glbl
  xsim "ts_$tag" -R
} > "xsim_$tag.out" 2>&1 || true
res=$(grep -E "timing_sim .*-> (PASS|FAIL)" "xsim_$tag.out" | tail -1)
echo "$name (period $period_ps ps = ${scale} x reached): ${res:-NO RESULT, see $rdir/xsim_$tag.out}"
