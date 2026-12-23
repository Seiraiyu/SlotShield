// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsKeccakLeakyWrap: VERIFICATION ONLY, NEVER PRODUCT RTL. SsKeccakCore with a deliberate timing leak
// (design 1630 "Both layers are shown to fail on purpose"): when bit 0 of a job's first message word is
// set, the job's first output beat is held back one cycle. That is exactly the kind of data-dependent
// stall the latency checks exist to catch, so neg-keccak-leak (and, in plan 2.C, neg-keccak-uvm-leak)
// must go red. It lives in verif/keccak/, outside lint-sv's files, and nothing in rtl/ or fpga/ uses it.
`default_nettype none
module SsKeccakLeakyWrap (
  input  var logic               i_clk,
  input  var logic               i_rst_n,
  input  var logic               i_cmd_valid,
  output var logic               o_cmd_ready,
  input  var ssKeccakPkg::mode_e i_cmd_mode,
  input  var logic               i_in_valid,
  output var logic               o_in_ready,
  input  var logic [63:0]        i_in_data_sec,
  input  var logic               i_in_last,
  input  var logic [3:0]         i_in_bytes,
  output var logic               o_out_valid,
  input  var logic               i_out_ready,
  output var logic [63:0]        o_out_data_sec,
  input  var logic               i_stop
);
  logic first_q;     // the next word taken is the job's first
  logic leak_q;      // bit 0 of the job's first word: THE LEAK
  logic held_q;      // the one-cycle hold has happened
  logic hold, core_valid, core_ready;

  SsKeccakCore u_core (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_cmd_valid(i_cmd_valid), .o_cmd_ready(o_cmd_ready),
    .i_cmd_mode(i_cmd_mode), .i_in_valid(i_in_valid), .o_in_ready(o_in_ready), .i_in_data_sec(i_in_data_sec),
    .i_in_last(i_in_last), .i_in_bytes(i_in_bytes), .o_out_valid(core_valid), .i_out_ready(core_ready),
    .o_out_data_sec(o_out_data_sec), .i_stop(i_stop)
  );

  assign hold        = leak_q && core_valid && !held_q;
  assign o_out_valid = core_valid && !hold;
  assign core_ready  = i_out_ready && !hold;

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      first_q <= 1'b1;
      leak_q  <= 1'b0;
      held_q  <= 1'b0;
    end else if (i_stop || (i_cmd_valid && o_cmd_ready)) begin
      first_q <= 1'b1;
      leak_q  <= 1'b0;
      held_q  <= 1'b0;
    end else begin
      first_q <= first_q && !(i_in_valid && o_in_ready);
      leak_q  <= (first_q && i_in_valid && o_in_ready) ? i_in_data_sec[0] : leak_q;
      held_q  <= held_q || hold;
    end
  end
endmodule
`default_nettype wire
