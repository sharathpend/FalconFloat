# Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
# AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

# Multicycle constraints for basic_mcp_example (hand-written; see MODULE_INTERFACES.md, "Multicycle paths").
#
# Each unit gets N clock periods from its inputs to its output register:
#     set_multicycle_path N   -setup -to <the unit's output registers>
#     set_multicycle_path N-1 -hold  -to <the same registers>
# The numbers must match the parameters of basic_mcp_example (MUL_N = 3, ADD_N = 2, FLOOR_N = 2): the RTL only sets
# the schedule, these lines tell the timing tools about it. If you change a parameter, change its two lines here.
#
# The patterns start with the instance path (u_mul/, u_add/, u_floor/) and do not use -hierarchical, so only these
# three copies are relaxed, not every fpr_mul / fpr_add / fpr_floor in a larger design. If basic_mcp_example is
# itself instantiated, put its path in front (e.g. u_core/u_mul/...). -filter {IS_SEQUENTIAL} keeps only the
# registers (Vivado names some LUT and carry cells after the register they feed).
#
# Apply after synthesis: the register names (<name>_reg_reg[i]) exist only in the synthesized netlist.
#   Non-project: read_xdc basic_mcp_example.xdc after synth_design (vivado/build_nonproject.tcl does this).
#   Project:     add it to the constraints with USED_IN_SYNTHESIS false (vivado/build_project.tcl does this).
# Check with report_exceptions: each line must list its registers (64 data bits + the valid bit per unit).

# fpr_mul: 3 cycles
set_multicycle_path 3 -setup -to [get_cells -filter {IS_SEQUENTIAL} {u_mul/fpr_mul_out_tdata_reg_reg* u_mul/fpr_mul_out_tvalid_reg_reg*}]
set_multicycle_path 2 -hold  -to [get_cells -filter {IS_SEQUENTIAL} {u_mul/fpr_mul_out_tdata_reg_reg* u_mul/fpr_mul_out_tvalid_reg_reg*}]

# fpr_add: 2 cycles
set_multicycle_path 2 -setup -to [get_cells -filter {IS_SEQUENTIAL} {u_add/fpr_add_out_tdata_reg_reg* u_add/fpr_add_out_tvalid_reg_reg*}]
set_multicycle_path 1 -hold  -to [get_cells -filter {IS_SEQUENTIAL} {u_add/fpr_add_out_tdata_reg_reg* u_add/fpr_add_out_tvalid_reg_reg*}]

# fpr_floor: 2 cycles
set_multicycle_path 2 -setup -to [get_cells -filter {IS_SEQUENTIAL} {u_floor/fpr_floor_out_tdata_reg_reg* u_floor/fpr_floor_out_tvalid_reg_reg*}]
set_multicycle_path 1 -hold  -to [get_cells -filter {IS_SEQUENTIAL} {u_floor/fpr_floor_out_tdata_reg_reg* u_floor/fpr_floor_out_tvalid_reg_reg*}]
