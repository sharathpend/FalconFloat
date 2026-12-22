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

// Self-checking testbench for the 1-cycle IEEE two-input units. Define the unit with -DDUT_<NAME>:
//   ADD        fpr_add_ieee
//   MUL        fpr_mul_ieee with INTERNAL_MULT = 1 (standalone)
//   MUL_TOP    fpr_mul_top_ieee, fpr_mul_op = 0 (shared multiplier in the loop)
// Vectors: <a><b><expected> from scripts_ieee/gen_arith_ieee_vectors.py (default work/fpr_add_ieee_vectors.hex or
// work/fpr_mul_ieee_vectors.hex, another with +VECTORS=<file>). Add -DKARATSUBA_MUL or -DCOMBA_MUL for the
// multiplier. sim_ieee/run_sims.sh builds and runs it.
module fpr_binop_ieee_tb;

  // ---------------- stimulus and DUT outputs ----------------
  reg          clk = 0;
  reg          rst_n = 0;
  reg          in_tvalid = 0;
  reg  [63:0]  in1 = 0, in2 = 0;
  wire         out_tvalid;
  wire [63:0]  out_tdata;
  // ---------------- checking ----------------
  reg  [63:0]  vec_a, vec_b, vec_exp;
  reg  [8*256-1:0] fname;
  integer      fd, r, n = 0, err = 0;

  // ---------------- DUT ----------------
`ifdef DUT_ADD
  initial if (!$value$plusargs("VECTORS=%s", fname)) fname = "work/fpr_add_ieee_vectors.hex";
  fpr_add_ieee dut (
    .clk                (clk),
    .rst_n              (rst_n),
    .fpr_add_in_tvalid  (in_tvalid),
    .fpr_add_in1_tdata  (in1),
    .fpr_add_in2_tdata  (in2),
    .fpr_add_out_tvalid (out_tvalid),
    .fpr_add_out_tdata  (out_tdata)
  );
`elsif DUT_MUL
  wire [63:0] unused_mult_in1, unused_mult_in2;
  initial if (!$value$plusargs("VECTORS=%s", fname)) fname = "work/fpr_mul_ieee_vectors.hex";
  fpr_mul_ieee #(
    .INTERNAL_MULT (1)
  ) dut (
    .clk                (clk),
    .rst_n              (rst_n),
    .fpr_mul_in_tvalid  (in_tvalid),
    .fpr_mul_in1_tdata  (in1),
    .fpr_mul_in2_tdata  (in2),
    .uint64_mult_in1    (unused_mult_in1),
    .uint64_mult_in2    (unused_mult_in2),
    .uint64_mult_result (128'd0),
    .fpr_mul_out_tvalid (out_tvalid),
    .fpr_mul_out_tdata  (out_tdata)
  );
`elsif DUT_MUL_TOP
  wire         int64_out_tvalid, uint64_out_tvalid;
  wire [127:0] int64_out_tdata, uint64_out_tdata;
  initial if (!$value$plusargs("VECTORS=%s", fname)) fname = "work/fpr_mul_ieee_vectors.hex";
  fpr_mul_top_ieee dut (
    .clk                   (clk),
    .rst_n                 (rst_n),
    .fpr_mul_in_tvalid     (in_tvalid),
    .fpr_mul_in1_tdata     (in1),
    .fpr_mul_in2_tdata     (in2),
    .fpr_mul_op            (2'b00),
    .fpr_mul_out_tvalid    (out_tvalid),
    .fpr_mul_out_tdata     (out_tdata),
    .int64_mul_out_tvalid  (int64_out_tvalid),
    .int64_mul_out_tdata   (int64_out_tdata),
    .uint64_mul_out_tvalid (uint64_out_tvalid),
    .uint64_mul_out_tdata  (uint64_out_tdata)
  );
`else
  initial begin
    $display("ERROR: define one DUT_<NAME> (see the header)");
    $finish;
  end
`endif

  always #5 clk = ~clk;

  // ---------------- checking ----------------
  initial begin
    #1;
    fd = $fopen(fname, "r");
    if (fd == 0) begin
      $display("ERROR: %0s not found. Run scripts_ieee/gen_arith_ieee_vectors.py first.", fname);
      $finish;
    end

    @(posedge clk);
    @(posedge clk);
    rst_n = 1;

    while (!$feof(fd)) begin
      r = $fscanf(fd, "%16h%16h%16h\n", vec_a, vec_b, vec_exp);
      if (r == 3) begin
        @(negedge clk);
        in1 = vec_a;
        in2 = vec_b;
        in_tvalid = 1;
        @(posedge clk);
        #1; // 1-cycle latency
        n = n + 1;
        if (!out_tvalid || out_tdata !== vec_exp) begin
          err = err + 1;
          if (err <= 10) $display("MISMATCH in1=%h in2=%h got=%h exp=%h", vec_a, vec_b, out_tdata, vec_exp);
        end
      end
    end
    $fclose(fd);
    in_tvalid = 0;

    $display("fpr_binop_ieee_tb: checked %0d vectors, %0d errors -> %s", n, err, (err == 0) ? "PASS" : "FAIL");
    $finish;
  end
endmodule
