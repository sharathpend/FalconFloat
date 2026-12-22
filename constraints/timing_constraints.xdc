# Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
# AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

# reg_reg works for xilinx FPGAs. For other devices, you need to check the netlist once.
# The registers have dont touch on them, so find them in your netlist and add them here.
# -filter {IS_SEQUENTIAL} keeps only the registers: Vivado also names some carry/LUT cells that feed a register
# after it (e.g. fpr_add_out_tdata_reg_reg[63]_i_12), and those are not valid endpoints.
# N-cycle paths: use N for -setup and N-1 for -hold (N = 2 below). Rules for the inputs: MODULE_INTERFACES.md.
# WARNING: the patterns match every instance of the unit in the design, including the ones inside fpr_top, fpr_butterfly,
# fpr_mac, fpr_mul_top and fpr_fma_top (fpr_top and fpr_butterfly contain fpr_add, fpr_mul, fpr_fma, ...). Those
# wrappers feed their units every cycle, so if you use one of them, put its instance path in front of the pattern
# (e.g. get_cells -hierarchical -filter {IS_SEQUENTIAL} my_add_inst/fpr_add_out_tdata_reg_reg*) instead of
# relaxing every copy.

# Multicycle path constraints for fpr_mul
# set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_mul_out_tdata_reg_reg*]
# set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_mul_out_tdata_reg_reg*]
# set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_mul_out_tvalid_reg_reg*]
# set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_mul_out_tvalid_reg_reg*]

# Multicycle path constraints for uint64_mul
# set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} uint64_mul_out_tdata_reg_reg*]
# set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} uint64_mul_out_tdata_reg_reg*]
# set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} uint64_mul_out_tvalid_reg_reg*]
# set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} uint64_mul_out_tvalid_reg_reg*]

# Multicycle path constraints for int64_mul
# set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} int64_mul_out_tdata_reg_reg*]
# set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} int64_mul_out_tdata_reg_reg*]
# set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} int64_mul_out_tvalid_reg_reg*]
# set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} int64_mul_out_tvalid_reg_reg*]

# Multicycle path constraints for fpr_add
#set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_add_out_tdata_reg_reg*]
#set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_add_out_tdata_reg_reg*]
#set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_add_out_tvalid_reg_reg*]
#set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_add_out_tvalid_reg_reg*]

# Multicycle path constraints for fpr_floor
#set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_floor_out_tdata_reg_reg*]
#set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_floor_out_tdata_reg_reg*]
#set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_floor_out_tvalid_reg_reg*]
#set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_floor_out_tvalid_reg_reg*]

# Multicycle path constraints for int2fpr
#set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} int2fpr_out_tdata_reg_reg*]
#set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} int2fpr_out_tdata_reg_reg*]
#set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} int2fpr_out_tvalid_reg_reg*]
#set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} int2fpr_out_tvalid_reg_reg*]

# Multicycle path constraints for fpr_ceil
# set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_ceil_out_tdata_reg_reg*]
# set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_ceil_out_tdata_reg_reg*]
# set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_ceil_out_tvalid_reg_reg*]
# set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_ceil_out_tvalid_reg_reg*]

# Multicycle path constraints for fpr_round
# set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_round_out_tdata_reg_reg*]
# set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_round_out_tdata_reg_reg*]
# set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_round_out_tvalid_reg_reg*]
# set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_round_out_tvalid_reg_reg*]

# Multicycle path constraints for fpr_trunc
# set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_trunc_out_tdata_reg_reg*]
# set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_trunc_out_tdata_reg_reg*]
# set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_trunc_out_tvalid_reg_reg*]
# set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_trunc_out_tvalid_reg_reg*]

# Multicycle path constraints for fpr_floor_and_residue (also needed for fpr_floor_int_fpr_and_residue, which contains it)
# set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_floor_and_residue_out_floor_reg_reg*]
# set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_floor_and_residue_out_floor_reg_reg*]
# set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_floor_and_residue_out_residue_reg_reg*]
# set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_floor_and_residue_out_residue_reg_reg*]
# set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_floor_and_residue_out_tvalid_reg_reg*]
# set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_floor_and_residue_out_tvalid_reg_reg*]

# Multicycle path constraints for fpr_floor_int_fpr_and_residue (add the fpr_floor_and_residue lines too)
# set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_floor_int_fpr_and_residue_out_floor_fpr_reg_reg*]
# set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_floor_int_fpr_and_residue_out_floor_fpr_reg_reg*]

# Multicycle path constraints for fpr_ceil_and_residue (also needed for fpr_ceil_int_fpr_and_residue, which contains it)
# set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_ceil_and_residue_out_ceil_reg_reg*]
# set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_ceil_and_residue_out_ceil_reg_reg*]
# set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_ceil_and_residue_out_residue_reg_reg*]
# set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_ceil_and_residue_out_residue_reg_reg*]
# set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_ceil_and_residue_out_tvalid_reg_reg*]
# set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_ceil_and_residue_out_tvalid_reg_reg*]

# Multicycle path constraints for fpr_ceil_int_fpr_and_residue (add the fpr_ceil_and_residue lines too)
# set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_ceil_int_fpr_and_residue_out_ceil_fpr_reg_reg*]
# set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_ceil_int_fpr_and_residue_out_ceil_fpr_reg_reg*]

# Multicycle path constraints for fpr_to_int
# set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_to_int_out_int_reg_reg*]
# set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_to_int_out_int_reg_reg*]
# set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_to_int_out_fpr_reg_reg*]
# set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_to_int_out_fpr_reg_reg*]
# set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_to_int_out_residue_reg_reg*]
# set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_to_int_out_residue_reg_reg*]
# set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_to_int_out_tvalid_reg_reg*]
# set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_to_int_out_tvalid_reg_reg*]

# Multicycle path constraints for fpr_fma and fpr_fma_top, REG_STAGES = 1 ONLY
# With REG_STAGES = 2 these registers end a pipeline stage, not the input path: do not use these lines then.
# set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_fma_out_tdata_reg_reg*]
# set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_fma_out_tdata_reg_reg*]
# set_multicycle_path 2 -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_fma_out_tvalid_reg_reg*]
# set_multicycle_path 1 -hold -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} fpr_fma_out_tvalid_reg_reg*]

# Not for: fpr_mac, fpr_butterfly, fpr_div, fpr_inv, fpr_sqrt, fpr_div_sqrt, fpr_top (registers inside or feedback),
# or fpr_fma with REG_STAGES = 2. See MODULE_INTERFACES.md.
