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

// Example: fpr_butterfly with its multicycle options.
//
//   mode = 0 (FFT):  t = y * s;  x' = x + t;  y' = x - t
//   mode = 1 (iFFT): x' = x + y;  y' = (x - y) * s           (conj_s = 1 uses conj(s))
//
// REG_STAGES = 1 gives 3 pipeline stages; STAGE1_CYCLES = STAGE2_CYCLES = STAGE3_CYCLES = 2 gives each of them 2
// clock periods. The stages hold different units in the two modes (forward: multipliers -> FMAs -> adders,
// inverse: adders -> multipliers -> FMAs), so each count must cover the slowest unit that can sit in its stage;
// with equal counts that question does not arise. Latency 2 + 2 + 2 = 6 cycles from the first cycle the input is
// presented, one butterfly every max(2, 2, 2) = 2 cycles.
//
// As for the FMA and MAC examples, the design around the unit only keeps its input stable while
// in_tvalid & ~in_tready (the one-entry source register src_*). The butterfly adds one rule of its own: the mode can
// only change when the pipeline is empty, so in_tready stays 0 for an input of the other mode until the butterflies
// in flight have left. The source register needs nothing extra for this; it simply waits.
//
// Constraints: after synthesis
//     source constraints/falconfloat_mcp.tcl
//     ff_apply_mcp u_bfly
// Each register gets the smaller of the counts of the two stages it can be in (one per mode); here all are 2.
module butterfly_mcp_example #(
  parameter FUSED         = 0,  // 0: bit-exact with FALCON's FFT code
  parameter STAGE1_CYCLES = 2,
  parameter STAGE2_CYCLES = 2,
  parameter STAGE3_CYCLES = 2
) (
  input  wire         clk,
  input  wire         rst_n,

  input  wire         s_valid,
  output wire         s_ready,
  input  wire         s_mode,     // 0 forward, 1 inverse
  input  wire         s_conj_s,
  input  wire [63:0]  s_x_re,
  input  wire [63:0]  s_x_im,
  input  wire [63:0]  s_y_re,
  input  wire [63:0]  s_y_im,
  input  wire [63:0]  s_s_re,
  input  wire [63:0]  s_s_im,

  output reg          m_valid,
  output reg  [63:0]  m_x_re,
  output reg  [63:0]  m_x_im,
  output reg  [63:0]  m_y_re,
  output reg  [63:0]  m_y_im
);

  // ---- source register
  reg         src_valid;
  reg         src_mode, src_conj_s;
  reg  [63:0] src_x_re, src_x_im, src_y_re, src_y_im, src_s_re, src_s_im;
  wire        bf_tready;

  assign s_ready = ~src_valid | bf_tready;

  always @(posedge clk) begin
    if (~rst_n)       src_valid <= 1'b0;
    else if (s_ready) src_valid <= s_valid;
  end
  always @(posedge clk) begin
    if (s_ready & s_valid) begin
      src_mode   <= s_mode;
      src_conj_s <= s_conj_s;
      src_x_re   <= s_x_re;
      src_x_im   <= s_x_im;
      src_y_re   <= s_y_re;
      src_y_im   <= s_y_im;
      src_s_re   <= s_s_re;
      src_s_im   <= s_s_im;
    end
  end

  // ---- the unit
  wire        bf_out_tvalid;
  wire [63:0] bf_x_re, bf_x_im, bf_y_re, bf_y_im;

  fpr_butterfly #(
    .FUSED         (FUSED),
    .REG_STAGES    (1),
    .STAGE1_CYCLES (STAGE1_CYCLES),
    .STAGE2_CYCLES (STAGE2_CYCLES),
    .STAGE3_CYCLES (STAGE3_CYCLES)
  ) u_bfly (
    .clk                      (clk),
    .rst_n                    (rst_n),
    .fpr_butterfly_in_tvalid  (src_valid),
    .fpr_butterfly_in_tready  (bf_tready),
    .fpr_butterfly_in_mode    (src_mode),
    .fpr_butterfly_in_conj_s  (src_conj_s),
    .fpr_butterfly_in_x_re    (src_x_re),
    .fpr_butterfly_in_x_im    (src_x_im),
    .fpr_butterfly_in_y_re    (src_y_re),
    .fpr_butterfly_in_y_im    (src_y_im),
    .fpr_butterfly_in_s_re    (src_s_re),
    .fpr_butterfly_in_s_im    (src_s_im),
    .fpr_butterfly_out_tvalid (bf_out_tvalid),
    .fpr_butterfly_out_x_re   (bf_x_re),
    .fpr_butterfly_out_x_im   (bf_x_im),
    .fpr_butterfly_out_y_re   (bf_y_re),
    .fpr_butterfly_out_y_im   (bf_y_im)
  );

  // ---- output register
  always @(posedge clk) begin
    if (~rst_n) m_valid <= 1'b0;
    else        m_valid <= bf_out_tvalid;
    if (bf_out_tvalid) begin
      m_x_re <= bf_x_re;
      m_x_im <= bf_x_im;
      m_y_re <= bf_y_re;
      m_y_im <= bf_y_im;
    end
  end

endmodule
