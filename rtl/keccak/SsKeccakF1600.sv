// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsKeccakF1600: Keccak-f[1600] (FIPS 202 3.3, Algorithm 7), one round per clock (design 1630
// "Architecture"). It holds the core's only copy of the 1600-bit state.
//   i_clear  state <- 0 and any permutation abandoned. Wins over everything else.
//   i_start  (not busy) applies round 0 at this edge and rounds 1..23 at the next 23 edges. o_last
//            is high in the cycle whose edge applies round 23; o_done is high the cycle after, exactly
//            PERM_CYCLES (24) cycles after the cycle in which i_start was high, and o_state_sec is
//            then the permuted state.
//   i_load   (not busy, not starting) state <- i_load_sec. A load and a start in the same cycle:
//            the start wins, and the caller never does both.
// Always exactly 24 rounds: no early exit, no skip. The round counter and every condition here are
// public; only o_state_sec, i_load_sec and the round's wires carry state.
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
  logic [4:0]    rnd_q;      // the round the next edge applies while busy; 0 while idle
  logic [1599:0] next_sec;   // Rnd(state, rnd_q)

  SsKeccakRound u_round (.i_round(rnd_q), .i_state_sec(o_state_sec), .o_state_sec(next_sec));

  assign o_last = o_busy && (rnd_q == 5'd23);

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      o_state_sec <= '0;
      rnd_q       <= '0;
      o_busy      <= 1'b0;
      o_done      <= 1'b0;
    end else if (i_clear) begin
      o_state_sec <= '0;
      rnd_q       <= '0;
      o_busy      <= 1'b0;
      o_done      <= 1'b0;
    end else if (o_busy) begin
      o_state_sec <= next_sec;
      rnd_q       <= o_last ? 5'd0 : rnd_q + 5'd1;
      o_busy      <= !o_last;
      o_done      <= o_last;
    end else if (i_start) begin
      o_state_sec <= next_sec;   // round 0: rnd_q is 0 while idle
      rnd_q       <= 5'd1;
      o_busy      <= 1'b1;
      o_done      <= 1'b0;
    end else if (i_load) begin
      o_state_sec <= i_load_sec;
      rnd_q       <= rnd_q;
      o_busy      <= 1'b0;
      o_done      <= 1'b0;
    end else begin
      o_state_sec <= o_state_sec;
      rnd_q       <= rnd_q;
      o_busy      <= 1'b0;
      o_done      <= 1'b0;
    end
  end
endmodule
`default_nettype wire
