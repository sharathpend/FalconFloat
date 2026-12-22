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

`include "defines.vh"

// IEEE-754 version of rtl/fpr_fft.sv (see rtl_ieee/README.md): the butterflies and the scaling are fpr_butterfly_ieee
// and fpr_mul_pow2_ieee, so NaN, Inf, overflow and underflow (flush to zero) follow IEEE in every step; nothing else
// changes. logn = 1 copies the word unchanged. The description below is the one of the original module.
//
// FALCON's FFT, inverse FFT, split and merge (FFT, iFFT, poly_split_fft, poly_merge_fft in fft.c) on 1 or 2
// fpr_butterfly units, with the coefficients in external memory. Bit-exact with FALCON's FP64 reference code
// (FUSED = 0), except that a zero result can differ in sign from its integer-emulated fpr_half.
//
// Data. A polynomial of degree n = 2^logn in FFT form is n/2 complex words, element e at word address base + e,
// word = {im, re} (re in bits 63:0). In C: re = f[e], im = f[e + n/2]. The same layout holds a real polynomial before the
// FFT and after the iFFT (re = f[e], im = f[e + n/2]), because the first FFT layer is then a no-op.
//
//   op          reads                                  writes
//   0 FFT       f at src (n/2 words)                   FFT(f) at dst; dst = src is allowed (in place)
//   1 iFFT      f at src (n/2 words)                   iFFT(f) at dst, with the factor 2/n; dst = src is allowed
//   2 split     f at src (n/2 words)                   f0 at dst (n/4 words), f1 at dst + n/4
//   3 merge     f0 at src (n/4 words), f1 at src + n/4   f at dst (n/2 words)
// For split and merge, and for FFT / iFFT with dst != src, the two blocks must not overlap. src and dst must be
// multiples of n/2. logn = 1: one word, copied from src to dst by every op (f0 is its re, f1 its im), as in the C code.
//
// Command: taken when in_tvalid & in_tready; busy until done, which is 1 for one cycle when the last result is in
// memory. The memory must not be used by anyone else at the addresses in use meanwhile.
//
// Memory: 2 * NUM_BF banks, each with one read and one write port. Word address a is in
//   NUM_BF = 1: bank = parity of a,                          row = a >> 1
//   NUM_BF = 2: bank = {parity of a[AW-1:1], a[0]},          row = a >> 2
// so the 2 * NUM_BF words that are read (or written) in a cycle are always in different banks. Read data is taken
// MEM_RD_LAT cycles after rd_en / rd_addr. Every port of bank b is slice b of its vector.
//
// Cycles from the command to done (T = n / (4 * NUM_BF) cycles per layer, at least 1; D = REG_STAGES + MEM_RD_LAT + 6):
//   FFT, iFFT: (logn - 1) * T + D, if T >= 2 * (D - 1): the layers follow without a gap;
//              (logn - 1) * (T + D - 1) + 1 otherwise: every layer waits for the previous one's results.
//   split, merge, and logn = 1: T + D.
// The scaling of the iFFT (2/n) and of split (1/2) is done on the last layer's results (exponent only).
module fpr_fft_ieee #(
  parameter LOGN_MAX   = 10, // largest logn, 3..10 (10: FALCON-1024, 9: FALCON-512)
  parameter NUM_BF     = 1,  // butterflies: 1 or 2
  parameter FUSED      = 0,  // passed to fpr_butterfly
  parameter REG_STAGES = 1,  // passed to fpr_butterfly: 1 or 2
  parameter AW         = 11, // word address width, at least LOGN_MAX
  parameter MEM_RD_LAT = 1   // read latency of the memory, at least 1
) (
  input  wire                                clk,
  input  wire                                rst_n,

  input  wire                                fpr_fft_in_tvalid,
  output wire                                fpr_fft_in_tready,
  input  wire [1:0]                          fpr_fft_in_op,
  input  wire [3:0]                          fpr_fft_in_logn,     // 1..LOGN_MAX
  input  wire [AW-1:0]                       fpr_fft_in_src,
  input  wire [AW-1:0]                       fpr_fft_in_dst,
  output wire                                fpr_fft_done,

  output wire [2*NUM_BF-1:0]                 fpr_fft_mem_rd_en,
  output wire [2*NUM_BF*(AW-NUM_BF)-1:0]     fpr_fft_mem_rd_addr,
  input  wire [2*NUM_BF*128-1:0]             fpr_fft_mem_rd_data,
  output wire [2*NUM_BF-1:0]                 fpr_fft_mem_wr_en,
  output wire [2*NUM_BF*(AW-NUM_BF)-1:0]     fpr_fft_mem_wr_addr,
  output wire [2*NUM_BF*128-1:0]             fpr_fft_mem_wr_data
);

  localparam OP_FFT = 2'd0, OP_IFFT = 2'd1, OP_SPLIT = 2'd2; // 3: merge
  localparam S_IDLE = 2'd0, S_RUN = 2'd1, S_DRAIN = 2'd2;

  localparam NB  = 2 * NUM_BF;       // banks, and words read and written per cycle
  localparam BW  = NUM_BF;           // bits of a bank number (1 or 2)
  localparam RW  = AW - NUM_BF;      // bits of a row
  localparam LAT = REG_STAGES + 2;   // fpr_butterfly
  // Pipeline, counted from the cycle the read request is on the memory port (stage 0): read data at stage MEM_RD_LAT,
  // butterfly input at MEM_RD_LAT + 1, its output at LST, write request one cycle later.
  localparam BFI = MEM_RD_LAT + 1;
  localparam LST = BFI + LAT;
  localparam RAW = LST + 2;          // smallest distance from a read to a read of its result

  // -------------------------------------------------------------------------------------------------------------
  // Command and sequencing
  // -------------------------------------------------------------------------------------------------------------
  reg  [1:0]    state_reg;
  reg  [1:0]    op_reg;
  reg  [3:0]    logn_reg;
  reg  [AW-1:0] src_reg, dst_reg;
  reg  [3:0]    s_reg;               // FFT, iFFT: the layer's butterflies pair words j and j + 2^s
  reg  [8:0]    cyc_reg;             // cycle within the layer
  reg           first_reg;           // first layer: reads src (the others read dst)
  reg           done_reg;

  wire          accept;
  wire          issue;
  wire          is_fft;              // FFT or iFFT
  wire          copy;                // logn = 1
  wire [9:0]    hn;                  // n / 2 words
  wire [8:0]    cyc_last;            // cycles per layer - 1
  wire          layer_end;
  wire          last_layer;
  wire          overlap;             // the next layer can start right away
  wire          pipe_empty;
  wire          next_layer;

  reg  [LST:0]  valid_sr;            // a read was issued (bit 0: now on the memory port)

  assign fpr_fft_in_tready = (state_reg == S_IDLE);
  assign fpr_fft_done      = done_reg;
  assign accept     = fpr_fft_in_tvalid & fpr_fft_in_tready;
  assign issue      = (state_reg == S_RUN);
  assign is_fft     = ~op_reg[1];
  assign copy       = (logn_reg == 4'd1);
  assign hn         = 10'd1 << (logn_reg - 4'd1);
  // n / 4 butterflies, NUM_BF per cycle
  assign cyc_last   = (hn[9:1] >> (NUM_BF - 1)) - {8'd0, (hn[9:1] >> (NUM_BF - 1)) != 9'd0};
  assign layer_end  = (cyc_reg == cyc_last);
  assign last_layer = copy | ~is_fft | ((op_reg == OP_FFT) ? (s_reg == 4'd0) : (s_reg == logn_reg - 4'd2));
  assign overlap    = ({1'b0, cyc_last} + 10'd1 >= 2 * RAW);
  assign pipe_empty = ~|valid_sr;
  assign next_layer = ~last_layer & ((issue & layer_end & overlap) | ((state_reg == S_DRAIN) & pipe_empty));

  always@ (posedge clk) begin
    if (~rst_n) begin
      state_reg <= S_IDLE;
      done_reg  <= 1'b0;
    end else begin
      done_reg <= 1'b0;
      case (state_reg)
        S_IDLE: if (accept) state_reg <= S_RUN;
        S_RUN:  if (layer_end & (last_layer | ~overlap)) state_reg <= S_DRAIN;
        S_DRAIN: if (pipe_empty) begin
          state_reg <= last_layer ? S_IDLE : S_RUN;
          done_reg  <= last_layer;
        end
        default: state_reg <= S_IDLE;
      endcase
    end
  end

  always@ (posedge clk) begin
    if (accept) begin
      op_reg    <= fpr_fft_in_op;
      logn_reg  <= fpr_fft_in_logn;
      src_reg   <= fpr_fft_in_src;
      dst_reg   <= fpr_fft_in_dst;
      s_reg     <= (fpr_fft_in_op == OP_FFT) ? fpr_fft_in_logn - 4'd2 : 4'd0;
      cyc_reg   <= 9'd0;
      first_reg <= 1'b1;
    end else if (next_layer) begin
      s_reg     <= (op_reg == OP_FFT) ? s_reg - 4'd1 : s_reg + 4'd1;
      cyc_reg   <= 9'd0;
      first_reg <= 1'b0;
    end else if (issue) begin
      cyc_reg   <= cyc_reg + 9'd1;
    end
  end

  always@ (posedge clk) begin
    if (~rst_n) valid_sr <= {(LST+1){1'b0}};
    else        valid_sr <= {valid_sr[LST-1:0], issue};
  end

  // -------------------------------------------------------------------------------------------------------------
  // Addresses of the words of this cycle: lane l has x (index 2l) and y (index 2l + 1)
  // -------------------------------------------------------------------------------------------------------------
  // FFT, iFFT: j = the butterfly number with a 0 inserted at bit s, x = j, y = j + 2^s, twiddle GM[n/2^(s+1) + (j >> (s+1))].
  //   Lane 1 takes the butterfly whose j differs in bit 0 (bit 1 for s = 0), which keeps the 4 words in 4 banks.
  // split: reads 2q, 2q + 1, writes q, q + n/4; merge the reverse; twiddle GM[n/2 + q].
  // Both lanes' twiddles are always in the same ROM word {GM[2w + 1], GM[2w]}.
  wire [AW-1:0]       rd_base;
  wire [NB*9-1:0]     rd_off, wr_off;   // word offsets in the block (n/2 <= 512 words)
  wire [NUM_BF*10-1:0] tw;              // twiddle index k of GM[k]
  wire                lane1_on;

  assign rd_base  = first_reg ? src_reg : dst_reg;
  assign lane1_on = (hn[9:2] != 8'd0);  // logn = 2 has a single butterfly, logn = 1 none

  genvar l, i;
  generate
    for (l = 0; l < NUM_BF; l = l + 1) begin : gen_addr
      wire [8:0] bf;                    // butterfly number, without lane 1's extra bit for FFT / iFFT
      wire [8:0] j0, j, q, low_mask;
      wire [8:0] fx, fy;                // FFT / iFFT pair
      wire [8:0] px, py, hx, hy;        // split / merge: the pair (2q, 2q + 1), and q in each half

      assign low_mask = (9'd1 << s_reg) - 9'd1;
      if (NUM_BF == 1) begin : gen_j1
        assign bf = cyc_reg;
        assign j0 = ((bf & ~low_mask) << 1) | (bf & low_mask);
        assign j  = j0;
        assign q  = cyc_reg;
      end else begin : gen_j2
        // bit 0 (bits 1:0 for s = 0 and 1) comes from the lane and the x / y choice
        assign bf = {cyc_reg[7:0], 1'b0};
        assign j0 = (s_reg <= 4'd1) ? {cyc_reg[6:0], 2'b00} : (((bf & ~low_mask) << 1) | (bf & low_mask));
        assign j  = (l == 0) ? j0 : (s_reg == 4'd0) ? (j0 | 9'd2) : (j0 | 9'd1);
        assign q  = {cyc_reg[7:0], (l == 1)};
      end
      assign fx = j;
      assign fy = j | (9'd1 << s_reg);
      assign px = {q[7:0], 1'b0};
      assign py = {q[7:0], 1'b1};
      assign hx = q;
      assign hy = q | hn[9:1];

      assign rd_off[(2*l)*9   +: 9] = copy ? 9'd0 : is_fft ? fx : (op_reg == OP_SPLIT) ? px : hx;
      assign rd_off[(2*l+1)*9 +: 9] = is_fft ? fy : (op_reg == OP_SPLIT) ? py : hy;
      assign wr_off[(2*l)*9   +: 9] = copy ? 9'd0 : is_fft ? fx : (op_reg == OP_SPLIT) ? hx : px;
      assign wr_off[(2*l+1)*9 +: 9] = is_fft ? fy : (op_reg == OP_SPLIT) ? hy : py;
      assign tw[l*10 +: 10] = is_fft ? ((hn >> s_reg) | ({1'b0, j} >> (s_reg + 4'd1))) : (hn | {1'b0, q});
    end
  endgenerate

  // Which words are used: copy only x of lane 0, and lane 1 only if there is a second butterfly
  wire [NB-1:0] use_w;
  generate
    for (i = 0; i < NB; i = i + 1) begin : gen_use
      assign use_w[i] = (i == 0) | (~copy & ((i == 1) | lane1_on));
    end
  endgenerate

  function [BW-1:0] bank_of(input [AW-1:0] a);
    bank_of = (NUM_BF == 1) ? ^a : {^a[AW-1:1], a[0]};
  endfunction

  // -------------------------------------------------------------------------------------------------------------
  // Read requests (stage 0) and what travels with them
  // -------------------------------------------------------------------------------------------------------------
  wire [NB*AW-1:0] rd_a, wr_a;
  generate
    for (i = 0; i < NB; i = i + 1) begin : gen_abs
      assign rd_a[i*AW +: AW] = rd_base | {{(AW-9){1'b0}}, rd_off[i*9 +: 9]};  // bases are multiples of n/2
      assign wr_a[i*AW +: AW] = dst_reg | {{(AW-9){1'b0}}, wr_off[i*9 +: 9]};
    end
  endgenerate

  reg  [NB-1:0]     rd_en_reg;
  reg  [NB*RW-1:0]  rd_addr_reg;
  reg  [NB-1:0]     rd_en_d;
  reg  [NB*RW-1:0]  rd_addr_d;
  integer bi, wi;

  always@ (*) begin
    rd_en_d   = {NB{1'b0}};
    rd_addr_d = {(NB*RW){1'b0}};
    for (bi = 0; bi < NB; bi = bi + 1) begin
      for (wi = 0; wi < NB; wi = wi + 1) begin
        if (use_w[wi] && (bank_of(rd_a[wi*AW +: AW]) == bi)) begin
          rd_en_d[bi]            = issue;
          rd_addr_d[bi*RW +: RW] = rd_addr_d[bi*RW +: RW] | rd_a[wi*AW + BW +: RW];
        end
      end
    end
  end

  always@ (posedge clk) begin
    if (~rst_n) rd_en_reg <= {NB{1'b0}};
    else        rd_en_reg <= rd_en_d;
    rd_addr_reg <= rd_addr_d;
  end

  assign fpr_fft_mem_rd_en   = rd_en_reg;
  assign fpr_fft_mem_rd_addr = rd_addr_reg;

  // Delay lines, stage 0 in the low bits: the operands' banks (to stage MEM_RD_LAT), and the results' addresses,
  // enables and scaling flag (to stage LST)
  localparam SELW = NB * BW;
  localparam METW = NB * AW + NB + 1;

  wire [SELW-1:0] sel_d;
  generate
    for (i = 0; i < NB; i = i + 1) begin : gen_sel
      assign sel_d[i*BW +: BW] = bank_of(rd_a[i*AW +: AW]);
    end
  endgenerate

  reg  [(MEM_RD_LAT+1)*SELW-1:0] sel_sr;
  reg  [(LST+1)*METW-1:0]        met_sr;
  always@ (posedge clk) begin
    sel_sr <= {sel_sr[MEM_RD_LAT*SELW-1:0], sel_d};
    met_sr <= {met_sr[LST*METW-1:0], last_layer, use_w, wr_a};
  end

  // -------------------------------------------------------------------------------------------------------------
  // Twiddles: ROM address at stage 0, word at stage 1, then delayed to stage MEM_RD_LAT
  // -------------------------------------------------------------------------------------------------------------
  reg  [LOGN_MAX-2:0]              rom_addr_reg;
  wire [127:0]                     rom_data;
  wire [127:0]                     rom_word;
  reg  [(MEM_RD_LAT+1)*NUM_BF-1:0] odd_sr;   // k[0] of each lane
  wire [NUM_BF-1:0]                odd_d;

  always@ (posedge clk) begin
    rom_addr_reg <= tw[1 +: LOGN_MAX-1];
    odd_sr       <= {odd_sr[MEM_RD_LAT*NUM_BF-1:0], odd_d};
  end

  fpr_fft_twiddle_rom #(
    .LOGN_MAX (LOGN_MAX)
  ) fpr_fft_twiddle_rom_inst (
    .clk                      (clk),
    .fpr_fft_twiddle_rom_addr (rom_addr_reg),
    .fpr_fft_twiddle_rom_data (rom_data)
  );

  generate
    for (l = 0; l < NUM_BF; l = l + 1) begin : gen_odd
      assign odd_d[l] = tw[l*10];
    end
    if (MEM_RD_LAT == 1) begin : gen_rom_nodly
      assign rom_word = rom_data;
    end else begin : gen_rom_dly
      reg [(MEM_RD_LAT-1)*128-1:0] rom_sr;
      always@ (posedge clk) rom_sr <= {rom_sr, rom_data};
      assign rom_word = rom_sr[(MEM_RD_LAT-2)*128 +: 128];
    end
  endgenerate

  // -------------------------------------------------------------------------------------------------------------
  // Operand registers (stage BFI), butterflies, scaling
  // -------------------------------------------------------------------------------------------------------------
  wire                 mode;               // 1: iFFT, split (inverse butterfly, conjugated twiddle)
  wire signed [11:0]   scale_n;
  wire [METW-1:0]      met_lst;
  wire                 scale_en;
  reg  [NB*128-1:0]    opnd_reg;
  reg  [NUM_BF*64-1:0] s_re_reg, s_im_reg;
  wire [NB*128-1:0]    res;                // results, scaled
  wire [NUM_BF-1:0]    bf_tready, bf_tvalid;

  assign mode     = (op_reg == OP_IFFT) | (op_reg == OP_SPLIT);
  assign met_lst  = met_sr[LST*METW +: METW];
  assign scale_en = met_lst[METW-1] & mode;
  assign scale_n  = (op_reg == OP_SPLIT) ? -12'sd1 : 12'sd1 - $signed({8'd0, logn_reg});

  generate
    for (i = 0; i < NB; i = i + 1) begin : gen_opnd
      wire [BW-1:0] sel;
      assign sel = sel_sr[MEM_RD_LAT*SELW + i*BW +: BW];
      // loaded only with valid data: a copy (logn = 1) is written from here
      always@ (posedge clk) if (valid_sr[MEM_RD_LAT]) opnd_reg[i*128 +: 128] <= fpr_fft_mem_rd_data[sel*128 +: 128];
    end

    for (l = 0; l < NUM_BF; l = l + 1) begin : gen_bf
      wire          odd;
      wire [255:0]  bf_out;
      assign odd = odd_sr[MEM_RD_LAT*NUM_BF + l];
      always@ (posedge clk) begin
        s_re_reg[l*64 +: 64] <= odd ? rom_word[127:64] : rom_word[63:0];
        s_im_reg[l*64 +: 64] <= odd ? rom_word[63:0]   : {~rom_word[127], rom_word[126:64]};
      end

      fpr_butterfly_ieee #(
        .FUSED      (FUSED),
        .REG_STAGES (REG_STAGES)
      ) fpr_butterfly_inst (
        .clk                      (clk),
        .rst_n                    (rst_n),
        .fpr_butterfly_in_tvalid  (valid_sr[BFI] & ~copy),
        .fpr_butterfly_in_tready  (bf_tready[l]),
        .fpr_butterfly_in_mode    (mode),
        .fpr_butterfly_in_conj_s  (mode),
        .fpr_butterfly_in_x_re    (opnd_reg[(2*l)*128      +: 64]),
        .fpr_butterfly_in_x_im    (opnd_reg[(2*l)*128 + 64 +: 64]),
        .fpr_butterfly_in_y_re    (opnd_reg[(2*l+1)*128      +: 64]),
        .fpr_butterfly_in_y_im    (opnd_reg[(2*l+1)*128 + 64 +: 64]),
        .fpr_butterfly_in_s_re    (s_re_reg[l*64 +: 64]),
        .fpr_butterfly_in_s_im    (s_im_reg[l*64 +: 64]),
        .fpr_butterfly_out_tvalid (bf_tvalid[l]),
        .fpr_butterfly_out_x_re   (bf_out[63:0]),
        .fpr_butterfly_out_x_im   (bf_out[127:64]),
        .fpr_butterfly_out_y_re   (bf_out[191:128]),
        .fpr_butterfly_out_y_im   (bf_out[255:192])
      );

      for (i = 0; i < 4; i = i + 1) begin : gen_scale
        fpr_mul_pow2_ieee fpr_mul_pow2_inst (
          .fpr_mul_pow2_in_tdata  (bf_out[i*64 +: 64]),
          .fpr_mul_pow2_scale_en  (scale_en),
          .fpr_mul_pow2_scale_n   (scale_n),
          .fpr_mul_pow2_out_tdata (res[l*256 + i*64 +: 64])
        );
      end
    end
  endgenerate

  // -------------------------------------------------------------------------------------------------------------
  // Write requests
  // -------------------------------------------------------------------------------------------------------------
  reg  [NB-1:0]     wr_en_reg;
  reg  [NB*RW-1:0]  wr_addr_reg;
  reg  [NB*128-1:0] wr_data_reg;
  reg  [NB-1:0]     wr_en_d;
  reg  [NB*RW-1:0]  wr_addr_d;
  reg  [NB*128-1:0] wr_data_d;
  integer bo, wo;

  always@ (*) begin
    wr_en_d   = {NB{1'b0}};
    wr_addr_d = {(NB*RW){1'b0}};
    wr_data_d = {(NB*128){1'b0}};
    for (bo = 0; bo < NB; bo = bo + 1) begin
      for (wo = 0; wo < NB; wo = wo + 1) begin
        if (met_lst[NB*AW + wo] && (bank_of(met_lst[wo*AW +: AW]) == bo)) begin
          wr_en_d[bo]              = valid_sr[LST];
          wr_addr_d[bo*RW +: RW]   = wr_addr_d[bo*RW +: RW] | met_lst[wo*AW + BW +: RW];
          wr_data_d[bo*128 +: 128] = wr_data_d[bo*128 +: 128] | (copy ? opnd_reg[127:0] : res[wo*128 +: 128]);
        end
      end
    end
  end

  always@ (posedge clk) begin
    if (~rst_n) wr_en_reg <= {NB{1'b0}};
    else        wr_en_reg <= wr_en_d;
    wr_addr_reg <= wr_addr_d;
    wr_data_reg <= wr_data_d;
  end

  assign fpr_fft_mem_wr_en   = wr_en_reg;
  assign fpr_fft_mem_wr_addr = wr_addr_reg;
  assign fpr_fft_mem_wr_data = wr_data_reg;

  // -------------------------------------------------------------------------------------------------------------
  // Checks (simulation only)
  // -------------------------------------------------------------------------------------------------------------
`ifndef SYNTHESIS
  initial begin
    if ((NUM_BF != 1 && NUM_BF != 2) || LOGN_MAX < 3 || LOGN_MAX > 10 || AW < LOGN_MAX || MEM_RD_LAT < 1)
      $error("fpr_fft: unsupported parameters");
  end
  integer ci, cr, cw;
  always@ (posedge clk) begin
    if (rst_n) begin
      if (accept && (fpr_fft_in_logn < 1 || fpr_fft_in_logn > LOGN_MAX ||
                     ((fpr_fft_in_src | fpr_fft_in_dst) & ((1 << (fpr_fft_in_logn - 1)) - 1)) != 0))
        $error("fpr_fft: illegal command (logn, or src / dst not a multiple of n/2)");
      // every word of a cycle needs its own bank
      cr = 0; cw = 0;
      for (ci = 0; ci < NB; ci = ci + 1) begin
        cr = cr + (issue & use_w[ci]) - rd_en_d[ci];
        cw = cw + (valid_sr[LST] & met_lst[NB*AW + ci]) - wr_en_d[ci];
      end
      if (cr != 0) $error("fpr_fft: read bank conflict");
      if (cw != 0) $error("fpr_fft: write bank conflict");
      if (valid_sr[BFI] && !copy && !(&bf_tready)) $error("fpr_fft: butterfly not ready");
      if ((valid_sr[LST] & ~copy) !== bf_tvalid[0]) $error("fpr_fft: butterfly latency");
    end
  end
`endif

endmodule
