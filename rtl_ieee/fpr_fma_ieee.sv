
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

// IEEE-754 version of rtl/fpr_fma.sv (see rtl_ieee/README.md). Same ports, parameters, latency and datapath, plus:
//   NaN input, 0 * Inf, Inf - Inf       -> canonical quiet NaN 0x7FF8_0000_0000_0000
//   Inf product or Inf c                -> that Inf
//   result overflow                     -> +/-Inf;  result below 2^-1022 -> +/-0 (flush to zero)
//   subnormal input (exponent 0)        -> read as +/-0
//   FUSED = 0: the rounded product itself overflows to +/-Inf or flushes to +/-0 first, as fpr_mul_ieee would,
//              so the result is bit-exact with fpr_add_ieee(fpr_mul_ieee(a, b), c).
// The special cases are found in stage A and travel with the operands; the result exponent is read as a signed
// 13-bit number to see overflow and underflow. The description below is the one of the original module.
// Multiply-add: out = (+/-)(a * b) + (+/-)c, round to nearest even.
//   op[1] = 1 negates a * b, op[0] = 1 negates c.
//
// FUSED = 1: single rounding of the exact a * b + c (IEEE fusedMultiplyAdd).
// FUSED = 0: a * b is rounded first, so the result is bit-exact with
//            fpr_add(fpr_mul(a, b), c), as in FALCON's reference code.
// REG_STAGES = 1: 1-cycle latency.
// REG_STAGES = 2: 2-cycle latency, extra register after the multiplier.
// INTERNAL_MULT = 0: the 53x53 product comes from a shared multiplier through the
//                    uint64_mult_* ports (see fpr_fma_top).
// INTERNAL_MULT = 1: standalone, the product is computed inside (uint_mul_core,
//                    N = 53). uint64_mult_result is ignored and can be tied to 0.
//
// Both operands are put in a 106-bit significand with the leading 1 at bit 105
// (the product exactly, c padded with zeros), then added like fpr_add with
// G/R/S bits and one normalize + round. Exponents are kept with a +2048 offset
// in 13 bits, so a product outside the double range is still handled when c
// brings the result back into range (FUSED = 1).
//
// Scope (matches FALCON's needs): inputs are zero or normal, the result is zero or
// normal. With FUSED = 0 the rounded product must also be zero or normal.
// An exponent of 0 on an input is treated as zero. Output data only updates on a
// valid input.
//
// Multicycle options (MODULE_INTERFACES.md, constraints/falconfloat_mcp.tcl). Each count is the number of
// clock cycles given to one register stage through set_multicycle_path; 1 = a normal 1-cycle path:
//   REG_STAGES = 1: FMA_CYCLES = F for the whole multiply-add. Latency F, one input every F cycles.
//   REG_STAGES = 2: MUL_CYCLES = D for the multiply stage, ADD_CYCLES = E for the add stage.
//                   Latency D + E, one input every max(D, E) cycles.
// With a count above 1, in_tready is 0 until the input has been presented for F (or D) cycles: the source must
// hold its data while in_tvalid & ~in_tready (AXI-stream), which gives the paths from it their F (or D) cycles.
// The registers that end a multicycle path carry the attribute ff_mcp = their count, which the Tcl helper reads.
// With INTERNAL_MULT = 0 the external multiplier must not change its inputs during the multiply window.
// EXT_LOAD = 1 (used by fpr_butterfly): no handshake; in_tvalid loads stage A (the output when REG_STAGES = 1)
// and ext_ld_b loads the output (REG_STAGES = 2); the counts only set the ff_mcp attributes.
module fpr_fma_ieee #(
  parameter DEBUG         = 0,
  parameter FUSED         = 1,
  parameter REG_STAGES    = 1,
  parameter INTERNAL_MULT = 0,
  parameter FMA_CYCLES    = 1, // REG_STAGES = 1: cycles for the whole multiply-add (multicycle path)
  parameter MUL_CYCLES    = 1, // REG_STAGES = 2: cycles for the multiply stage
  parameter ADD_CYCLES    = 1, // REG_STAGES = 2: cycles for the add stage
  parameter EXT_LOAD      = 0  // 1: register loads driven from outside (fpr_butterfly)
) (
  input  wire         clk,
  input  wire         rst_n,

  input  wire         fpr_fma_in_tvalid,
  output wire         fpr_fma_in_tready, // 1, unless FMA_CYCLES, MUL_CYCLES or ADD_CYCLES > 1
  input  wire [63:0]  fpr_fma_in1_tdata, // a
  input  wire [63:0]  fpr_fma_in2_tdata, // b
  input  wire [63:0]  fpr_fma_in3_tdata, // c
  input  wire [1:0]   fpr_fma_op,        // [1]: negate a * b, [0]: negate c

  // to-from shared multiplier
  output wire [63:0]  uint64_mult_in1,
  output wire [63:0]  uint64_mult_in2,
  input  wire [127:0] uint64_mult_result,

  input  wire         fpr_fma_ext_ld_b,  // EXT_LOAD = 1, REG_STAGES = 2 only: load the output. Tie to 0 otherwise.

  output wire         fpr_fma_out_tvalid,
  output wire [63:0]  fpr_fma_out_tdata
);

  // ---------------------------------------------------------------------------
  // Stage A: unpack and multiply
  // ---------------------------------------------------------------------------
  wire         a_sign, b_sign, c_sign;
  wire [10:0]  a_exp,  b_exp,  c_exp;
  wire [51:0]  a_mant, b_mant, c_mant;
  wire [52:0]  a_mant_extended, b_mant_extended;
  wire         a_is_zero, b_is_zero;
  wire         a_is_inf,  b_is_inf,  c_is_inf;
  wire         a_is_nan,  b_is_nan,  c_is_nan;
  wire         prod_ovf_unfused;      // FUSED = 0: the rounded product is >= 2^1024
  wire         prod_unf_unfused;      // FUSED = 0: the rounded product is < 2^-1022
  wire         prod_is_inf;           // the (rounded, for FUSED = 0) product is +/-Inf

  wire [105:0] prod_raw;              // {1.a} * {1.b}, in [2^104, 2^106)
  wire         prod_raw_msb;
  wire [12:0]  prod_exp_base;         // a_exp + b_exp - 1023, +2048 offset

  wire [105:0] prod_sig_fused;
  wire [12:0]  prod_exp_fused;

  wire [51:0]  prod_mant_truncated;   // FUSED = 0: product rounded like fpr_mul
  wire         prod_lsb_bit;
  wire         prod_guard_bit;
  wire         prod_sticky_bit;
  wire         prod_round_up;
  wire [53:0]  prod_mant_rounded;     // bit 53 = carry out of rounding
  wire [105:0] prod_sig_unfused;
  wire [12:0]  prod_exp_unfused;

  // Stage A outputs (_d), registered when REG_STAGES = 2
  wire [105:0] sa_prod_sig_d;
  wire [12:0]  sa_prod_exp_d;
  wire         sa_prod_sign_d;
  wire         sa_prod_is_zero_d;
  wire         sa_c_sign_d;
  wire         sa_spec_nan_d;         // the result is NaN
  wire         sa_spec_inf_d;         // the result is +/-Inf from an Inf operand or product
  wire         sa_spec_sign_d;        // its sign

  wire         sa_valid;
  wire [105:0] sa_prod_sig;           // leading 1 at bit 105 (0 if a * b = 0)
  wire [12:0]  sa_prod_exp;           // biased exponent of sa_prod_sig, +2048 offset
  wire         sa_prod_sign;
  wire         sa_prod_is_zero;
  wire         sa_c_sign;             // after op[0]
  wire [10:0]  sa_c_exp;
  wire [51:0]  sa_c_mant;
  wire         sa_c_is_zero;
  wire         sa_spec_nan;
  wire         sa_spec_inf;
  wire         sa_spec_sign;

  assign a_sign = fpr_fma_in1_tdata[63];
  assign a_exp  = fpr_fma_in1_tdata[62:52];
  assign a_mant = fpr_fma_in1_tdata[51:0];
  assign b_sign = fpr_fma_in2_tdata[63];
  assign b_exp  = fpr_fma_in2_tdata[62:52];
  assign b_mant = fpr_fma_in2_tdata[51:0];
  assign c_sign = fpr_fma_in3_tdata[63];
  assign c_exp  = fpr_fma_in3_tdata[62:52];
  assign c_mant = fpr_fma_in3_tdata[51:0];

  assign a_mant_extended = {1'b1, a_mant};
  assign b_mant_extended = {1'b1, b_mant};
  assign a_is_zero       = (a_exp == 11'd0);
  assign b_is_zero       = (b_exp == 11'd0);
  assign a_is_inf        = (a_exp == 11'h7FF) && (a_mant == 52'd0);
  assign b_is_inf        = (b_exp == 11'h7FF) && (b_mant == 52'd0);
  assign c_is_inf        = (c_exp == 11'h7FF) && (c_mant == 52'd0);
  assign a_is_nan        = (a_exp == 11'h7FF) && (a_mant != 52'd0);
  assign b_is_nan        = (b_exp == 11'h7FF) && (b_mant != 52'd0);
  assign c_is_nan        = (c_exp == 11'h7FF) && (c_mant != 52'd0);

  assign uint64_mult_in1 = {11'b0, a_mant_extended};
  assign uint64_mult_in2 = {11'b0, b_mant_extended};

  generate
    if (INTERNAL_MULT) begin : gen_internal_mult
      uint_mul_core #(
        .N (53)
      ) uint_mul_core_inst (
        .a (a_mant_extended),
        .b (b_mant_extended),
        .p (prod_raw)
      );
    end else begin : gen_shared_mult
      assign prod_raw = uint64_mult_result[105:0];
    end
  endgenerate

  assign prod_raw_msb  = prod_raw[105];
  assign prod_exp_base = {2'd0, a_exp} + {2'd0, b_exp} + 13'd1025; // - 1023 + 2048

  // Exact product, normalized to bit 105
  assign prod_sig_fused = prod_raw_msb ? prod_raw : {prod_raw[104:0], 1'b0};
  assign prod_exp_fused = prod_exp_base + {12'd0, prod_raw_msb};

  // Product rounded to 53 bits (same as fpr_mul)
  assign prod_mant_truncated = prod_raw_msb ? prod_raw[104:53] : prod_raw[103:52];
  assign prod_lsb_bit        = prod_mant_truncated[0];
  assign prod_guard_bit      = prod_raw_msb ? prod_raw[52]     : prod_raw[51];
  assign prod_sticky_bit     = prod_raw_msb ? |prod_raw[51:0]  : |prod_raw[50:0];
  assign prod_round_up       = prod_guard_bit & (prod_sticky_bit | prod_lsb_bit);
  assign prod_mant_rounded   = {2'b01, prod_mant_truncated} + {53'd0, prod_round_up};
  assign prod_sig_unfused    = prod_mant_rounded[53] ? {1'b1, 105'd0} : {prod_mant_rounded[52:0], 53'd0};
  assign prod_exp_unfused    = prod_exp_base + {12'd0, prod_raw_msb} + {12'd0, prod_mant_rounded[53]};

  // FUSED = 0: the rounded product's biased exponent is prod_exp_unfused - 2048 (offset), valid range 1..2046.
  assign prod_ovf_unfused = (prod_exp_unfused > 13'd4094);
  assign prod_unf_unfused = (prod_exp_unfused < 13'd2049);
  assign prod_is_inf      = a_is_inf | b_is_inf | ((FUSED == 0) & prod_ovf_unfused & ~a_is_zero & ~b_is_zero);

  assign sa_prod_is_zero_d = a_is_zero | b_is_zero | ((FUSED == 0) & prod_unf_unfused);
  assign sa_prod_sig_d     = sa_prod_is_zero_d ? 106'd0 : (FUSED ? prod_sig_fused : prod_sig_unfused);
  assign sa_prod_exp_d     = FUSED ? prod_exp_fused : prod_exp_unfused;
  assign sa_prod_sign_d    = a_sign ^ b_sign ^ fpr_fma_op[1];
  assign sa_c_sign_d       = c_sign ^ fpr_fma_op[0];

  // Special values: NaN operand, 0 * Inf, or an Inf product plus an Inf c of the other sign.
  assign sa_spec_nan_d  = a_is_nan | b_is_nan | c_is_nan | (a_is_inf & b_is_zero) | (a_is_zero & b_is_inf) |
                          (prod_is_inf & c_is_inf & (sa_prod_sign_d ^ sa_c_sign_d));
  assign sa_spec_inf_d  = prod_is_inf | c_is_inf;
  assign sa_spec_sign_d = prod_is_inf ? sa_prod_sign_d : sa_c_sign_d;

  // ---------------------------------------------------------------------------
  // Register loads: a_load = stage A registers (REG_STAGES = 2), b_load = output registers
  // ---------------------------------------------------------------------------
  localparam MCP   = (EXT_LOAD == 0) &&
                     ((REG_STAGES == 2) ? ((MUL_CYCLES > 1) || (ADD_CYCLES > 1)) : (FMA_CYCLES > 1));
  localparam MCP_A = (REG_STAGES == 2) ? MUL_CYCLES : 1;          // ff_mcp of the stage A registers
  localparam MCP_B = (REG_STAGES == 2) ? ADD_CYCLES : FMA_CYCLES; // ff_mcp of the output data register
  // A multicycle register (count > 1) is pure data: no reset, its load on the clock enable (direct_enable on the
  // load signal, extract_enable) and all data logic on D (extract_reset = "no"), so the multicycle constraint on
  // D covers exactly the data paths and the load keeps 1-cycle timing. constraints/falconfloat_mcp.tcl checks
  // this in the netlist and leaves any register that does not match at 1 cycle.
  localparam XR_A = (MCP_A > 1) ? "no" : "yes";
  localparam XR_B = (MCP_B > 1) ? "no" : "yes";
  localparam XE_A = "yes";
  localparam XE_B = "yes";
  localparam DE_A = (MCP_A > 1) ? "yes" : "no";
  localparam DE_B = (MCP_B > 1) ? "yes" : "no";
  localparam RST_A = (MCP_A == 1);  // data registers reset only without a multicycle window
  localparam RST_B = (MCP_B == 1);

  (* direct_enable = DE_A *) wire a_load;   // loads the stage A registers
  (* direct_enable = DE_B *) wire b_load;   // loads the output register

  generate
    if (MCP) begin : gen_mcp
      wire [REG_STAGES-1:0] ld;
      fpr_mcp_ctrl #(
        .N_STAGES (REG_STAGES),
        .C1       ((REG_STAGES == 2) ? MUL_CYCLES : FMA_CYCLES),
        .C2       (ADD_CYCLES)
      ) fpr_mcp_ctrl_inst (
        .clk       (clk),
        .rst_n     (rst_n),
        .in_tvalid (fpr_fma_in_tvalid),
        .in_allow  (1'b1),
        .in_tready (fpr_fma_in_tready),
        .accept    (),
        .ld        (ld),
        .busy      ()
      );
      assign a_load = ld[0];
      assign b_load = ld[REG_STAGES-1];
    end else begin : gen_no_mcp
      assign fpr_fma_in_tready = 1'b1;
      assign a_load            = fpr_fma_in_tvalid;
      assign b_load            = ((REG_STAGES == 2) && EXT_LOAD) ? fpr_fma_ext_ld_b : sa_valid;
    end
  endgenerate

  `ifndef SYNTHESIS
    initial begin
      if (((REG_STAGES == 1) && ((MUL_CYCLES != 1) || (ADD_CYCLES != 1))) ||
          ((REG_STAGES == 2) && (FMA_CYCLES != 1)))
        $error("fpr_fma: REG_STAGES = 1 uses FMA_CYCLES, REG_STAGES = 2 uses MUL_CYCLES and ADD_CYCLES; leave the others at 1");
    end
  `endif

  generate
    if (REG_STAGES == 2) begin : gen_stage_a_reg
      `ifdef FPGA_DESIGN
        (* dont_touch = "true" *) reg         sa_valid_reg = 0;
        (* dont_touch = "true", ff_mcp = MCP_A, extract_reset = XR_A, extract_enable = XE_A *) reg [105:0] sa_prod_sig_reg = 0;
        (* dont_touch = "true", ff_mcp = MCP_A, extract_reset = XR_A, extract_enable = XE_A *) reg [12:0]  sa_prod_exp_reg = 0;
        (* dont_touch = "true", ff_mcp = MCP_A, extract_reset = XR_A, extract_enable = XE_A *) reg         sa_prod_sign_reg = 0;
        (* dont_touch = "true", ff_mcp = MCP_A, extract_reset = XR_A, extract_enable = XE_A *) reg         sa_prod_is_zero_reg = 0;
        (* dont_touch = "true", ff_mcp = MCP_A, extract_reset = XR_A, extract_enable = XE_A *) reg [63:0]  sa_c_reg = 0;
        (* dont_touch = "true", ff_mcp = MCP_A, extract_reset = XR_A, extract_enable = XE_A *) reg [2:0]   sa_spec_reg = 0;
      `else
        (* dont_touch = "true" *) reg         sa_valid_reg;
        (* dont_touch = "true", ff_mcp = MCP_A, extract_reset = XR_A, extract_enable = XE_A *) reg [105:0] sa_prod_sig_reg;
        (* dont_touch = "true", ff_mcp = MCP_A, extract_reset = XR_A, extract_enable = XE_A *) reg [12:0]  sa_prod_exp_reg;
        (* dont_touch = "true", ff_mcp = MCP_A, extract_reset = XR_A, extract_enable = XE_A *) reg         sa_prod_sign_reg;
        (* dont_touch = "true", ff_mcp = MCP_A, extract_reset = XR_A, extract_enable = XE_A *) reg         sa_prod_is_zero_reg;
        (* dont_touch = "true", ff_mcp = MCP_A, extract_reset = XR_A, extract_enable = XE_A *) reg [63:0]  sa_c_reg;
        (* dont_touch = "true", ff_mcp = MCP_A, extract_reset = XR_A, extract_enable = XE_A *) reg [2:0]   sa_spec_reg;
      `endif

      always@ (posedge clk) begin
        if (~rst_n) begin
          sa_valid_reg        <= 1'b0;
        end else begin
          sa_valid_reg <= a_load;
        end
      end

      // Data: reset only without a multicycle window (a multicycle register is pure data: load on CE, data on D)
      always@ (posedge clk) begin
        if (RST_A && ~rst_n) begin
          sa_prod_sig_reg     <= 106'd0;
          sa_prod_exp_reg     <= 13'd0;
          sa_prod_sign_reg    <= 1'b0;
          sa_prod_is_zero_reg <= 1'b0;
          sa_c_reg            <= 64'd0;
          sa_spec_reg         <= 3'd0;
        end else if (a_load) begin
          sa_prod_sig_reg     <= sa_prod_sig_d;
          sa_prod_exp_reg     <= sa_prod_exp_d;
          sa_prod_sign_reg    <= sa_prod_sign_d;
          sa_prod_is_zero_reg <= sa_prod_is_zero_d;
          sa_c_reg            <= {sa_c_sign_d, c_exp, c_mant};
          sa_spec_reg         <= {sa_spec_nan_d, sa_spec_inf_d, sa_spec_sign_d};
        end
      end

      assign sa_valid        = sa_valid_reg;
      assign sa_prod_sig     = sa_prod_sig_reg;
      assign sa_prod_exp     = sa_prod_exp_reg;
      assign sa_prod_sign    = sa_prod_sign_reg;
      assign sa_prod_is_zero = sa_prod_is_zero_reg;
      assign sa_c_sign       = sa_c_reg[63];
      assign sa_c_exp        = sa_c_reg[62:52];
      assign sa_c_mant       = sa_c_reg[51:0];
      assign sa_spec_nan     = sa_spec_reg[2];
      assign sa_spec_inf     = sa_spec_reg[1];
      assign sa_spec_sign    = sa_spec_reg[0];
    end else begin : gen_stage_a_comb
      assign sa_valid        = fpr_fma_in_tvalid;
      assign sa_prod_sig     = sa_prod_sig_d;
      assign sa_prod_exp     = sa_prod_exp_d;
      assign sa_prod_sign    = sa_prod_sign_d;
      assign sa_prod_is_zero = sa_prod_is_zero_d;
      assign sa_c_sign       = sa_c_sign_d;
      assign sa_c_exp        = c_exp;
      assign sa_c_mant       = c_mant;
      assign sa_spec_nan     = sa_spec_nan_d;
      assign sa_spec_inf     = sa_spec_inf_d;
      assign sa_spec_sign    = sa_spec_sign_d;
    end
  endgenerate

  // ---------------------------------------------------------------------------
  // Stage B: align, add, normalize, round
  // ---------------------------------------------------------------------------
  wire [105:0] c_sig;
  wire [12:0]  c_exp_off;
  wire         swap;                  // 1 when |c| > |a * b|

  wire         big_sign,  small_sign;
  wire [12:0]  big_exp,   small_exp;
  wire [105:0] big_sig,   small_sig;

  wire         eff_sub;
  wire [12:0]  exp_diff;              // big_exp - small_exp, >= 0 unless small is zero

  // Significands with 3 extra low bits: {sig[105:0], G, R, S}
  wire [108:0] big_ext;
  wire [108:0] small_ext;
  wire [108:0] small_shifted;
  wire [108:0] shifted_out_mask;
  wire         sticky;
  wire [108:0] small_aligned;

  wire [109:0] sum;                   // bit 109 = carry out of an effective add
  wire         sum_is_zero;
  wire         both_zero;

  wire [6:0]   lead_one_loc;
  wire [127:0] sum_norm;              // leading 1 at bit 127
  wire [51:0]  mant_truncated;
  wire         guard_bit;
  wire         sticky_bit;
  wire         round_up;
  wire [52:0]  mant_rounded;          // bit 52 = carry out of rounding
  wire [12:0]  out_exp_full;          // biased exponent, signed: < 1 underflows, > 2046 overflows
  wire         out_exp_ovf;
  wire         out_exp_unf;

  wire [63:0]  out_tdata;

  assign sa_c_is_zero = (sa_c_exp == 11'd0);
  assign c_sig        = sa_c_is_zero ? 106'd0 : {1'b1, sa_c_mant, 53'd0};
  assign c_exp_off    = {2'd0, sa_c_exp} + 13'd2048;

  // Full magnitude compare, a zero operand is always the small one
  assign swap = ~sa_c_is_zero & (sa_prod_is_zero | (c_exp_off > sa_prod_exp) |
                                 ((c_exp_off == sa_prod_exp) & (c_sig > sa_prod_sig)));

  assign big_sign   = swap ? sa_c_sign    : sa_prod_sign;
  assign big_exp    = swap ? c_exp_off    : sa_prod_exp;
  assign big_sig    = swap ? c_sig        : sa_prod_sig;
  assign small_sign = swap ? sa_prod_sign : sa_c_sign;
  assign small_exp  = swap ? sa_prod_exp  : c_exp_off;
  assign small_sig  = swap ? sa_prod_sig  : c_sig;

  assign eff_sub  = big_sign ^ small_sign;
  assign exp_diff = big_exp - small_exp;

  assign big_ext          = {big_sig, 3'b000};
  assign small_ext        = {small_sig, 3'b000};
  assign small_shifted    = (exp_diff >= 13'd109) ? 109'd0 : (small_ext >> exp_diff[6:0]);
  assign shifted_out_mask = (exp_diff >= 13'd109) ? {109{1'b1}} : ~({109{1'b1}} << exp_diff[6:0]);
  assign sticky           = |(small_ext & shifted_out_mask);
  assign small_aligned    = {small_shifted[108:1], small_shifted[0] | sticky};

  assign sum = eff_sub ? ({1'b0, big_ext} - {1'b0, small_aligned}) :
                         ({1'b0, big_ext} + {1'b0, small_aligned});

  assign sum_is_zero = (sum == 110'd0);
  assign both_zero   = sa_prod_is_zero & sa_c_is_zero;

  leading_one_calc #(
    .DEBUG (DEBUG),
    .N (128),
    .N_BITS (7)
  ) leading_one_calc_inst (
    .loc_din  ({sum, 18'd0}),
    .loc_dout (lead_one_loc)
  );

  assign sum_norm       = {sum, 18'd0} << (7'd127 - lead_one_loc);
  assign mant_truncated = sum_norm[126:75];
  assign guard_bit      = sum_norm[74];
  assign sticky_bit     = |sum_norm[73:0];
  assign round_up       = guard_bit & (sticky_bit | mant_truncated[0]);
  assign mant_rounded   = {1'b0, mant_truncated} + {52'd0, round_up};

  // Leading 1 of sum at bit (loc - 18), and bit 108 has the weight of big_exp:
  // exp = big_exp - 2048 + (loc - 18 - 108), +1 if rounding carried out.
  assign out_exp_full = big_exp + {6'd0, lead_one_loc} + {12'd0, mant_rounded[52]} - 13'd2174;

  assign out_exp_ovf = ($signed(out_exp_full) > 13'sd2046);
  assign out_exp_unf = ($signed(out_exp_full) < 13'sd1);

  assign out_tdata = sa_spec_nan ? 64'h7FF8_0000_0000_0000 :
                     sa_spec_inf ? {sa_spec_sign, 11'h7FF, 52'd0} :
                     sum_is_zero ? {(both_zero & sa_prod_sign & sa_c_sign), 63'd0} : // -0 + -0 = -0, x + (-x) = +0
                     out_exp_ovf ? {big_sign, 11'h7FF, 52'd0} :                      // overflow -> +/-Inf
                     out_exp_unf ? {big_sign, 63'd0} :                               // underflow -> +/-0
                                   {big_sign, out_exp_full[10:0], mant_rounded[51:0]};

  `ifdef FPGA_DESIGN
    (* dont_touch = "true" *) reg         fpr_fma_out_tvalid_reg = 0;
    (* dont_touch = "true", ff_mcp = MCP_B, extract_reset = XR_B, extract_enable = XE_B *) reg  [63:0] fpr_fma_out_tdata_reg = 0;
  `else
    (* dont_touch = "true" *) reg         fpr_fma_out_tvalid_reg;
    (* dont_touch = "true", ff_mcp = MCP_B, extract_reset = XR_B, extract_enable = XE_B *) reg  [63:0] fpr_fma_out_tdata_reg;
  `endif

  always@ (posedge clk) begin
    if (~rst_n) begin
      fpr_fma_out_tvalid_reg <= 1'b0;
    end else begin
      fpr_fma_out_tvalid_reg <= b_load;
    end
  end

  // Data: reset only without a multicycle window (a multicycle register is pure data: load on CE, data on D)
  always@ (posedge clk) begin
    if (RST_B && ~rst_n) begin
      fpr_fma_out_tdata_reg  <= 64'd0;
    end else if (b_load) begin
      fpr_fma_out_tdata_reg <= out_tdata;
    end
  end

  assign fpr_fma_out_tvalid = fpr_fma_out_tvalid_reg;
  assign fpr_fma_out_tdata  = fpr_fma_out_tdata_reg;

endmodule
