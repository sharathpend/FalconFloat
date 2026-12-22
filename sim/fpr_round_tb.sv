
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

// Self-checking testbench for fpr_round.
// Also replays fpr_scale_vectors.hex with scale_en / scale_n (x * 2^n first).
// Generate vectors first:  python3 fpr_round_gen_vectors.py and fpr_scale_gen_vectors.py
// Then:  iverilog -g2012 fpr_round_tb.sv fpr_round.sv fpr_mul_pow2.sv && vvp a.out
module fpr_round_tb;
  reg         clk = 0;
  reg         rst_n = 0;
  reg         in_tvalid = 0;
  reg  [63:0] in_tdata = 0;
  wire        out_tvalid;
  wire [63:0] out_tdata;

  reg  [63:0] vec_in, vec_exp;
  integer     fd, r, n = 0, err = 0;
  reg                scale_en = 0;
  reg  signed [11:0] scale_n = 0;
  reg  [3:0]         s_en, s_chk;
  reg  [11:0]        s_n;
  reg  [63:0]        s_x;
  reg  [63:0]        se [0:11];
  integer            n_scaled = 0, sm;

  fpr_round dut (
    .clk                   (clk),
    .rst_n                 (rst_n),
    .fpr_round_in_tvalid   (in_tvalid),
    .fpr_round_in_tdata    (in_tdata),
    .fpr_round_in_scale_en (scale_en),
    .fpr_round_in_scale_n  (scale_n),
    .fpr_round_out_tvalid  (out_tvalid),
    .fpr_round_out_tdata   (out_tdata)
  );

  always #5 clk = ~clk;

  initial begin
    fd = $fopen("fpr_round_vectors.hex", "r");
    if (fd == 0) begin
      $display("ERROR: fpr_round_vectors.hex not found. Run fpr_round_gen_vectors.py first.");
      $finish;
    end

    @(posedge clk); @(posedge clk);
    rst_n = 1;

    while (!$feof(fd)) begin
      r = $fscanf(fd, "%16h%16h\n", vec_in, vec_exp);
      if (r == 2) begin
        @(negedge clk);
        in_tdata = vec_in; in_tvalid = 1;
        @(posedge clk); #1;   // 1-cycle latency
        n = n + 1;
        if (!out_tvalid || out_tdata !== vec_exp) begin
          err = err + 1;
          if (err <= 10)
            $display("MISMATCH in=%h got=%h exp=%h", vec_in, out_tdata, vec_exp);
        end
      end
    end
    $fclose(fd);

    // Scaled inputs: x * 2^n first (fpr_scale_vectors.hex, mode 3)
    fd = $fopen("fpr_scale_vectors.hex", "r");
    if (fd == 0) begin
      $display("ERROR: fpr_scale_vectors.hex not found. Run fpr_scale_gen_vectors.py first.");
      $finish;
    end
    while (!$feof(fd)) begin
      r = $fscanf(fd, "%1h%3h%1h%16h%16h%16h%16h%16h%16h%16h%16h%16h%16h%16h%16h%16h\n",
                  s_en, s_n, s_chk, s_x, se[0], se[1], se[2], se[3], se[4], se[5], se[6], se[7], se[8], se[9], se[10], se[11]);
      if (r == 16) begin
        for (sm = 3; sm <= 3; sm = sm + 1) begin
          @(negedge clk);
          in_tdata = s_x; scale_en = s_en[0]; scale_n = s_n; in_tvalid = 1;
          @(posedge clk); #1;   // 1-cycle latency
          n_scaled = n_scaled + 1;
          if (s_chk[0] && (!out_tvalid || out_tdata !== se[3*sm])) begin
            err = err + 1;
            if (err <= 5) $display("SCALED INT MISMATCH mode=%0d x=%h en=%0d n=%0d got=%h exp=%h", sm, s_x, s_en, scale_n, out_tdata, se[3*sm]);
          end
        end
      end
    end
    $fclose(fd);
    scale_en = 0;

    $display("fpr_round: checked %0d vectors (+ %0d scaled), %0d errors -> %s", n, n_scaled, err, (err == 0) ? "PASS" : "FAIL");
    $finish;
  end
endmodule
