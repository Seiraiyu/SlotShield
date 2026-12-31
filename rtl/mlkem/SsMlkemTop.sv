// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsMlkemTop: the ML-KEM-768 engine as ss 4's user logic, a drop-in for SsDmaLoop: the same ports
// (designs 1738 and 1828; plan 7.B). SsMlkemLoad fills the input banks, SsMlkemEngine computes with its
// private SsKeccakCore, SsMlkemSend empties the output banks, and SsMlkemBanks holds the four of them, so
// up to three jobs are inside: one loading, one computing, one leaving (a fourth's packet may wait loaded).
// i_clr is SsDmaTop's o_clr, a one-cycle soft reset: it resets everything here through one register (a
// clean, synchronously released reset), every job inside is dropped without a completion, and every
// memory is wiped before its next use.
// The two stream controls leave through SsMlkemClrGate, because the DMA samples them at the end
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
  logic               ld_free, ld_we, ld_done, job_rdy, job_err, respond, ob_we, sd_full, sd_done;
  logic [8:0]         ld_addr, ib_ra, ob_ra, ob_wa, sd_addr;
  logic [7:0]         ld_op, ld_err, job_op, sd_op, sd_err, status_sec;
  logic [31:0]        ld_tag, job_cycles, sd_tag;
  logic [23:0]        sample_cycles;
  logic [63:0]        ld_data_sec, ib_rd_sec, ob_rd_sec, ob_wd_sec, sd_data_sec, sd_word1_sec;

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      rst_e_n_q <= 1'b0;
    end else begin
      rst_e_n_q <= !i_clr;
    end
  end

  SsMlkemLoad u_load (
    .i_clk(i_clk), .i_rst_n(rst_e_n_q),
    .i_tvalid(i_tvalid), .o_tready(eng_tready), .i_tdata_sec(i_tdata_sec), .i_tlast(i_tlast),
    .i_free(ld_free), .o_we(ld_we), .o_addr(ld_addr), .o_data_sec(ld_data_sec),
    .o_done(ld_done), .o_op(ld_op), .o_tag(ld_tag), .o_err(ld_err)
  );

  SsMlkemBanks u_banks (
    .i_clk(i_clk), .i_rst_n(rst_e_n_q),
    .o_ld_free(ld_free), .i_ld_we(ld_we), .i_ld_addr(ld_addr), .i_ld_data_sec(ld_data_sec),
    .i_ld_done(ld_done), .i_ld_op(ld_op), .i_ld_tag(ld_tag), .i_ld_err(ld_err),
    .i_fault(1'b0), .o_idle(),
    .o_job_rdy(job_rdy), .o_job_op(job_op), .o_job_err(job_err),
    .i_respond(respond), .i_job_cycles(job_cycles), .i_sample_cycles(sample_cycles), .i_status_sec(status_sec),
    .i_ib_rd_addr(ib_ra), .o_ib_rd_data_sec(ib_rd_sec), .i_ob_rd_addr(ob_ra), .o_ob_rd_data_sec(ob_rd_sec),
    .i_ob_wr_en(ob_we), .i_ob_wr_addr(ob_wa), .i_ob_wr_data_sec(ob_wd_sec),
    .o_sd_full(sd_full), .o_sd_op(sd_op), .o_sd_tag(sd_tag), .o_sd_err(sd_err), .o_sd_word1_sec(sd_word1_sec),
    .i_sd_addr(sd_addr), .o_sd_data_sec(sd_data_sec), .i_sd_done(sd_done)
  );

  SsMlkemEngine u_eng (
    .i_clk(i_clk), .i_rst_n(rst_e_n_q),
    .i_job_rdy(job_rdy), .i_job_op(job_op), .i_job_err(job_err), .o_respond(respond),
    .o_job_cycles(job_cycles), .o_sample_cycles(sample_cycles), .o_status_sec(status_sec),
    .o_ib_rd_addr(ib_ra), .i_ib_rd_data_sec(ib_rd_sec), .o_ob_rd_addr(ob_ra), .i_ob_rd_data_sec(ob_rd_sec),
    .o_ob_wr_en(ob_we), .o_ob_wr_addr(ob_wa), .o_ob_wr_data_sec(ob_wd_sec),
    .o_k_cmd_valid(cmd_valid), .i_k_cmd_ready(cmd_ready), .o_k_cmd_mode(cmd_mode),
    .o_k_in_valid(in_valid), .i_k_in_ready(in_ready), .o_k_in_data_sec(in_data_sec), .o_k_in_last(in_last),
    .o_k_in_bytes(in_bytes), .i_k_out_valid(out_valid), .o_k_out_ready(out_ready),
    .i_k_out_data_sec(out_data_sec), .o_k_stop(stop)
  );

  SsMlkemSend u_send (
    .i_clk(i_clk), .i_rst_n(rst_e_n_q),
    .i_full(sd_full), .i_op(sd_op), .i_tag(sd_tag), .i_err(sd_err), .i_word1_sec(sd_word1_sec),
    .o_rd_addr(sd_addr), .i_rd_data_sec(sd_data_sec), .o_done(sd_done),
    .o_tvalid(eng_tvalid), .i_tready(i_tready), .o_tdata_sec(o_tdata_sec), .o_tlast(o_tlast)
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
