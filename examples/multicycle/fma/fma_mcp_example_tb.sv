// Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
// AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

`timescale 1ns/1ps

// Testbench of fma_mcp_example (FUSED = 0): random (a, b, c, op) with random gaps, expected
// (+/-)(a * b) + (+/-)c from the simulator's own doubles (each operation rounded to nearest even, as fpr_mul and
// fpr_add do for these normal values).
//
// Also checks the input rule the multicycle paths rely on: while in_tvalid & ~in_tready, the unit's inputs must
// not change (the unit's own testbench, sim/fpr_fma_tb.sv, checks every register load window as well).
// Prints a cycle-by-cycle trace of the first results. Ends with "PASS" or "FAIL".
module fma_mcp_example_tb;

  localparam FMA_CYCLES = 2;
  localparam NUM        = 2000;

  reg         clk = 0, rst_n = 0;
  reg         s_valid = 0;
  wire        s_ready;
  reg  [63:0] s_a, s_b, s_c;
  reg  [1:0]  s_op;
  wire        m_valid;
  wire [63:0] m_data;

  always #5 clk = ~clk;

  fma_mcp_example #(.FUSED(0), .FMA_CYCLES(FMA_CYCLES)) dut (
    .clk(clk), .rst_n(rst_n),
    .s_valid(s_valid), .s_ready(s_ready), .s_a(s_a), .s_b(s_b), .s_c(s_c), .s_op(s_op),
    .m_valid(m_valid), .m_data(m_data)
  );

  function [63:0] rnd_fp(input integer emin, input integer emax);
    reg [63:0] r;
    begin
      r        = {$random, $random};
      r[62:52] = 1023 + emin + ($unsigned($random) % (emax - emin + 1));
      rnd_fp   = r;
    end
  endfunction

  reg [63:0] exp_q [0:NUM-1];
  integer n_in = 0, n_out = 0, errors = 0;

  // ---- input rule: the unit's inputs stay unchanged while in_tvalid & ~in_tready
  reg          was_waiting = 0;
  reg  [193:0] held;
  wire [193:0] unit_in = {dut.u_fma.fpr_fma_in1_tdata, dut.u_fma.fpr_fma_in2_tdata, dut.u_fma.fpr_fma_in3_tdata,
                          dut.u_fma.fpr_fma_op};
  always @(posedge clk) begin
    if (rst_n && was_waiting && (!dut.u_fma.fpr_fma_in_tvalid || unit_in !== held)) begin
      $display("INPUT RULE ERROR: input changed while waiting for in_tready");  errors = errors + 1;
    end
    was_waiting = dut.u_fma.fpr_fma_in_tvalid && !dut.u_fma.fpr_fma_in_tready;
    held        = unit_in;
  end

  // ---- trace of the first cycles
  integer cyc = 0;
  always @(posedge clk) begin
    if (rst_n && cyc < 14) begin
      if (cyc == 0) $display("cycle | s_valid s_ready | in_tvalid in_tready | out_tvalid | m_valid");
      $display("%5d |    %b       %b    |     %b         %b     |     %b      |    %b",
               cyc, s_valid, s_ready, dut.u_fma.fpr_fma_in_tvalid, dut.u_fma.fpr_fma_in_tready,
               dut.u_fma.fpr_fma_out_tvalid, m_valid);
    end
    if (rst_n) cyc = cyc + 1;
  end

  // ---- source: random gaps (none at the start, for the trace); holds its data until s_ready
  real ar, br, cr, p;
  reg [63:0] va, vb, vc;
  reg [1:0]  vop;
  initial begin
    repeat (3) @(posedge clk);
    rst_n <= 1;
    while (n_in < NUM) begin
      @(posedge clk);
      if (s_valid && s_ready) begin
        s_valid <= 0;
        n_in = n_in + 1;
      end
      if ((!s_valid || s_ready) && n_in < NUM && (n_in < 3 || ($random & 1))) begin
        va = rnd_fp(-30, 30);  vb = rnd_fp(-30, 30);  vc = rnd_fp(-40, 40);  vop = $random;
        ar = $bitstoreal(va);  br = $bitstoreal(vb);  cr = $bitstoreal(vc);
        p  = ar * br;
        exp_q[n_in] = $realtobits((vop[1] ? -p : p) + (vop[0] ? -cr : cr));
        s_a <= va;  s_b <= vb;  s_c <= vc;  s_op <= vop;   // nonblocking: sampled at the next edge
        s_valid <= 1;
      end
    end
    s_valid <= 0;
  end

  // ---- sink
  always @(posedge clk) begin
    if (m_valid) begin
      if (m_data !== exp_q[n_out]) begin
        if (errors < 10) $display("MISMATCH %0d: got %h, expected %h", n_out, m_data, exp_q[n_out]);
        errors = errors + 1;
      end
      n_out = n_out + 1;
      if (n_out == NUM) begin
        $display("%0d results, %0d errors: %s", n_out, errors, errors == 0 ? "PASS" : "FAIL");
        $finish;
      end
    end
  end

  initial begin
    #(NUM * 100 * 10);
    $display("TIMEOUT after %0d results: FAIL", n_out);
    $finish;
  end

endmodule
