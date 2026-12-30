// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsMlkemSend: answers from the output banks onto ss 4's AXI4-Stream (design 1738, "Job format"; design
// 1828; plan 7.B). It runs while the engine computes the next job, so it is a module of its own.
// An answer is RSP_WORDS of its op (2 for a bad packet): word 0 the header (RSP_MAGIC, version, op,
// tag), word 1 {job_cycles, sample_cycles, status}, then the bank's words 2... Every word passes
// through one read pipeline (the bank's RD_LAT, 2) and an 8-word FIFO, header words taking the slots
// of reads; credit-limited, so with no back-pressure one beat leaves per cycle from the first.
// The first beat is offered LAT_SEND_C (3) cycles after T_IDLE is left. o_done is the last beat's own cycle:
// the bank starts its wipe in the next one.
// The status is secret (the ek and dk flags), so word 1 is _sec; every control signal here reads only
// counters, the handshake, i_full, and the op and error of the answer.
`default_nettype none
module SsMlkemSend (
  input  var logic        i_clk,
  input  var logic        i_rst_n,
  input  var logic        i_full,          // SsMlkemBanks: an answer waits, with these four
  input  var logic [7:0]  i_op,
  input  var logic [31:0] i_tag,
  input  var logic [7:0]  i_err,
  input  var logic [63:0] i_word1_sec,
  output var logic [8:0]  o_rd_addr,
  input  var logic [63:0] i_rd_data_sec,
  output var logic        o_done,
  output var logic        o_tvalid,
  input  var logic        i_tready,
  output var logic [63:0] o_tdata_sec,
  output var logic        o_tlast
);
  import ssMlkemPkg::*;

  localparam int unsigned FDEPTH = 8;

  logic        out_q;                  // T_OUT: an answer is leaving (low: T_IDLE)
  logic [8:0]  rsp_words, rd_k_q;
  logic        rd, p1_q, p2_q, w0_1_q, w0_2_q, w1_1_q, w1_2_q, l1_q, l2_q;
  logic [63:0] hdr0, word1_sec, push_sec;
  // Flops, not uSRAM, for the reason given in SsMlkemHashIo's queue.
  (* syn_ramstyle = "registers" *) logic [63:0] f_data_sec [FDEPTH];
  (* syn_ramstyle = "registers" *) logic        f_last [FDEPTH];
  logic [2:0]  f_rd_q, f_wr_q;
  logic [3:0]  f_cnt_q;
  logic        pop;

  function automatic logic [8:0] f_rsp_words(input logic [7:0] op);
    case (op)
      OP_KEYGEN: return 9'(RSP_WORDS_KEYGEN);
      OP_ENCAPS: return 9'(RSP_WORDS_ENCAPS);
      OP_DECAPS: return 9'(RSP_WORDS_DECAPS);
      default:   return 9'(RSP_WORDS_CHECK);
    endcase
  endfunction

  always_comb begin
    rsp_words   = (i_err != ST_OK) ? 9'd2 : f_rsp_words(i_op);
    rd          = out_q && (rd_k_q < rsp_words) && ((f_cnt_q + {3'b0, p1_q} + {3'b0, p2_q}) < 4'(FDEPTH));
    o_rd_addr   = rd_k_q;
    hdr0        = {i_tag, i_op, VERSION, RSP_MAGIC};
    word1_sec   = (i_word1_sec & {64{i_err == ST_OK}}) | {56'b0, i_err};
    push_sec    = (i_rd_data_sec & {64{!(w0_2_q || w1_2_q)}}) | (hdr0 & {64{w0_2_q}}) | (word1_sec & {64{w1_2_q}});
    o_tvalid    = (f_cnt_q != 4'd0);
    o_tdata_sec = f_data_sec[f_rd_q];
    o_tlast     = f_last[f_rd_q];
    pop         = o_tvalid && i_tready;
    o_done      = pop && o_tlast;
  end

  // Word k is "read" at a cycle, arrives two later, and is pushed with its tlast; words 0 and 1 take the
  // header values instead of the bank's.
  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      out_q   <= 1'b0;
      rd_k_q  <= '0;
      p1_q    <= 1'b0;
      p2_q    <= 1'b0;
      w0_1_q  <= 1'b0;
      w0_2_q  <= 1'b0;
      w1_1_q  <= 1'b0;
      w1_2_q  <= 1'b0;
      l1_q    <= 1'b0;
      l2_q    <= 1'b0;
      f_rd_q  <= '0;
      f_wr_q  <= '0;
      f_cnt_q <= '0;
    end else if (!out_q) begin
      out_q   <= i_full;
      rd_k_q  <= '0;
      p1_q    <= 1'b0;
      p2_q    <= 1'b0;
      w0_1_q  <= 1'b0;
      w0_2_q  <= 1'b0;
      w1_1_q  <= 1'b0;
      w1_2_q  <= 1'b0;
      l1_q    <= 1'b0;
      l2_q    <= 1'b0;
      f_rd_q  <= '0;
      f_wr_q  <= '0;
      f_cnt_q <= '0;
    end else begin
      out_q   <= !o_done;
      rd_k_q  <= rd_k_q + {8'b0, rd};
      p1_q    <= rd;
      p2_q    <= p1_q;
      w0_1_q  <= rd && (rd_k_q == 9'd0);
      w0_2_q  <= w0_1_q;
      w1_1_q  <= rd && (rd_k_q == 9'd1);
      w1_2_q  <= w1_1_q;
      l1_q    <= rd && (rd_k_q == rsp_words - 9'd1);
      l2_q    <= l1_q;
      f_rd_q  <= f_rd_q + {2'b0, pop};
      f_wr_q  <= f_wr_q + {2'b0, p2_q};
      f_cnt_q <= f_cnt_q + {3'b0, p2_q} - {3'b0, pop};
    end
  end

  // The write address f_wr_q is a public counter.
  always_ff @(posedge i_clk) begin
    if (p2_q) begin
      f_data_sec[f_wr_q] <= push_sec;
      f_last[f_wr_q]     <= l2_q;
    end else begin
      f_data_sec[f_wr_q] <= f_data_sec[f_wr_q];
      f_last[f_wr_q]     <= f_last[f_wr_q];
    end
  end
endmodule
`default_nettype wire
