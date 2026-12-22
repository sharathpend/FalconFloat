// Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
// AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

`timescale 1ns/1ps

// Testbench of basic_mcp_example: random (a, b, c), expected floor(a * b + c) from the simulator's own doubles
// (IEEE round to nearest even, which is what fpr_mul and fpr_add give for these normal values).
//
// Simulation cannot show a multicycle timing failure (everything settles at once), so it also checks the schedule:
// at every point where a result is taken, the inputs of that unit (data and in_tvalid) must have been unchanged for
// at least N cycles. That is what the set_multicycle_path N lines assume.
//
// Prints a cycle-by-cycle trace of the first result. Ends with "PASS" or "FAIL".
module basic_mcp_example_tb;

  localparam MUL_N = 3, ADD_N = 2, FLOOR_N = 2;
  localparam NUM   = 2000;

  reg         clk = 0, rst_n = 0;
  reg         in_valid = 0;
  wire        in_ready;
  reg  [63:0] in_a, in_b, in_c;
  wire        out_valid;
  wire [63:0] out_y;

  always #5 clk = ~clk;

  basic_mcp_example #(.MUL_N(MUL_N), .ADD_N(ADD_N), .FLOOR_N(FLOOR_N)) dut (
    .clk(clk), .rst_n(rst_n),
    .in_valid(in_valid), .in_ready(in_ready), .in_a(in_a), .in_b(in_b), .in_c(in_c),
    .out_valid(out_valid), .out_y(out_y)
  );

  // random normal double, exponent in [emin, emax]
  function [63:0] rnd_fp(input integer emin, input integer emax);
    reg [63:0] r;
    begin
      r        = {$random, $random};
      r[62:52] = 1023 + emin + ($unsigned($random) % (emax - emin + 1));
      rnd_fp   = r;
    end
  endfunction

  // ---- expected results, in input order
  reg [63:0] exp_q [0:NUM-1];
  integer n_in = 0, n_out = 0, errors = 0;

  // ---- schedule check: cycles each unit's inputs have been unchanged (counted at the clock edge)
  integer stab_mul = 0, stab_add = 0, stab_flr = 0;
  reg [128:0] prev_mul, prev_add;
  reg [64:0]  prev_flr;
  wire [128:0] cur_mul = {dut.st == dut.S_MUL, dut.a_r, dut.b_r};
  wire [128:0] cur_add = {dut.st == dut.S_ADD, dut.p_r, dut.c_r};
  wire [64:0]  cur_flr = {dut.st == dut.S_FLR, dut.s_r};

  always @(posedge clk) begin
    stab_mul = (cur_mul === prev_mul) ? stab_mul + 1 : 1;  prev_mul = cur_mul;
    stab_add = (cur_add === prev_add) ? stab_add + 1 : 1;  prev_add = cur_add;
    stab_flr = (cur_flr === prev_flr) ? stab_flr + 1 : 1;  prev_flr = cur_flr;
    // a result is taken at the end of this cycle: its unit's inputs must have been stable for N cycles before it
    if (rst_n && dut.st == dut.S_MUL && dut.cnt == MUL_N && stab_mul < MUL_N + 1) begin
      $display("SCHEDULE ERROR: fpr_mul inputs stable for only %0d cycles", stab_mul - 1);  errors = errors + 1;
    end
    if (rst_n && dut.st == dut.S_ADD && dut.cnt == ADD_N && stab_add < ADD_N + 1) begin
      $display("SCHEDULE ERROR: fpr_add inputs stable for only %0d cycles", stab_add - 1);  errors = errors + 1;
    end
    if (rst_n && dut.st == dut.S_FLR && dut.cnt == FLOOR_N && stab_flr < FLOOR_N + 1) begin
      $display("SCHEDULE ERROR: fpr_floor inputs stable for only %0d cycles", stab_flr - 1);  errors = errors + 1;
    end
  end

  // ---- trace of the first result
  integer cyc = 0;
  always @(posedge clk) begin
    if (rst_n && cyc < 15) begin
      if (cyc == 0)
        $display("cycle | in_valid in_ready | state cnt | mul_tvalid add_tvalid floor_tvalid | out_valid");
      $display("%5d |    %b        %b    |  %s   %0d  |     %b          %b           %b       |     %b",
               cyc, in_valid, in_ready,
               dut.st == 0 ? "IDLE" : dut.st == 1 ? "MUL " : dut.st == 2 ? "ADD " : "FLR ", dut.cnt,
               dut.u_mul.fpr_mul_in_tvalid, dut.u_add.fpr_add_in_tvalid, dut.u_floor.fpr_floor_in_tvalid, out_valid);
    end
    if (rst_n) cyc = cyc + 1;
  end

  // ---- source: random gaps; holds (a, b, c) until in_ready
  real ar, br, cr;
  reg [63:0] va, vb, vc;
  initial begin
    repeat (3) @(posedge clk);
    rst_n <= 1;
    while (n_in < NUM) begin
      @(posedge clk);
      if (in_valid && in_ready) begin
        in_valid <= 0;
        n_in = n_in + 1;
      end
      if ((!in_valid || in_ready) && n_in < NUM && ($random & 1)) begin
        va = rnd_fp(-10, 20);
        vb = rnd_fp(-10, 20);
        vc = rnd_fp(-5, 30);
        ar = $bitstoreal(va);  br = $bitstoreal(vb);  cr = $bitstoreal(vc);
        exp_q[n_in] = longint'($floor(ar * br + cr));  // an integer below 2^62 here, so the cast is exact
        in_a <= va;  in_b <= vb;  in_c <= vc;        // nonblocking: the DUT samples the old values at this edge
        in_valid <= 1;
      end
    end
    in_valid <= 0;
  end

  // ---- sink
  always @(posedge clk) begin
    if (out_valid) begin
      if (out_y !== exp_q[n_out]) begin
        if (errors < 10)
          $display("MISMATCH %0d: got %h, expected %h", n_out, out_y, exp_q[n_out]);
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
    #(NUM * 200 * 10);
    $display("TIMEOUT after %0d results: FAIL", n_out);
    $finish;
  end

endmodule
