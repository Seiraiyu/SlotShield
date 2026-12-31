// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsPcieUser, the engine image's (App mlkem-image): the ML-KEM-768 cluster between SsDmaTop's H2C and
// C2H streams (design 1828, "Dispatcher"; plan 7.D; one engine until then). SsPcieTop, the shell in fpga/pcie,
// instantiates a module of this name; fpga/pcie/SsPcieUser.sv is the loopback image's. verif/mlkem/sys
// simulates this same file behind SsDmaTop. i_clr, the soft reset, drops every job and wipes the engines.
`default_nettype none
module SsPcieUser #(
  parameter int unsigned N_ENG = 8       // what the image has; most benches take two
) (
  input  var logic        i_clk,
  input  var logic        i_rst_n,
  input  var logic        i_clr,
  input  var logic        i_tvalid,
  output var logic        o_tready,
  input  var logic [63:0] i_tdata_sec,
  input  var logic        i_tlast,
  output var logic        o_tvalid,
  input  var logic        i_tready,
  output var logic [63:0] o_tdata_sec,
  output var logic        o_tlast,
  input  var logic [7:0]  i_eng_en,     // SsDmaRegs' ENG_* registers (ss 7.D)
  input  var logic [7:0]  i_eng_rst,
  output var ssDmaPkg::eng_t o_eng
);
  SsCluster #(.N_ENG(N_ENG)) u_cluster (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_clr(i_clr),
    .i_tvalid(i_tvalid), .o_tready(o_tready), .i_tdata_sec(i_tdata_sec), .i_tlast(i_tlast),
    .o_tvalid(o_tvalid), .i_tready(i_tready), .o_tdata_sec(o_tdata_sec), .o_tlast(o_tlast),
    .i_eng_en(i_eng_en), .i_eng_rst(i_eng_rst), .o_eng(o_eng)
  );
endmodule
`default_nettype wire
