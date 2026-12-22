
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

// IEEE-754 version of fpr_round (see rtl_ieee/README.md for what is and is not supported): x rounded to nearest, ties to even, as a signed int64, 1-cycle latency.
// fpr_mul_pow2_ieee scales the input (when fpr_round_in_scale_en = 1) and brings it into IEEE form, then
// rtl/fpr_round.sv converts it with its own scaling off:
//   NaN           -> 0x7FFF_FFFF_FFFF_FFFF
//   +Inf          -> 0x7FFF_FFFF_FFFF_FFFF,  -Inf -> 0x8000_0000_0000_0000
//   |y| >= 2^63   -> saturates by sign, as in fpr_round
//   subnormal x   -> read as +/-0, so the result is 0
// Scaling: y = x * 2^n with IEEE overflow (+/-Inf) and underflow (+/-0), see fpr_mul_pow2_ieee.
module fpr_round_ieee #(
  parameter DEBUG = 0
) (
  input  wire         clk,
  input  wire         rst_n,

  input  wire         fpr_round_in_tvalid,
  input  wire [63:0]  fpr_round_in_tdata,
  input  wire         fpr_round_in_scale_en,  // 1: the input is x * 2^n
  input  wire [11:0]  fpr_round_in_scale_n,   // n, signed

  output wire         fpr_round_out_tvalid,
  output wire [63:0]  fpr_round_out_tdata
);

  // ---------------- input in IEEE form ----------------
  wire [63:0] fpr_round_in_tdata_ieee;      // scaled, NaN canonical, subnormal -> 0

  // ---------------- input in IEEE form ----------------
  fpr_mul_pow2_ieee fpr_mul_pow2_ieee_inst (
    .fpr_mul_pow2_in_tdata  (fpr_round_in_tdata),
    .fpr_mul_pow2_scale_en  (fpr_round_in_scale_en),
    .fpr_mul_pow2_scale_n   (fpr_round_in_scale_n),
    .fpr_mul_pow2_out_tdata (fpr_round_in_tdata_ieee)
  );

  // ---------------- conversion (scaling off: the input is already scaled) ----------------
  fpr_round #(
    .DEBUG (DEBUG)
  ) fpr_round_inst (
    .clk                   (clk),
    .rst_n                 (rst_n),
    .fpr_round_in_tvalid   (fpr_round_in_tvalid),
    .fpr_round_in_tdata    (fpr_round_in_tdata_ieee),
    .fpr_round_in_scale_en (1'b0),
    .fpr_round_in_scale_n  (12'd0),
    .fpr_round_out_tvalid  (fpr_round_out_tvalid),
    .fpr_round_out_tdata   (fpr_round_out_tdata)
  );

endmodule
