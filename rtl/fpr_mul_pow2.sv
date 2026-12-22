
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

// x * 2^n, combinational (0 latency): only the exponent changes, so the result is
// exact whenever it is a normal number. Built into the floor, ceil, round and trunc
// modules and fpr_to_int (their *_in_scale_en / *_in_scale_n inputs), e.g. for
// floor(x * 2^63) in FALCON's ApproxExp.
//   scale_en = 0: y = x.
//   scale_en = 1: y = x * 2^n, n signed (-2048..2047).
// +/-0, subnormals, Inf and NaN pass through unchanged. If x * 2^n leaves the normal
// range, the exponent is clamped: to 2046 on overflow (|y| >= 2^1023, so any int64
// conversion still saturates correctly) and to 1 on underflow (|y| = 1.m * 2^-1022,
// so floor / ceil / trunc / round still give the right integer). The clamped value
// itself is then not x * 2^n.
module fpr_mul_pow2 (
  input  wire        [63:0] fpr_mul_pow2_in_tdata,
  input  wire               fpr_mul_pow2_scale_en,
  input  wire signed [11:0] fpr_mul_pow2_scale_n,
  output wire        [63:0] fpr_mul_pow2_out_tdata
);

  wire               in1_sign;
  wire        [10:0] in1_exp;
  wire        [51:0] in1_mant;
  wire               in1_is_special;  // exp = 0 (zero, subnormal) or 2047 (Inf, NaN)
  wire signed [13:0] exp_scaled;      // exp + n, can be < 1 or > 2046
  wire        [10:0] exp_out;

  assign in1_sign       = fpr_mul_pow2_in_tdata[63];
  assign in1_exp        = fpr_mul_pow2_in_tdata[62:52];
  assign in1_mant       = fpr_mul_pow2_in_tdata[51:0];
  assign in1_is_special = (in1_exp == 11'd0) || (in1_exp == 11'h7FF);

  assign exp_scaled = $signed({3'b000, in1_exp}) + {{2{fpr_mul_pow2_scale_n[11]}}, fpr_mul_pow2_scale_n};
  assign exp_out    = (exp_scaled > 14'sd2046) ? 11'd2046 :
                      (exp_scaled < 14'sd1)    ? 11'd1    :
                                                 exp_scaled[10:0];

  assign fpr_mul_pow2_out_tdata = (~fpr_mul_pow2_scale_en | in1_is_special) ? fpr_mul_pow2_in_tdata :
                                                                              {in1_sign, exp_out, in1_mant};

endmodule
