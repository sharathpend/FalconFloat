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

// Simple dual-port RAM for fpr_fft's coefficient banks: one write and one read port, read data RD_LAT cycles after the
// request (1: the block RAM's output latch, 2: also its output register). A read of the address being written returns
// the old word.
module fpr_fft_ram #(
  parameter DW     = 128,
  parameter AW     = 10,
  parameter RD_LAT = 1
) (
  input  wire          clk,
  input  wire          fpr_fft_ram_wr_en,
  input  wire [AW-1:0] fpr_fft_ram_wr_addr,
  input  wire [DW-1:0] fpr_fft_ram_wr_data,
  input  wire          fpr_fft_ram_rd_en,
  input  wire [AW-1:0] fpr_fft_ram_rd_addr,
  output wire [DW-1:0] fpr_fft_ram_rd_data
);

  (* ram_style = "block" *) reg [DW-1:0] mem [0:(1<<AW)-1];
  reg [RD_LAT*DW-1:0] rd_sr;

  always@ (posedge clk) begin
    if (fpr_fft_ram_wr_en) mem[fpr_fft_ram_wr_addr] <= fpr_fft_ram_wr_data;
  end

  always@ (posedge clk) begin
    if (fpr_fft_ram_rd_en) rd_sr[DW-1:0] <= mem[fpr_fft_ram_rd_addr];
  end
  generate
    if (RD_LAT > 1) begin : gen_out_reg
      always@ (posedge clk) rd_sr[RD_LAT*DW-1:DW] <= rd_sr[(RD_LAT-1)*DW-1:0];
    end
  endgenerate

  assign fpr_fft_ram_rd_data = rd_sr[(RD_LAT-1)*DW +: DW];

endmodule
