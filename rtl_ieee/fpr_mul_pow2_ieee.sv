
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

// IEEE-754 version of fpr_mul_pow2 (see rtl_ieee/README.md for what is and is not supported).
// y = x * 2^n (scale_en = 1) or y = x (scale_en = 0), combinational (0 latency), and the input is
// brought into the form the IEEE units expect:
//   NaN (any payload, quiet or signaling) -> the canonical quiet NaN 0x7FF8_0000_0000_0000 (positive)
//   +/-Inf                                -> unchanged
//   +/-0 and subnormals (exponent 0)      -> +/-0 (subnormal inputs are read as zero, sign kept)
//   normal x, x * 2^n >= 2^1024           -> +/-Inf (overflow)
//   normal x, x * 2^n <  2^-1022          -> +/-0 (underflow, flushed to zero; no subnormal results)
//   otherwise                             -> x * 2^n, exact
// Unlike fpr_mul_pow2, an out-of-range result is not clamped: floor, ceil, trunc and round of the result
// follow from the IEEE value (+/-Inf saturates, +/-0 rounds to 0).
module fpr_mul_pow2_ieee (
  input  wire        [63:0] fpr_mul_pow2_in_tdata,
  input  wire               fpr_mul_pow2_scale_en,
  input  wire signed [11:0] fpr_mul_pow2_scale_n,
  output wire        [63:0] fpr_mul_pow2_out_tdata
);

  // ---------------- unpack ----------------
  wire               in1_sign;
  wire        [10:0] in1_exp;
  wire        [51:0] in1_mant;
  wire               in1_is_zero;     // exp = 0: zero or subnormal
  wire               in1_is_inf;
  wire               in1_is_nan;
  // ---------------- scale ----------------
  wire signed [13:0] exp_scaled;      // exp + n, -2048 .. 4093

  // ---------------- unpack ----------------
  assign in1_sign    = fpr_mul_pow2_in_tdata[63];
  assign in1_exp     = fpr_mul_pow2_in_tdata[62:52];
  assign in1_mant    = fpr_mul_pow2_in_tdata[51:0];
  assign in1_is_zero = (in1_exp == 11'd0);
  assign in1_is_inf  = (in1_exp == 11'h7FF) && (in1_mant == 52'd0);
  assign in1_is_nan  = (in1_exp == 11'h7FF) && (in1_mant != 52'd0);

  // ---------------- scale ----------------
  assign exp_scaled = $signed({3'b000, in1_exp}) +
                      (fpr_mul_pow2_scale_en ? {{2{fpr_mul_pow2_scale_n[11]}}, fpr_mul_pow2_scale_n} : 14'sd0);

  assign fpr_mul_pow2_out_tdata = in1_is_nan               ? 64'h7FF8_0000_0000_0000 :
                                  in1_is_inf               ? fpr_mul_pow2_in_tdata :
                                  in1_is_zero              ? {in1_sign, 63'd0} :
                                  (exp_scaled > 14'sd2046) ? {in1_sign, 11'h7FF, 52'd0} :
                                  (exp_scaled < 14'sd1)    ? {in1_sign, 63'd0} :
                                                             {in1_sign, exp_scaled[10:0], in1_mant};

endmodule
