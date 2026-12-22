# Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
# AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

# build_project.tcl: build one multicycle example as a Vivado project, with its multicycle constraints.
#
#   vivado -mode batch -source build_project.tcl -tclargs <example> [part] [period_ns] [out_dir]
#     (same arguments as build_nonproject.tcl; default out_dir ./project_<example>)
#
# The project can then be opened in the GUI (<out_dir>/proj/mcp_example.xpr). The steps that matter for the
# multicycle paths are marked (*).
#
# In a project, constraints in constrs_1 are applied twice: for synthesis (on the RTL, where the register names
# of the synthesized netlist do not exist yet) and for implementation (on the synthesized netlist). The multicycle
# constraints only make sense for the second, so they are added with USED_IN_SYNTHESIS = false:
#   - basic units: the hand-written .xdc file;
#   - FMA, MAC, butterfly: a small Tcl file that sources falconfloat_mcp.tcl and calls ff_apply_mcp. A .tcl file in
#     a constraint set is an "unmanaged" constraint file: Vivado runs it as is and never rewrites it.
# Another way, not used here: call ff_apply_mcp from a tcl.pre script of opt_design
# (set_property STEPS.OPT_DESIGN.TCL.PRE <file> [get_runs impl_1]).

source [file join [file dirname [info script]] examples.tcl]

set name   [lindex $argv 0]
lassign [ex_lookup $name] dir top mcp period
set part   [expr {[llength $argv] > 1 ? [lindex $argv 1] : "xczu7ev-ffvc1156-2-e"}]
set period [expr {[llength $argv] > 2 ? [lindex $argv 2] : $period}]
set outdir [file normalize [expr {[llength $argv] > 3 ? [lindex $argv 3] : "project_$name"}]]
file mkdir $outdir

create_project -force mcp_example [file join $outdir proj] -part $part

# ---- sources
add_files -norecurse [glob [file join $ex_repo rtl *.sv]]
add_files -norecurse [file join $ex_repo rtl defines.vh]
add_files -norecurse [file join $dir $top.sv]
set_property include_dirs [list [file join $ex_repo rtl]] [current_fileset]
set_property top $top [current_fileset]
set_property -name {STEPS.SYNTH_DESIGN.ARGS.MORE OPTIONS} -value {-mode out_of_context} -objects [get_runs synth_1]

# ---- clock (synthesis and implementation)
set xdc [file join $outdir clock.xdc]
set fh [open $xdc w]
puts $fh "create_clock -period $period -name clk \[get_ports clk\]"
close $fh
add_files -fileset constrs_1 -norecurse $xdc

# ---- (*) multicycle constraints (implementation only)
lassign $mcp kind arg
if {$kind eq "xdc"} {
  set mcp_file [file join $dir $arg]
} else {
  set mcp_file [file join $outdir mcp_constraints.tcl]
  set fh [open $mcp_file w]
  puts $fh "# multicycle paths of $top (falconfloat_mcp.tcl reads the counts from the ff_mcp tags in the netlist)"
  puts $fh "source [file join $ex_repo constraints falconfloat_mcp.tcl]"
  puts $fh "ff_apply_mcp $arg"
  close $fh
}
add_files -fileset constrs_1 -norecurse $mcp_file
set_property USED_IN_SYNTHESIS false [get_files $mcp_file]
set_property USED_IN_IMPLEMENTATION true [get_files $mcp_file]

# ---- run (post-route phys_opt on)
set_property STEPS.POST_ROUTE_PHYS_OPT_DESIGN.IS_ENABLED true [get_runs impl_1]
launch_runs synth_1
wait_on_run synth_1
launch_runs impl_1
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} {
  error "impl_1 did not finish: see [file join $outdir proj mcp_example.runs impl_1 runme.log]"
}

open_run impl_1
report_timing_summary -max_paths 10 -file [file join $outdir timing_summary.rpt]
report_utilization                  -file [file join $outdir utilization.rpt]
report_exceptions                   -file [file join $outdir exceptions.rpt]

ex_summary $name $period $outdir
