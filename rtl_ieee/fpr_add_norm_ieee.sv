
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

// IEEE-754 version of rtl/fpr_add_norm.sv (see rtl_ieee/README.md): normalize, round to nearest even and pack the
// adder result, with overflow to +/-Inf and underflow flushed to +/-0. The exponent is computed in 13 bits
// (signed) after rounding: >= 2047 overflows, <= 0 underflows (the rounded result is below 2^-1022).
// The description below is the one of the original module.
//
//
// sum layout (57 bits):  [56] carry  [55] hidden  [54:3] mantissa  [2] G  [1] R  [0] S
//
// One left shift handles every case:
//   carry out (effective add overflow)  -> shift 0, the old R|S fold into S
//   normal                               -> shift 1
//   cancellation (effective sub)         -> shift 2..56; this only happens when
//                                           the exponent gap was 0 or 1, so the
//                                           low bits are exact and nothing is lost
// After the shift the leading 1 is at bit 56, so the mantissa, G, R and S
// always sit at the same positions.
module fpr_add_norm_ieee #(
  parameter DEBUG = 0
) (
  input  wire [56:0] sum,
  input  wire [10:0] big_exp,
  input  wire        result_sign,
  input  wire        zero_sign,    // sign to use when the result is exactly zero
  output wire [63:0] result
);

  wire        sum_is_zero;
  wire [5:0]  lead_one_loc;
  wire [5:0]  lz;                  // leading zeros of the 57-bit sum
  wire [56:0] norm;

  wire [52:0] mant_truncated;      // hidden bit + 52-bit mantissa
  wire        guard_bit;
  wire        round_bit;
  wire        sticky_bit;
  wire        round_up;
  wire [53:0] mant_rounded;        // bit 53 = carry out of rounding
  wire        mant_round_ovf;

  wire signed [12:0] exp_wide;     // biased exponent with unbounded range
  wire        exp_ovf;
  wire        exp_unf;

  assign sum_is_zero = (sum == 57'd0);

  // Reuse the leading-one finder: pad the 57-bit sum to 64 bits at the bottom,
  // so bit 56 of sum maps to bit 63 of the finder input.
  leading_one_calc #(
    .DEBUG (DEBUG),
    .N (64),
    .N_BITS (6)
  ) leading_one_calc_inst (
    .loc_din  ({sum, 7'd0}),
    .loc_dout (lead_one_loc)
  );

  assign lz   = 6'd63 - lead_one_loc;
  assign norm = sum << lz;

  assign mant_truncated = norm[56:4];
  assign guard_bit      = norm[3];
  assign round_bit      = norm[2];
  assign sticky_bit     = |norm[1:0];

  // Round to nearest, ties to even
  assign round_up = guard_bit & (round_bit | sticky_bit | mant_truncated[0]);

  assign mant_rounded   = {1'b0, mant_truncated} + {53'd0, round_up};
  assign mant_round_ovf = mant_rounded[53];  // 1.111..1 + ulp = 10.000..0; mantissa field becomes 0

  // carry case (lz = 0) -> big_exp + 1, normal (lz = 1) -> big_exp, cancellation -> smaller (down to big_exp - 55).
  assign exp_wide = $signed({2'b00, big_exp}) + 13'sd1 - $signed({7'd0, lz}) + $signed({12'd0, mant_round_ovf});
  assign exp_ovf  = (exp_wide > 13'sd2046);
  assign exp_unf  = (exp_wide < 13'sd1);

  assign result = sum_is_zero ? {zero_sign, 63'd0} :          // exact zero (e.g. x + (-x))
                  exp_ovf     ? {result_sign, 11'h7FF, 52'd0} : // overflow -> +/-Inf
                  exp_unf     ? {result_sign, 63'd0} :          // underflow -> +/-0
                                {result_sign, exp_wide[10:0], mant_rounded[51:0]};

endmodule
