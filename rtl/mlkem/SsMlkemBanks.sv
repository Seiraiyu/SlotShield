// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsMlkemBanks: two input and two output banks for one engine, so one job loads and one job's answer
// leaves while a third computes (design 1828, "The overlapped engine"; plan 7.B). Each bank is one 512-word
// SsMlkemBuf. The two of a kind take turns: a bank is used by one job at a time, in this order:
//   input bank   FREE -> (SsMlkemLoad fills it) -> FULL -> (the engine reads it, RESPOND) -> WIPE -> FREE
//   output bank  FREE -> (the engine fills it, RESPOND) -> SEND -> (SsMlkemSend, last beat) -> WIPE -> FREE
// A bank is wiped by its own counter: 512 cycles, every word. It is FREE only after that, so no job
// can meet another's words, and no word outlives its job by more than the wipe (LAT_BANK, 513 cycles).
// Three pointers, each one bit and toggling: ld_q (the bank being loaded), ex_q (the bank pair of the job that
// computes) and sd_q (the output bank being sent). Jobs keep their order, so nothing else is needed.
// The engine takes a job when its input bank is FULL and its output bank FREE. RESPOND moves both on in
// one cycle and stores the status and the counters beside the output bank.
// Control is states, counters, op and tag: public by the job format. Data and status are secret.
`default_nettype none
module SsMlkemBanks (
  input  var logic        i_clk,
  input  var logic        i_rst_n,
  // SsMlkemLoad
  output var logic        o_ld_free,        // the bank to load is empty and wiped
  input  var logic        i_ld_we,
  input  var logic [8:0]  i_ld_addr,
  input  var logic [63:0] i_ld_data_sec,
  input  var logic        i_ld_done,        // the packet is in (or was bad): one cycle, with these three
  input  var logic [7:0]  i_ld_op,
  input  var logic [31:0] i_ld_tag,
  input  var logic [7:0]  i_ld_err,         // ST_OK, or the framing error
  input  var logic        i_fault,          // one cycle: every job waiting or computing here gets ST_ENGINE_FAULT
  output var logic        o_idle,           // no job waits or computes here
  // the engine
  output var logic        o_job_rdy,
  output var logic [7:0]  o_job_op,
  output var logic        o_job_err,
  input  var logic        i_respond,
  input  var logic [31:0] i_job_cycles,     // these three are read in i_respond's cycle
  input  var logic [23:0] i_sample_cycles,
  input  var logic [7:0]  i_status_sec,
  input  var logic [8:0]  i_ib_rd_addr,
  output var logic [63:0] o_ib_rd_data_sec,
  input  var logic [8:0]  i_ob_rd_addr,
  output var logic [63:0] o_ob_rd_data_sec,
  input  var logic        i_ob_wr_en,
  input  var logic [8:0]  i_ob_wr_addr,
  input  var logic [63:0] i_ob_wr_data_sec,
  // SsMlkemSend
  output var logic        o_sd_full,        // an answer waits
  output var logic [7:0]  o_sd_op,
  output var logic [31:0] o_sd_tag,
  output var logic [7:0]  o_sd_err,
  output var logic [63:0] o_sd_word1_sec,   // {job_cycles, sample_cycles, status}
  input  var logic [8:0]  i_sd_addr,
  output var logic [63:0] o_sd_data_sec,
  input  var logic        i_sd_done         // its last beat was taken
);
  import ssMlkemPkg::*;

  typedef enum logic [1:0] {
    B_WIPE = 2'd0,
    B_FREE = 2'd1,
    B_HELD = 2'd2    // an input bank: FULL. An output bank: SEND
  } bst_e;

  bst_e        in_q [2];
  bst_e        out_q [2];
  logic        ld_q, ex_q, sd_q;
  logic [8:0]  iw_q [2];           // each bank's wipe address
  logic [8:0]  ow_q [2];
  logic [7:0]  in_op_q [2];
  logic [31:0] in_tag_q [2];
  logic [7:0]  in_err_q [2];
  logic [7:0]  out_op_q [2];
  logic [31:0] out_tag_q [2];
  logic [7:0]  out_err_q [2];
  logic [63:0] out_w1_sec_q [2];
  logic [63:0] ib_rd_sec [2];
  logic [63:0] ob_rd_sec [2];
  logic        ex1_q, ex2_q, sd1_q, sd2_q;   // the pointers, delayed to the read data

  always_comb begin
    o_ld_free      = (in_q[ld_q] == B_FREE);
    o_idle         = (in_q[0] != B_HELD) && (in_q[1] != B_HELD);
    o_job_rdy      = (in_q[ex_q] == B_HELD) && (out_q[ex_q] == B_FREE);
    o_job_op       = in_op_q[ex_q];
    o_job_err      = (in_err_q[ex_q] != ST_OK);
    o_sd_full      = (out_q[sd_q] == B_HELD);
    o_sd_op        = out_op_q[sd_q];
    o_sd_tag       = out_tag_q[sd_q];
    o_sd_err       = out_err_q[sd_q];
    o_sd_word1_sec = (out_w1_sec_q[0] & {64{!sd_q}}) | (out_w1_sec_q[1] & {64{sd_q}});
    o_ib_rd_data_sec = (ib_rd_sec[0] & {64{!ex2_q}}) | (ib_rd_sec[1] & {64{ex2_q}});
    o_ob_rd_data_sec = (ob_rd_sec[0] & {64{!ex2_q}}) | (ob_rd_sec[1] & {64{ex2_q}});
    o_sd_data_sec    = (ob_rd_sec[0] & {64{!sd2_q}}) | (ob_rd_sec[1] & {64{sd2_q}});
  end

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      ld_q  <= 1'b0;
      ex_q  <= 1'b0;
      sd_q  <= 1'b0;
      ex1_q <= 1'b0;
      ex2_q <= 1'b0;
      sd1_q <= 1'b0;
      sd2_q <= 1'b0;
    end else begin
      ld_q  <= ld_q ^ i_ld_done;
      ex_q  <= ex_q ^ i_respond;
      sd_q  <= sd_q ^ i_sd_done;
      ex1_q <= ex_q;
      ex2_q <= ex1_q;
      sd1_q <= sd_q;
      sd2_q <= sd1_q;
    end
  end

  generate
    for (genvar gb = 0; gb < 2; gb++) begin: l_bank
      logic        fill, resp, sent;            // this bank's three events
      logic        iwe, owe;
      logic [8:0]  iwa, owa, ora;
      logic [63:0] iwd_sec, owd_sec;
      always_comb begin
        fill    = i_ld_done && (ld_q == 1'(gb));
        resp    = i_respond && (ex_q == 1'(gb));
        sent    = i_sd_done && (sd_q == 1'(gb));
        iwe     = (in_q[gb] == B_WIPE) || (i_ld_we && (ld_q == 1'(gb)));
        iwa     = (in_q[gb] == B_WIPE) ? iw_q[gb] : i_ld_addr;
        iwd_sec = i_ld_data_sec & {64{in_q[gb] != B_WIPE}};
        owe     = (out_q[gb] == B_WIPE) || (out_q[gb] == B_HELD) || (i_ob_wr_en && (ex_q == 1'(gb)) && (out_q[gb] == B_FREE));
        owa     = (out_q[gb] == B_WIPE) ? ow_q[gb] : ((out_q[gb] == B_HELD) ? 9'd511 : i_ob_wr_addr);
        owd_sec = i_ob_wr_data_sec & {64{out_q[gb] != B_WIPE}};
        ora     = (out_q[gb] == B_HELD) ? i_sd_addr : i_ob_rd_addr;
      end

      always_ff @(posedge i_clk, negedge i_rst_n) begin
        if (!i_rst_n) begin
          in_q[gb]      <= B_WIPE;
          iw_q[gb]      <= '0;
          in_op_q[gb]   <= '0;
          in_tag_q[gb]  <= '0;
          in_err_q[gb]  <= '0;
          out_q[gb]     <= B_WIPE;
          ow_q[gb]      <= '0;
          out_op_q[gb]  <= '0;
          out_tag_q[gb] <= '0;
          out_err_q[gb] <= '0;
        end else begin
          iw_q[gb] <= iw_q[gb] + {8'b0, in_q[gb] == B_WIPE};       // 512 steps: back to 0 for the next wipe
          ow_q[gb] <= ow_q[gb] + {8'b0, out_q[gb] == B_WIPE};
          case (in_q[gb])
            B_WIPE:  in_q[gb] <= (iw_q[gb] == 9'(BUF_WORDS - 1)) ? B_FREE : B_WIPE;
            B_FREE:  in_q[gb] <= fill ? B_HELD : B_FREE;
            B_HELD:  in_q[gb] <= resp ? B_WIPE : B_HELD;
            default: in_q[gb] <= B_WIPE;
          endcase
          case (out_q[gb])
            B_WIPE:  out_q[gb] <= (ow_q[gb] == 9'(BUF_WORDS - 1)) ? B_FREE : B_WIPE;
            B_FREE:  out_q[gb] <= resp ? B_HELD : B_FREE;
            B_HELD:  out_q[gb] <= sent ? B_WIPE : B_HELD;
            default: out_q[gb] <= B_WIPE;
          endcase
          in_op_q[gb]   <= fill ? i_ld_op : in_op_q[gb];
          in_tag_q[gb]  <= fill ? i_ld_tag : in_tag_q[gb];
          if (fill) begin
            in_err_q[gb] <= i_ld_err;
          end else if (i_fault && (in_q[gb] == B_HELD) && (in_err_q[gb] == ST_OK)) begin
            in_err_q[gb] <= ST_ENGINE_FAULT;   // its answer, two words, is made without the engine
          end else begin
            in_err_q[gb] <= in_err_q[gb];
          end
          out_op_q[gb]  <= resp ? in_op_q[gb] : out_op_q[gb];
          out_tag_q[gb] <= resp ? in_tag_q[gb] : out_tag_q[gb];
          out_err_q[gb] <= resp ? in_err_q[gb] : out_err_q[gb];
        end
      end

      // The answer's word 1, cleared when the answer has gone: its status is secret.
      always_ff @(posedge i_clk, negedge i_rst_n) begin
        if (!i_rst_n) begin
          out_w1_sec_q[gb] <= '0;
        end else if (resp) begin
          out_w1_sec_q[gb] <= {i_job_cycles, i_sample_cycles, i_status_sec};
        end else begin
          out_w1_sec_q[gb] <= out_w1_sec_q[gb] & {64{!sent}};
        end
      end

      SsMlkemBuf #(.DEPTH(BUF_WORDS), .AW(9)) u_ibuf (
        .i_clk(i_clk), .i_wr_en(iwe), .i_wr_addr(iwa), .i_wr_data_sec(iwd_sec),
        .i_rd_addr(i_ib_rd_addr), .o_rd_data_sec(ib_rd_sec[gb])
      );
      SsMlkemBuf #(.DEPTH(BUF_WORDS), .AW(9)) u_obuf (
        .i_clk(i_clk), .i_wr_en(owe), .i_wr_addr(owa), .i_wr_data_sec(owd_sec),
        .i_rd_addr(ora), .o_rd_data_sec(ob_rd_sec[gb])
      );
    end
  endgenerate
endmodule
`default_nettype wire
