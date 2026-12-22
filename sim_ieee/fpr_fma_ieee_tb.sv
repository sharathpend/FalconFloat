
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

// Self-checking testbench for fpr_fma. Streams one vector per cycle with random
// idle cycles and checks the outputs in order, so it works for any REG_STAGES.
// Multicycle options (FMA_CYCLES, MUL_CYCLES, ADD_CYCLES): the source waits for in_tready, and
// mcp_stable_check verifies at every multicycle register load that its sources were stable for the window.
// INTERNAL_MULT = 0 runs through fpr_fma_top (shared multiplier in the loop).
// Generate vectors first:  python3 fpr_fma_gen_vectors.py
// Then:  iverilog -g2012 -P fpr_fma_tb.FUSED=1 -P fpr_fma_tb.REG_STAGES=1 fpr_fma_tb.sv fpr_fma_top.sv fpr_fma.sv leading_one_calc.sv && vvp a.out
// IEEE-754 version (sim_ieee): the same checks on the *_ieee units. Vectors: scripts_ieee/gen_*_ieee_vectors.py,
// default work/fpr_fma_ieee_vectors.hex, another with +VECTORS=<file>.
module fpr_fma_ieee_tb #(
  parameter FUSED         = 1,
  parameter REG_STAGES    = 1,
  parameter INTERNAL_MULT = 0,
  parameter FMA_CYCLES    = 1,
  parameter MUL_CYCLES    = 1,
  parameter ADD_CYCLES    = 1
);
  localparam MCP = (REG_STAGES == 2) ? ((MUL_CYCLES > 1) || (ADD_CYCLES > 1)) : (FMA_CYCLES > 1);
  localparam C_A = (REG_STAGES == 2) ? MUL_CYCLES : FMA_CYCLES; // window of the first register stage
  localparam MAX_VEC = 400000;
  localparam INVALID = 64'hFFFF_FFFF_FFFF_FFFF; // out of scope for this mode, not checked

  reg         clk = 0;
  reg         rst_n = 0;
  reg         in_tvalid = 0;
  wire        in_tready;
  reg         fire;
  reg  [63:0] in1 = 0, in2 = 0, in3 = 0;
  reg  [1:0]  op = 0;
  wire        out_tvalid;
  wire [63:0] out_tdata;

  reg  [63:0] vec_a [0:MAX_VEC-1];
  reg  [63:0] vec_b [0:MAX_VEC-1];
  reg  [63:0] vec_c [0:MAX_VEC-1];
  reg  [3:0]  vec_op [0:MAX_VEC-1];
  reg  [63:0] vec_exp [0:MAX_VEC-1];
  reg  [63:0] a, b, c, ef, eu;
  reg  [3:0]  o;
  integer     fd, r, i, nvec = 0, k = 0, n = 0, skipped = 0, err = 0, cycles = 0, mcp_err = 0, mcp_loads = 0;
  reg  [8*256-1:0] fname;

  generate
    if (INTERNAL_MULT) begin : gen_standalone
      wire [63:0] unused_mult_in1, unused_mult_in2;

      fpr_fma_ieee #(
        .FUSED         (FUSED),
        .REG_STAGES    (REG_STAGES),
        .INTERNAL_MULT (1),
        .FMA_CYCLES    (FMA_CYCLES),
        .MUL_CYCLES    (MUL_CYCLES),
        .ADD_CYCLES    (ADD_CYCLES)
      ) dut (
        .clk                (clk),
        .rst_n              (rst_n),
        .fpr_fma_in_tvalid  (in_tvalid),
        .fpr_fma_in_tready  (in_tready),
        .fpr_fma_in1_tdata  (in1),
        .fpr_fma_in2_tdata  (in2),
        .fpr_fma_in3_tdata  (in3),
        .fpr_fma_op         (op),
        .uint64_mult_in1    (unused_mult_in1),
        .uint64_mult_in2    (unused_mult_in2),
        .uint64_mult_result (128'd0),
        .fpr_fma_ext_ld_b   (1'b0),
        .fpr_fma_out_tvalid (out_tvalid),
        .fpr_fma_out_tdata  (out_tdata)
      );

      if (MCP) begin : gen_mcp_check
        // stage 1: the inputs; REG_STAGES = 2 also the stage B D input (from the stage A registers)
        mcp_stable_check #(.W (194), .N (C_A), .NAME ("inputs")) chk_in (
          .clk (clk), .rst_n (rst_n), .load (dut.a_load), .data ({in1, in2, in3, op}));
        mcp_stable_check #(.W (64), .N ((REG_STAGES == 2) ? ADD_CYCLES : FMA_CYCLES), .NAME ("output D")) chk_out (
          .clk (clk), .rst_n (rst_n), .load (dut.b_load), .data (dut.out_tdata));
      end
    end else begin : gen_shared
      fpr_fma_top_ieee #(
        .FUSED      (FUSED),
        .REG_STAGES (REG_STAGES),
        .FMA_CYCLES (FMA_CYCLES),
        .MUL_CYCLES (MUL_CYCLES),
        .ADD_CYCLES (ADD_CYCLES)
      ) dut (
        .clk                (clk),
        .rst_n              (rst_n),
        .fpr_fma_in_tvalid  (in_tvalid),
        .fpr_fma_in_tready  (in_tready),
        .fpr_fma_in1_tdata  (in1),
        .fpr_fma_in2_tdata  (in2),
        .fpr_fma_in3_tdata  (in3),
        .fpr_fma_op         (op),
        .fpr_fma_out_tvalid (out_tvalid),
        .fpr_fma_out_tdata  (out_tdata)
      );

      if (MCP) begin : gen_mcp_check
        // stage 1: the inputs; REG_STAGES = 2 also the stage B D input (from the stage A registers)
        mcp_stable_check #(.W (194), .N (C_A), .NAME ("inputs")) chk_in (
          .clk (clk), .rst_n (rst_n), .load (dut.fpr_fma_ieee_inst.a_load), .data ({in1, in2, in3, op}));
        mcp_stable_check #(.W (64), .N ((REG_STAGES == 2) ? ADD_CYCLES : FMA_CYCLES), .NAME ("output D")) chk_out (
          .clk (clk), .rst_n (rst_n), .load (dut.fpr_fma_ieee_inst.b_load), .data (dut.fpr_fma_ieee_inst.out_tdata));
      end
    end
  endgenerate

  always #5 clk = ~clk;

  // Multicycle window checks, summed over both checkers (whichever DUT branch exists)
  generate
    if (MCP) begin : gen_check
      wire integer chk_err, chk_loads;
      if (INTERNAL_MULT) begin : g
        assign chk_err   = gen_standalone.gen_mcp_check.chk_in.errors + gen_standalone.gen_mcp_check.chk_out.errors;
        assign chk_loads = gen_standalone.gen_mcp_check.chk_in.loads  + gen_standalone.gen_mcp_check.chk_out.loads;
      end else begin : g
        assign chk_err   = gen_shared.gen_mcp_check.chk_in.errors + gen_shared.gen_mcp_check.chk_out.errors;
        assign chk_loads = gen_shared.gen_mcp_check.chk_in.loads  + gen_shared.gen_mcp_check.chk_out.loads;
      end
    end
  endgenerate

  // Output checker, in order
  always @(negedge clk) begin
    if (rst_n && out_tvalid) begin
      if (vec_exp[k] === INVALID) begin
        skipped = skipped + 1;
      end else begin
        n = n + 1;
        if (out_tdata !== vec_exp[k]) begin
          err = err + 1;
          if (err <= 10)
            $display("MISMATCH a=%h b=%h c=%h op=%0d got=%h exp=%h", vec_a[k], vec_b[k], vec_c[k], vec_op[k], out_tdata, vec_exp[k]);
        end
      end
      k = k + 1;
    end
  end

  initial begin
    if (!$value$plusargs("VECTORS=%s", fname)) fname = "work/fpr_fma_ieee_vectors.hex";
    fd = $fopen(fname, "r");
    if (fd == 0) begin
      $display("ERROR: %0s not found. Run sim_ieee/run_sims.sh (it generates the vectors).", fname);
      $finish;
    end
    while (!$feof(fd) && nvec < MAX_VEC) begin
      r = $fscanf(fd, "%16h%16h%16h%1h%16h%16h\n", a, b, c, o, ef, eu);
      if (r == 6) begin
        vec_a[nvec] = a; vec_b[nvec] = b; vec_c[nvec] = c; vec_op[nvec] = o;
        vec_exp[nvec] = FUSED ? ef : eu;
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
        in1 = vec_a[i]; in2 = vec_b[i]; in3 = vec_c[i]; op = vec_op[i][1:0];
        in_tvalid = 1;
      end
      #1 fire = in_tvalid & in_tready; // in_tready only changes on a clock edge
      @(posedge clk);
      if (fire) i = i + 1;
    end
    @(negedge clk);
    in_tvalid = 0;
    repeat (8 * (FMA_CYCLES + MUL_CYCLES + ADD_CYCLES) + 4) @(negedge clk);
    if (MCP) begin
      mcp_err   = gen_check.chk_err;
      mcp_loads = gen_check.chk_loads;
    end
    err = err + mcp_err;

    if (k != nvec) err = err + 1;
    if (MCP)
      $display("fpr_fma FUSED=%0d REG_STAGES=%0d INTERNAL_MULT=%0d FMA/MUL/ADD_CYCLES=%0d/%0d/%0d: checked %0d vectors (%0d out of scope) in %0d cycles, %0d multicycle window loads checked (%0d violations), %0d errors -> %s",
               FUSED, REG_STAGES, INTERNAL_MULT, FMA_CYCLES, MUL_CYCLES, ADD_CYCLES, n, skipped, cycles, mcp_loads, mcp_err, err, (err == 0) ? "PASS" : "FAIL");
    else
      $display("fpr_fma FUSED=%0d REG_STAGES=%0d INTERNAL_MULT=%0d: checked %0d vectors (%0d out of scope), %0d errors -> %s",
               FUSED, REG_STAGES, INTERNAL_MULT, n, skipped, err, (err == 0) ? "PASS" : "FAIL");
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
