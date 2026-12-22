/*
Disclaimer: This project is provided "AS IS" without warranty for personal,
educational, and research use. See the LICENSE file for the full terms and
restrictions, including non-commercial use conditions.
Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).
*/

/*
Designer: Sharath Pendyala
*/

`include "defines.vh"

// Example: fpr_fma with its multicycle option, out = (+/-)(a * b) + (+/-)c.
//
// REG_STAGES = 1 and FMA_CYCLES = 2: the whole multiply-add (input -> output register) gets 2 clock periods, with
// no register in between. (REG_STAGES = 2 with MUL_CYCLES / ADD_CYCLES works the same way, per stage.)
//
// Unlike the basic units, fpr_fma runs its own schedule (rtl/fpr_mcp_ctrl.sv); all the design around it has to do is
// follow the AXI-stream rule on the input side: keep the input data stable while in_tvalid & ~in_tready. The unit
// keeps in_tready at 0 until the input has been presented for FMA_CYCLES cycles, which is what gives the paths from
// the source registers their 2 periods. Here the source is a one-entry input register (src_*), loaded from the
// s_* ports whenever it is empty or its entry is being accepted, so it never changes while it waits.
//
// The output side needs nothing: out_tvalid is 1 for exactly one cycle per result, and out_tdata holds the result
// until the next one. Throughput: one input every FMA_CYCLES cycles; latency FMA_CYCLES cycles from the first
// cycle the input is presented.
//
// Constraints: the multicycle registers carry the RTL attribute ff_mcp = 2. After synthesis,
//     source constraints/falconfloat_mcp.tcl
//     ff_apply_mcp u_fma
// turns them into set_multicycle_path 2 -setup / 1 -hold on their D pins (vivado/build_nonproject.tcl and
// vivado/build_project.tcl show both flows). The numbers come from the parameters, so nothing to keep in sync.
module fma_mcp_example #(
  parameter FUSED      = 0,  // 0: bit-exact with FALCON's fpr_add(fpr_mul(a, b), c)
  parameter FMA_CYCLES = 2
) (
  input  wire         clk,
  input  wire         rst_n,

  input  wire         s_valid,
  output wire         s_ready,
  input  wire [63:0]  s_a,
  input  wire [63:0]  s_b,
  input  wire [63:0]  s_c,
  input  wire [1:0]   s_op,     // [1]: negate a * b, [0]: negate c

  output reg          m_valid,
  output reg  [63:0]  m_data
);

  // ---- source register: holds its entry until the unit accepts it
  reg         src_valid;
  reg  [63:0] src_a, src_b, src_c;
  reg  [1:0]  src_op;
  wire        fma_tready;

  assign s_ready = ~src_valid | fma_tready;   // empty, or the entry leaves at this edge

  always @(posedge clk) begin
    if (~rst_n)       src_valid <= 1'b0;
    else if (s_ready) src_valid <= s_valid;
  end
  always @(posedge clk) begin
    if (s_ready & s_valid) begin            // data loads only together with a new entry
      src_a  <= s_a;
      src_b  <= s_b;
      src_c  <= s_c;
      src_op <= s_op;
    end
  end

  // ---- the unit
  wire        fma_out_tvalid;
  wire [63:0] fma_out_tdata;

  fpr_fma #(
    .FUSED         (FUSED),
    .REG_STAGES    (1),
    .INTERNAL_MULT (1),          // own multiplier: a shared one would have to stay unchanged for FMA_CYCLES too
    .FMA_CYCLES    (FMA_CYCLES)
  ) u_fma (
    .clk                (clk),
    .rst_n              (rst_n),
    .fpr_fma_in_tvalid  (src_valid),
    .fpr_fma_in_tready  (fma_tready),
    .fpr_fma_in1_tdata  (src_a),
    .fpr_fma_in2_tdata  (src_b),
    .fpr_fma_in3_tdata  (src_c),
    .fpr_fma_op         (src_op),
    .uint64_mult_in1    (),
    .uint64_mult_in2    (),
    .uint64_mult_result (128'd0),
    .fpr_fma_ext_ld_b   (1'b0),
    .fpr_fma_out_tvalid (fma_out_tvalid),
    .fpr_fma_out_tdata  (fma_out_tdata)
  );

  // ---- output register (a normal 1-cycle path from the unit's output register)
  always @(posedge clk) begin
    if (~rst_n) m_valid <= 1'b0;
    else        m_valid <= fma_out_tvalid;
    if (fma_out_tvalid) m_data <= fma_out_tdata;
  end

endmodule
