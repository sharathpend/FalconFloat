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

// IEEE-754 version of rtl/fpr_fft_top.sv, with fpr_fft_ieee (see rtl_ieee/README.md).
// fpr_fft_ieee with its memory: 2 * NUM_BF banks, 2^AW complex words in total, and a host port to load and read them.
// Host port: one word per cycle, word address as in fpr_fft (element e of a polynomial at base + e, {im, re}); use it only while
// fpr_fft_in_tready = 1 and no command is being given. Read data comes MEM_RD_LAT cycles after host_rd_en.
module fpr_fft_top_ieee #(
  parameter LOGN_MAX   = 10,
  parameter NUM_BF     = 1,
  parameter FUSED      = 0,
  parameter REG_STAGES = 1,
  parameter AW         = 11,
  parameter MEM_RD_LAT = 1
) (
  input  wire          clk,
  input  wire          rst_n,

  input  wire          fpr_fft_in_tvalid,
  output wire          fpr_fft_in_tready,
  input  wire [1:0]    fpr_fft_in_op,      // 0 FFT, 1 iFFT, 2 split, 3 merge
  input  wire [3:0]    fpr_fft_in_logn,
  input  wire [AW-1:0] fpr_fft_in_src,
  input  wire [AW-1:0] fpr_fft_in_dst,
  output wire          fpr_fft_done,

  input  wire          host_wr_en,
  input  wire [AW-1:0] host_wr_addr,
  input  wire [127:0]  host_wr_data,
  input  wire          host_rd_en,
  input  wire [AW-1:0] host_rd_addr,
  output wire [127:0]  host_rd_data
);

  localparam NB = 2 * NUM_BF;
  localparam BW = NUM_BF;
  localparam RW = AW - NUM_BF;

  wire [NB-1:0]     rd_en, wr_en;
  wire [NB*RW-1:0]  rd_addr, wr_addr;
  wire [NB*128-1:0] rd_data, wr_data;
  wire              host_on;
  wire [BW-1:0]     host_wr_bank, host_rd_bank;
  reg  [MEM_RD_LAT*BW-1:0] host_sel_sr;

  function [BW-1:0] bank_of(input [AW-1:0] a); // as in fpr_fft
    bank_of = (NUM_BF == 1) ? ^a : {^a[AW-1:1], a[0]};
  endfunction

  assign host_on      = fpr_fft_in_tready;
  assign host_wr_bank = bank_of(host_wr_addr);
  assign host_rd_bank = bank_of(host_rd_addr);

  generate
    if (MEM_RD_LAT == 1) begin : gen_sel1
      always@ (posedge clk) host_sel_sr <= host_rd_bank;
    end else begin : gen_sel
      always@ (posedge clk) host_sel_sr <= {host_sel_sr[(MEM_RD_LAT-1)*BW-1:0], host_rd_bank};
    end
  endgenerate
  assign host_rd_data = rd_data[host_sel_sr[(MEM_RD_LAT-1)*BW +: BW]*128 +: 128];

  fpr_fft_ieee #(
    .LOGN_MAX   (LOGN_MAX),
    .NUM_BF     (NUM_BF),
    .FUSED      (FUSED),
    .REG_STAGES (REG_STAGES),
    .AW         (AW),
    .MEM_RD_LAT (MEM_RD_LAT)
  ) fpr_fft_inst (
    .clk                 (clk),
    .rst_n               (rst_n),
    .fpr_fft_in_tvalid   (fpr_fft_in_tvalid),
    .fpr_fft_in_tready   (fpr_fft_in_tready),
    .fpr_fft_in_op       (fpr_fft_in_op),
    .fpr_fft_in_logn     (fpr_fft_in_logn),
    .fpr_fft_in_src      (fpr_fft_in_src),
    .fpr_fft_in_dst      (fpr_fft_in_dst),
    .fpr_fft_done        (fpr_fft_done),
    .fpr_fft_mem_rd_en   (rd_en),
    .fpr_fft_mem_rd_addr (rd_addr),
    .fpr_fft_mem_rd_data (rd_data),
    .fpr_fft_mem_wr_en   (wr_en),
    .fpr_fft_mem_wr_addr (wr_addr),
    .fpr_fft_mem_wr_data (wr_data)
  );

  genvar b;
  generate
    for (b = 0; b < NB; b = b + 1) begin : gen_bank
      fpr_fft_ram #(
        .DW     (128),
        .AW     (RW),
        .RD_LAT (MEM_RD_LAT)
      ) fpr_fft_ram_inst (
        .clk                 (clk),
        .fpr_fft_ram_wr_en   (host_on ? host_wr_en & (host_wr_bank == b) : wr_en[b]),
        .fpr_fft_ram_wr_addr (host_on ? host_wr_addr[AW-1:BW] : wr_addr[b*RW +: RW]),
        .fpr_fft_ram_wr_data (host_on ? host_wr_data : wr_data[b*128 +: 128]),
        .fpr_fft_ram_rd_en   (host_on ? host_rd_en & (host_rd_bank == b) : rd_en[b]),
        .fpr_fft_ram_rd_addr (host_on ? host_rd_addr[AW-1:BW] : rd_addr[b*RW +: RW]),
        .fpr_fft_ram_rd_data (rd_data[b*128 +: 128])
      );
    end
  endgenerate

endmodule
