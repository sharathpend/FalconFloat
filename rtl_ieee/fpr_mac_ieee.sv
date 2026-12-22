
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

// IEEE-754 version of rtl/fpr_mac.sv (see rtl_ieee/README.md): fpr_fma is replaced by fpr_fma_ieee, nothing
// else changes. The description below is the one of the original module.

// Accumulating multiply-add built on fpr_fma:
//   acc <= (+/-)(a * b) + (+/-)acc      op[1] negates a * b, op[0] negates acc
//   acc_clear = 1 starts a new sum:  acc <= (+/-)(a * b)
// The accumulator is the fpr_fma output register (fpr_mac_out_tdata).
// FUSED, REG_STAGES and INTERNAL_MULT are passed to fpr_fma.
// REG_STAGES = 1: one input per cycle.
// REG_STAGES = 2: the result feeds back into the next input, so in_tready drops for
//                 the cycle after each accepted input (one input every 2 cycles).
// An input is accepted when in_tvalid & in_tready.
//
// Multicycle options (MODULE_INTERFACES.md, constraints/falconfloat_mcp.tcl), passed to fpr_fma; 1 = normal:
//   REG_STAGES = 1: FMA_CYCLES = F. One accumulate every F cycles, latency F.
//   REG_STAGES = 2: MUL_CYCLES = D, ADD_CYCLES = E. The next step needs the new sum before its multiply stage
//                   (c is registered with the product), so one accumulate every D + E cycles, latency D + E.
// The source must hold its data while in_tvalid & ~in_tready (AXI-stream).
module fpr_mac_ieee #(
  parameter DEBUG         = 0,
  parameter FUSED         = 1,
  parameter REG_STAGES    = 1,
  parameter INTERNAL_MULT = 0,
  parameter FMA_CYCLES    = 1, // multicycle options, see above
  parameter MUL_CYCLES    = 1,
  parameter ADD_CYCLES    = 1
) (
  input  wire         clk,
  input  wire         rst_n,

  input  wire         fpr_mac_in_tvalid,
  output wire         fpr_mac_in_tready,
  input  wire [63:0]  fpr_mac_in1_tdata,    // a
  input  wire [63:0]  fpr_mac_in2_tdata,    // b
  input  wire [1:0]   fpr_mac_op,           // [1]: negate a * b, [0]: negate acc
  input  wire         fpr_mac_in_acc_clear, // 1: ignore acc, acc <= (+/-)(a * b)

  // to-from shared multiplier
  output wire [63:0]  uint64_mult_in1,
  output wire [63:0]  uint64_mult_in2,
  input  wire [127:0] uint64_mult_result,

  output wire         fpr_mac_out_tvalid,
  output wire [63:0]  fpr_mac_out_tdata     // accumulator
);

  wire        accept;
  wire [63:0] acc;
  wire [63:0] addend;

  `ifdef FPGA_DESIGN
    (* dont_touch = "true" *) reg busy_reg = 0;
  `else
    (* dont_touch = "true" *) reg busy_reg;
  `endif

  localparam MCP = (REG_STAGES == 2) ? ((MUL_CYCLES > 1) || (ADD_CYCLES > 1)) : (FMA_CYCLES > 1);

  wire fma_in_tvalid;
  wire fma_in_tready;
  wire fma_out_tvalid;
  wire allow;                         // multicycle, REG_STAGES = 2: the accumulator holds the last sum

  generate
    if (MCP) begin : gen_mcp
      // busy_reg: an accepted step whose sum is not in the accumulator yet. Its result is loaded at the edge
      // before fma_out_tvalid, so the next step's window starts in the fma_out_tvalid cycle.
      assign allow             = (REG_STAGES == 1) | ~busy_reg | fma_out_tvalid;
      assign fma_in_tvalid     = fpr_mac_in_tvalid & allow;
      assign fpr_mac_in_tready = fma_in_tready & allow;
    end else begin : gen_no_mcp
      assign allow             = 1'b1;
      assign fma_in_tvalid     = accept;
      assign fpr_mac_in_tready = (REG_STAGES == 2) ? ~busy_reg : 1'b1;
    end
  endgenerate
  assign accept = fpr_mac_in_tvalid & fpr_mac_in_tready;

  // Cleared accumulator = -0 after op[0], since x + (-0) = x for every x, including -0.
  assign addend = fpr_mac_in_acc_clear ? {~fpr_mac_op[0], 63'd0} : acc;

  fpr_fma_ieee #(
    .DEBUG         (DEBUG),
    .FUSED         (FUSED),
    .REG_STAGES    (REG_STAGES),
    .INTERNAL_MULT (INTERNAL_MULT),
    .FMA_CYCLES    (FMA_CYCLES),
    .MUL_CYCLES    (MUL_CYCLES),
    .ADD_CYCLES    (ADD_CYCLES)
  ) fpr_fma_ieee_inst (
    .clk                (clk),
    .rst_n              (rst_n),

    .fpr_fma_in_tvalid  (fma_in_tvalid),
    .fpr_fma_in_tready  (fma_in_tready),
    .fpr_fma_in1_tdata  (fpr_mac_in1_tdata),
    .fpr_fma_in2_tdata  (fpr_mac_in2_tdata),
    .fpr_fma_in3_tdata  (addend),
    .fpr_fma_op         (fpr_mac_op),

    .uint64_mult_in1    (uint64_mult_in1),
    .uint64_mult_in2    (uint64_mult_in2),
    .uint64_mult_result (uint64_mult_result),
    .fpr_fma_ext_ld_b   (1'b0),

    .fpr_fma_out_tvalid (fma_out_tvalid),
    .fpr_fma_out_tdata  (acc)
  );

  always@ (posedge clk) begin
    if (~rst_n) begin
      busy_reg <= 1'b0;
    end else begin
      if (MCP)
        busy_reg <= (REG_STAGES == 2) & (accept | (busy_reg & ~fma_out_tvalid));
      else
        busy_reg <= (REG_STAGES == 2) & accept;
    end
  end

  assign fpr_mac_out_tvalid = fma_out_tvalid;
  assign fpr_mac_out_tdata  = acc;

endmodule
