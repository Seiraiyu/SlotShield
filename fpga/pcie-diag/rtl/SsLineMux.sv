// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsLineMux: two line sources onto one byte stream (the pcie-diag UART), a whole line at a time
// (ss 4.C, plan 1726 Task 9a). Ours; no Microchip RTL.
//
// Each source offers bytes with valid/data/last and takes ready, and a byte moves when valid and
// ready are both high. A source that starts a line must hold valid until the line's last byte has
// moved (SsPcieStatusLine and SsApbProbe both do). Once a source is granted it keeps the stream
// until its last byte moves, so lines never interleave. When both want to start, the one that did
// not have the last line goes first.
`default_nettype none
module SsLineMux (
  input  var logic       i_clk,
  input  var logic       i_rst_n,    // active-low asynchronous reset
  input  var logic [1:0] i_valid,
  input  var logic [7:0] i_data [2],
  input  var logic [1:0] i_last,
  output var logic [1:0] o_ready,
  output var logic       o_valid,
  output var logic [7:0] o_data,
  input  var logic       i_ready
);
  logic busy;    // a line is in progress
  logic sel;     // the source granted (or last granted)

  // The source a new line would come from: the other one first if both want it.
  logic pick;
  always_comb begin
    if (i_valid[~sel]) pick = ~sel;
    else pick = sel;
  end

  logic cur;
  assign cur = busy ? sel : pick;

  assign o_valid    = i_valid[cur];
  assign o_data     = i_data[cur];
  assign o_ready[0] = i_ready && (cur == 1'b0);
  assign o_ready[1] = i_ready && (cur == 1'b1);

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      busy <= 1'b0;
      sel  <= 1'b1;   // source 0 has the first line
    end else if (o_valid && i_ready) begin
      busy <= !i_last[cur];
      sel  <= cur;
    end else begin
      busy <= busy;
      sel  <= sel;
    end
  end
endmodule
`default_nettype wire
