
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

// IEEE-754 version of rtl/fpr_butterfly.sv (see rtl_ieee/README.md): the adders, multipliers and FMAs are
// fpr_add_ieee, fpr_mul_ieee and fpr_fma_ieee, so NaN, Inf, overflow and underflow (flush to zero) follow IEEE in
// every step; nothing else changes. The description below is the one of the original module.

// FFT butterfly on complex doubles, as in FALCON's FFT / iFFT (fft.c):
//   mode = 0 (forward, FFT):   t = y * s;   x' = x + t;   y' = x - t
//   mode = 1 (inverse, iFFT):  x' = x + y;  y' = (x - y) * s
//   conj_s = 1 uses conj(s) (the iFFT twiddles are the conjugated FFT ones).
// Complex multiply, matching FPC_MUL:
//   re = fpr_sub(fpr_mul(a_re, s_re), fpr_mul(a_im, s_im))
//   im = fpr_add(fpr_mul(a_re, s_im), fpr_mul(a_im, s_re))
// done as one fpr_mul plus one fpr_fma per component.
//
// FUSED = 0: bit-exact with FALCON's reference code.
// FUSED = 1: each fpr_fma rounds a * b + c once (one rounding less per component).
// REG_STAGES = 1 or 2, passed to fpr_fma. Latency is REG_STAGES + 2 cycles in both
//   modes, one butterfly per cycle.
// The forward pipeline is MUL -> FMA -> ADD and the inverse is ADD -> MUL -> FMA, so
// the 4 adders are shared between the two modes. The mode can only change when the
// pipeline is empty: in_tready drops while a butterfly of the other mode is in flight.
// An input is accepted when in_tvalid & in_tready.
// Multiplies use uint_mul_core (implementation chosen in defines.vh).
//
// Multicycle options (MODULE_INTERFACES.md, constraints/falconfloat_mcp.tcl): STAGEk_CYCLES = Ck clock cycles for
// pipeline stage k (k = 1..REG_STAGES + 2), the same in both modes; 1 = a normal 1-cycle stage. Stage 1 is the
// multipliers (forward) or the adders (inverse), the last stage is the adders (forward) or the FMAs (inverse),
// so each Ck must cover the slowest unit that can sit in stage k. With any Ck > 1:
//   - in_tready is 0 until the input has been presented for C1 cycles (the source holds its data while
//     in_tvalid & ~in_tready, AXI-stream), and until the mode matches the butterflies in flight;
//   - latency C1 + ... + CN cycles, one butterfly every max(C1..CN) cycles;
//   - every register loads only at its stage's edge, and carries ff_mcp = the smaller of the counts of the two
//     stages it can be in (one per mode), which the Tcl helper turns into set_multicycle_path.
module fpr_butterfly_ieee #(
  parameter DEBUG         = 0,
  parameter FUSED         = 0,
  parameter REG_STAGES    = 1,
  parameter STAGE1_CYCLES = 1, // multicycle options (see above); 1 = normal
  parameter STAGE2_CYCLES = 1,
  parameter STAGE3_CYCLES = 1,
  parameter STAGE4_CYCLES = 1  // REG_STAGES = 2 only
) (
  input  wire         clk,
  input  wire         rst_n,

  input  wire         fpr_butterfly_in_tvalid,
  output wire         fpr_butterfly_in_tready,
  input  wire         fpr_butterfly_in_mode,   // 0 = forward, 1 = inverse
  input  wire         fpr_butterfly_in_conj_s, // 1 = use conj(s)
  input  wire [63:0]  fpr_butterfly_in_x_re,
  input  wire [63:0]  fpr_butterfly_in_x_im,
  input  wire [63:0]  fpr_butterfly_in_y_re,
  input  wire [63:0]  fpr_butterfly_in_y_im,
  input  wire [63:0]  fpr_butterfly_in_s_re,
  input  wire [63:0]  fpr_butterfly_in_s_im,

  output wire         fpr_butterfly_out_tvalid,
  output wire [63:0]  fpr_butterfly_out_x_re,
  output wire [63:0]  fpr_butterfly_out_x_im,
  output wire [63:0]  fpr_butterfly_out_y_re,
  output wire [63:0]  fpr_butterfly_out_y_im
);

  localparam LAT = REG_STAGES + 2; // input sampled -> output register loaded, in clock edges (all counts 1)

  // Multicycle: stage counts, and the window of each register group (smallest of its two stage positions)
  localparam C1  = STAGE1_CYCLES;
  localparam C2  = STAGE2_CYCLES;
  localparam C3  = STAGE3_CYCLES;
  localparam C4  = (REG_STAGES == 2) ? STAGE4_CYCLES : 1;
  localparam CL  = (REG_STAGES == 2) ? C4 : C3;                     // last stage
  localparam MCP = (C1 > 1) || (C2 > 1) || (C3 > 1) || (C4 > 1);
  localparam W_ADD = (C1 < CL) ? C1 : CL;                           // adders: stage 1 (inverse) or last (forward)
  localparam W_MUL = (C1 < C2) ? C1 : C2;                           // multipliers, p/s registers, dly0: 1 or 2
  localparam W_F1  = (C2 < C3) ? C2 : C3;                           // FMA stage 1, dly1: 2 or 3
  localparam W_F2  = (C3 < C4) ? C3 : C4;                           // FMA stage 2, dly2 (REG_STAGES = 2): 3 or 4
  // A multicycle register (count > 1) is pure data: no reset, its load on the clock enable (direct_enable on the
  // load signal, extract_enable) and all data logic on D (extract_reset = "no"), so the multicycle constraint on
  // D covers exactly the data paths and the load keeps 1-cycle timing. constraints/falconfloat_mcp.tcl checks
  // this in the netlist and leaves any register that does not match at 1 cycle.
  localparam XR_C1 = (C1 > 1) ? "no" : "yes";
  localparam XR_MUL = (W_MUL > 1) ? "no" : "yes";
  localparam XR_F1 = (W_F1 > 1) ? "no" : "yes";
  localparam XR_F2 = (W_F2 > 1) ? "no" : "yes";
  localparam XE = "yes";
  localparam DE_SD1 = (C1 > 1) ? "yes" : "no";
  localparam DE_ADD = (W_ADD > 1) ? "yes" : "no";
  localparam DE_MUL = (W_MUL > 1) ? "yes" : "no";
  localparam DE_F1  = (W_F1 > 1) ? "yes" : "no";
  localparam DE_F2  = (W_F2 > 1) ? "yes" : "no";

  // ---------------------------------------------------------------------------
  // Control
  // ---------------------------------------------------------------------------
  wire          accept;
  wire          mode;                 // mode of the butterflies in flight (or of the next one)
  wire [63:0]   s_im_in;              // conj applied
  // register loads (1 every cycle without multicycle); direct_enable: see the note on multicycle registers
  (* direct_enable = DE_SD1 *) wire en_sd1;
  (* direct_enable = DE_ADD *) wire en_add;
  (* direct_enable = DE_MUL *) wire en_mul;
  (* direct_enable = DE_F1 *)  wire en_f1;
  (* direct_enable = DE_F2 *)  wire en_f2;
  wire          fma_in_tvalid;        // without multicycle: the FMA input valid

  `ifdef FPGA_DESIGN
    (* dont_touch = "true", ff_mcp_stable = "yes" *) reg       cur_mode_reg = 0;
    (* dont_touch = "true", ff_mcp = C1, extract_reset = XR_C1, extract_enable = XE *)       reg  [63:0] s_re_d1_reg = 0;  // inverse: s waits for x - y
    (* dont_touch = "true", ff_mcp = C1, extract_reset = XR_C1, extract_enable = XE *)       reg  [63:0] s_im_d1_reg = 0;
    (* dont_touch = "true", ff_mcp = W_MUL, extract_reset = XR_MUL, extract_enable = XE *)    reg  [63:0] p_re_d1_reg = 0;  // FMA operands, one stage after MUL
    (* dont_touch = "true", ff_mcp = W_MUL, extract_reset = XR_MUL, extract_enable = XE *)    reg  [63:0] p_im_d1_reg = 0;
    (* dont_touch = "true", ff_mcp = W_MUL, extract_reset = XR_MUL, extract_enable = XE *)    reg  [63:0] s_re_fma_reg = 0;
  `else
    (* dont_touch = "true", ff_mcp_stable = "yes" *) reg       cur_mode_reg;
    (* dont_touch = "true", ff_mcp = C1, extract_reset = XR_C1, extract_enable = XE *)       reg  [63:0] s_re_d1_reg;
    (* dont_touch = "true", ff_mcp = C1, extract_reset = XR_C1, extract_enable = XE *)       reg  [63:0] s_im_d1_reg;
    (* dont_touch = "true", ff_mcp = W_MUL, extract_reset = XR_MUL, extract_enable = XE *)    reg  [63:0] p_re_d1_reg;
    (* dont_touch = "true", ff_mcp = W_MUL, extract_reset = XR_MUL, extract_enable = XE *)    reg  [63:0] p_im_d1_reg;
    (* dont_touch = "true", ff_mcp = W_MUL, extract_reset = XR_MUL, extract_enable = XE *)    reg  [63:0] s_re_fma_reg;
  `endif

  assign s_im_in = {fpr_butterfly_in_s_im[63] ^ fpr_butterfly_in_conj_s, fpr_butterfly_in_s_im[62:0]};

  generate
    if (!MCP) begin : gen_ctrl
      `ifdef FPGA_DESIGN
        (* dont_touch = "true" *) reg [LAT-1:0] valid_sr = 0;   // valid_sr[k]: loaded k edges after the input
      `else
        (* dont_touch = "true" *) reg [LAT-1:0] valid_sr;
      `endif
      wire pipe_empty;

      assign pipe_empty              = ~|valid_sr;
      assign mode                    = pipe_empty ? fpr_butterfly_in_mode : cur_mode_reg;
      assign fpr_butterfly_in_tready = pipe_empty | (fpr_butterfly_in_mode == cur_mode_reg);
      assign accept                  = fpr_butterfly_in_tvalid & fpr_butterfly_in_tready;
      // FMA input valid = MUL stage input valid, one cycle later
      assign fma_in_tvalid           = mode ? valid_sr[1] : valid_sr[0];
      assign en_add = 1'b1;
      assign en_mul = 1'b1;
      assign en_f1  = 1'b1;
      assign en_f2  = 1'b1;
      assign en_sd1 = 1'b1;

      always@ (posedge clk) begin
        if (~rst_n) begin
          valid_sr     <= {LAT{1'b0}};
          cur_mode_reg <= 1'b0;
        end else begin
          valid_sr     <= {valid_sr[LAT-2:0], accept};
          if (accept) cur_mode_reg <= mode;
        end
      end

      assign fpr_butterfly_out_tvalid = valid_sr[LAT-1];
    end else begin : gen_ctrl_mcp
      // Fixed schedule (fpr_mcp_ctrl): stage k loads at ld[k-1]. The datapath mode is cur_mode_reg, which only
      // changes while the pipeline is empty; an input waits (in_allow = 0) until its mode is the current one.
      // cur_mode_reg feeds both the loads and the operand muxes; ff_mcp_stable tells the Tcl helper that this is
      // safe (it never changes while a multicycle window is open).
      wire [LAT-1:0] ld;
      wire           busy;
      `ifdef FPGA_DESIGN
        (* dont_touch = "true" *) reg out_tvalid_reg = 0;
      `else
        (* dont_touch = "true" *) reg out_tvalid_reg;
      `endif

      fpr_mcp_ctrl #(
        .N_STAGES (LAT),
        .C1       (C1),
        .C2       (C2),
        .C3       (C3),
        .C4       (C4)
      ) fpr_mcp_ctrl_inst (
        .clk       (clk),
        .rst_n     (rst_n),
        .in_tvalid (fpr_butterfly_in_tvalid),
        .in_allow  (fpr_butterfly_in_mode == cur_mode_reg),
        .in_tready (fpr_butterfly_in_tready),
        .accept    (accept),
        .ld        (ld),
        .busy      (busy)
      );

      assign mode          = cur_mode_reg;
      assign en_sd1        = ld[0];
      assign en_add        = mode ? ld[0] : ld[LAT-1];
      assign en_mul        = mode ? ld[1] : ld[0];
      assign en_f1         = mode ? ld[2] : ld[1];
      assign en_f2         = (REG_STAGES == 2) ? (mode ? ld[LAT-1] : ld[LAT-2]) : 1'b0;
      assign fma_in_tvalid = 1'b0;

      always@ (posedge clk) begin
        if (~rst_n) begin
          cur_mode_reg   <= 1'b0;
          out_tvalid_reg <= 1'b0;
        end else begin
          if (~busy & fpr_butterfly_in_tvalid) cur_mode_reg <= fpr_butterfly_in_mode;
          out_tvalid_reg <= ld[LAT-1];
        end
      end

      assign fpr_butterfly_out_tvalid = out_tvalid_reg;
    end
  endgenerate

  // ---------------------------------------------------------------------------
  // Shared adders: forward x_d + t, x_d - t;  inverse x + y, x - y
  // ---------------------------------------------------------------------------
  wire [63:0]  add_a_re, add_a_im, add_b_re, add_b_im;
  wire [63:0]  sum_re, sum_im, diff_re, diff_im; // registered inside fpr_add

  wire [63:0]  x_dly_re, x_dly_im;               // delay line outputs
  wire [63:0]  t_re, t_im;                       // FMA outputs

  assign add_a_re = mode ? fpr_butterfly_in_x_re : x_dly_re;
  assign add_a_im = mode ? fpr_butterfly_in_x_im : x_dly_im;
  assign add_b_re = mode ? fpr_butterfly_in_y_re : t_re;
  assign add_b_im = mode ? fpr_butterfly_in_y_im : t_im;

  fpr_add_ieee #(.DEBUG (DEBUG), .OUT_LOAD_EN (MCP), .FF_MCP (W_ADD)) fpr_add_sum_re (
    .clk (clk), .rst_n (rst_n), .fpr_add_in_tvalid (en_add),
    .fpr_add_in1_tdata (add_a_re), .fpr_add_in2_tdata (add_b_re),
    .fpr_add_out_tvalid (), .fpr_add_out_tdata (sum_re)
  );
  fpr_add_ieee #(.DEBUG (DEBUG), .OUT_LOAD_EN (MCP), .FF_MCP (W_ADD)) fpr_add_sum_im (
    .clk (clk), .rst_n (rst_n), .fpr_add_in_tvalid (en_add),
    .fpr_add_in1_tdata (add_a_im), .fpr_add_in2_tdata (add_b_im),
    .fpr_add_out_tvalid (), .fpr_add_out_tdata (sum_im)
  );
  fpr_add_ieee #(.DEBUG (DEBUG), .OUT_LOAD_EN (MCP), .FF_MCP (W_ADD)) fpr_add_diff_re (
    .clk (clk), .rst_n (rst_n), .fpr_add_in_tvalid (en_add),
    .fpr_add_in1_tdata (add_a_re), .fpr_add_in2_tdata ({~add_b_re[63], add_b_re[62:0]}),
    .fpr_add_out_tvalid (), .fpr_add_out_tdata (diff_re)
  );
  fpr_add_ieee #(.DEBUG (DEBUG), .OUT_LOAD_EN (MCP), .FF_MCP (W_ADD)) fpr_add_diff_im (
    .clk (clk), .rst_n (rst_n), .fpr_add_in_tvalid (en_add),
    .fpr_add_in1_tdata (add_a_im), .fpr_add_in2_tdata ({~add_b_im[63], add_b_im[62:0]}),
    .fpr_add_out_tvalid (), .fpr_add_out_tdata (diff_im)
  );

  // ---------------------------------------------------------------------------
  // Complex multiply p * s: MUL stage (2 x fpr_mul), then FMA stage (2 x fpr_fma)
  //   forward: p = y (input), s = input      inverse: p = x - y (adders), s = delayed
  // ---------------------------------------------------------------------------
  wire [63:0]  p_re, p_im, mul_s_re, mul_s_im;
  wire [63:0]  m_im_s_im;                        // p_im * s_im
  wire [63:0]  m_re_s_im;                        // p_re * s_im

  assign p_re     = mode ? diff_re     : fpr_butterfly_in_y_re;
  assign p_im     = mode ? diff_im     : fpr_butterfly_in_y_im;
  assign mul_s_re = mode ? s_re_d1_reg : fpr_butterfly_in_s_re;
  assign mul_s_im = mode ? s_im_d1_reg : s_im_in;

  fpr_mul_ieee #(.DEBUG (DEBUG), .INTERNAL_MULT (1), .OUT_LOAD_EN (MCP), .FF_MCP (W_MUL)) fpr_mul_im_s_im (
    .clk (clk), .rst_n (rst_n), .fpr_mul_in_tvalid (en_mul),
    .fpr_mul_in1_tdata (p_im), .fpr_mul_in2_tdata (mul_s_im),
    .uint64_mult_in1 (), .uint64_mult_in2 (), .uint64_mult_result (128'd0),
    .fpr_mul_out_tvalid (), .fpr_mul_out_tdata (m_im_s_im)
  );
  fpr_mul_ieee #(.DEBUG (DEBUG), .INTERNAL_MULT (1), .OUT_LOAD_EN (MCP), .FF_MCP (W_MUL)) fpr_mul_re_s_im (
    .clk (clk), .rst_n (rst_n), .fpr_mul_in_tvalid (en_mul),
    .fpr_mul_in1_tdata (p_re), .fpr_mul_in2_tdata (mul_s_im),
    .uint64_mult_in1 (), .uint64_mult_in2 (), .uint64_mult_result (128'd0),
    .fpr_mul_out_tvalid (), .fpr_mul_out_tdata (m_re_s_im)
  );

  // re = p_re * s_re - p_im * s_im
  fpr_fma_ieee #(.DEBUG (DEBUG), .FUSED (FUSED), .REG_STAGES (REG_STAGES), .INTERNAL_MULT (1), .EXT_LOAD (MCP),
            .FMA_CYCLES ((REG_STAGES == 1) ? W_F1 : 1), .MUL_CYCLES ((REG_STAGES == 2) ? W_F1 : 1),
            .ADD_CYCLES ((REG_STAGES == 2) ? W_F2 : 1)) fpr_fma_re (
    .clk (clk), .rst_n (rst_n), .fpr_fma_in_tvalid (MCP ? en_f1 : fma_in_tvalid), .fpr_fma_in_tready (),
    .fpr_fma_in1_tdata (p_re_d1_reg), .fpr_fma_in2_tdata (s_re_fma_reg), .fpr_fma_in3_tdata (m_im_s_im),
    .fpr_fma_op (2'b01),
    .uint64_mult_in1 (), .uint64_mult_in2 (), .uint64_mult_result (128'd0), .fpr_fma_ext_ld_b (en_f2),
    .fpr_fma_out_tvalid (), .fpr_fma_out_tdata (t_re)
  );
  // im = p_im * s_re + p_re * s_im
  fpr_fma_ieee #(.DEBUG (DEBUG), .FUSED (FUSED), .REG_STAGES (REG_STAGES), .INTERNAL_MULT (1), .EXT_LOAD (MCP),
            .FMA_CYCLES ((REG_STAGES == 1) ? W_F1 : 1), .MUL_CYCLES ((REG_STAGES == 2) ? W_F1 : 1),
            .ADD_CYCLES ((REG_STAGES == 2) ? W_F2 : 1)) fpr_fma_im (
    .clk (clk), .rst_n (rst_n), .fpr_fma_in_tvalid (MCP ? en_f1 : fma_in_tvalid), .fpr_fma_in_tready (),
    .fpr_fma_in1_tdata (p_im_d1_reg), .fpr_fma_in2_tdata (s_re_fma_reg), .fpr_fma_in3_tdata (m_re_s_im),
    .fpr_fma_op (2'b00),
    .uint64_mult_in1 (), .uint64_mult_in2 (), .uint64_mult_result (128'd0), .fpr_fma_ext_ld_b (en_f2),
    .fpr_fma_out_tvalid (), .fpr_fma_out_tdata (t_im)
  );

  // ---------------------------------------------------------------------------
  // Delay line, REG_STAGES + 1 deep (dly0 .. dly<REG_STAGES>)
  //   forward: x from the input, read by the adders together with t
  //   inverse: x + y from the adders, read by the output together with the product
  // Each step loads with the stage it belongs to (every cycle without multicycle).
  // ---------------------------------------------------------------------------
  wire [127:0] dly_in;
  wire [127:0] dly_last;

  // No dont_touch here (as before): dly2 is removed when REG_STAGES = 1. With multicycle, no SRL extraction, so
  // every step stays a register that carries its ff_mcp attribute.
  localparam SHREG = MCP ? "no" : "yes";
  `ifdef FPGA_DESIGN
    (* ff_mcp = W_MUL, extract_reset = XR_MUL, extract_enable = XE, shreg_extract = SHREG *) reg [127:0] dly0_reg = 0;
    (* ff_mcp = W_F1, extract_reset = XR_F1, extract_enable = XE,  shreg_extract = SHREG *) reg [127:0] dly1_reg = 0;
    (* ff_mcp = W_F2, extract_reset = XR_F2, extract_enable = XE,  shreg_extract = SHREG *) reg [127:0] dly2_reg = 0;   // REG_STAGES = 2 only
  `else
    (* ff_mcp = W_MUL, extract_reset = XR_MUL, extract_enable = XE, shreg_extract = SHREG *) reg [127:0] dly0_reg;
    (* ff_mcp = W_F1, extract_reset = XR_F1, extract_enable = XE,  shreg_extract = SHREG *) reg [127:0] dly1_reg;
    (* ff_mcp = W_F2, extract_reset = XR_F2, extract_enable = XE,  shreg_extract = SHREG *) reg [127:0] dly2_reg;
  `endif

  assign dly_in   = mode ? {sum_re, sum_im} : {fpr_butterfly_in_x_re, fpr_butterfly_in_x_im};
  assign dly_last = (REG_STAGES == 2) ? dly2_reg : dly1_reg;
  assign x_dly_re = dly_last[127:64];
  assign x_dly_im = dly_last[63:0];

  always@ (posedge clk) begin
    if (en_sd1) begin
      s_re_d1_reg <= fpr_butterfly_in_s_re;
      s_im_d1_reg <= s_im_in;
    end
    if (en_mul) begin
      p_re_d1_reg  <= p_re;
      p_im_d1_reg  <= p_im;
      s_re_fma_reg <= mul_s_re;
      dly0_reg     <= dly_in;
    end
    if (en_f1) dly1_reg <= dly0_reg;
    if (en_f2 && (REG_STAGES == 2)) dly2_reg <= dly1_reg;
  end

  // ---------------------------------------------------------------------------
  // Outputs (all loaded at the last stage)
  // ---------------------------------------------------------------------------
  assign fpr_butterfly_out_x_re   = cur_mode_reg ? x_dly_re : sum_re;
  assign fpr_butterfly_out_x_im   = cur_mode_reg ? x_dly_im : sum_im;
  assign fpr_butterfly_out_y_re   = cur_mode_reg ? t_re     : diff_re;
  assign fpr_butterfly_out_y_im   = cur_mode_reg ? t_im     : diff_im;

endmodule
