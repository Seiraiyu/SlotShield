// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsPolyBasemul: h = f o g, or h = a + f o g (i_acc), in the NTT domain (FIPS 203 Algorithms 11,
// 12; design 1629 "The units"; plan 3.B decision 7). Word i holds (f0, f1) = (f[2i], f[2i+1]):
//   c0 = f0 g0 + (f1 g1) gamma_i,  c1 = f0 g1 + f1 g0,  gamma_i = zeta^(2 BitRev7(i) + 1)
// Five SsModMuls, BM_LAT = 2 * MUL_LAT + 2 = 12 edges from read data to write data:
//   stages 1-5  f0 g0, f1 g1, f0 g1, f1 g0                (gamma, the other products carried)
//   stages 6-10 (f1 g1) gamma
//   stage 11    c0 = f0 g0 + (f1 g1) gamma, c1 = f0 g1 + f1 g0   (f_addq)
//   stage 12    + a, masked by the public acc bit          (f_addq)
// Banks F, G and A are read at the same address. BM_CYCLES (143) at the default RD_LAT for either op and every input.
`default_nettype none
module SsPolyBasemul #(
  parameter int unsigned RD_LAT = ssPolyPkg::RD_LAT   // address to data at the unit: 2 in ss 3, 3 in the engine
) (
  input  var logic        i_clk,
  input  var logic        i_rst_n,
  input  var logic        i_start,
  input  var logic        i_acc,
  output var logic        o_busy,
  output var logic        o_done,
  output var logic [6:0]  o_rd_addr,
  input  var logic [23:0] i_f_data_sec,
  input  var logic [23:0] i_g_data_sec,
  input  var logic [23:0] i_a_data_sec,
  output var logic        o_wr_en,
  output var logic [6:0]  o_wr_addr,
  output var logic [23:0] o_wr_data_sec
);
  import ssPolyPkg::*;

  logic        acc;
  logic [11:0] gamma, gammad;
  logic [11:0] p00_sec, p11_sec, p01_sec, p10_sec;   // stage 5
  logic [11:0] p00d_sec, p01d_sec, p10d_sec;         // carried to stage 10
  logic [11:0] p11g_sec;                             // stage 10
  logic [23:0] ad_sec;                               // a, carried to stage 11
  logic [11:0] c0_sec_q, c1_sec_q;                   // stage 11
  logic [11:0] h0_sec_q, h1_sec_q;                   // stage 12

  SsPolyBasemulCtrl #(.RD_LAT(RD_LAT)) u_ctrl (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_start(i_start), .i_acc(i_acc), .o_busy(o_busy), .o_done(o_done),
    .o_acc(acc), .o_rd_addr(o_rd_addr), .o_wr_en(o_wr_en), .o_wr_addr(o_wr_addr)
  );
  SsPolyGammaRom #(.RD_LAT(RD_LAT)) u_rom (.i_clk(i_clk), .i_idx(o_rd_addr), .o_gamma(gamma));

  SsModMul u_m00 (.i_clk(i_clk), .i_a_sec(i_f_data_sec[11:0]),  .i_b_sec(i_g_data_sec[11:0]),  .o_r_sec(p00_sec));
  SsModMul u_m11 (.i_clk(i_clk), .i_a_sec(i_f_data_sec[23:12]), .i_b_sec(i_g_data_sec[23:12]), .o_r_sec(p11_sec));
  SsModMul u_m01 (.i_clk(i_clk), .i_a_sec(i_f_data_sec[11:0]),  .i_b_sec(i_g_data_sec[23:12]), .o_r_sec(p01_sec));
  SsModMul u_m10 (.i_clk(i_clk), .i_a_sec(i_f_data_sec[23:12]), .i_b_sec(i_g_data_sec[11:0]),  .o_r_sec(p10_sec));
  SsPolyDelay #(.W(12), .N(MUL_LAT)) u_dg (.i_clk(i_clk), .i_d_sec(gamma), .o_q_sec(gammad));
  SsModMul u_mg (.i_clk(i_clk), .i_a_sec(p11_sec), .i_b_sec(gammad), .o_r_sec(p11g_sec));
  SsPolyDelay #(.W(12), .N(MUL_LAT)) u_d00 (.i_clk(i_clk), .i_d_sec(p00_sec), .o_q_sec(p00d_sec));
  SsPolyDelay #(.W(12), .N(MUL_LAT)) u_d01 (.i_clk(i_clk), .i_d_sec(p01_sec), .o_q_sec(p01d_sec));
  SsPolyDelay #(.W(12), .N(MUL_LAT)) u_d10 (.i_clk(i_clk), .i_d_sec(p10_sec), .o_q_sec(p10d_sec));
  SsPolyDelay #(.W(24), .N(2 * MUL_LAT + 1)) u_da (.i_clk(i_clk), .i_d_sec(i_a_data_sec), .o_q_sec(ad_sec));

  always_ff @(posedge i_clk) begin
    c0_sec_q <= f_addq(p00d_sec, p11g_sec);
    c1_sec_q <= f_addq(p01d_sec, p10d_sec);
    h0_sec_q <= f_addq(c0_sec_q, ad_sec[11:0] & {12{acc}});
    h1_sec_q <= f_addq(c1_sec_q, ad_sec[23:12] & {12{acc}});
  end

  assign o_wr_data_sec = {h1_sec_q, h0_sec_q};
endmodule
`default_nettype wire
