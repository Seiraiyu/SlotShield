// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsPcieUser, the loopback image's (App pcie-regen): what sits between SsDmaTop's H2C and C2H streams.
// SsPcieTop instantiates a module of this name and each image's App supplies its own, so every image
// shares one shell: this file here, and fpga/mlkem-image/SsPcieUser.sv for the ML-KEM engine (plan
// 5.C). The ports are SsDmaLoop's. This one is ss 4's loopback FIFO: 2048 beats (16 KiB) of LSRAM,
// TLAST kept with each beat; i_clr, the soft reset, empties it with the channels.
`default_nettype none
module SsPcieUser (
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
  assign o_eng = '0;                    // no engines: ENG_COUNT reads 0

  SsDmaLoop #(
    .DEPTH(2048),
    .AW(11)
  ) u_loop (
    .i_clk(i_clk),
    .i_rst_n(i_rst_n),
    .i_clr(i_clr),
    .i_tvalid(i_tvalid),
    .o_tready(o_tready),
    .i_tdata_sec(i_tdata_sec),
    .i_tlast(i_tlast),
    .o_tvalid(o_tvalid),
    .i_tready(i_tready),
    .o_tdata_sec(o_tdata_sec),
    .o_tlast(o_tlast)
  );
endmodule
`default_nettype wire
