# Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
# AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

# falconfloat_mcp.tcl: multicycle path constraints for FalconFloat units built with the multicycle options
# (FMA_CYCLES, MUL_CYCLES, ADD_CYCLES of fpr_fma, fpr_fma_top and fpr_mac; STAGE1..4_CYCLES of fpr_butterfly; and
# their _ieee versions). See MODULE_INTERFACES.md, "Multicycle options".
#
# Every register that ends a multicycle path carries the RTL attribute ff_mcp = N, set from the unit's parameters,
# so the numbers here can never disagree with the RTL. ff_apply_mcp finds these registers in the synthesized
# netlist and constrains the paths into their D pins:
#     set_multicycle_path N -setup -to <D pins>      set_multicycle_path N-1 -hold -to <D pins>
# Only the D pins: the clock enables (the unit's schedule) keep their normal 1-cycle timing. Registers with
# ff_mcp = 1 (every unit with the options left at 1) are left alone.
#
# This is only correct if the register's load signal is on its clock enable and not inside its D logic, so before
# constraining, every register is checked in the netlist (the RTL asks synthesis for this mapping with
# extract_enable = "yes" and extract_reset = "no", but the check does not rely on it):
#   - its CE pin must carry a signal (not tied to 1), and
#   - no start point of its CE logic (the schedule, in_tvalid, reset) may also be a start point of its D logic,
#     except registers the RTL marks ff_mcp_stable = "yes" (fpr_butterfly's mode: it only changes while idle).
# A register that fails is not constrained (its paths keep 1-cycle timing: correct, only slower) and is reported.
# A synchronous reset/set pin that carries logic is reported too; it keeps 1-cycle timing, which is safe.
#
# Usage (non-project flow), after synth_design or open_checkpoint of a synthesized design, before opt_design:
#     source <FalconFloat>/constraints/falconfloat_mcp.tcl
#     ff_apply_mcp                      ;# every FalconFloat multicycle register in the design
#     ff_apply_mcp u_core/u_fma0        ;# only those under this instance (hierarchical name)
# Project flow: call it from a Tcl file added to the constraints as unmanaged Tcl (read_xdc -unmanaged), or from a
# tcl.pre script of opt_design. Run it on the synthesized netlist: later steps (opt_design, phys_opt_design) keep
# the constraints on the same pins.
#
# Returns the number of registers constrained; ::ff_mcp_skipped is the number checked and left at 1 cycle. Use
# report_exceptions to see the constraints.
#
# The unit's source must still follow the input rules (hold the data while in_tvalid & ~in_tready).

proc ff_mcp_starts {pins} {
  # start points (cells, or ports) of the logic into the given pins, without the registers marked ff_mcp_stable
  # (in the RTL: they only change while the unit is idle, so they may feed both a load and its data)
  set s [all_fanin -quiet -flat -startpoints_only $pins]
  set all [lsort -unique [concat [get_cells -quiet -of_objects [get_pins -quiet $s]] [get_ports -quiet $s]]]
  set out {}
  foreach x $all {
    if {[lsearch -exact $::ff_mcp_stable_cells $x] < 0} { lappend out $x }
  }
  return $out
}

proc ff_mcp_bad {cells} {
  # the cells among $cells whose CE is tied off or shares a start point with their D logic
  set bad {}
  foreach c $cells {
    set ce [get_pins -quiet $c/CE]
    if {[llength $ce] == 0 || [get_property TYPE [get_nets -quiet -of_objects $ce]] in {POWER GROUND}} {
      lappend bad $c
      continue
    }
    set ctl [ff_mcp_starts $ce]
    set dat [ff_mcp_starts [get_pins $c/D]]
    foreach x $dat {
      if {[lsearch -exact $ctl $x] >= 0} { lappend bad $c; break }
    }
  }
  return $bad
}

proc ff_apply_mcp {{scope ""}} {
  set ::ff_mcp_skipped 0
  set ::ff_mcp_stable_cells [get_cells -hierarchical -quiet -filter {ff_mcp_stable == yes}]
  set filter {IS_SEQUENTIAL && ff_mcp > 1}
  if {$scope ne ""} {
    set scope [string trimright $scope "/"]
    append filter " && NAME =~ $scope/*"
  }
  set cells [get_cells -hierarchical -quiet -filter $filter]
  if {[llength $cells] == 0} {
    puts "ff_apply_mcp: no registers with ff_mcp > 1[expr {$scope ne {} ? " under $scope" : ""}]; nothing to do"
    return 0
  }
  set by_n [dict create]
  foreach c $cells { dict lappend by_n [get_property ff_mcp $c] $c }
  set total 0
  foreach n [lsort -integer [dict keys $by_n]] {
    set regs [dict get $by_n $n]
    # Quick check on the whole group first; register by register only if it finds something.
    set ces [get_pins -quiet -of_objects $regs -filter {REF_PIN_NAME == CE}]
    set tied 0
    foreach p $ces {
      if {[get_property TYPE [get_nets -quiet -of_objects $p]] in {POWER GROUND}} { incr tied }
    }
    set bad {}
    if {$tied || [llength $ces] != [llength $regs]} {
      set bad [ff_mcp_bad $regs]
    } else {
      set ctl [ff_mcp_starts $ces]
      set dat [ff_mcp_starts [get_pins -of_objects $regs -filter {REF_PIN_NAME == D}]]
      set shared 0
      foreach x $dat {
        if {[lsearch -exact $ctl $x] >= 0} { set shared 1; break }
      }
      if {$shared} { set bad [ff_mcp_bad $regs] }
    }
    set good {}
    foreach c $regs {
      if {[lsearch -exact $bad $c] < 0} { lappend good $c }
    }
    if {[llength $bad]} {
      incr ::ff_mcp_skipped [llength $bad]
      puts "ff_apply_mcp: WARNING: [llength $bad] of the $n-cycle registers have their load inside the D logic (or no\
            clock enable); they keep 1-cycle timing. First: [lindex $bad 0]"
    }
    if {[llength $good]} {
      set pins [get_pins -of_objects $good -filter {REF_PIN_NAME == D}]
      set_multicycle_path $n -setup -to $pins
      set_multicycle_path [expr {$n - 1}] -hold -to $pins
      incr total [llength $good]
    }
    set sr 0
    foreach p [get_pins -quiet -of_objects $good -filter {REF_PIN_NAME == R || REF_PIN_NAME == S}] {
      if {[get_property TYPE [get_nets -quiet -of_objects $p]] ni {GROUND POWER}} { incr sr }
    }
    puts "ff_apply_mcp: $n-cycle paths into [llength $good] registers[expr {$sr ? " ($sr use their reset/set pin, which keeps 1-cycle timing)" : ""}]"
  }
  return $total
}
