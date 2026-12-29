// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsMlkemTop: the ML-KEM-768 engine as ss 4's user logic, a drop-in for SsDmaLoop: the same ports
// (design 1738, "Architecture"; plan 5.B). One SsMlkemEngine and its private SsKeccakCore (ss 7 puts
// a farm port where the core is). i_clr is SsDmaTop's o_clr, a one-cycle soft reset: it resets the
// engine and the core through one register (a clean, synchronously released reset), the job in
// progress is dropped without a completion, and the engine wipes every memory before its next job.
// The engine's two stream controls leave through SsMlkemClrGate, because the DMA samples them at the end
// of the one cycle the reset is low (PR #84 review, finding 1; README "The soft reset and the DMA").
`default_nettype none
module SsMlkemTop (
  input  var logic        i_clk,
  input  var logic        i_rst_n,
  input  var logic        i_clr,
  input  var logic        i_tvalid,
  output var logic        o_tready,
  input  var logic [63:0] i_tdata_sec,
  input  var logic        i_tlast,
  output var logic        o_tvalid,
  input  var logic        i_tready,
  output var logic [63:0] o_tdata_sec,
  output var logic        o_tlast
);
  logic               rst_e_n_q;    // the engine's reset: i_rst_n, or one cycle after i_clr
  logic               eng_tready, eng_tvalid;
  logic               cmd_valid, cmd_ready, in_valid, in_ready, in_last, out_valid, out_ready, stop;
  ssKeccakPkg::mode_e cmd_mode;
  logic [63:0]        in_data_sec, out_data_sec;
  logic [3:0]         in_bytes;

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      rst_e_n_q <= 1'b0;
    end else begin
      rst_e_n_q <= !i_clr;
    end
  end

  SsMlkemEngine u_eng (
    .i_clk(i_clk), .i_rst_n(rst_e_n_q),
    .i_tvalid(i_tvalid), .o_tready(eng_tready), .i_tdata_sec(i_tdata_sec), .i_tlast(i_tlast),
    .o_tvalid(eng_tvalid), .i_tready(i_tready), .o_tdata_sec(o_tdata_sec), .o_tlast(o_tlast),
    .o_k_cmd_valid(cmd_valid), .i_k_cmd_ready(cmd_ready), .o_k_cmd_mode(cmd_mode),
    .o_k_in_valid(in_valid), .i_k_in_ready(in_ready), .o_k_in_data_sec(in_data_sec), .o_k_in_last(in_last),
    .o_k_in_bytes(in_bytes), .i_k_out_valid(out_valid), .o_k_out_ready(out_ready),
    .i_k_out_data_sec(out_data_sec), .o_k_stop(stop)
  );

  SsMlkemClrGate u_gate (
    .i_run(rst_e_n_q),
    .i_eng_tready(eng_tready), .o_tready(o_tready),
    .i_eng_tvalid(eng_tvalid), .o_tvalid(o_tvalid)
  );

  SsKeccakCore u_keccak (
    .i_clk(i_clk), .i_rst_n(rst_e_n_q), .i_cmd_valid(cmd_valid), .o_cmd_ready(cmd_ready), .i_cmd_mode(cmd_mode),
    .i_in_valid(in_valid), .o_in_ready(in_ready), .i_in_data_sec(in_data_sec), .i_in_last(in_last),
    .i_in_bytes(in_bytes), .o_out_valid(out_valid), .i_out_ready(out_ready), .o_out_data_sec(out_data_sec),
    .i_stop(stop)
  );
endmodule
`default_nettype wire
