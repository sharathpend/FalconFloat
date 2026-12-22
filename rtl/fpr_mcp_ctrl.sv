/*
Disclaimer: This project is provided "AS IS" without warranty for personal,
educational, and research use. See the LICENSE file for the full terms and
restrictions, including non-commercial use conditions.
Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).
*/

`include "defines.vh"
// Load enables for a unit whose register stages are reached through multicycle paths (MCP).
//
// The unit has N_STAGES register stages. The path into the stage-k registers is given Ck clock cycles (C1..C4,
// set with set_multicycle_path Ck -setup / Ck-1 -hold; see constraints/falconfloat_mcp.tcl). For that to be safe,
// every register (and input) that starts such a path must keep its value for Ck cycles. This block makes it so,
// with a fixed schedule:
//   - an input is accepted (in_tready = 1) once it has been presented, unchanged, for C1 cycles: an AXI-stream
//     source holds its data while in_tvalid & ~in_tready, so no input register is needed;
//   - stage 1 loads at the accept edge (ld[0]), stage k loads C2 + ... + Ck cycles later (ld[k-1]);
//   - the next input is accepted at least P = max(C2..CN) cycles after the previous one, so every stage register
//     holds its value until the next stage has loaded from it.
// Latency C1 + ... + CN cycles from the first cycle the input is presented; one input every max(C1..CN) cycles.
// With every Ck = 1 this is a plain pipeline: in_tready = in_allow, ld[k] = accept delayed by k cycles.
//
// in_allow: an extra condition from the unit (fpr_mac: the accumulator is ready; fpr_butterfly: the mode matches).
//   The window only counts cycles with in_tvalid & in_allow, so the C1 cycles start when both are 1.
// busy: some stage load (or the output-valid cycle after the last one) is still to come.
// in_tready does not depend on in_tvalid.
module fpr_mcp_ctrl #(
  parameter N_STAGES = 2,      // 1..4
  parameter C1       = 1,      // cycles of each stage, 1..255
  parameter C2       = 1,
  parameter C3       = 1,
  parameter C4       = 1
) (
  input  wire                clk,
  input  wire                rst_n,
  input  wire                in_tvalid,
  input  wire                in_allow,
  output wire                in_tready,
  output wire                accept,
  output wire [N_STAGES-1:0] ld,
  output wire                busy
);

  localparam C2E = (N_STAGES >= 2) ? C2 : 1;
  localparam C3E = (N_STAGES >= 3) ? C3 : 1;
  localparam C4E = (N_STAGES >= 4) ? C4 : 1;
  localparam P   = (C2E > C3E) ? ((C2E > C4E) ? C2E : C4E) : ((C3E > C4E) ? C3E : C4E); // spacing between inputs
  localparam O2  = C2E;                    // offset of stage 2 load after the accept edge
  localparam O3  = O2 + C3E;
  localparam O4  = O3 + C4E;
  localparam OL  = (N_STAGES == 1) ? 0 : (N_STAGES == 2) ? O2 : (N_STAGES == 3) ? O3 : O4;
  localparam SRL = OL + 1;                 // accept delayed 1..OL+1 cycles (OL+1: the output-valid cycle)

  `ifdef FPGA_DESIGN
    (* dont_touch = "true" *) reg [7:0]     win_cnt = 0;  // cycles the current input has been presented
    (* dont_touch = "true" *) reg [7:0]     gap_cnt = 8'hFF; // cycles since the last accept
    (* dont_touch = "true" *) reg [SRL-1:0] acc_sr  = 0;  // acc_sr[j]: accept, j + 1 cycles ago
  `else
    (* dont_touch = "true" *) reg [7:0]     win_cnt;
    (* dont_touch = "true" *) reg [7:0]     gap_cnt;
    (* dont_touch = "true" *) reg [SRL-1:0] acc_sr;
  `endif

  assign in_tready = in_allow & (win_cnt >= C1 - 1) & (gap_cnt >= P - 1);
  assign accept    = in_tvalid & in_tready;
  assign busy      = |acc_sr;

  always@ (posedge clk) begin
    if (~rst_n) begin
      win_cnt <= 8'd0;
      gap_cnt <= 8'hFF;
      acc_sr  <= {SRL{1'b0}};
    end else begin
      if (accept | ~(in_tvalid & in_allow))
        win_cnt <= 8'd0;
      else if (win_cnt != 8'hFF)
        win_cnt <= win_cnt + 8'd1;
      if (accept)
        gap_cnt <= 8'd0;
      else if (gap_cnt != 8'hFF)
        gap_cnt <= gap_cnt + 8'd1;
      acc_sr <= (SRL == 1) ? accept : {acc_sr, accept};
    end
  end

  assign ld[0] = accept;
  generate
    if (N_STAGES >= 2) begin : gen_ld2
      assign ld[1] = acc_sr[O2-1];
    end
    if (N_STAGES >= 3) begin : gen_ld3
      assign ld[2] = acc_sr[O3-1];
    end
    if (N_STAGES >= 4) begin : gen_ld4
      assign ld[3] = acc_sr[O4-1];
    end
  endgenerate

endmodule
