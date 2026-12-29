// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsMlkemFrame: the engine's job framing on ss 4's AXI4-Stream pair (design 1738, "Job format";
// plan 5.B decision 9).
// In: beat 0 is the header. Declassification point D1 is here: hdr = i_tdata_sec masked to beat 0, a
// public fact of the framing state, because the job format makes the header public by contract
// (the host never puts a secret in it). Magic and version (BAD_HEADER), op (BAD_OP), then the
// payload into IBUF words 1.. while counting beats against REQ_WORDS of the op: tlast early or late
// is BAD_LENGTH. On an error the rest of the packet is discarded to tlast, a header-only completion
// goes out, and the sequencer wipes (i_idle drops). A good job pulses o_go and waits for RESPOND.
// Out: the response, RSP_WORDS of the op (2 for an error): word 0 the header (RSP_MAGIC, version,
// op, tag), word 1 {job_cycles, sample_cycles, status}, then OBUF words 2... Every word passes
// through one read pipeline (OBUF's RD_LAT, 2) and an 8-word FIFO, header words taking the slots
// of reads; credit-limited, so under no back-pressure one beat leaves per cycle from the first.
// End to end, the last response beat is taken J + W + LAT_E2E_C (6) cycles after the last request
// beat, J = job_cycles, W = response words, plus the cycles the C2H side held a beat back.
// The status is secret (the ek and dk flags), so word 1 is _sec; every control signal here reads
// only beats, tlast, counters, the header fields and the sequencer.
`default_nettype none
module SsMlkemFrame (
  input  var logic        i_clk,
  input  var logic        i_rst_n,
  input  var logic        i_tvalid,
  output var logic        o_tready,
  input  var logic [63:0] i_tdata_sec,
  input  var logic        i_tlast,
  output var logic        o_tvalid,
  input  var logic        i_tready,
  output var logic [63:0] o_tdata_sec,
  output var logic        o_tlast,
  input  var logic        i_idle,
  output var logic        o_go,
  output var logic [7:0]  o_op,
  output var logic        o_wipe_req,
  input  var logic        i_start,         // the RESPOND micro-op
  output var logic        o_done,
  output var logic        o_ib_wr_en,
  output var logic [8:0]  o_ib_wr_addr,
  output var logic [63:0] o_ib_wr_data_sec,
  output var logic        o_ob_rd_sel,
  output var logic [8:0]  o_ob_rd_addr,
  input  var logic [63:0] i_ob_rd_data_sec,
  input  var logic [31:0] i_job_cycles,
  input  var logic [23:0] i_sample_cycles,
  input  var logic [7:0]  i_status_sec
);
  import ssMlkemPkg::*;

  localparam int unsigned FDEPTH = 8;

  typedef enum logic [2:0] {
    F_IN      = 3'd0,   // waiting for a header (tready while the sequencer is idle)
    F_BODY    = 3'd1,   // payload beats into IBUF
    F_DISCARD = 3'd2,   // a bad packet: take beats to tlast
    F_RUN     = 3'd3,   // the program runs; wait for RESPOND
    F_OUT     = 3'd4    // the response
  } fst_e;

  fst_e        st_q;
  logic        hdr_beat, beat;
  logic [63:0] hdr;                    // D1: public by the job format
  logic        bad_magic, bad_op;
  logic [8:0]  exp_words, cnt_q, want_q, rsp_words;
  logic [7:0]  op_q, err_q;            // err_q: the error status, 0 for a good job
  logic [31:0] tag_q;
  logic        go_q;
  logic [8:0]  rd_k_q;
  logic        rd, p1_q, p2_q, w0_1_q, w0_2_q, w1_1_q, w1_2_q, l1_q, l2_q;
  logic [63:0] hdr0, word1_sec, push_sec;
  // Flops, not uSRAM, for the reason given in SsMlkemHashIo's queue.
  (* syn_ramstyle = "registers" *) logic [63:0] f_data_sec [FDEPTH];
  (* syn_ramstyle = "registers" *) logic        f_last [FDEPTH];
  logic [2:0]  f_rd_q, f_wr_q;
  logic [3:0]  f_cnt_q;
  logic        f_ne, pop, last_out;

  function automatic logic [8:0] f_req_words(input logic [7:0] op);
    case (op)
      OP_KEYGEN:  return 9'(REQ_WORDS_KEYGEN);
      OP_ENCAPS:  return 9'(REQ_WORDS_ENCAPS);
      OP_DECAPS:  return 9'(REQ_WORDS_DECAPS);
      OP_EKCHECK: return 9'(REQ_WORDS_EKCHECK);
      default:    return 9'(REQ_WORDS_DKCHECK);
    endcase
  endfunction

  function automatic logic [8:0] f_rsp_words(input logic [7:0] op);
    case (op)
      OP_KEYGEN: return 9'(RSP_WORDS_KEYGEN);
      OP_ENCAPS: return 9'(RSP_WORDS_ENCAPS);
      OP_DECAPS: return 9'(RSP_WORDS_DECAPS);
      default:   return 9'(RSP_WORDS_CHECK);
    endcase
  endfunction

  always_comb begin
    // Not in the cycle o_wipe_req is high: the sequencer is still idle then, but about to wipe.
    o_tready  = ((st_q == F_IN) && i_idle && !o_wipe_req) || (st_q == F_BODY) || (st_q == F_DISCARD);
    beat      = i_tvalid && o_tready;
    hdr_beat  = (st_q == F_IN);
    hdr       = i_tdata_sec & {64{hdr_beat}};
    bad_magic = (hdr[15:0] != REQ_MAGIC) || (hdr[23:16] != VERSION);
    bad_op    = (hdr[31:24] < OP_KEYGEN) || (hdr[31:24] > OP_DKCHECK);
    exp_words = f_req_words(hdr[31:24]);
    o_ib_wr_en       = beat && ((st_q == F_IN) || (st_q == F_BODY));
    o_ib_wr_addr     = (st_q == F_IN) ? 9'd0 : cnt_q;
    o_ib_wr_data_sec = i_tdata_sec;
    o_go             = go_q;
    o_op             = op_q;
    // The response.
    rsp_words   = (err_q != 8'd0) ? 9'd2 : f_rsp_words(op_q);
    rd          = (st_q == F_OUT) && (rd_k_q < rsp_words)
                && ((f_cnt_q + {3'b0, p1_q} + {3'b0, p2_q}) < 4'(FDEPTH));
    o_ob_rd_sel  = (st_q == F_OUT);
    o_ob_rd_addr = rd_k_q;
    hdr0      = {tag_q, op_q, VERSION, RSP_MAGIC};
    word1_sec = ({i_job_cycles, i_sample_cycles, i_status_sec} & {64{err_q == 8'd0}}) | {56'b0, err_q};
    push_sec  = (i_ob_rd_data_sec & {64{!(w0_2_q || w1_2_q)}}) | (hdr0 & {64{w0_2_q}}) | (word1_sec & {64{w1_2_q}});
    f_ne        = (f_cnt_q != 4'd0);
    o_tvalid    = f_ne;
    o_tdata_sec = f_data_sec[f_rd_q];
    o_tlast     = f_last[f_rd_q];
    pop         = o_tvalid && i_tready;
    last_out    = pop && o_tlast;
  end

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      st_q       <= F_IN;
      cnt_q      <= '0;
      want_q     <= '0;
      op_q       <= '0;
      tag_q      <= '0;
      err_q      <= '0;
      go_q       <= 1'b0;
      o_done     <= 1'b0;
      o_wipe_req <= 1'b0;
    end else begin
      go_q       <= 1'b0;
      o_done     <= 1'b0;
      o_wipe_req <= 1'b0;
      case (st_q)
        F_IN: begin
          if (beat) begin
            op_q   <= hdr[31:24];
            tag_q  <= hdr[63:32];
            want_q <= exp_words;
            cnt_q  <= 9'd1;
            if (bad_magic) begin
              err_q <= ST_BAD_HEADER;
            end else if (bad_op) begin
              err_q <= ST_BAD_OP;
            end else if (i_tlast) begin
              err_q <= ST_BAD_LENGTH;   // every op has a payload
            end else begin
              err_q <= ST_OK;
            end
            if (i_tlast) begin
              st_q <= F_OUT;
            end else if (bad_magic || bad_op) begin
              st_q <= F_DISCARD;
            end else begin
              st_q <= F_BODY;
            end
          end else begin
            st_q <= F_IN;
          end
        end
        F_BODY: begin
          if (beat) begin
            cnt_q <= cnt_q + 9'd1;
            if (i_tlast && (cnt_q == want_q - 9'd1)) begin
              st_q <= F_RUN;
              go_q <= 1'b1;
            end else if (i_tlast) begin
              st_q  <= F_OUT;
              err_q <= ST_BAD_LENGTH;
            end else if (cnt_q == want_q - 9'd1) begin
              st_q  <= F_DISCARD;
              err_q <= ST_BAD_LENGTH;
            end else begin
              st_q <= F_BODY;
            end
          end else begin
            st_q <= F_BODY;
          end
        end
        F_DISCARD: begin
          st_q <= (beat && i_tlast) ? F_OUT : F_DISCARD;
        end
        F_RUN: begin
          st_q <= i_start ? F_OUT : F_RUN;
        end
        F_OUT: begin
          if (last_out) begin
            st_q       <= F_IN;
            o_done     <= (err_q == 8'd0);
            o_wipe_req <= (err_q != 8'd0);
          end else begin
            st_q <= F_OUT;
          end
        end
        default: begin
          st_q <= F_IN;
        end
      endcase
    end
  end

  // The response's read pipeline and FIFO: word k is "read" at a cycle, arrives two later, and is
  // pushed with its tlast; words 0 and 1 take the header values instead of OBUF's.
  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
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
    end else if (st_q != F_OUT) begin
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
