// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsSmokeIncr: a one-stage valid/ready stream that outputs i_data + 1, with
// back-pressure. For the env 1.B UVM smoke test only (design 1536). Not product RTL.
`default_nettype none
module SsSmokeIncr #(
  parameter int unsigned W = 8
) (
  input  var logic         i_clk,
  input  var logic         i_rst_n,   // active-low asynchronous reset
  input  var logic         i_valid,
  output var logic         o_ready,
  input  var logic [W-1:0] i_data,
  output var logic         o_valid,
  input  var logic         i_ready,
  output var logic [W-1:0] o_data
);
  // Accept when the output register is empty or is being drained this cycle.
  assign o_ready = !o_valid || i_ready;

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n)                   o_valid <= 1'b0;
    else if (o_ready)               o_valid <= i_valid;
    else                            o_valid <= o_valid;
  end

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n)                   o_data <= '0;
    else if (o_ready && i_valid)    o_data <= i_data + 1'b1;
    else                            o_data <= o_data;
  end
endmodule
`default_nettype wire
