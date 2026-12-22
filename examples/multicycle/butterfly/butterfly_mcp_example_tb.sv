// Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
// AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

`timescale 1ns/1ps

// Testbench of butterfly_mcp_example (FUSED = 0): runs of forward and inverse butterflies with random lengths,
// random conj_s and random gaps. Expected results from the simulator's own doubles, in FALCON's order of operations
// (complex multiply as in FPC_MUL: re = a_re*b_re - a_im*b_im, im = a_re*b_im + a_im*b_re, each operation rounded).
//
// Also checks the input rule (no input change while in_tvalid & ~in_tready). Prints a cycle-by-cycle trace of the
// start, which includes a mode change. Ends with "PASS" or "FAIL".
module butterfly_mcp_example_tb;

  localparam NUM = 2000;

  reg         clk = 0, rst_n = 0;
  reg         s_valid = 0;
  wire        s_ready;
  reg         s_mode, s_conj_s;
  reg  [63:0] s_x_re, s_x_im, s_y_re, s_y_im, s_s_re, s_s_im;
  wire        m_valid;
  wire [63:0] m_x_re, m_x_im, m_y_re, m_y_im;

  always #5 clk = ~clk;

  butterfly_mcp_example #(.FUSED(0), .STAGE1_CYCLES(2), .STAGE2_CYCLES(2), .STAGE3_CYCLES(2)) dut (
    .clk(clk), .rst_n(rst_n),
    .s_valid(s_valid), .s_ready(s_ready), .s_mode(s_mode), .s_conj_s(s_conj_s),
    .s_x_re(s_x_re), .s_x_im(s_x_im), .s_y_re(s_y_re), .s_y_im(s_y_im), .s_s_re(s_s_re), .s_s_im(s_s_im),
    .m_valid(m_valid), .m_x_re(m_x_re), .m_x_im(m_x_im), .m_y_re(m_y_re), .m_y_im(m_y_im)
  );

  function [63:0] rnd_fp(input integer emin, input integer emax);
    reg [63:0] r;
    begin
      r        = {$random, $random};
      r[62:52] = 1023 + emin + ($unsigned($random) % (emax - emin + 1));
      rnd_fp   = r;
    end
  endfunction

  reg [255:0] exp_q [0:NUM-1];   // {x_re, x_im, y_re, y_im}
  integer n_in = 0, n_out = 0, errors = 0;

  // ---- input rule
  reg          was_waiting = 0;
  reg  [385:0] held;
  wire [385:0] unit_in = {dut.u_bfly.fpr_butterfly_in_mode, dut.u_bfly.fpr_butterfly_in_conj_s,
                          dut.u_bfly.fpr_butterfly_in_x_re, dut.u_bfly.fpr_butterfly_in_x_im,
                          dut.u_bfly.fpr_butterfly_in_y_re, dut.u_bfly.fpr_butterfly_in_y_im,
                          dut.u_bfly.fpr_butterfly_in_s_re, dut.u_bfly.fpr_butterfly_in_s_im};
  always @(posedge clk) begin
    if (rst_n && was_waiting && (!dut.u_bfly.fpr_butterfly_in_tvalid || unit_in !== held)) begin
      $display("INPUT RULE ERROR: input changed while waiting for in_tready");  errors = errors + 1;
    end
    was_waiting = dut.u_bfly.fpr_butterfly_in_tvalid && !dut.u_bfly.fpr_butterfly_in_tready;
    held        = unit_in;
  end

  // ---- trace of the start: 3 forward butterflies, then inverse ones
  integer cyc = 0;
  always @(posedge clk) begin
    if (rst_n && cyc < 22) begin
      if (cyc == 0) $display("cycle | in_tvalid in_mode in_tready | out_tvalid");
      $display("%5d |     %b        %b        %b     |     %b", cyc,
               dut.u_bfly.fpr_butterfly_in_tvalid, dut.u_bfly.fpr_butterfly_in_mode,
               dut.u_bfly.fpr_butterfly_in_tready, dut.u_bfly.fpr_butterfly_out_tvalid);
    end
    if (rst_n) cyc = cyc + 1;
  end

  // ---- reference
  task automatic cmul(input real a_re, a_im, b_re, b_im, output real r_re, r_im);
    begin
      r_re = a_re * b_re - a_im * b_im;
      r_im = a_re * b_im + a_im * b_re;
    end
  endtask

  // ---- source
  real xr, xi, yr, yi, sr, si, tr, ti, dr, di, ox_r, ox_i, oy_r, oy_i;
  reg [63:0] v [0:5];
  reg        vmode, vconj;
  integer    run_left = 3, i;
  initial begin
    vmode = 0;
    repeat (3) @(posedge clk);
    rst_n <= 1;
    while (n_in < NUM) begin
      @(posedge clk);
      if (s_valid && s_ready) begin
        s_valid <= 0;
        n_in = n_in + 1;
      end
      if ((!s_valid || s_ready) && n_in < NUM && (n_in < 8 || ($random & 1))) begin
        if (run_left == 0) begin                       // switch mode after each run
          vmode    = ~vmode;
          run_left = (n_in < 8) ? 5 : 1 + ($unsigned($random) % 10);
        end
        run_left = run_left - 1;
        vconj = $random;
        for (i = 0; i < 6; i = i + 1) v[i] = rnd_fp(-20, 20);
        xr = $bitstoreal(v[0]);  xi = $bitstoreal(v[1]);  yr = $bitstoreal(v[2]);  yi = $bitstoreal(v[3]);
        sr = $bitstoreal(v[4]);  si = vconj ? -$bitstoreal(v[5]) : $bitstoreal(v[5]);
        if (!vmode) begin
          cmul(yr, yi, sr, si, tr, ti);
          ox_r = xr + tr;  ox_i = xi + ti;  oy_r = xr - tr;  oy_i = xi - ti;
        end else begin
          ox_r = xr + yr;  ox_i = xi + yi;  dr = xr - yr;  di = xi - yi;
          cmul(dr, di, sr, si, oy_r, oy_i);
        end
        exp_q[n_in] = {$realtobits(ox_r), $realtobits(ox_i), $realtobits(oy_r), $realtobits(oy_i)};
        s_mode <= vmode;  s_conj_s <= vconj;
        s_x_re <= v[0];  s_x_im <= v[1];  s_y_re <= v[2];  s_y_im <= v[3];  s_s_re <= v[4];  s_s_im <= v[5];
        s_valid <= 1;
      end
    end
    s_valid <= 0;
  end

  // ---- sink
  always @(posedge clk) begin
    if (m_valid) begin
      if ({m_x_re, m_x_im, m_y_re, m_y_im} !== exp_q[n_out]) begin
        if (errors < 10) $display("MISMATCH %0d: got %h, expected %h", n_out, {m_x_re, m_x_im, m_y_re, m_y_im},
                                  exp_q[n_out]);
        errors = errors + 1;
      end
      n_out = n_out + 1;
      if (n_out == NUM) begin
        $display("%0d butterflies, %0d errors: %s", n_out, errors, errors == 0 ? "PASS" : "FAIL");
        $finish;
      end
    end
  end

  initial begin
    #(NUM * 100 * 10);
    $display("TIMEOUT after %0d butterflies: FAIL", n_out);
    $finish;
  end

endmodule
