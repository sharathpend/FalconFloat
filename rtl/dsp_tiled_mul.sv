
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

// Unsigned N x N -> 2N multiplier tiled for the DSP48E2, combinational (0 latency).
// A DSP48E2 multiplies 27 x 18 bits signed, i.e. TA = 26 by TB = 17 bits unsigned. a is cut into TA-bit chunks and
// b into TB-bit chunks; every chunk pair is one DSP-sized product (use_dsp = "yes"), and the products are added
// in place:  a * b = sum over i, j of (a_i * b_j) << (i * TA + j * TB).
// A leftover chunk narrower than LUT_REM + 1 bits is not given DSPs of its own: its strip (a_rem * b, or
// a_main * b_rem) is built from LUTs (use_dsp = "no"). For N = 53 with the defaults (26 x 17, LUT_REM = 4):
// 53 = 2 x 26 + 1 and 53 = 3 x 17 + 2, so 2 x 3 = 6 DSP products, a 1 x 53 strip and a 52 x 2 strip in LUTs,
// instead of the 3 x 4 = 12 DSPs of a full tiling (LUT_REM = 0). For N = 64 the leftovers (12 and 13 bits) are
// wider than LUT_REM, so the tiling is 3 x 4 = 12 DSPs either way.
// Selected in defines.vh with DSP_TILED_MUL (DSP_TILED_ALL_DSP for LUT_REM = 0), see uint_mul_core.
`include "defines.vh"

module dsp_tiled_mul #(
  parameter N       = 53,
  parameter TA      = 26, // DSP A width, unsigned
  parameter TB      = 17, // DSP B width, unsigned
  parameter LUT_REM = 4   // leftover chunks of at most this many bits are multiplied in LUTs
) (
  input  wire [N-1:0]   a,
  input  wire [N-1:0]   b,
  output wire [2*N-1:0] p
);

  // ---------------- tiling ----------------
  localparam RA   = N % TA;                               // leftover bits of a
  localparam RB   = N % TB;                               // leftover bits of b
  localparam LA   = (RA != 0) && (RA <= LUT_REM);         // a's leftover goes to LUTs
  localparam LB   = (RB != 0) && (RB <= LUT_REM);         // b's leftover goes to LUTs
  localparam NA_D = LA ? N - RA : N;                      // bits of a on DSPs
  localparam NB_D = LB ? N - RB : N;                      // bits of b on DSPs
  localparam CA   = (NA_D + TA - 1) / TA;                 // DSP chunks of a
  localparam CB   = (NB_D + TB - 1) / TB;                 // DSP chunks of b

  // ---------------- products ----------------
  wire [CA*TA-1:0]       a_pad;                           // DSP part of a, zero extended to whole chunks
  wire [CB*TB-1:0]       b_pad;
  wire [TA+TB-1:0]       pp [0:CA*CB-1];                  // DSP products
  wire [2*N-1:0]         strip_a;                         // a's leftover * b (0 if none)
  wire [2*N-1:0]         strip_b;                         // a's DSP part * b's leftover (0 if none)
  reg  [2*N-1:0]         sum;
  integer                k;

  assign a_pad = {{(CA*TA-NA_D){1'b0}}, a[NA_D-1:0]};
  assign b_pad = {{(CB*TB-NB_D){1'b0}}, b[NB_D-1:0]};

  genvar i, j;
  generate
    for (i = 0; i < CA; i = i + 1) begin : gen_a
      for (j = 0; j < CB; j = j + 1) begin : gen_b
        (* use_dsp = "yes" *) wire [TA+TB-1:0] prod;
        assign prod          = a_pad[i*TA +: TA] * b_pad[j*TB +: TB];
        assign pp[i*CB + j]  = prod;
      end
    end

    // Leftover strips in LUTs. a = a_hi * 2^NA_D + a_lo, b = b_hi * 2^NB_D + b_lo:
    //   a * b = a_lo * b_lo (DSPs) + a_hi * b * 2^NA_D + a_lo * b_hi * 2^NB_D
    if (LA) begin : gen_strip_a
      (* use_dsp = "no" *) wire [RA+N-1:0] prod;
      assign prod    = a[N-1:NA_D] * b;
      assign strip_a = {{(N-RA){1'b0}}, prod} << NA_D;
    end else begin : gen_no_strip_a
      assign strip_a = {(2*N){1'b0}};
    end
    if (LB) begin : gen_strip_b
      (* use_dsp = "no" *) wire [NA_D+RB-1:0] prod;
      assign prod    = a[NA_D-1:0] * b[N-1:NB_D];
      assign strip_b = {{(2*N-NA_D-RB){1'b0}}, prod} << NB_D;
    end else begin : gen_no_strip_b
      assign strip_b = {(2*N){1'b0}};
    end
  endgenerate

  // ---------------- sum ----------------
  always@ (*) begin
    sum = strip_a + strip_b;
    for (k = 0; k < CA*CB; k = k + 1) begin
      sum = sum + ({{(2*N){1'b0}}, pp[k]} << ((k / CB) * TA + (k % CB) * TB));
    end
  end

  assign p = sum;

endmodule
