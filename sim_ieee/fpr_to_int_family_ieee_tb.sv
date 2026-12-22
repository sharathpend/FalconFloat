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

// Self-checking testbench for the IEEE double -> integer units. One file for the whole family: define the unit with
// -DDUT_<NAME>, one of FLOOR, CEIL, TRUNC, ROUND, FLOOR_AND_RESIDUE, CEIL_AND_RESIDUE, FLOOR_INT_FPR_AND_RESIDUE,
// CEIL_INT_FPR_AND_RESIDUE, TO_INT. It reads the vectors of scripts_ieee/gen_to_int_ieee_vectors.py
// (default sim_ieee/work/fpr_to_int_ieee_vectors.hex, another with +VECTORS=<file>), applies the lines of its mode
// (all four modes for TO_INT) and checks the outputs the unit has. sim_ieee/run_sims.sh builds and runs it.
module fpr_to_int_family_ieee_tb;

  // ---------------- stimulus and DUT outputs ----------------
  reg                clk = 0;
  reg                rst_n = 0;
  reg                in_tvalid = 0;
  reg         [63:0] in_tdata = 0;
  reg                scale_en = 0;
  reg  signed [11:0] scale_n = 0;
  reg         [1:0]  mode = 0;
  wire               out_tvalid;
  wire        [63:0] out_int;
  wire        [63:0] out_fpr;
  wire        [63:0] out_residue;
  // ---------------- checking ----------------
  reg         [3:0]  v_mode, v_en;
  reg         [11:0] v_n;
  reg         [63:0] v_x, v_int, v_fpr, v_res;
  reg         [1:0]  dut_mode;    // the mode a fixed-mode unit computes
  reg                all_modes;   // TO_INT: every line
  reg                has_fpr, has_res;
  reg         [8*256-1:0] fname;
  integer            fd, r, n = 0, err = 0;

  // ---------------- DUT ----------------
`ifdef DUT_FLOOR
  initial begin
    dut_mode = 0;
    all_modes = 0;
    has_fpr = 0;
    has_res = 0;
  end
  assign out_fpr = 64'd0;
  assign out_residue = 64'd0;
  fpr_floor_ieee dut (
    .clk                   (clk),
    .rst_n                 (rst_n),
    .fpr_floor_in_tvalid   (in_tvalid),
    .fpr_floor_in_tdata    (in_tdata),
    .fpr_floor_in_scale_en (scale_en),
    .fpr_floor_in_scale_n  (scale_n),
    .fpr_floor_out_tvalid  (out_tvalid),
    .fpr_floor_out_tdata   (out_int)
  );
`elsif DUT_CEIL
  initial begin
    dut_mode = 1;
    all_modes = 0;
    has_fpr = 0;
    has_res = 0;
  end
  assign out_fpr = 64'd0;
  assign out_residue = 64'd0;
  fpr_ceil_ieee dut (
    .clk                  (clk),
    .rst_n                (rst_n),
    .fpr_ceil_in_tvalid   (in_tvalid),
    .fpr_ceil_in_tdata    (in_tdata),
    .fpr_ceil_in_scale_en (scale_en),
    .fpr_ceil_in_scale_n  (scale_n),
    .fpr_ceil_out_tvalid  (out_tvalid),
    .fpr_ceil_out_tdata   (out_int)
  );
`elsif DUT_TRUNC
  initial begin
    dut_mode = 2;
    all_modes = 0;
    has_fpr = 0;
    has_res = 0;
  end
  assign out_fpr = 64'd0;
  assign out_residue = 64'd0;
  fpr_trunc_ieee dut (
    .clk                   (clk),
    .rst_n                 (rst_n),
    .fpr_trunc_in_tvalid   (in_tvalid),
    .fpr_trunc_in_tdata    (in_tdata),
    .fpr_trunc_in_scale_en (scale_en),
    .fpr_trunc_in_scale_n  (scale_n),
    .fpr_trunc_out_tvalid  (out_tvalid),
    .fpr_trunc_out_tdata   (out_int)
  );
`elsif DUT_ROUND
  initial begin
    dut_mode = 3;
    all_modes = 0;
    has_fpr = 0;
    has_res = 0;
  end
  assign out_fpr = 64'd0;
  assign out_residue = 64'd0;
  fpr_round_ieee dut (
    .clk                   (clk),
    .rst_n                 (rst_n),
    .fpr_round_in_tvalid   (in_tvalid),
    .fpr_round_in_tdata    (in_tdata),
    .fpr_round_in_scale_en (scale_en),
    .fpr_round_in_scale_n  (scale_n),
    .fpr_round_out_tvalid  (out_tvalid),
    .fpr_round_out_tdata   (out_int)
  );
`elsif DUT_FLOOR_AND_RESIDUE
  initial begin
    dut_mode = 0;
    all_modes = 0;
    has_fpr = 0;
    has_res = 1;
  end
  assign out_fpr = 64'd0;
  fpr_floor_and_residue_ieee dut (
    .clk                               (clk),
    .rst_n                             (rst_n),
    .fpr_floor_and_residue_in_tvalid   (in_tvalid),
    .fpr_floor_and_residue_in_tdata    (in_tdata),
    .fpr_floor_and_residue_in_scale_en (scale_en),
    .fpr_floor_and_residue_in_scale_n  (scale_n),
    .fpr_floor_and_residue_out_tvalid  (out_tvalid),
    .fpr_floor_and_residue_out_floor   (out_int),
    .fpr_floor_and_residue_out_residue (out_residue)
  );
`elsif DUT_CEIL_AND_RESIDUE
  initial begin
    dut_mode = 1;
    all_modes = 0;
    has_fpr = 0;
    has_res = 1;
  end
  assign out_fpr = 64'd0;
  fpr_ceil_and_residue_ieee dut (
    .clk                              (clk),
    .rst_n                            (rst_n),
    .fpr_ceil_and_residue_in_tvalid   (in_tvalid),
    .fpr_ceil_and_residue_in_tdata    (in_tdata),
    .fpr_ceil_and_residue_in_scale_en (scale_en),
    .fpr_ceil_and_residue_in_scale_n  (scale_n),
    .fpr_ceil_and_residue_out_tvalid  (out_tvalid),
    .fpr_ceil_and_residue_out_ceil    (out_int),
    .fpr_ceil_and_residue_out_residue (out_residue)
  );
`elsif DUT_FLOOR_INT_FPR_AND_RESIDUE
  initial begin
    dut_mode = 0;
    all_modes = 0;
    has_fpr = 1;
    has_res = 1;
  end
  fpr_floor_int_fpr_and_residue_ieee dut (
    .clk                                         (clk),
    .rst_n                                       (rst_n),
    .fpr_floor_int_fpr_and_residue_in_tvalid     (in_tvalid),
    .fpr_floor_int_fpr_and_residue_in_tdata      (in_tdata),
    .fpr_floor_int_fpr_and_residue_in_scale_en   (scale_en),
    .fpr_floor_int_fpr_and_residue_in_scale_n    (scale_n),
    .fpr_floor_int_fpr_and_residue_out_tvalid    (out_tvalid),
    .fpr_floor_int_fpr_and_residue_out_floor_int (out_int),
    .fpr_floor_int_fpr_and_residue_out_floor_fpr (out_fpr),
    .fpr_floor_int_fpr_and_residue_out_residue   (out_residue)
  );
`elsif DUT_CEIL_INT_FPR_AND_RESIDUE
  initial begin
    dut_mode = 1;
    all_modes = 0;
    has_fpr = 1;
    has_res = 1;
  end
  fpr_ceil_int_fpr_and_residue_ieee dut (
    .clk                                       (clk),
    .rst_n                                     (rst_n),
    .fpr_ceil_int_fpr_and_residue_in_tvalid    (in_tvalid),
    .fpr_ceil_int_fpr_and_residue_in_tdata     (in_tdata),
    .fpr_ceil_int_fpr_and_residue_in_scale_en  (scale_en),
    .fpr_ceil_int_fpr_and_residue_in_scale_n   (scale_n),
    .fpr_ceil_int_fpr_and_residue_out_tvalid   (out_tvalid),
    .fpr_ceil_int_fpr_and_residue_out_ceil_int (out_int),
    .fpr_ceil_int_fpr_and_residue_out_ceil_fpr (out_fpr),
    .fpr_ceil_int_fpr_and_residue_out_residue  (out_residue)
  );
`elsif DUT_TO_INT
  initial begin
    dut_mode = 0;
    all_modes = 1;
    has_fpr = 1;
    has_res = 1;
  end
  fpr_to_int_ieee dut (
    .clk                    (clk),
    .rst_n                  (rst_n),
    .fpr_to_int_in_tvalid   (in_tvalid),
    .fpr_to_int_in_tdata    (in_tdata),
    .fpr_to_int_in_scale_en (scale_en),
    .fpr_to_int_in_scale_n  (scale_n),
    .fpr_to_int_mode        (mode),
    .fpr_to_int_out_tvalid  (out_tvalid),
    .fpr_to_int_out_int     (out_int),
    .fpr_to_int_out_fpr     (out_fpr),
    .fpr_to_int_out_residue (out_residue)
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
    if (!$value$plusargs("VECTORS=%s", fname)) fname = "work/fpr_to_int_ieee_vectors.hex";
    fd = $fopen(fname, "r");
    if (fd == 0) begin
      $display("ERROR: %0s not found. Run scripts_ieee/gen_to_int_ieee_vectors.py first.", fname);
      $finish;
    end

    @(posedge clk);
    @(posedge clk);
    rst_n = 1;

    while (!$feof(fd)) begin
      r = $fscanf(fd, "%1h%1h%3h%16h%16h%16h%16h\n", v_mode, v_en, v_n, v_x, v_int, v_fpr, v_res);
      if (r == 7 && (all_modes || v_mode[1:0] == dut_mode)) begin
        @(negedge clk);
        in_tdata = v_x;
        scale_en = v_en[0];
        scale_n = v_n;
        mode = v_mode[1:0];
        in_tvalid = 1;
        @(posedge clk);
        #1; // 1-cycle latency
        n = n + 1;
        if (!out_tvalid || out_int !== v_int || (has_fpr && out_fpr !== v_fpr) || (has_res && out_residue !== v_res)) begin
          err = err + 1;
          if (err <= 10)
            $display("MISMATCH mode=%0d x=%h en=%0d n=%0d got int=%h fpr=%h res=%h exp int=%h fpr=%h res=%h",
                     v_mode, v_x, v_en, $signed(v_n), out_int, out_fpr, out_residue, v_int, v_fpr, v_res);
        end
      end
    end
    $fclose(fd);
    in_tvalid = 0;

    $display("fpr_to_int_family_ieee_tb: checked %0d vectors, %0d errors -> %s", n, err, (err == 0) ? "PASS" : "FAIL");
    $finish;
  end
endmodule
