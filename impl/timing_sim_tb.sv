/*
Disclaimer: This project is provided "AS IS" without warranty for personal,
educational, and research use. See the LICENSE file for the full terms and
restrictions, including non-commercial use conditions.
Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).
*/

`timescale 1ps/1ps

// Post-route timing simulation of one wrapped unit (impl_top from impl/run_impl.py, written by impl/timing_sim.tcl
// as a timesim netlist with SDF delays), to check the multicycle options against real delays: the clock runs at
// the period the build reached, so every multicycle path really takes more than one period.
//
// Outputs are checked at the rising edge, before they change (the value a register after the unit would capture);
// inputs change at the falling edge. Define UNIT_FMA or UNIT_BUTTERFLY. The source drives each input for exactly the cycles the unit counts before it
// accepts (C1, plus one at a butterfly mode change) and then waits, so one input is accepted every ISSUE cycles,
// the fastest the schedule allows; the wrapper's two input register stages delay this by two cycles. Results are
// checked in order against the vector file (FUSED selects the expected value).
module timing_sim_tb #(
  parameter PERIOD_PS = 3000,      // clock period
  parameter C1        = 2,         // cycles of the first stage (FMA_CYCLES, MUL_CYCLES or STAGE1_CYCLES)
  parameter ISSUE     = 2,         // cycles between inputs (>= C1 and >= every later stage's count)
  parameter DRAIN     = 16,        // butterfly: idle cycles before a mode change (>= latency + 4)
  parameter FUSED     = 1,
  parameter NVEC      = 4000,
  parameter VECFILE   = "vectors.hex"
);
  localparam [63:0] INVALID = 64'hFFFF_FFFF_FFFF_FFFF;

  reg  clk = 0;
  reg  rst_n = 0;
  integer fd, r, i, nvec = 0, k = 0, n = 0, skipped = 0, err = 0, cyc;

  always #(PERIOD_PS / 2) clk = ~clk;

`ifdef UNIT_FMA
  reg         in_tvalid = 0;
  reg  [63:0] in1 = 0, in2 = 0, in3 = 0;
  reg  [1:0]  op = 0;
  wire        in_tready, out_tvalid;
  wire [63:0] out_tdata;
  reg  [63:0] vec_a [0:NVEC-1], vec_b [0:NVEC-1], vec_c [0:NVEC-1], vec_exp [0:NVEC-1];
  reg  [3:0]  vec_op [0:NVEC-1];
  reg  [63:0] a, b, c, ef, eu;
  reg  [3:0]  o;

  impl_top dut (
    .clk (clk), .rst_n (rst_n),
    .i_fpr_fma_in_tvalid (in_tvalid), .o_fpr_fma_in_tready (in_tready),
    .i_fpr_fma_in1_tdata (in1), .i_fpr_fma_in2_tdata (in2), .i_fpr_fma_in3_tdata (in3), .i_fpr_fma_op (op),
    .o_fpr_fma_out_tvalid (out_tvalid), .o_fpr_fma_out_tdata (out_tdata)
  );

  always @(posedge clk) begin  // before the outputs change: what a register after the unit would see
    if (rst_n && out_tvalid) begin
      if (vec_exp[k] === INVALID) skipped = skipped + 1;
      else begin
        n = n + 1;
        if (out_tdata !== vec_exp[k]) begin
          err = err + 1;
          if (err <= 10) $display("MISMATCH %0d: a=%h b=%h c=%h op=%0d got=%h exp=%h", k, vec_a[k], vec_b[k], vec_c[k],
                                  vec_op[k], out_tdata, vec_exp[k]);
        end
      end
      k = k + 1;
    end
  end

  initial begin
    fd = $fopen(VECFILE, "r");
    if (fd == 0) begin $display("ERROR: %0s not found", VECFILE); $finish; end
    while (!$feof(fd) && nvec < NVEC) begin
      r = $fscanf(fd, "%16h%16h%16h%1h%16h%16h\n", a, b, c, o, ef, eu);
      if (r == 6) begin
        vec_a[nvec] = a; vec_b[nvec] = b; vec_c[nvec] = c; vec_op[nvec] = o; vec_exp[nvec] = FUSED ? ef : eu;
        nvec = nvec + 1;
      end
    end
    $fclose(fd);
    repeat (20) @(negedge clk);
    rst_n = 1;
    repeat (8) @(negedge clk);
    for (i = 0; i < nvec; i = i + 1) begin
      in1 = vec_a[i]; in2 = vec_b[i]; in3 = vec_c[i]; op = vec_op[i][1:0];
      in_tvalid = 1;
      repeat (C1) @(negedge clk);
      in_tvalid = 0;
      repeat (ISSUE - C1) @(negedge clk);
    end
    repeat (8 * ISSUE + 16) @(negedge clk);
    if (k != nvec) err = err + 1;
    $display("timing_sim fpr_fma period %0d ps, C1 %0d, one input every %0d cycles: %0d results checked (%0d out of scope), %0d of %0d returned, %0d errors -> %s",
             PERIOD_PS, C1, ISSUE, n, skipped, k, nvec, err, (err == 0) ? "PASS" : "FAIL");
    $finish;
  end
`endif

`ifdef UNIT_BUTTERFLY
  reg          in_tvalid = 0, in_mode = 0, in_conj = 0, cur_mode = 0;
  reg  [63:0]  x_re = 0, x_im = 0, y_re = 0, y_im = 0, s_re = 0, s_im = 0;
  wire         in_tready, out_tvalid;
  wire [63:0]  o_x_re, o_x_im, o_y_re, o_y_im;
  reg  [7:0]   vec_ctrl [0:NVEC-1];
  reg  [383:0] vec_in   [0:NVEC-1];
  reg  [255:0] vec_exp  [0:NVEC-1];
  reg  [3:0]   m, cc;
  reg  [63:0]  v [0:13];

  impl_top dut (
    .clk (clk), .rst_n (rst_n),
    .i_fpr_butterfly_in_tvalid (in_tvalid), .o_fpr_butterfly_in_tready (in_tready),
    .i_fpr_butterfly_in_mode (in_mode), .i_fpr_butterfly_in_conj_s (in_conj),
    .i_fpr_butterfly_in_x_re (x_re), .i_fpr_butterfly_in_x_im (x_im), .i_fpr_butterfly_in_y_re (y_re),
    .i_fpr_butterfly_in_y_im (y_im), .i_fpr_butterfly_in_s_re (s_re), .i_fpr_butterfly_in_s_im (s_im),
    .o_fpr_butterfly_out_tvalid (out_tvalid),
    .o_fpr_butterfly_out_x_re (o_x_re), .o_fpr_butterfly_out_x_im (o_x_im),
    .o_fpr_butterfly_out_y_re (o_y_re), .o_fpr_butterfly_out_y_im (o_y_im)
  );

  always @(posedge clk) begin  // before the outputs change: what a register after the unit would see
    if (rst_n && out_tvalid) begin
      if (vec_exp[k][255:192] === INVALID) skipped = skipped + 1;
      else begin
        n = n + 1;
        if ({o_x_re, o_x_im, o_y_re, o_y_im} !== vec_exp[k]) begin
          err = err + 1;
          if (err <= 10) $display("MISMATCH %0d: got %h %h %h %h exp %h", k, o_x_re, o_x_im, o_y_re, o_y_im, vec_exp[k]);
        end
      end
      k = k + 1;
    end
  end

  initial begin
    fd = $fopen(VECFILE, "r");
    if (fd == 0) begin $display("ERROR: %0s not found", VECFILE); $finish; end
    while (!$feof(fd) && nvec < NVEC) begin
      r = $fscanf(fd, "%1h%1h%16h%16h%16h%16h%16h%16h%16h%16h%16h%16h%16h%16h%16h%16h\n",
                  m, cc, v[0], v[1], v[2], v[3], v[4], v[5], v[6], v[7], v[8], v[9], v[10], v[11], v[12], v[13]);
      if (r == 16) begin
        vec_ctrl[nvec] = {m, cc};
        vec_in[nvec]   = {v[0], v[1], v[2], v[3], v[4], v[5]};
        vec_exp[nvec]  = FUSED ? {v[10], v[11], v[12], v[13]} : {v[6], v[7], v[8], v[9]};
        nvec = nvec + 1;
      end
    end
    $fclose(fd);
    repeat (20) @(negedge clk);
    rst_n = 1;
    repeat (8) @(negedge clk);
    for (i = 0; i < nvec; i = i + 1) begin
      in_mode = vec_ctrl[i][4]; in_conj = vec_ctrl[i][0];
      {x_re, x_im, y_re, y_im, s_re, s_im} = vec_in[i];
      cyc = C1;
      if (in_mode != cur_mode) begin  // the pipeline must drain, then the unit takes the new mode (one more cycle)
        repeat (DRAIN) @(negedge clk);
        cyc = C1 + 1;
        cur_mode = in_mode;
      end
      in_tvalid = 1;
      repeat (cyc) @(negedge clk);
      in_tvalid = 0;
      repeat (ISSUE - C1) @(negedge clk);
    end
    repeat (8 * ISSUE + DRAIN) @(negedge clk);
    if (k != nvec) err = err + 1;
    $display("timing_sim fpr_butterfly period %0d ps, C1 %0d, one input every %0d cycles: %0d results checked (%0d out of scope), %0d of %0d returned, %0d errors -> %s",
             PERIOD_PS, C1, ISSUE, n, skipped, k, nvec, err, (err == 0) ? "PASS" : "FAIL");
    $finish;
  end
`endif
endmodule
