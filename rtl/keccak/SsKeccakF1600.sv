// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsKeccakF1600: STUB (plan ss 2.B Task 3, red first). The real ports; it never answers. Task 4
// replaces this file with the permutation.
`default_nettype none
module SsKeccakF1600 (
  input  var logic          i_clk,
  input  var logic          i_rst_n,
  input  var logic          i_clear,
  input  var logic          i_load,
  input  var logic [1599:0] i_load_sec,
  input  var logic          i_start,
  output var logic          o_busy,
  output var logic          o_last,
  output var logic          o_done,
  output var logic [1599:0] o_state_sec
);
  assign o_busy      = 1'b0;
  assign o_last      = 1'b0;
  assign o_done      = 1'b0;
  assign o_state_sec = '0;
endmodule
`default_nettype wire
