# Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
# AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

# build_nonproject.tcl: build one multicycle example in Vivado's non-project flow, with its multicycle constraints.
#
#   vivado -mode batch -source build_nonproject.tcl -tclargs <example> [part] [period_ns] [out_dir]
#     example : basic, fma, mac or butterfly
#     part    : default xczu7ev-ffvc1156-2-e
#     period  : default from examples.tcl
#     out_dir : default ./nonproject_<example>
#
# The steps that matter for the multicycle paths are marked (*). Everything else is an ordinary out-of-context build.
# Out of context: no I/O buffers and no I/O timing; the examples register their own inputs and outputs, so the
# timing is from register to register.

source [file join [file dirname [info script]] examples.tcl]

set name   [lindex $argv 0]
lassign [ex_lookup $name] dir top mcp period
set part   [expr {[llength $argv] > 1 ? [lindex $argv 1] : "xczu7ev-ffvc1156-2-e"}]
set period [expr {[llength $argv] > 2 ? [lindex $argv 2] : $period}]
set outdir [file normalize [expr {[llength $argv] > 3 ? [lindex $argv 3] : "nonproject_$name"}]]
file mkdir $outdir

# ---- sources: every unit in rtl/ (unused ones are dropped) and the example's top
foreach f [glob [file join $ex_repo rtl *.sv]] { read_verilog -sv $f }
read_verilog -sv [file join $dir $top.sv]

# ---- clock: read before synthesis, so synthesis sees it
set xdc [file join $outdir clock.xdc]
set fh [open $xdc w]
puts $fh "create_clock -period $period -name clk \[get_ports clk\]"
close $fh
read_xdc $xdc

synth_design -top $top -part $part -mode out_of_context -include_dirs [list [file join $ex_repo rtl]]

# ---- (*) multicycle constraints, on the synthesized netlist (the register names only exist from here on)
lassign $mcp kind arg
if {$kind eq "xdc"} {
  # hand-written set_multicycle_path lines, with the instance paths in them
  read_xdc [file join $dir $arg]
} else {
  # FalconFloat's helper: finds the registers tagged ff_mcp under the instance, checks them, constrains their D pins
  source [file join $ex_repo constraints falconfloat_mcp.tcl]
  set n [ff_apply_mcp $arg]
  puts "ff_apply_mcp $arg: $n registers constrained, $::ff_mcp_skipped left at 1 cycle"
}
# (*) check what the constraints reached: every line should list registers
report_exceptions -file [file join $outdir exceptions.rpt]

# ---- implementation (the constraints stay on the same pins through every step)
opt_design
place_design
phys_opt_design
route_design
phys_opt_design   ;# post-route

report_timing_summary -max_paths 10 -file [file join $outdir timing_summary.rpt]
report_utilization                  -file [file join $outdir utilization.rpt]
report_exceptions                   -file [file join $outdir exceptions.rpt]
write_checkpoint -force [file join $outdir post_route.dcp]

ex_summary $name $period $outdir
