/*
Disclaimer: This project is provided "AS IS" without warranty for personal,
educational, and research use. See the LICENSE file for the full terms and
restrictions, including non-commercial use conditions.
Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).
*/

`timescale 1ns / 1ps

// Testbench of fpr_fft (through fpr_fft_top): FFT, iFFT, split and merge from fpr_fft_vectors.hex.
// Pass 1: every case on its own, at the vector file's addresses. After each, the whole memory is compared, so a write to
//   a wrong address is an error too, and the cycle count is compared with the formula in fpr_fft.sv.
// Pass 2: pairs of cases of the same size, the second command waiting while the first one runs.
// sim_ieee/fpr_fft_ieee_tb.sv includes this file with the three macros set for fpr_fft_top_ieee.
`ifndef FFT_TOP
  `define FFT_TB      fpr_fft_tb
  `define FFT_TOP     fpr_fft_top
  `define FFT_VECTORS "fpr_fft_vectors.hex"
`endif
module `FFT_TB;
  parameter LOGN_MAX   = 10;
  parameter NUM_BF     = 1;
  parameter FUSED      = 0;
  parameter REG_STAGES = 1;
  parameter MEM_RD_LAT = 1;
  localparam AW = 11;
  localparam MAXC = 256, MAXW = 16384;

  reg clk = 0, rst_n = 0;
  always #5 clk = ~clk;

  reg           in_tvalid = 0;
  wire          in_tready, done;
  reg  [1:0]    in_op = 0;
  reg  [3:0]    in_logn = 0;
  reg  [AW-1:0] in_src = 0, in_dst = 0;
  reg           wr_en = 0, rd_en = 0;
  reg  [AW-1:0] wr_addr = 0, rd_addr = 0;
  reg  [127:0]  wr_data = 0;
  wire [127:0]  rd_data;

  `FFT_TOP #(.LOGN_MAX(LOGN_MAX), .NUM_BF(NUM_BF), .FUSED(FUSED), .REG_STAGES(REG_STAGES), .AW(AW), .MEM_RD_LAT(MEM_RD_LAT)) dut (
    .clk(clk), .rst_n(rst_n),
    .fpr_fft_in_tvalid(in_tvalid), .fpr_fft_in_tready(in_tready), .fpr_fft_in_op(in_op), .fpr_fft_in_logn(in_logn),
    .fpr_fft_in_src(in_src), .fpr_fft_in_dst(in_dst), .fpr_fft_done(done),
    .host_wr_en(wr_en), .host_wr_addr(wr_addr), .host_wr_data(wr_data),
    .host_rd_en(rd_en), .host_rd_addr(rd_addr), .host_rd_data(rd_data));

  integer c_op[0:MAXC-1], c_logn[0:MAXC-1], c_src[0:MAXC-1], c_dst[0:MAXC-1], c_first[0:MAXC-1];
  reg [127:0] v_in[0:MAXW-1], v_exp[0:MAXW-1];
  reg [127:0] shadow[0:(1<<AW)-1];
  reg [127:0] w0, w1, w2;
  integer fd, r, nc = 0, nw = 0, i, a, k, hw;
  integer err = 0, words = 0, cyc, n1 = 0, n2 = 0, ndone = 0;

  always @(posedge clk) if (done) ndone = ndone + 1;

  function integer cycles(input integer op, input integer logn);
    integer t, d, nl;
    begin
      t  = (1 << logn) / (4 * NUM_BF);
      if (t < 1) t = 1;
      d  = REG_STAGES + MEM_RD_LAT + 6;
      nl = (op < 2 && logn > 1) ? logn - 1 : 1;
      cycles = (nl == 1 || t >= 2 * (d - 1)) ? nl * t + d : nl * (t + d - 1) + 1;
    end
  endfunction

  task load(input integer c, input integer src);
    for (k = 0; k < (1 << (c_logn[c] - 1)); k = k + 1) begin
      @(negedge clk);
      wr_en = 1; wr_addr = src + k; wr_data = v_in[c_first[c] + k];
      shadow[src + k] = wr_data;
    end
    @(negedge clk) wr_en = 0;
  endtask

  task expect_at(input integer c, input integer dst);
    for (k = 0; k < (1 << (c_logn[c] - 1)); k = k + 1) shadow[dst + k] = v_exp[c_first[c] + k];
  endtask

  task command(input integer c, input integer src, input integer dst);
    begin
      in_tvalid = 1; in_op = c_op[c]; in_logn = c_logn[c]; in_src = src; in_dst = dst;
    end
  endtask

  // whole memory against the shadow copy
  task check(input integer c);
    for (a = 0; a < (1 << AW); a = a + 1) begin
      @(negedge clk) begin rd_en = 1; rd_addr = a; end
      @(negedge clk) rd_en = 0;
      repeat (MEM_RD_LAT - 1) @(negedge clk);
      words = words + 1;
      if (rd_data !== shadow[a]) begin
        err = err + 1;
        if (err <= 10) $display("MISMATCH case %0d (op %0d logn %0d) word %0d: got %h expected %h", c, c_op[c], c_logn[c], a, rd_data, shadow[a]);
      end
    end
  endtask

  initial begin
    fd = $fopen(`FFT_VECTORS, "r");
    if (fd == 0) begin
      $display("ERROR: %s not found. Run its generator first.", `FFT_VECTORS);
      $finish;
    end
    while (!$feof(fd)) begin
      r = $fscanf(fd, "%h %h %h %h\n", c_op[nc], c_logn[nc], c_src[nc], c_dst[nc]);
      if (r == 4) begin
        c_first[nc] = nw;
        for (i = 0; i < (1 << (c_logn[nc] - 1)); i = i + 1) begin
          r = $fscanf(fd, "%32h%32h%32h\n", w0, w1, w2);
          v_in[nw] = w0; v_exp[nw] = FUSED ? w2 : w1;
          nw = nw + 1;
        end
        nc = nc + 1;
      end
    end
    $fclose(fd);

    repeat (3) @(negedge clk);
    rst_n = 1;
    for (a = 0; a < (1 << AW); a = a + 1) begin
      @(negedge clk);
      wr_en = 1; wr_addr = a; wr_data = {32'hA5A5A5A5, a, 32'h5A5A5A5A, ~a};
      shadow[a] = wr_data;
    end
    @(negedge clk) wr_en = 0;

    // pass 1
    for (i = 0; i < nc; i = i + 1) if (c_logn[i] <= LOGN_MAX) begin
      load(i, c_src[i]);
      command(i, c_src[i], c_dst[i]);
      expect_at(i, c_dst[i]);
      @(negedge clk) in_tvalid = 0;
      cyc = 1;
      while (!done && cyc < 20000) begin @(negedge clk); cyc = cyc + 1; end
      if (cyc != cycles(c_op[i], c_logn[i])) begin
        err = err + 1;
        $display("CYCLES case %0d (op %0d logn %0d): %0d, formula %0d", i, c_op[i], c_logn[i], cyc, cycles(c_op[i], c_logn[i]));
      end
      check(i);
      n1 = n1 + 1;
    end

    // pass 2
    for (i = 0; i + 1 < nc; i = i + 1) if (c_logn[i] <= LOGN_MAX && c_logn[i] == c_logn[i+1]) begin
      hw = 1 << (c_logn[i] - 1);
      load(i, 0);
      load(i + 1, 2 * hw);
      ndone = 0;
      command(i, 0, hw);
      expect_at(i, hw);
      @(negedge clk) command(i + 1, 2 * hw, 3 * hw);
      expect_at(i + 1, 3 * hw);
      while (!in_tready) @(negedge clk);
      @(negedge clk) in_tvalid = 0;
      while (!in_tready) @(negedge clk);
      @(negedge clk);
      if (ndone != 2) begin err = err + 1; $display("DONE pair %0d: %0d pulses", i, ndone); end
      check(i + 1);
      n2 = n2 + 1;
    end
    if (n1 == 0 || n2 == 0) err = err + 1;

    $display("%m LOGN_MAX=%0d NUM_BF=%0d FUSED=%0d REG_STAGES=%0d MEM_RD_LAT=%0d: %0d transforms, %0d back-to-back pairs, %0d words checked, %0d errors -> %s",
             LOGN_MAX, NUM_BF, FUSED, REG_STAGES, MEM_RD_LAT, n1, n2, words, err, (err == 0) ? "PASS" : "FAIL");
    $finish;
  end
endmodule
