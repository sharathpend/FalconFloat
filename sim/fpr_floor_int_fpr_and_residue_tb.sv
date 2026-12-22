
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

// Self-checking testbench for fpr_floor_int_fpr_and_residue.
// Also replays fpr_scale_vectors.hex with scale_en / scale_n (x * 2^n first).
// Generate vectors first:  python3 fpr_floor_int_fpr_and_residue_gen_vectors.py and fpr_scale_gen_vectors.py
// Then:  iverilog -g2012 fpr_floor_int_fpr_and_residue_tb.sv fpr_floor_int_fpr_and_residue.sv fpr_floor_and_residue.sv leading_one_calc.sv fpr_mul_pow2.sv && vvp a.out
module fpr_floor_int_fpr_and_residue_tb;
  reg         clk = 0;
  reg         rst_n = 0;
  reg         in_tvalid = 0;
  reg  [63:0] in_tdata = 0;
  wire        out_tvalid;
  wire [63:0] out_floor_int;
  wire [63:0] out_floor_fpr;
  wire [63:0] out_residue;

  reg  [63:0] vec_in, vec_floor_int, vec_floor_fpr, vec_residue;
  integer     fd, r, n = 0, err_floor_int = 0, err_floor_fpr = 0, err_residue = 0;
  reg                scale_en = 0;
  reg  signed [11:0] scale_n = 0;
  reg  [3:0]         s_en, s_chk;
  reg  [11:0]        s_n;
  reg  [63:0]        s_x;
  reg  [63:0]        se [0:11];
  integer            n_scaled = 0, sm;

  fpr_floor_int_fpr_and_residue dut (
    .clk                                         (clk),
    .rst_n                                       (rst_n),
    .fpr_floor_int_fpr_and_residue_in_tvalid     (in_tvalid),
    .fpr_floor_int_fpr_and_residue_in_tdata      (in_tdata),
    .fpr_floor_int_fpr_and_residue_in_scale_en   (scale_en),
    .fpr_floor_int_fpr_and_residue_in_scale_n    (scale_n),
    .fpr_floor_int_fpr_and_residue_out_tvalid    (out_tvalid),
    .fpr_floor_int_fpr_and_residue_out_floor_int (out_floor_int),
    .fpr_floor_int_fpr_and_residue_out_floor_fpr (out_floor_fpr),
    .fpr_floor_int_fpr_and_residue_out_residue   (out_residue)
  );

  always #5 clk = ~clk;

  initial begin
    fd = $fopen("fpr_floor_int_fpr_and_residue_vectors.hex", "r");
    if (fd == 0) begin
      $display("ERROR: fpr_floor_int_fpr_and_residue_vectors.hex not found. Run fpr_floor_int_fpr_and_residue_gen_vectors.py first.");
      $finish;
    end

    @(posedge clk); @(posedge clk);
    rst_n = 1;

    while (!$feof(fd)) begin
      r = $fscanf(fd, "%16h%16h%16h%16h\n", vec_in, vec_floor_int, vec_floor_fpr, vec_residue);
      if (r == 4) begin
        @(negedge clk);
        in_tdata = vec_in; in_tvalid = 1;
        @(posedge clk); #1;   // 1-cycle latency
        n = n + 1;
        if (!out_tvalid || out_floor_int !== vec_floor_int) begin
          err_floor_int = err_floor_int + 1;
          if (err_floor_int <= 5)
            $display("FLOOR INT MISMATCH  in=%h got=%h exp=%h", vec_in, out_floor_int, vec_floor_int);
        end
        if (!out_tvalid || out_floor_fpr !== vec_floor_fpr) begin
          err_floor_fpr = err_floor_fpr + 1;
          if (err_floor_fpr <= 5)
            $display("FLOOR FPR MISMATCH  in=%h got=%h exp=%h", vec_in, out_floor_fpr, vec_floor_fpr);
        end
        if (!out_tvalid || out_residue !== vec_residue) begin
          err_residue = err_residue + 1;
          if (err_residue <= 5)
            $display("RESIDUE MISMATCH    in=%h got=%h exp=%h", vec_in, out_residue, vec_residue);
        end
      end
    end
    $fclose(fd);

    // Scaled inputs: x * 2^n first (fpr_scale_vectors.hex, mode 0)
    fd = $fopen("fpr_scale_vectors.hex", "r");
    if (fd == 0) begin
      $display("ERROR: fpr_scale_vectors.hex not found. Run fpr_scale_gen_vectors.py first.");
      $finish;
    end
    while (!$feof(fd)) begin
      r = $fscanf(fd, "%1h%3h%1h%16h%16h%16h%16h%16h%16h%16h%16h%16h%16h%16h%16h%16h\n",
                  s_en, s_n, s_chk, s_x, se[0], se[1], se[2], se[3], se[4], se[5], se[6], se[7], se[8], se[9], se[10], se[11]);
      if (r == 16) begin
        for (sm = 0; sm <= 0; sm = sm + 1) begin
          @(negedge clk);
          in_tdata = s_x; scale_en = s_en[0]; scale_n = s_n; in_tvalid = 1;
          @(posedge clk); #1;   // 1-cycle latency
          n_scaled = n_scaled + 1;
          if (s_chk[0] && (!out_tvalid || out_floor_int !== se[3*sm])) begin
            err_floor_int = err_floor_int + 1;
            if (err_floor_int <= 5) $display("SCALED INT MISMATCH mode=%0d x=%h en=%0d n=%0d got=%h exp=%h", sm, s_x, s_en, scale_n, out_floor_int, se[3*sm]);
          end
          if (s_chk[1] && (!out_tvalid || out_floor_fpr !== se[3*sm+1])) begin
            err_floor_fpr = err_floor_fpr + 1;
            if (err_floor_fpr <= 5) $display("SCALED FPR MISMATCH mode=%0d x=%h en=%0d n=%0d got=%h exp=%h", sm, s_x, s_en, scale_n, out_floor_fpr, se[3*sm+1]);
          end
          if (s_chk[2] && (!out_tvalid || out_residue !== se[3*sm+2])) begin
            err_residue = err_residue + 1;
            if (err_residue <= 5) $display("SCALED RESIDUE MISMATCH mode=%0d x=%h en=%0d n=%0d got=%h exp=%h", sm, s_x, s_en, scale_n, out_residue, se[3*sm+2]);
          end
        end
      end
    end
    $fclose(fd);
    scale_en = 0;

    $display("fpr_floor_int_fpr_and_residue: checked %0d vectors (+ %0d scaled), floor int errors %0d, floor fpr errors %0d, residue errors %0d -> %s",
             n, n_scaled, err_floor_int, err_floor_fpr, err_residue, (err_floor_int + err_floor_fpr + err_residue == 0) ? "PASS" : "FAIL");
    $finish;
  end
endmodule
