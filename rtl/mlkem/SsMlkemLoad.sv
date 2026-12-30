// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsMlkemLoad: request packets from ss 4's AXI4-Stream into the input banks (design 1738, "Job format";
// design 1828; plan 7.B). It runs while the engine computes, so it is a module of its own.
// Beat 0 is the header. Declassification point D1 is here: hdr = i_tdata_sec masked to beat 0, a
// public fact of the framing state, because the job format makes the header public by contract
// (the host never puts a secret in it). Magic and version (BAD_HEADER), op (BAD_OP), then the
// payload into the bank's words 1.. while counting beats against REQ_WORDS of the op: tlast early or late is
// BAD_LENGTH. On an error the rest of the packet is discarded to tlast. Good or bad, o_done then
// hands the bank on with the op, the tag and the error, so answers keep the order of the requests.
// Between packets o_tready is low for as long as the next bank isn't empty and wiped (i_free).
// Every control signal here reads only beats, tlast, counters, i_free and the header fields.
`default_nettype none
module SsMlkemLoad (
  input  var logic        i_clk,
  input  var logic        i_rst_n,
  input  var logic        i_tvalid,
  output var logic        o_tready,
  input  var logic [63:0] i_tdata_sec,
  input  var logic        i_tlast,
  input  var logic        i_free,          // SsMlkemBanks: the bank to load is empty and wiped
  output var logic        o_we,
  output var logic [8:0]  o_addr,
  output var logic [63:0] o_data_sec,
  output var logic        o_done,          // one cycle, one cycle after the last beat, with these three
  output var logic [7:0]  o_op,
  output var logic [31:0] o_tag,
  output var logic [7:0]  o_err
);
  import ssMlkemPkg::*;

  typedef enum logic [1:0] {
    L_HDR     = 2'd0,   // waiting for a header (tready while the bank is free)
    L_BODY    = 2'd1,   // payload beats into the bank
    L_DISCARD = 2'd2,   // a bad packet: take beats to tlast
    L_DONE    = 2'd3    // hand the bank over
  } lst_e;

  lst_e        st_q;
  logic        hdr_beat, beat, at_end;
  logic [63:0] hdr;                    // D1: public by the job format
  logic        bad_magic, bad_op;
  logic [8:0]  exp_words, cnt_q, want_q;

  function automatic logic [8:0] f_req_words(input logic [7:0] op);
    case (op)
      OP_KEYGEN:  return 9'(REQ_WORDS_KEYGEN);
      OP_ENCAPS:  return 9'(REQ_WORDS_ENCAPS);
      OP_DECAPS:  return 9'(REQ_WORDS_DECAPS);
      OP_EKCHECK: return 9'(REQ_WORDS_EKCHECK);
      default:    return 9'(REQ_WORDS_DKCHECK);
    endcase
  endfunction

  always_comb begin
    o_tready   = ((st_q == L_HDR) && i_free) || (st_q == L_BODY) || (st_q == L_DISCARD);
    beat       = i_tvalid && o_tready;
    hdr_beat   = (st_q == L_HDR);
    hdr        = i_tdata_sec & {64{hdr_beat}};
    bad_magic  = (hdr[15:0] != REQ_MAGIC) || (hdr[23:16] != VERSION);
    bad_op     = (hdr[31:24] < OP_KEYGEN) || (hdr[31:24] > OP_DKCHECK);
    exp_words  = f_req_words(hdr[31:24]);
    at_end     = (cnt_q == want_q - 9'd1);
    o_we       = beat && ((st_q == L_HDR) || (st_q == L_BODY));
    o_addr     = cnt_q & {9{st_q == L_BODY}};
    o_data_sec = i_tdata_sec;
    o_done     = (st_q == L_DONE);
  end

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      st_q   <= L_HDR;
      cnt_q  <= '0;
      want_q <= '0;
      o_op   <= '0;
      o_tag  <= '0;
      o_err  <= '0;
    end else begin
      case (st_q)
        L_HDR: begin
          if (beat) begin
            o_op   <= hdr[31:24];
            o_tag  <= hdr[63:32];
            want_q <= exp_words;
            cnt_q  <= 9'd1;
            if (bad_magic) begin
              o_err <= ST_BAD_HEADER;
            end else if (bad_op) begin
              o_err <= ST_BAD_OP;
            end else if (i_tlast) begin
              o_err <= ST_BAD_LENGTH;   // every op has a payload
            end else begin
              o_err <= ST_OK;
            end
            if (i_tlast) begin
              st_q <= L_DONE;
            end else if (bad_magic || bad_op) begin
              st_q <= L_DISCARD;
            end else begin
              st_q <= L_BODY;
            end
          end else begin
            st_q <= L_HDR;
          end
        end
        L_BODY: begin
          if (beat) begin
            cnt_q <= cnt_q + 9'd1;
            if (i_tlast) begin
              st_q  <= L_DONE;
              o_err <= at_end ? ST_OK : ST_BAD_LENGTH;
            end else if (at_end) begin
              st_q  <= L_DISCARD;
              o_err <= ST_BAD_LENGTH;
            end else begin
              st_q <= L_BODY;
            end
          end else begin
            st_q <= L_BODY;
          end
        end
        L_DISCARD: begin
          st_q <= (beat && i_tlast) ? L_DONE : L_DISCARD;
        end
        default: begin
          st_q <= L_HDR;      // L_DONE lasts one cycle: the banks take o_done always
        end
      endcase
    end
  end
endmodule
`default_nettype wire
