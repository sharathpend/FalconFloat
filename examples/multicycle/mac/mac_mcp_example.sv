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

// Example: fpr_mac with its multicycle options, as a dot-product engine: acc <= a * b + acc.
//
// REG_STAGES = 2, MUL_CYCLES = 2, ADD_CYCLES = 2: the multiply stage and the add stage each get 2 clock periods.
// The accumulator feeds back into the add, so the next term can only start once the new sum is in the
// accumulator: one term every MUL_CYCLES + ADD_CYCLES = 4 cycles (MODULE_INTERFACES.md, table of the multicycle
// options). The unit handles this itself with in_tready; the design around it only has to keep its input stable
// while in_tvalid & ~in_tready (here: the one-entry source register src_*, as in the FMA example).
//
// Start every sum with s_clear = 1 on its first term (acc <= a * b, the old acc is ignored). This matters more with
// the multicycle options: the accumulator is a multicycle register, which has no reset, so after a reset it keeps
// whatever it held. s_last marks the last term; m_valid is 1 for one cycle with the finished sum in m_data.
//
// Constraints: as for the FMA example, after synthesis
//     source constraints/falconfloat_mcp.tcl
//     ff_apply_mcp u_mac
// constrains the multiply-stage and accumulator registers (ff_mcp = 2) with 2 cycles each.
module mac_mcp_example #(
  parameter FUSED      = 0,  // 0: each term is fpr_add(fpr_mul(a, b), acc), bit-exact with FALCON
  parameter MUL_CYCLES = 2,
  parameter ADD_CYCLES = 2
) (
  input  wire         clk,
  input  wire         rst_n,

  input  wire         s_valid,
  output wire         s_ready,
  input  wire [63:0]  s_a,
  input  wire [63:0]  s_b,
  input  wire         s_clear,  // first term of a sum
  input  wire         s_last,   // last term of a sum

  output reg          m_valid,  // one cycle per finished sum
  output reg  [63:0]  m_data
);

  // ---- source register
  reg         src_valid;
  reg  [63:0] src_a, src_b;
  reg         src_clear, src_last;
  wire        mac_tready;

  assign s_ready = ~src_valid | mac_tready;

  always @(posedge clk) begin
    if (~rst_n)       src_valid <= 1'b0;
    else if (s_ready) src_valid <= s_valid;
  end
  always @(posedge clk) begin
    if (s_ready & s_valid) begin
      src_a     <= s_a;
      src_b     <= s_b;
      src_clear <= s_clear;
      src_last  <= s_last;
    end
  end

  // ---- the unit
  wire        mac_out_tvalid;
  wire [63:0] mac_out_tdata;

  fpr_mac #(
    .FUSED         (FUSED),
    .REG_STAGES    (2),
    .INTERNAL_MULT (1),
    .MUL_CYCLES    (MUL_CYCLES),
    .ADD_CYCLES    (ADD_CYCLES)
  ) u_mac (
    .clk                  (clk),
    .rst_n                (rst_n),
    .fpr_mac_in_tvalid    (src_valid),
    .fpr_mac_in_tready    (mac_tready),
    .fpr_mac_in1_tdata    (src_a),
    .fpr_mac_in2_tdata    (src_b),
    .fpr_mac_op           (2'b00),
    .fpr_mac_in_acc_clear (src_clear),
    .uint64_mult_in1      (),
    .uint64_mult_in2      (),
    .uint64_mult_result   (128'd0),
    .fpr_mac_out_tvalid   (mac_out_tvalid),
    .fpr_mac_out_tdata    (mac_out_tdata)
  );

  // ---- which accumulator update is the last term of its sum: a small FIFO of s_last flags, in order. At most
  // 2 terms are in flight (one in each stage), so 4 entries are plenty.
  reg  [3:0] last_fifo;
  reg  [1:0] wr_ptr, rd_ptr;
  wire       accept = src_valid & mac_tready;

  always @(posedge clk) begin
    if (~rst_n) begin
      wr_ptr  <= 2'd0;
      rd_ptr  <= 2'd0;
      m_valid <= 1'b0;
    end else begin
      if (accept) begin
        last_fifo[wr_ptr] <= src_last;
        wr_ptr            <= wr_ptr + 2'd1;
      end
      m_valid <= mac_out_tvalid & last_fifo[rd_ptr];
      if (mac_out_tvalid) rd_ptr <= rd_ptr + 2'd1;
    end
    if (mac_out_tvalid & last_fifo[rd_ptr]) m_data <= mac_out_tdata;
  end

endmodule
