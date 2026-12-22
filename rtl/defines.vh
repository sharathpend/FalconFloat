// Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
// AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).


`define FPGA_DESIGN
`define MASK_USING_BARREL_SHIFTER // if not defined, use priority encoder in int2fpr

// Choose the multiplier below (or define one on the tool command line, e.g. -DKARATSUBA_MUL).
// It is used through uint_mul_core by the top levels and by INTERNAL_MULT = 1 units.

//`define KARATSUBA_MUL
//`define COMBA_MUL
//`define DSP_TILED_MUL   // add DSP_TILED_ALL_DSP for a full DSP tiling (see dsp_tiled_mul.sv)
`ifndef KARATSUBA_MUL
  `ifndef COMBA_MUL
    `ifndef DSP_TILED_MUL
      `define DEFAULT_MUL
    `endif
  `endif
`endif