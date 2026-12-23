// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsPolyDelay: a W-bit value delayed N >= 1 clock edges (plan 3.B decision 9). One packed shift
// register written by one always_ff (IEEE 1800-2017 9.2.2.4), no reset and no condition. Carries
// operands alongside the SsModMul pipelines.
`default_nettype none
module SsPolyDelay #(
  parameter int unsigned W = 24,
  parameter int unsigned N = 1
) (
  input  var logic         i_clk,
  input  var logic [W-1:0] i_d_sec,
  output var logic [W-1:0] o_q_sec
);
  logic [N*W-1:0]     sr_sec_q;
  logic [(N+1)*W-1:0] nxt_sec;

  always_comb begin
    nxt_sec = {sr_sec_q, i_d_sec};
  end

  always_ff @(posedge i_clk) begin
    sr_sec_q <= nxt_sec[N*W-1:0];
  end

  assign o_q_sec = sr_sec_q[N*W-1 -: W];
endmodule
`default_nettype wire
