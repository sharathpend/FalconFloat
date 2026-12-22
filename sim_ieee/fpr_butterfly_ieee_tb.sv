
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

`timescale 1ns/1ps

// Self-checking testbench for fpr_butterfly. Streams the butterflies with random
// idle cycles, honors in_tready (mode changes) and checks the outputs in order.
// Generate vectors first:  python3 fpr_butterfly_gen_vectors.py
// Then:  iverilog -g2012 -P fpr_butterfly_tb.FUSED=0 -P fpr_butterfly_tb.REG_STAGES=1 fpr_butterfly_tb.sv fpr_butterfly.sv
//                fpr_fma.sv fpr_mul.sv fpr_add.sv fpr_add_norm.sv leading_one_calc.sv uint_mul_core.sv karatsuba_mul.sv comba_mul.sv && vvp a.out
// IEEE-754 version (sim_ieee): the same checks on fpr_butterfly_ieee. Vectors: scripts_ieee/gen_butterfly_ieee_vectors.py,
// default work/fpr_butterfly_ieee_vectors.hex, another with +VECTORS=<file>.
module fpr_butterfly_ieee_tb #(
  parameter FUSED      = 0,
  parameter REG_STAGES = 1,
  parameter STAGE1_CYCLES = 1, // multicycle options, see fpr_butterfly
  parameter STAGE2_CYCLES = 1,
  parameter STAGE3_CYCLES = 1,
  parameter STAGE4_CYCLES = 1
);
  localparam C1  = STAGE1_CYCLES;
  localparam C2  = STAGE2_CYCLES;
  localparam C3  = STAGE3_CYCLES;
  localparam C4  = (REG_STAGES == 2) ? STAGE4_CYCLES : 1;
  localparam CL  = (REG_STAGES == 2) ? C4 : C3;
  localparam MCP = (C1 > 1) || (C2 > 1) || (C3 > 1) || (C4 > 1);
  localparam W_ADD = (C1 < CL) ? C1 : CL;
  localparam W_MUL = (C1 < C2) ? C1 : C2;
  localparam W_F1  = (C2 < C3) ? C2 : C3;
  localparam W_F2  = (C3 < C4) ? C3 : C4;
  localparam MAX_VEC = 200000;
  localparam INVALID = 64'hFFFF_FFFF_FFFF_FFFF; // out of scope for this mode, not checked

  reg          clk = 0;
  reg          rst_n = 0;
  reg          in_tvalid = 0;
  wire         in_tready;
  reg          in_mode = 0, in_conj = 0;
  reg  [63:0]  in_x_re = 0, in_x_im = 0, in_y_re = 0, in_y_im = 0, in_s_re = 0, in_s_im = 0;
  wire         out_tvalid;
  wire [63:0]  out_x_re, out_x_im, out_y_re, out_y_im;

  reg  [7:0]   vec_ctrl [0:MAX_VEC-1];
  reg  [383:0] vec_in   [0:MAX_VEC-1];
  reg  [255:0] vec_exp  [0:MAX_VEC-1];
  reg  [3:0]   m, c;
  reg  [63:0]  v [0:13];
  reg          fire;
  integer      fd, r, i, nvec = 0, k = 0, n = 0, skipped = 0, err = 0, cycles = 0, stalls = 0, mcp_err = 0, mcp_loads = 0;
  reg  [8*256-1:0] fname;

  fpr_butterfly_ieee #(
    .FUSED      (FUSED),
    .REG_STAGES    (REG_STAGES),
    .STAGE1_CYCLES (STAGE1_CYCLES),
    .STAGE2_CYCLES (STAGE2_CYCLES),
    .STAGE3_CYCLES (STAGE3_CYCLES),
    .STAGE4_CYCLES (STAGE4_CYCLES)
  ) dut (
    .clk                      (clk),
    .rst_n                    (rst_n),
    .fpr_butterfly_in_tvalid  (in_tvalid),
    .fpr_butterfly_in_tready  (in_tready),
    .fpr_butterfly_in_mode    (in_mode),
    .fpr_butterfly_in_conj_s  (in_conj),
    .fpr_butterfly_in_x_re    (in_x_re),
    .fpr_butterfly_in_x_im    (in_x_im),
    .fpr_butterfly_in_y_re    (in_y_re),
    .fpr_butterfly_in_y_im    (in_y_im),
    .fpr_butterfly_in_s_re    (in_s_re),
    .fpr_butterfly_in_s_im    (in_s_im),
    .fpr_butterfly_out_tvalid (out_tvalid),
    .fpr_butterfly_out_x_re   (out_x_re),
    .fpr_butterfly_out_x_im   (out_x_im),
    .fpr_butterfly_out_y_re   (out_y_re),
    .fpr_butterfly_out_y_im   (out_y_im)
  );

  always #5 clk = ~clk;

  // Multicycle window checks: at every load of a register group, its sources were stable for its window
  // (the smaller of the counts of the two stages it can be in, as in the ff_mcp attributes)
  generate
    if (MCP) begin : gen_check
      mcp_stable_check #(.W (386), .N (C1), .NAME ("inputs")) chk_in (
        .clk (clk), .rst_n (rst_n), .load (dut.gen_ctrl_mcp.ld[0]),
        .data ({in_mode, in_conj, in_x_re, in_x_im, in_y_re, in_y_im, in_s_re, in_s_im}));
      mcp_stable_check #(.W (256), .N (W_ADD), .NAME ("adders")) chk_add (
        .clk (clk), .rst_n (rst_n), .load (dut.en_add),
        .data ({dut.add_a_re, dut.add_a_im, dut.add_b_re, dut.add_b_im}));
      mcp_stable_check #(.W (384), .N (W_MUL), .NAME ("multipliers")) chk_mul (
        .clk (clk), .rst_n (rst_n), .load (dut.en_mul),
        .data ({dut.p_re, dut.p_im, dut.mul_s_re, dut.mul_s_im, dut.dly_in}));
      mcp_stable_check #(.W (448), .N (W_F1), .NAME ("FMA stage 1")) chk_f1 (
        .clk (clk), .rst_n (rst_n), .load (dut.en_f1),
        .data ({dut.p_re_d1_reg, dut.p_im_d1_reg, dut.s_re_fma_reg, dut.m_im_s_im, dut.m_re_s_im, dut.dly0_reg}));
      if (REG_STAGES == 2) begin : g2
        mcp_stable_check #(.W (256), .N (W_F2), .NAME ("FMA stage 2")) chk_f2 (
          .clk (clk), .rst_n (rst_n), .load (dut.en_f2),
          .data ({dut.fpr_fma_re.out_tdata, dut.fpr_fma_im.out_tdata, dut.dly1_reg}));
      end
    end
  endgenerate

  // Output checker, in order
  always @(negedge clk) begin
    if (rst_n && out_tvalid) begin
      if (vec_exp[k][255:192] === INVALID) begin
        skipped = skipped + 1;
      end else begin
        n = n + 1;
        if ({out_x_re, out_x_im, out_y_re, out_y_im} !== vec_exp[k]) begin
          err = err + 1;
          if (err <= 10)
            $display("MISMATCH #%0d mode=%0d conj=%0d in=%h\n  got=%h %h %h %h\n  exp=%h %h %h %h", k, vec_ctrl[k][7:4], vec_ctrl[k][3:0], vec_in[k],
                     out_x_re, out_x_im, out_y_re, out_y_im, vec_exp[k][255:192], vec_exp[k][191:128], vec_exp[k][127:64], vec_exp[k][63:0]);
        end
      end
      k = k + 1;
    end
  end

  initial begin
    if (!$value$plusargs("VECTORS=%s", fname)) fname = "work/fpr_butterfly_ieee_vectors.hex";
    fd = $fopen(fname, "r");
    if (fd == 0) begin
      $display("ERROR: %0s not found. Run sim_ieee/run_sims.sh (it generates the vectors).", fname);
      $finish;
    end
    while (!$feof(fd) && nvec < MAX_VEC) begin
      r = $fscanf(fd, "%1h%1h%16h%16h%16h%16h%16h%16h%16h%16h%16h%16h%16h%16h%16h%16h\n",
                  m, c, v[0], v[1], v[2], v[3], v[4], v[5], v[6], v[7], v[8], v[9], v[10], v[11], v[12], v[13]);
      if (r == 16) begin
        vec_ctrl[nvec] = {m, c};
        vec_in[nvec]   = {v[0], v[1], v[2], v[3], v[4], v[5]};
        vec_exp[nvec]  = FUSED ? {v[10], v[11], v[12], v[13]} : {v[6], v[7], v[8], v[9]};
        nvec = nvec + 1;
      end
    end
    $fclose(fd);

    @(posedge clk); @(posedge clk);
    rst_n = 1;

    i = 0;
    while (i < nvec) begin
      @(negedge clk);
      cycles = cycles + 1;
      if (($urandom % 8) == 0) begin
        in_tvalid = 0;
      end else begin
        in_mode = vec_ctrl[i][4]; in_conj = vec_ctrl[i][0];
        {in_x_re, in_x_im, in_y_re, in_y_im, in_s_re, in_s_im} = vec_in[i];
        in_tvalid = 1;
      end
      #1 fire = in_tvalid & in_tready; // in_tready only changes on a clock edge or with in_mode
      if (in_tvalid & ~in_tready) stalls = stalls + 1;
      @(posedge clk);
      if (fire) i = i + 1;
    end
    @(negedge clk);
    in_tvalid = 0;
    repeat (8 * (C1 + C2 + C3 + C4) + 8) @(negedge clk);
    if (MCP) begin
      mcp_err   = gen_check.chk_in.errors + gen_check.chk_add.errors + gen_check.chk_mul.errors + gen_check.chk_f1.errors;
      mcp_loads = gen_check.chk_in.loads  + gen_check.chk_add.loads  + gen_check.chk_mul.loads  + gen_check.chk_f1.loads;
      if (REG_STAGES == 2) begin
        mcp_err   = mcp_err   + gen_check.g2.chk_f2.errors;
        mcp_loads = mcp_loads + gen_check.g2.chk_f2.loads;
      end
    end
    err = err + mcp_err;

    if (k != nvec) err = err + 1;
    if (MCP)
      $display("fpr_butterfly FUSED=%0d REG_STAGES=%0d STAGE_CYCLES=%0d/%0d/%0d/%0d: checked %0d vectors (%0d out of scope) in %0d cycles (%0d stalls), %0d multicycle window loads checked (%0d violations), %0d errors -> %s",
               FUSED, REG_STAGES, C1, C2, C3, C4, n, skipped, cycles, stalls, mcp_loads, mcp_err, err, (err == 0) ? "PASS" : "FAIL");
    else
      $display("fpr_butterfly FUSED=%0d REG_STAGES=%0d: checked %0d vectors (%0d out of scope) in %0d cycles (%0d mode-change stalls), %0d errors -> %s",
               FUSED, REG_STAGES, n, skipped, cycles, stalls, err, (err == 0) ? "PASS" : "FAIL");
    $finish;
  end
endmodule

// Checks the condition that makes an N-cycle multicycle path safe: at every clock edge where `load` is 1,
// `data` (the sources of the path, or the D input of the register) has had the same value at the N edges
// ending with this one. Zero-delay simulation cannot show a multicycle timing failure, but it can show a
// schedule that would make one possible.
module mcp_stable_check #(
  parameter W    = 64,
  parameter N    = 1,
  parameter NAME = "mcp"
) (
  input  wire         clk,
  input  wire         rst_n,
  input  wire         load,
  input  wire [W-1:0] data
);
  reg  [W-1:0] prev;
  integer      stable = 0;   // edges at which data has had its current value, this one included
  integer      errors = 0;
  integer      loads  = 0;

  always @(posedge clk) begin
    if (!rst_n) begin
      stable = 0;
    end else begin
      stable = (data === prev) ? stable + 1 : 1;
      if (load) begin
        loads = loads + 1;
        if (stable < N) begin
          errors = errors + 1;
          if (errors <= 5)
            $display("MCP WINDOW %0s: loaded after %0d stable cycle(s), needs %0d (t=%0t)", NAME, stable, N, $time);
        end
      end
    end
    prev = data;
  end
endmodule
