// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsModMul: r = a*b mod q for a, b in [0, q), Barrett reduction, MUL_LAT = 5 clock edges, one
// product per cycle (design 1629 "Multiplication: Barrett reduction, proven exhaustively").
//   stage 1  x = a*b                     x < q^2 < 2^24 (a math block)
//   stage 2  pl = x[16:0] * m, ph = x[23:17] * m, each one math block, m = floor(2^24 / q) = 5039
//   stage 3  t = floor(x * m / 2^24)     = (pl + ph * 2^17) >> 24; t is floor(x/q) or one less,
//                                        because x * (2^24 - m*q) / (q * 2^24) < 0.48 for x < q^2
//   stage 4  r0 = x - t*q                r0 in [0, 2q), exact in 13 bits
//   stage 5  r = f_csubq(r0)             one branch-free correction
// Stages 2 and 3 were one stage in plan 3.A. libero-poly-synth build 819 failed timing at 5.0 ns
// there (-0.673 ns): x * m became two cascaded MACCs with no register between them.
// Pure pipeline: no control, no reset, no if. Every signal carries secret data.
`default_nettype none
module SsModMul (
  input  var logic        i_clk,
  input  var logic [11:0] i_a_sec,
  input  var logic [11:0] i_b_sec,
  output var logic [11:0] o_r_sec
);
  import ssPolyPkg::*;

  logic [23:0] x_sec_q;    // stage 1
  logic [23:0] x2_sec_q;   // stage 2: x carried
  logic [29:0] pl2_sec_q;  // stage 2: x[16:0] * m
  logic [19:0] ph2_sec_q;  // stage 2: x[23:17] * m
  logic [23:0] x3_sec_q;   // stage 3: x carried
  logic [11:0] t_sec_q;    // stage 3
  logic [12:0] r0_sec_q;   // stage 4
  logic [36:0] xm_sec;
  logic [23:0] tq_sec;

  always_comb begin
    xm_sec = {7'b0, pl2_sec_q} + ({17'b0, ph2_sec_q} << 17);
    tq_sec = t_sec_q * Q;
  end

  always_ff @(posedge i_clk) begin
    x_sec_q   <= i_a_sec * i_b_sec;
    x2_sec_q  <= x_sec_q;
    pl2_sec_q <= x_sec_q[16:0] * BARRETT_M;
    ph2_sec_q <= x_sec_q[23:17] * BARRETT_M;
    x3_sec_q  <= x2_sec_q;
    t_sec_q   <= xm_sec[35:24];
    r0_sec_q  <= x3_sec_q[12:0] - tq_sec[12:0];
    o_r_sec   <= f_csubq(r0_sec_q);
  end
endmodule
`default_nettype wire
