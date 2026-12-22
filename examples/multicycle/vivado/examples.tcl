# Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
# AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

# examples.tcl: what build_nonproject.tcl and build_project.tcl need to know about each example. Sourced by both.
#
# For each example: its directory, top module, how its multicycle paths are constrained, and a default clock period.
#   xdc <file>       hand-written set_multicycle_path lines (the basic units, which have no ff_mcp tags)
#   tcl <instance>   ff_apply_mcp <instance> from constraints/falconfloat_mcp.tcl (FMA, MAC, butterfly)
# The default periods are near what these configurations reach on the xczu7ev -2 (results/impl_mcp/SUMMARY.md).

set ex_here [file normalize [file dirname [info script]]]
set ex_root [file normalize [file join $ex_here ..]]           ;# examples/multicycle
set ex_repo [file normalize [file join $ex_here .. .. ..]]     ;# the FalconFloat repository

#               name        directory    top                    constraints                     period (ns)
set ex_table {
  basic      basic_units  basic_mcp_example      {xdc basic_mcp_example.xdc}    5.0
  fma        fma          fma_mcp_example        {tcl u_fma}                    7.5
  mac        mac          mac_mcp_example        {tcl u_mac}                    4.5
  butterfly  butterfly    butterfly_mcp_example  {tcl u_bfly}                   7.5
}

proc ex_lookup {name} {
  foreach {n dir top mcp period} $::ex_table {
    if {$n eq $name} { return [list [file join $::ex_root $dir] $top $mcp $period] }
  }
  error "unknown example '$name': use one of basic, fma, mac, butterfly"
}

# Period each path needs: an N-cycle path has N periods, so its slack shrinks N times as fast as the clock period.
# The design needs the largest of (period - slack / N) over all paths, not period - WNS (MODULE_INTERFACES.md,
# "Fmax with multicycle paths").
proc ex_period_needed {t} {
  set best -1.0e9
  foreach p [get_timing_paths -setup -max_paths 100000 -nworst 1] {
    set sl [get_property SLACK $p]
    if {$sl eq ""} { continue }
    set n  [expr {max(1, round([get_property REQUIREMENT $p] / $t))}]
    set tr [expr {$t - $sl / double($n)}]
    if {$tr > $best} { set best $tr }
  }
  return $best
}

# Summary lines printed at the end of both flows.
proc ex_summary {name t outdir} {
  set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
  set whs [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -hold]]
  set tn  [ex_period_needed $t]
  set fh [open [file join $outdir summary.txt] w]
  foreach line [list \
      "example       = $name" \
      "period_ns     = $t" \
      "wns_ns        = $wns" \
      "whs_ns        = $whs" \
      "period_needed = [format %.3f $tn] ns ([format %.1f [expr {1000.0 / $tn}]] MHz)" \
      "reports       = $outdir (exceptions.rpt lists the multicycle constraints and the registers they reached)"] {
    puts $line
    puts $fh $line
  }
  close $fh
}
