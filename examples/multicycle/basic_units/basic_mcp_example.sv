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

// Example: multicycle paths on the basic 1-cycle units (fpr_mul, fpr_add, fpr_floor), with hand-written constraints.
//
//   out_y = floor(in_a * in_b + in_c)        (int64; the same as FALCON's fpr_floor(fpr_add(fpr_mul(a, b), c)))
//
// These units have no register between their input ports and their output register, so the whole unit can be
// given N clock periods with set_multicycle_path on its output register (basic_mcp_example.xdc). The units have no
// handshake for this: the design around them must follow the rules of MODULE_INTERFACES.md, "Multicycle paths":
//   1. hold every input of the unit, in_tvalid included, for N cycles (here: drive it from registers that do not
//      change while the unit works),
//   2. at most one new input every N cycles,
//   3. take the result in cycle t + N (t = the first cycle the input is presented), using your own schedule,
//      not the rising edge of out_tvalid.
// Each unit can have its own N. Here: the multiply gets MUL_N periods, the add ADD_N, the floor FLOOR_N.
//
// A small state machine runs the three units one after the other, so rule 1 and 2 are easy to see:
//   S_MUL: a_r, b_r are presented to fpr_mul for MUL_N + 1 cycles (cnt = 0 .. MUL_N); in cycle cnt = MUL_N
//          (= t + MUL_N) the product is taken into p_r.
//   S_ADD: p_r, c_r to fpr_add, the sum is taken into s_r in cycle cnt = ADD_N.
//   S_FLR: s_r to fpr_floor, the result is taken into out_y in cycle cnt = FLOOR_N; out_valid is 1 for one cycle.
// a_r, b_r, c_r only load in S_IDLE, p_r only at the end of S_MUL, s_r only at the end of S_ADD: no unit input
// changes while that unit works. (Outside its own state a unit's output register may load unsettled values, which
// is fine: nobody takes them.) One result every MUL_N + ADD_N + FLOOR_N + 4 cycles.
//
// The parameters only set the schedule. The constraints in basic_mcp_example.xdc must use the same numbers.
module basic_mcp_example #(
  parameter MUL_N   = 3,
  parameter ADD_N   = 2,
  parameter FLOOR_N = 2
) (
  input  wire         clk,
  input  wire         rst_n,

  input  wire         in_valid,
  output wire         in_ready,  // 1 in S_IDLE: a new (a, b, c) is taken when in_valid & in_ready
  input  wire [63:0]  in_a,
  input  wire [63:0]  in_b,
  input  wire [63:0]  in_c,

  output reg          out_valid,
  output reg  [63:0]  out_y      // int64
);

  localparam [1:0] S_IDLE = 2'd0, S_MUL = 2'd1, S_ADD = 2'd2, S_FLR = 2'd3;

  reg  [1:0]  st;
  reg  [3:0]  cnt;
  reg  [63:0] a_r, b_r, c_r;  // load in S_IDLE only
  reg  [63:0] p_r;            // a * b, loads at the end of S_MUL only
  reg  [63:0] s_r;            // a * b + c, loads at the end of S_ADD only

  wire [63:0] mul_out, add_out, floor_out;

  assign in_ready = (st == S_IDLE);

  // Each unit's in_tvalid is 1 for its whole state, so it is held as long as the data (rule 1).
  fpr_mul #(.INTERNAL_MULT(1)) u_mul (
    .clk                (clk),
    .rst_n              (rst_n),
    .fpr_mul_in_tvalid  (st == S_MUL),
    .fpr_mul_in1_tdata  (a_r),
    .fpr_mul_in2_tdata  (b_r),
    .uint64_mult_in1    (),
    .uint64_mult_in2    (),
    .uint64_mult_result (128'd0),
    .fpr_mul_out_tvalid (),           // not used: the schedule (cnt) says when the result is ready (rule 3)
    .fpr_mul_out_tdata  (mul_out)
  );

  fpr_add u_add (
    .clk                (clk),
    .rst_n              (rst_n),
    .fpr_add_in_tvalid  (st == S_ADD),
    .fpr_add_in1_tdata  (p_r),
    .fpr_add_in2_tdata  (c_r),
    .fpr_add_out_tvalid (),
    .fpr_add_out_tdata  (add_out)
  );

  fpr_floor u_floor (
    .clk                   (clk),
    .rst_n                 (rst_n),
    .fpr_floor_in_tvalid   (st == S_FLR),
    .fpr_floor_in_tdata    (s_r),
    .fpr_floor_in_scale_en (1'b0),    // 1 would give floor(x * 2^n)
    .fpr_floor_in_scale_n  (12'd0),
    .fpr_floor_out_tvalid  (),
    .fpr_floor_out_tdata   (floor_out)
  );

  always @(posedge clk) begin
    if (~rst_n) begin
      st        <= S_IDLE;
      cnt       <= 4'd0;
      out_valid <= 1'b0;
    end else begin
      out_valid <= 1'b0;
      case (st)
        S_IDLE: if (in_valid) begin
          st  <= S_MUL;
          cnt <= 4'd0;
        end
        S_MUL: if (cnt == MUL_N) begin    // cycle t + MUL_N: the product is ready
          st  <= S_ADD;
          cnt <= 4'd0;
        end else cnt <= cnt + 4'd1;
        S_ADD: if (cnt == ADD_N) begin
          st  <= S_FLR;
          cnt <= 4'd0;
        end else cnt <= cnt + 4'd1;
        S_FLR: if (cnt == FLOOR_N) begin
          st        <= S_IDLE;
          out_valid <= 1'b1;
        end else cnt <= cnt + 4'd1;
      endcase
    end
  end

  // data registers: no reset, loaded only at the points above
  always @(posedge clk) begin
    if (st == S_IDLE && in_valid) begin
      a_r <= in_a;
      b_r <= in_b;
      c_r <= in_c;
    end
    if (st == S_MUL && cnt == MUL_N)   p_r   <= mul_out;
    if (st == S_ADD && cnt == ADD_N)   s_r   <= add_out;
    if (st == S_FLR && cnt == FLOOR_N) out_y <= floor_out;
  end

endmodule
