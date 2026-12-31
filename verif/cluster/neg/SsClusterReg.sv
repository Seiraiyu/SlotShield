// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsClusterReg, VERIFICATION ONLY, NEVER PRODUCT RTL: the register stage of rtl/cluster with a timing leak in ONE
// place of the cluster, engine 1's answers: a word whose bit 0 is set leaves one cycle late. The lockstep bench
// must see it (neg-cluster-ni-leak, plan 7.D).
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

  bit          leaky;
  logic        v_q, held_q, hold;
  initial begin
    string me;
    me    = $sformatf("%m");
    leaky = 1'b0;
    for (int i = 0; i + 8 < me.len(); i++) if (me.substr(i, i + 7) == "l_eng[1]") leaky = 1'b1;
  end
  assign hold    = leaky && v_q && !held_q && o_data_sec[0];       // THE LEAK
  assign o_valid = v_q && !hold;
  assign o_ready = !spare_v_q;
  assign move    = (i_ready && o_valid) || !v_q;
  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) held_q <= 1'b0;
    else held_q <= hold || (held_q && !move);
  end

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      v_q       <= 1'b0;
      spare_v_q <= 1'b0;
    end else if (move) begin
      v_q       <= spare_v_q || i_valid;
      spare_v_q <= 1'b0;
    end else begin
      v_q       <= 1'b1;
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
