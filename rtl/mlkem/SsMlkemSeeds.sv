// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsMlkemSeeds: the seed file (design 1738, "Components"): 32 words holding rho, sigma, m, h, K, r
// and K-bar at ssMlkemPkg's SD_* addresses. Two SsMlkemBuf copies written together, so two words
// can be read in one cycle (SELECT reads K' and K-bar side by side). Read port a is copy 0, port b
// copy 1, each RD_LAT (2) edges after its address. Addresses are public; the contents are secret.
`default_nettype none
module SsMlkemSeeds (
  input  var logic        i_clk,
  input  var logic        i_wr_en,
  input  var logic [4:0]  i_wr_addr,
  input  var logic [63:0] i_wr_data_sec,
  input  var logic [4:0]  i_rd_addr_a,
  output var logic [63:0] o_rd_data_a_sec,
  input  var logic [4:0]  i_rd_addr_b,
  output var logic [63:0] o_rd_data_b_sec
);
  SsMlkemBuf #(.DEPTH(32), .AW(5)) u_copy0 (
    .i_clk(i_clk), .i_wr_en(i_wr_en), .i_wr_addr(i_wr_addr), .i_wr_data_sec(i_wr_data_sec),
    .i_rd_addr(i_rd_addr_a), .o_rd_data_sec(o_rd_data_a_sec)
  );
  SsMlkemBuf #(.DEPTH(32), .AW(5)) u_copy1 (
    .i_clk(i_clk), .i_wr_en(i_wr_en), .i_wr_addr(i_wr_addr), .i_wr_data_sec(i_wr_data_sec),
    .i_rd_addr(i_rd_addr_b), .o_rd_data_sec(o_rd_data_b_sec)
  );
endmodule
`default_nettype wire
