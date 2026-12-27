// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsNttCore: NTT (i_inv = 0) or INTT (i_inv = 1) of the polynomial in bank X (i_src = 0) or Y
// (i_src = 1), result in the other bank, 7·(64 + RD_LAT + BF_LAT) + 1 cycles (NTT_CYCLES, 512, at
// the default RD_LAT) for every op and every input (design 1629 "The units", "Ping-pong banks";
// plan 3.B decisions 2-5). Two butterflies a cycle share one twiddle: word w = {c[2w+1], c[2w]} and
// word w + 2^k feed lanes 0 and 1. The banks are SsPolyBank2s: both read ports of the source bank,
// both write ports of the other; addresses go to both banks, and only the destination's write
// enable is high. The INTT's final 128^-1 is folded into its last layer. Bank and mode selects are
// public; coefficients are secret.
`default_nettype none
module SsNttCore #(
  parameter int unsigned RD_LAT = ssPolyPkg::RD_LAT   // address to data at the unit: 2 in ss 3, 4 in the engine
) (
  input  var logic        i_clk,
  input  var logic        i_rst_n,
  input  var logic        i_start,
  input  var logic        i_inv,
  input  var logic        i_src,
  output var logic        o_busy,
  output var logic        o_done,
  output var logic [6:0]  o_rd_addr_a,
  output var logic [6:0]  o_rd_addr_b,
  input  var logic [23:0] i_x_rd_data_a_sec,
  input  var logic [23:0] i_x_rd_data_b_sec,
  input  var logic [23:0] i_y_rd_data_a_sec,
  input  var logic [23:0] i_y_rd_data_b_sec,
  output var logic        o_x_wr_en,
  output var logic        o_y_wr_en,
  output var logic [6:0]  o_wr_addr_a,
  output var logic [6:0]  o_wr_addr_b,
  output var logic [23:0] o_wr_data_a_sec,
  output var logic [23:0] o_wr_data_b_sec
);
  import ssPolyPkg::*;

  bf_mode_e    mode;
  logic        rd_y;
  logic        wr_en;
  logic [6:0]  zeta_idx;
  logic [11:0] zeta;
  logic [23:0] src_a_sec, src_b_sec;
  logic [11:0] oa_sec [2];
  logic [11:0] ob_sec [2];

  SsNttCtrl #(.RD_LAT(RD_LAT)) u_ctrl (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_start(i_start), .i_inv(i_inv), .i_src(i_src), .o_busy(o_busy),
    .o_done(o_done), .o_mode(mode), .o_rd_y(rd_y), .o_rd_addr_a(o_rd_addr_a), .o_rd_addr_b(o_rd_addr_b),
    .o_zeta_idx(zeta_idx), .o_wr_en(wr_en), .o_wr_addr_a(o_wr_addr_a), .o_wr_addr_b(o_wr_addr_b)
  );
  SsNttZetaRom #(.RD_LAT(RD_LAT)) u_rom (.i_clk(i_clk), .i_idx(zeta_idx), .o_zeta(zeta));

  always_comb begin
    src_a_sec = f_sel24(rd_y, i_x_rd_data_a_sec, i_y_rd_data_a_sec);
    src_b_sec = f_sel24(rd_y, i_x_rd_data_b_sec, i_y_rd_data_b_sec);
    o_x_wr_en = wr_en && rd_y;
    o_y_wr_en = wr_en && !rd_y;
  end

  generate
    for (genvar gi = 0; gi < 2; gi++) begin: l_bf
      SsNttBf u_bf (
        .i_clk(i_clk), .i_mode(mode), .i_a_sec(src_a_sec[12*gi +: 12]), .i_b_sec(src_b_sec[12*gi +: 12]),
        .i_zeta(zeta), .o_a_sec(oa_sec[gi]), .o_b_sec(ob_sec[gi])
      );
    end
  endgenerate

  assign o_wr_data_a_sec = {oa_sec[1], oa_sec[0]};
  assign o_wr_data_b_sec = {ob_sec[1], ob_sec[0]};
endmodule
`default_nettype wire
