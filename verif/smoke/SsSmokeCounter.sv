// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsSmokeCounter: an up-counter with enable and synchronous clear, for the
// env 1 smoke test only (design 1536). Not product RTL.
`default_nettype none
module SsSmokeCounter #(
  parameter int unsigned WIDTH = 8
) (
  input  logic             i_clk,
  input  logic             i_rst_n,   // active-low asynchronous reset
  input  logic             i_en,
  input  logic             i_clr,     // synchronous clear; wins over i_en
  output logic [WIDTH-1:0] o_count
);
  always_ff @(posedge i_clk or negedge i_rst_n) begin
    if (!i_rst_n)    o_count <= '0;
    else if (i_clr)  o_count <= '0;
    else if (i_en)   o_count <= o_count + 1'b1;
  end
endmodule
`default_nettype wire
