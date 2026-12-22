// Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
// AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

`timescale 1ns/1ps

// Testbench of mac_mcp_example (FUSED = 0): random dot products of 1 to 8 terms with random gaps, expected
// sum = a0*b0 + a1*b1 + ... computed in the same order with the simulator's own doubles (each product and each sum
// rounded to nearest even, as fpr_mul and fpr_add do).
//
// Also checks the input rule (no input change while in_tvalid & ~in_tready). Prints a cycle-by-cycle trace of the
// first sum. Ends with "PASS" or "FAIL".
module mac_mcp_example_tb;

  localparam NUM = 500;   // sums

  reg         clk = 0, rst_n = 0;
  reg         s_valid = 0;
  wire        s_ready;
  reg  [63:0] s_a, s_b;
  reg         s_clear, s_last;
  wire        m_valid;
  wire [63:0] m_data;

  always #5 clk = ~clk;

  mac_mcp_example #(.FUSED(0), .MUL_CYCLES(2), .ADD_CYCLES(2)) dut (
    .clk(clk), .rst_n(rst_n),
    .s_valid(s_valid), .s_ready(s_ready), .s_a(s_a), .s_b(s_b), .s_clear(s_clear), .s_last(s_last),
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
  integer n_sum = 0, n_out = 0, errors = 0;

  // ---- input rule
  reg          was_waiting = 0;
  reg  [128:0] held;
  wire [128:0] unit_in = {dut.u_mac.fpr_mac_in1_tdata, dut.u_mac.fpr_mac_in2_tdata, dut.u_mac.fpr_mac_in_acc_clear};
  always @(posedge clk) begin
    if (rst_n && was_waiting && (!dut.u_mac.fpr_mac_in_tvalid || unit_in !== held)) begin
      $display("INPUT RULE ERROR: input changed while waiting for in_tready");  errors = errors + 1;
    end
    was_waiting = dut.u_mac.fpr_mac_in_tvalid && !dut.u_mac.fpr_mac_in_tready;
    held        = unit_in;
  end

  // ---- trace of the first sum
  integer cyc = 0;
  always @(posedge clk) begin
    if (rst_n && cyc < 20) begin
      if (cyc == 0) $display("cycle | in_tvalid acc_clear last in_tready | out_tvalid | m_valid");
      $display("%5d |     %b         %b       %b      %b     |     %b      |    %b",
               cyc, dut.u_mac.fpr_mac_in_tvalid, dut.u_mac.fpr_mac_in_acc_clear, dut.src_last,
               dut.u_mac.fpr_mac_in_tready, dut.u_mac.fpr_mac_out_tvalid, m_valid);
    end
    if (rst_n) cyc = cyc + 1;
  end

  // ---- source: one sum after the other, random gaps between terms (none in the first sum, for the trace)
  real acc;
  reg [63:0] va, vb;
  integer len, k;
  initial begin
    repeat (3) @(posedge clk);
    rst_n <= 1;
    for (n_sum = 0; n_sum < NUM; n_sum = n_sum + 1) begin
      len = (n_sum == 0) ? 4 : 1 + ($unsigned($random) % 8);
      for (k = 0; k < len; k = k + 1) begin
        while (n_sum > 0 && ($random & 1)) @(posedge clk);          // gap
        va = rnd_fp(-20, 20);  vb = rnd_fp(-20, 20);
        acc = (k == 0) ? $bitstoreal(va) * $bitstoreal(vb) : acc + $bitstoreal(va) * $bitstoreal(vb);
        s_a <= va;  s_b <= vb;  s_clear <= (k == 0);  s_last <= (k == len - 1);
        s_valid <= 1;
        @(posedge clk);
        while (!s_ready) @(posedge clk);                             // hold until taken
        s_valid <= 0;
      end
      exp_q[n_sum] = $realtobits(acc);
    end
  end

  // ---- sink
  always @(posedge clk) begin
    if (m_valid) begin
      if (m_data !== exp_q[n_out]) begin
        if (errors < 10) $display("MISMATCH sum %0d: got %h, expected %h", n_out, m_data, exp_q[n_out]);
        errors = errors + 1;
      end
      n_out = n_out + 1;
      if (n_out == NUM) begin
        $display("%0d sums, %0d errors: %s", n_out, errors, errors == 0 ? "PASS" : "FAIL");
        $finish;
      end
    end
  end

  initial begin
    #(NUM * 8 * 20 * 10);
    $display("TIMEOUT after %0d sums: FAIL", n_out);
    $finish;
  end

endmodule
