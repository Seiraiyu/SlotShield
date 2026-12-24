// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsDmaLeakyLoop: VERIFICATION ONLY, NEVER PRODUCT RTL (plan 4.A, after SsKeccakLeakyWrap).
// SsDmaLoop with a deliberate timing leak behind i_leak: when i_leak is set and a beat leaving the
// loop has data bit 0 set, that beat is held back one cycle. That payload-dependent stall is what
// the bench's lockstep non-interference check exists to catch (design 1670, "Secrets and constant
// time"), so neg-dma-plain-leak must go red. With i_leak low it is exactly SsDmaLoop. It lives in
// verif/dma/, outside lint-sv's files, and nothing in rtl/ or fpga/ uses it.
`default_nettype none
module SsDmaLeakyLoop #(
  parameter int unsigned DEPTH = 2048,
  parameter int unsigned AW    = 11
) (
  input  var logic        i_clk,
  input  var logic        i_rst_n,
  input  var logic        i_clr,
  input  var logic        i_leak,
  input  var logic        i_tvalid,
  output var logic        o_tready,
  input  var logic [63:0] i_tdata_sec,
  input  var logic        i_tlast,
  output var logic        o_tvalid,
  input  var logic        i_tready,
  output var logic [63:0] o_tdata_sec,
  output var logic        o_tlast
);
  logic loop_valid;
  logic loop_ready;
  logic held_q;      // this beat has been held once
  logic hold;

  SsDmaLoop #(.DEPTH(DEPTH), .AW(AW)) u_loop (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_clr(i_clr),
    .i_tvalid(i_tvalid), .o_tready(o_tready), .i_tdata_sec(i_tdata_sec), .i_tlast(i_tlast),
    .o_tvalid(loop_valid), .i_tready(loop_ready), .o_tdata_sec(o_tdata_sec), .o_tlast(o_tlast)
  );

  assign hold       = i_leak && loop_valid && o_tdata_sec[0] && !held_q;   // THE LEAK
  assign o_tvalid   = loop_valid && !hold;
  assign loop_ready = i_tready && !hold;

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) held_q <= 1'b0;
    else if (hold) held_q <= 1'b1;
    else if (o_tvalid && i_tready) held_q <= 1'b0;
    else held_q <= held_q;
  end
endmodule
`default_nettype wire
