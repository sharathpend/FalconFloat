/*
Disclaimer: This project is provided "AS IS" without warranty for personal,
educational, and research use. See the LICENSE file for the full terms and
restrictions, including non-commercial use conditions.
*/

// Testbench of fpr_fft_ieee: sim/fpr_fft_tb.sv on fpr_fft_top_ieee and the vectors of gen_fft_ieee_vectors.py.
// Compile from sim_ieee/ (run_sims.sh does).
`define FFT_TB      fpr_fft_ieee_tb
`define FFT_TOP     fpr_fft_top_ieee
`define FFT_VECTORS "work/fpr_fft_ieee_vectors.hex"
`include "../sim/fpr_fft_tb.sv"
