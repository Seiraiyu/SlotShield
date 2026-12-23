// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsKeccakCore: STUB (plan ss 2.B Task 6, red first). The real ports; it accepts a command and then
// never takes a word or offers a beat. Task 7 replaces this file with the sponge.
`default_nettype none
module SsKeccakCore (
  input  var logic                i_clk,
  input  var logic                i_rst_n,
  input  var logic                i_cmd_valid,
  output var logic                o_cmd_ready,
  input  var ssKeccakPkg::mode_e  i_cmd_mode,
  input  var logic                i_in_valid,
  output var logic                o_in_ready,
  input  var logic [63:0]         i_in_data_sec,
  input  var logic                i_in_last,
  input  var logic [3:0]          i_in_bytes,
  output var logic                o_out_valid,
  input  var logic                i_out_ready,
  output var logic [63:0]         o_out_data_sec,
  input  var logic                i_stop
);
  assign o_cmd_ready    = 1'b1;
  assign o_in_ready     = 1'b0;
  assign o_out_valid    = 1'b0;
  assign o_out_data_sec = '0;
endmodule
`default_nettype wire
