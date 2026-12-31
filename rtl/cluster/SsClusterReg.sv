// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsClusterReg: one register stage of a 64-bit stream, both ways (design 1828; plan 7.D; first used in 7.A's probe).
// Data, valid and ready are all registered here, so a long wire on either side has a whole cycle. Two
// words deep, so it still passes one word a cycle.
// Data is zero when no word is there, so an answer's last word (part of K) doesn't stay behind.
`default_nettype none
module SsClusterReg (
  input  var logic        i_clk,
  input  var logic        i_rst_n,
  input  var logic        i_valid,
  output var logic        o_ready,
  input  var logic [63:0] i_data_sec,
  input  var logic        i_last,
  output var logic        o_valid,
  input  var logic        i_ready,
  output var logic [63:0] o_data_sec,
  output var logic        o_last
);
  logic        spare_v_q;       // the second word is in use: o_ready is its inverse
  logic [63:0] spare_sec_q;
  logic        spare_last_q;
  logic        move;            // the first word is free, or leaves in this cycle

  assign o_ready = !spare_v_q;
  assign move    = i_ready || !o_valid;

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      o_valid   <= 1'b0;
      spare_v_q <= 1'b0;
    end else if (move) begin
      o_valid   <= spare_v_q || i_valid;
      spare_v_q <= 1'b0;
    end else begin
      o_valid   <= 1'b1;
      spare_v_q <= spare_v_q || i_valid;
    end
  end

  always_ff @(posedge i_clk) begin
    if (o_ready) begin
      spare_sec_q  <= i_data_sec & {64{i_valid}};
      spare_last_q <= i_last;
    end else begin
      spare_sec_q  <= spare_sec_q;
      spare_last_q <= spare_last_q;
    end
  end

  always_ff @(posedge i_clk) begin
    if (move) begin
      o_data_sec <= (spare_sec_q & {64{spare_v_q}}) | (i_data_sec & {64{!spare_v_q && i_valid}});
      o_last     <= spare_v_q ? spare_last_q : i_last;
    end else begin
      o_data_sec <= o_data_sec;
      o_last     <= o_last;
    end
  end
endmodule
`default_nettype wire
