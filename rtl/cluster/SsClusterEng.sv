// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsClusterEng: one engine of the cluster with its banks, its answers and its guard (design 1828, "An
// engine that fails"; plan 7.D). Three parts, on two resets that fall on the same clock edges:
//   rst_b_n_q  the banks (SsMlkemBanks), the sender (SsMlkemSend) and the guard: the soft reset only
//   rst_e_n_q  the engine (SsMlkemEngine) and its Keccak core: the soft reset, and this engine's own
// So resetting an engine can't cut an answer short: a finished answer is in a bank, outside the engine.
// Whatever leaves the engine towards its banks and could change something there, o_respond and the bank's write
// enable, passes SsMlkemClrGate, held low while rst_e_n_q is.
// The guard:
//   deadline    a job that is still computing DEADLINE cycles after its banks were ready is a fault
//   host reset  i_eng_rst, one cycle, does the same and is not counted as a fault
//   either way  the engine is reset for one cycle, and wipes its slots and seeds. Every job in its input banks, and
//               one that is still loading, is answered with ST_ENGINE_FAULT, in order, without the engine
//   off         after MAX_FAULTS deadlines in a row, until a soft reset or i_eng_rst. No job is sent here
// Every input is public or _sec: timers count cycles, never values.
`default_nettype none
module SsClusterEng #(
  parameter int unsigned DEADLINE   = 32768,   // cycles; about four decapsulations
  parameter int unsigned MAX_FAULTS = 3
) (
  input  var logic        i_clk,
  input  var logic        i_rst_n,
  input  var logic        i_clr,
  // SsClusterLoad's broadcast; it is for this engine when i_ld_sel is high
  input  var logic        i_ld_sel,
  input  var logic        i_ld_we,
  input  var logic [8:0]  i_ld_addr,
  input  var logic [63:0] i_ld_data_sec,
  input  var logic        i_ld_done,
  input  var logic [7:0]  i_ld_op,
  input  var logic [31:0] i_ld_tag,
  input  var logic [7:0]  i_ld_err,
  output var logic        o_free,          // an input bank is empty and wiped
  output var logic        o_idle,          // no job waits or computes here
  // registers
  input  var logic        i_eng_rst,
  output var logic        o_off,
  output var logic [7:0]  o_faults,        // deadlines passed, saturating
  output var logic [31:0] o_jobs,          // answers this engine computed
  // the answers
  output var logic        o_tvalid,
  input  var logic        i_tready,
  output var logic [63:0] o_tdata_sec,
  output var logic        o_tlast
);
  import ssMlkemPkg::*;

  logic               rst_b_n_q, rst_e_n_q;
  logic               ld_we_q, ld_done_q, act_q, poison_q;
  logic [8:0]         ld_addr_q;
  logic [63:0]        ld_sec_q;
  logic [7:0]         ld_op_q, ld_err_q, ld_err;
  logic [31:0]        ld_tag_q;
  logic               job_rdy, job_err, eng_rdy, eng_respond, respond_g, skip, respond, eng_ob_we, ob_we_g;
  logic               timeout, fault_q;
  logic [15:0]        dl_q;
  logic [1:0]         row_q;
  logic               cmd_valid, cmd_ready, in_valid, in_ready, in_last, out_valid, out_ready, stop;
  ssKeccakPkg::mode_e cmd_mode;
  logic [63:0]        in_data_sec, out_data_sec;
  logic [3:0]         in_bytes;
  logic [8:0]         ib_ra, ob_ra, ob_wa, sd_addr;
  logic [7:0]         job_op, sd_op, sd_err, status_sec;
  logic [31:0]        job_cycles, sd_tag;
  logic [23:0]        sample_cycles;
  logic               sd_full, sd_done, s_valid, s_ready, s_last;
  logic [63:0]        ib_rd_sec, ob_rd_sec, ob_wd_sec, sd_data_sec, sd_word1_sec, s_sec;

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      rst_b_n_q <= 1'b0;
      rst_e_n_q <= 1'b0;
    end else begin
      rst_b_n_q <= !i_clr;
      rst_e_n_q <= !i_clr && !fault_q;
    end
  end

  // ---- the broadcast, registered here, at the engine's end of a long wire ----
  always_ff @(posedge i_clk, negedge rst_b_n_q) begin
    if (!rst_b_n_q) begin
      ld_we_q   <= 1'b0;
      ld_done_q <= 1'b0;
      ld_addr_q <= '0;
      ld_op_q   <= '0;
      ld_tag_q  <= '0;
      ld_err_q  <= '0;
      act_q     <= 1'b0;
      poison_q  <= 1'b0;
    end else begin
      ld_we_q   <= i_ld_we && i_ld_sel;
      ld_done_q <= i_ld_done && i_ld_sel;
      ld_addr_q <= i_ld_addr | {8'b0, !act_q && !ld_we_q};
      ld_op_q   <= i_ld_op;
      ld_tag_q  <= i_ld_tag;
      ld_err_q  <= i_ld_err;
      act_q     <= (act_q || ld_we_q) && !ld_done_q;                         // a request is loading
      poison_q  <= (poison_q || (fault_q && (act_q || ld_we_q))) && !ld_done_q;  // and the engine failed
    end
  end

  always_ff @(posedge i_clk) begin
    ld_sec_q <= i_ld_data_sec;
  end

  // ---- the guard ----
  always_comb begin
    ld_err  = ((ld_err_q == ST_OK) && (poison_q || fault_q)) ? ST_ENGINE_FAULT : ld_err_q;
    eng_rdy = job_rdy && !job_err;             // a job for the engine
    skip    = job_rdy && job_err;              // a job answered without it: bad packet, or ST_ENGINE_FAULT
    respond = respond_g || skip;
    timeout = eng_rdy && !respond_g && (dl_q == 16'(DEADLINE - 1));
  end

  always_ff @(posedge i_clk, negedge rst_b_n_q) begin
    if (!rst_b_n_q) begin
      fault_q  <= 1'b0;
      dl_q     <= '0;
      row_q    <= '0;
      o_off    <= 1'b0;
      o_faults <= '0;
      o_jobs   <= '0;
    end else begin
      fault_q  <= timeout || i_eng_rst;
      dl_q     <= (eng_rdy && !respond_g && !timeout && !fault_q) ? (dl_q + 16'd1) : 16'd0;
      o_faults <= o_faults + {7'b0, timeout && (o_faults != 8'hFF)};
      o_jobs   <= o_jobs + {31'b0, respond_g};
      if (i_eng_rst || respond_g) begin
        row_q <= '0;
      end else if (timeout) begin
        row_q <= row_q + {1'b0, row_q != 2'(MAX_FAULTS)};
      end else begin
        row_q <= row_q;
      end
      if (i_eng_rst) begin
        o_off <= 1'b0;
      end else begin
        o_off <= o_off || (timeout && (row_q == 2'(MAX_FAULTS - 1)));
      end
    end
  end

  SsMlkemClrGate u_gate (                      // the names are SsMlkemTop's: any two public controls
    .i_run(rst_e_n_q),
    .i_eng_tready(eng_respond), .o_tready(respond_g),
    .i_eng_tvalid(eng_ob_we), .o_tvalid(ob_we_g)
  );

  SsMlkemBanks u_banks (
    .i_clk(i_clk), .i_rst_n(rst_b_n_q),
    .o_ld_free(o_free), .i_ld_we(ld_we_q), .i_ld_addr(ld_addr_q), .i_ld_data_sec(ld_sec_q),
    .i_ld_done(ld_done_q), .i_ld_op(ld_op_q), .i_ld_tag(ld_tag_q), .i_ld_err(ld_err),
    .i_fault(fault_q), .o_idle(o_idle),
    .o_job_rdy(job_rdy), .o_job_op(job_op), .o_job_err(job_err),
    .i_respond(respond), .i_job_cycles(job_cycles), .i_sample_cycles(sample_cycles), .i_status_sec(status_sec),
    .i_ib_rd_addr(ib_ra), .o_ib_rd_data_sec(ib_rd_sec), .i_ob_rd_addr(ob_ra), .o_ob_rd_data_sec(ob_rd_sec),
    .i_ob_wr_en(ob_we_g), .i_ob_wr_addr(ob_wa), .i_ob_wr_data_sec(ob_wd_sec),
    .o_sd_full(sd_full), .o_sd_op(sd_op), .o_sd_tag(sd_tag), .o_sd_err(sd_err), .o_sd_word1_sec(sd_word1_sec),
    .i_sd_addr(sd_addr), .o_sd_data_sec(sd_data_sec), .i_sd_done(sd_done)
  );

  SsMlkemEngine u_eng (
    .i_clk(i_clk), .i_rst_n(rst_e_n_q),
    .i_job_rdy(eng_rdy), .i_job_op(job_op), .i_job_err(1'b0), .o_respond(eng_respond),
    .o_job_cycles(job_cycles), .o_sample_cycles(sample_cycles), .o_status_sec(status_sec),
    .o_ib_rd_addr(ib_ra), .i_ib_rd_data_sec(ib_rd_sec), .o_ob_rd_addr(ob_ra), .i_ob_rd_data_sec(ob_rd_sec),
    .o_ob_wr_en(eng_ob_we), .o_ob_wr_addr(ob_wa), .o_ob_wr_data_sec(ob_wd_sec),
    .o_k_cmd_valid(cmd_valid), .i_k_cmd_ready(cmd_ready), .o_k_cmd_mode(cmd_mode),
    .o_k_in_valid(in_valid), .i_k_in_ready(in_ready), .o_k_in_data_sec(in_data_sec), .o_k_in_last(in_last),
    .o_k_in_bytes(in_bytes), .i_k_out_valid(out_valid), .o_k_out_ready(out_ready),
    .i_k_out_data_sec(out_data_sec), .o_k_stop(stop)
  );

  SsKeccakCore u_keccak (
    .i_clk(i_clk), .i_rst_n(rst_e_n_q), .i_cmd_valid(cmd_valid), .o_cmd_ready(cmd_ready), .i_cmd_mode(cmd_mode),
    .i_in_valid(in_valid), .o_in_ready(in_ready), .i_in_data_sec(in_data_sec), .i_in_last(in_last),
    .i_in_bytes(in_bytes), .o_out_valid(out_valid), .i_out_ready(out_ready), .o_out_data_sec(out_data_sec),
    .i_stop(stop)
  );

  SsMlkemSend u_send (
    .i_clk(i_clk), .i_rst_n(rst_b_n_q),
    .i_full(sd_full), .i_op(sd_op), .i_tag(sd_tag), .i_err(sd_err), .i_word1_sec(sd_word1_sec),
    .o_rd_addr(sd_addr), .i_rd_data_sec(sd_data_sec), .o_done(sd_done),
    .o_tvalid(s_valid), .i_tready(s_ready), .o_tdata_sec(s_sec), .o_tlast(s_last)
  );

  SsClusterReg u_out (
    .i_clk(i_clk), .i_rst_n(rst_b_n_q),
    .i_valid(s_valid), .o_ready(s_ready), .i_data_sec(s_sec), .i_last(s_last),
    .o_valid(o_tvalid), .i_ready(i_tready), .o_data_sec(o_tdata_sec), .o_last(o_tlast)
  );
endmodule
`default_nettype wire
