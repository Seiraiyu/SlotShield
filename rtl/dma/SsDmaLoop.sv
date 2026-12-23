// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsDmaLoop: the ss 4 loopback (design 1670, "Architecture"): the H2C stream straight into the C2H
// stream through one LSRAM FIFO of DEPTH beats (default 2048 = 16 KiB), TLAST kept with each beat.
// In ss 5 the ML-KEM engine takes its place between the two streams. i_clr is SsDmaTop's o_clr, so
// a soft reset empties it with the channels.
`default_nettype none
module SsDmaLoop #(
  parameter int unsigned DEPTH = 2048,
  parameter int unsigned AW    = 11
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
  output var logic        o_tlast
);
  logic [AW:0] count;   // unused: the loop needs no credit

  SsDmaFifo #(.DEPTH(DEPTH), .AW(AW)) u_fifo (
    .i_clk(i_clk),
    .i_rst_n(i_rst_n),
    .i_clr(i_clr),
    .i_valid(i_tvalid),
    .o_ready(o_tready),
    .i_data_sec(i_tdata_sec),
    .i_last(i_tlast),
    .o_valid(o_tvalid),
    .i_ready(i_tready),
    .o_data_sec(o_tdata_sec),
    .o_last(o_tlast),
    .o_count(count)
  );
endmodule
`default_nettype wire
