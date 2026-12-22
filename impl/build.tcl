# Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
# AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

# build.tcl: synthesize and implement one wrapped unit (impl_top.sv from impl/run_impl.py), out of context, and write
# the reports impl/run_impl.py collects. Run from the build folder (impl/run_impl.py does this):
#
#   vivado -mode batch -nojournal -source <repo>/impl/build.tcl -tclargs <repo> <part> <defines> <t_syn> <threads>
#
#   <defines>  comma-separated Verilog defines, "-" for none (SYNTHESIS is always added)
#   <t_syn>    clock period (ns) for synthesis; implementation uses the post-synthesis estimate (see below)
#   <threads>  general.maxThreads
#
# Flow: synth_design -mode out_of_context (no I/O buffers or pins: the wrapper's two register stages on every input
# and output make every path through the unit register to register, so no input or output delays are needed).
# Pass 1: the clock is set to the post-synthesis critical path (t_syn - WNS, rounded up to 0.05 ns, at least 1.0 ns)
# and opt_design, place_design, phys_opt_design and route_design run with default directives. With multicycle paths,
# "critical path" and Fmax use the period each path needs (t - slack / N for an N-cycle path; see t_needed).
# Pass 2: the same, from the synthesized netlist, with the clock 8% below what pass 1 reached (period - WNS), to
# push the placer and router. The pass with the higher Fmax = 1 / (period - WNS) is kept: its reports are the ones
# written. result.txt gives both passes.
# Outputs in the build folder: mut_util.rpt (the unit under test only: report_utilization -cells u_mut),
# hier_util.rpt, timing_summary.rpt, timing_paths.rpt, result.txt (key = value lines) and post_route.dcp.
# Units built with multicycle options: their ff_mcp registers get set_multicycle_path (constraints/falconfloat_mcp.tcl)
# right after synthesis, so the timing below is with those constraints; mcp_exceptions.rpt lists them.

set repo    [lindex $argv 0]
set part    [lindex $argv 1]
set defarg  [lindex $argv 2]
set t_syn   [lindex $argv 3]
set threads [lindex $argv 4]

set_param general.maxThreads $threads

set defines [list SYNTHESIS]
if {$defarg ne "-"} {
  foreach d [split $defarg ","] { lappend defines $d }
}

set t0 [clock seconds]
foreach f [glob $repo/rtl/*.sv] {
  read_verilog -sv $f
}
foreach f [glob $repo/rtl_ieee/*.sv] {
  read_verilog -sv $f
}
read_verilog -sv impl_top.sv
read_xdc impl_top.xdc

synth_design -top impl_top -part $part -mode out_of_context -include_dirs [list $repo/rtl] -verilog_define $defines

# Multicycle options: constrain the registers the RTL tagged ff_mcp > 1 (none in the default units)
source $repo/constraints/falconfloat_mcp.tcl
set ::ff_mcp_skipped 0
set ::mcp_regs [ff_apply_mcp u_mut]
set mcp_regs $::mcp_regs
if {$mcp_regs > 0} {
  report_exceptions -file mcp_exceptions.rpt
  report_exceptions -ignored -file mcp_exceptions_ignored.rpt
}

# Clock period the design needs, given that it meets timing at period t: t - WNS for 1-cycle paths. With multicycle
# paths, a path with N cycles has N * t, so its slack shrinks N times as fast as the period: the period needed is the
# largest t - slack / N over the worst path into every endpoint (N = the path's requirement / t).
# Returns {period path}.
proc t_needed {t} {
  if {$::mcp_regs == 0} {
    set p [get_timing_paths -max_paths 1 -nworst 1 -setup]
    return [list [expr {$t - [get_property SLACK $p]}] $p]
  }
  set best -1.0e9
  set bp {}
  foreach p [get_timing_paths -setup -max_paths 200000 -nworst 1] {
    set sl [get_property SLACK $p]
    if {$sl eq ""} { continue }
    set n  [expr {max(1, round([get_property REQUIREMENT $p] / $t))}]
    set tr [expr {$t - $sl / double($n)}]
    if {$tr > $best} { set best $tr; set bp $p }
  }
  return [list $best $bp]
}

set syn_wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
set t_est   [lindex [t_needed $t_syn] 0]
set t_impl  [expr {max(1.0, ceil($t_est * 20.0) / 20.0)}]
report_utilization -cells [get_cells u_mut] -file synth_mut_util.rpt

write_checkpoint -force post_synth.dcp

# Implement at period t, write the reports with suffix sfx, return {fmax wns whs start end levels datapath}
proc implement {t sfx} {
  create_clock -period $t -name clk [get_ports clk]
  opt_design
  place_design
  phys_opt_design
  route_design
  set wns  [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
  lassign [t_needed $t] tneed path
  set whs  [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -hold]]
  report_utilization -cells [get_cells u_mut] -file mut_util$sfx.rpt
  report_utilization -hierarchical -hierarchical_depth 3 -file hier_util$sfx.rpt
  report_timing_summary -max_paths 10 -file timing_summary$sfx.rpt
  report_timing -max_paths 10 -nworst 1 -setup -file timing_paths$sfx.rpt
  write_checkpoint -force post_route$sfx.dcp
  return [list [expr {1000.0 / $tneed}] $wns $whs [get_property STARTPOINT_PIN $path] \
               [get_property ENDPOINT_PIN $path] [get_property LOGIC_LEVELS $path] [get_property DATAPATH_DELAY $path] \
               $tneed]
}

# Pass 1 at the post-synthesis estimate (overrides the clock of impl_top.xdc)
set r1 [implement $t_impl _p1]
set t2 [expr {max(1.0, floor([lindex $r1 7] * 0.92 * 20.0) / 20.0)}]

# Pass 2, 8% tighter, from the synthesized netlist
close_design
open_checkpoint post_synth.dcp
set r2 [implement $t2 _p2]

if {[lindex $r2 0] > [lindex $r1 0]} {
  set best 2; set r $r2; set t_best $t2
} else {
  set best 1; set r $r1; set t_best $t_impl
}
foreach f {mut_util hier_util timing_summary timing_paths} {
  file copy -force ${f}_p${best}.rpt $f.rpt
}
file copy -force post_route_p${best}.dcp post_route.dcp
file delete post_route_p1.dcp post_route_p2.dcp
lassign $r fmax wns whs src dst lvls dly tneed

set fh [open result.txt w]
puts $fh "part = $part"
puts $fh "defines = [join $defines ,]"
puts $fh "vivado = [version -short]"
puts $fh "t_syn = $t_syn"
puts $fh "syn_wns = $syn_wns"
puts $fh "mcp_regs = $mcp_regs"
puts $fh "mcp_skipped = $::ff_mcp_skipped"
puts $fh "t_pass1 = $t_impl"
puts $fh "fmax_pass1_mhz = [format %.1f [lindex $r1 0]]"
puts $fh "t_pass2 = $t2"
puts $fh "fmax_pass2_mhz = [format %.1f [lindex $r2 0]]"
puts $fh "best_pass = $best"
puts $fh "t_impl = $t_best"
puts $fh "wns = $wns"
puts $fh "whs = $whs"
puts $fh "t_needed = [format %.3f $tneed]"
puts $fh "fmax_mhz = [format %.1f $fmax]"
puts $fh "crit_start = $src"
puts $fh "crit_end = $dst"
puts $fh "crit_levels = $lvls"
puts $fh "crit_datapath_ns = $dly"
puts $fh "runtime_s = [expr {[clock seconds] - $t0}]"
close $fh
puts "build.tcl: done, pass $best, WNS $wns ns at $t_best ns, Fmax [format %.1f $fmax] MHz"
