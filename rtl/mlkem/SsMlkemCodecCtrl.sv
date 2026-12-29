// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsMlkemCodecCtrl: SsMlkemCodec's controller (design 1738, CT1; plan 5.B decision 6). Its inputs are
// i_start, the direction and d; it never sees a data bit. Everything it decides is a function of d and
// a cycle counter t (t = 1 in the cycle after i_start):
//   ENCODE  reads poly word i at t = 1 + i (i < 128); the word arrives at t = 5 + i (SsMlkemPolyFile's
//           address register, the slot RAM's two and the PolyFile's data register); the datapath
//           appends its 2d bits at bit o_cnt of the accumulator and, when that reaches 64 bits
//           (o_emit), writes one 64-bit word a cycle later. 256d bits = 4d words exactly, so the
//           last write is at t = 133. o_done at t = 134 = ssMlkemPkg::N_WORD + LAT_ENC_C.
//   DECODE  reads buffer word k (k < 4d) whenever fewer than 128 bits are requested but unused; the
//           word arrives two cycles later (o_dv) and is appended at bit o_cnt (after this cycle's
//           output). From t = 4 one poly word (2d bits) leaves the accumulator every cycle (o_emit) and
//           is written a cycle later, at t = 5 .. 132. The 128-bit window keeps the accumulator ahead
//           of the 24 bits a cycle d = 12 uses, so no output waits. o_done at t = 133 = N_WORD + LAT_DEC_C.
// o_cnt is registered: the controller computes next cycle's insert position from its counters one
// cycle early (plan 5.B Task 20, contingency C, after Libero build 926).
`default_nettype none
module SsMlkemCodecCtrl (
  input  var logic       i_clk,
  input  var logic       i_rst_n,
  input  var logic       i_start,
  input  var logic       i_enc,      // 1: ENCODE (poly -> words), 0: DECODE (words -> poly)
  input  var logic [3:0] i_d,        // 1, 4, 10 or 12
  output var logic       o_busy,
  output var logic       o_done,
  output var logic       o_enc,      // the direction of the running op
  output var logic [3:0] o_d,        // its d
  output var logic       o_rd,       // issue a read this cycle
  output var logic [6:0] o_rd_idx,   // ENCODE: poly word; DECODE: buffer word (< 48)
  output var logic       o_dv,       // read data arrives this cycle
  output var logic [7:0] o_cnt,      // accumulator bits before this cycle's append (DECODE: after the output)
  output var logic       o_emit,     // ENCODE: a full word this cycle; DECODE: a poly word this cycle
  output var logic       o_wr,       // the registered write enable (a word or a poly word)
  output var logic [6:0] o_wr_idx    // the index it writes
);
  logic [7:0] t_q;
  logic       enc_q;
  logic [3:0] d_q;
  logic [4:0] d2;                   // 2d, the bits of one poly word
  logic [6:0] nrd_q;                // reads issued
  logic [7:0] nout_q;               // DECODE: poly words emitted
  logic [8:0] lead_q;               // DECODE: bits requested minus bits used
  logic       dv1_q, dv2_q, dv3_q, dv4_q;
  logic       dv_enc;               // ENCODE's data valid: four edges after the read
  logic [6:0] wr_n_q;               // writes made
  logic [7:0] acc_q;                // bits in the accumulator
  logic [6:0] nwords;               // DECODE: 4d buffer words
  logic       rd_ok;
  logic [7:0] cnt_after;            // DECODE: bits left after this cycle's output
  logic [7:0] cnt_q;                // o_cnt, computed a cycle ahead (build 926): the shift amount is a register
  logic [7:0] acc_run;              // acc_q's next value while running
  logic [7:0] t_run;                // t_q's next value while running
  logic [7:0] nout_run;             // nout_q's next value while running
  logic       emit_run;             // DECODE's o_emit in the next cycle while running
  logic [7:0] cnt_run;              // o_cnt in the next cycle while running

  always_comb begin
    dv_enc    = dv4_q;
    d2        = {d_q, 1'b0};
    nwords    = {1'b0, d_q, 2'b00};
    if (enc_q) begin
      rd_ok     = (t_q >= 8'd1) && (t_q <= 8'd128);
      o_rd_idx  = 7'(t_q - 8'd1);
      o_emit    = dv_enc && ((acc_q + 8'(d2)) >= 8'd64);
      cnt_after = acc_q;
    end else begin
      rd_ok     = (t_q >= 8'd1) && (nrd_q < nwords) && (lead_q < 9'd128);
      o_rd_idx  = nrd_q;
      o_emit    = (t_q >= 8'd4) && (nout_q < 8'd128);
      cnt_after = acc_q - (8'(d2) & {8{o_emit}});
    end
    if (enc_q) begin
      acc_run = acc_q + (8'(d2) & {8{dv_enc}}) - (8'd64 & {8{o_emit}});
    end else begin
      acc_run = cnt_after + (8'd64 & {8{dv2_q}});
    end
    t_run    = t_q + 8'd1;
    nout_run = nout_q + {7'b0, o_emit && !enc_q};
    emit_run = (t_run >= 8'd4) && (nout_run < 8'd128) && !enc_q;
    cnt_run  = acc_run - (8'(d2) & {8{emit_run}});
    o_rd   = o_busy && rd_ok;
    o_dv   = enc_q ? dv_enc : dv2_q;
    o_cnt  = cnt_q;
    o_enc  = enc_q;
    o_d    = d_q;
  end

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      o_busy   <= 1'b0;
      o_done   <= 1'b0;
      t_q      <= '0;
      enc_q    <= 1'b0;
      d_q      <= 4'd1;
      nrd_q    <= '0;
      nout_q   <= '0;
      lead_q   <= '0;
      dv1_q    <= 1'b0;
      dv2_q    <= 1'b0;
      dv3_q    <= 1'b0;
      dv4_q    <= 1'b0;
      acc_q    <= '0;
      cnt_q    <= '0;
      o_wr     <= 1'b0;
      o_wr_idx <= '0;
      wr_n_q   <= '0;
    end else if (!o_busy) begin
      o_busy   <= i_start;
      o_done   <= 1'b0;
      t_q      <= {7'b0, i_start};
      enc_q    <= i_start ? i_enc : enc_q;
      d_q      <= i_start ? i_d : d_q;
      nrd_q    <= '0;
      nout_q   <= '0;
      lead_q   <= '0;
      dv1_q    <= 1'b0;
      dv2_q    <= 1'b0;
      dv3_q    <= 1'b0;
      dv4_q    <= 1'b0;
      acc_q    <= '0;
      cnt_q    <= '0;
      o_wr     <= 1'b0;
      o_wr_idx <= o_wr_idx;
      wr_n_q   <= '0;
    end else if (t_q == (enc_q ? 8'd133 : 8'd132)) begin
      // The last write is on the port this cycle: finish.
      o_busy   <= 1'b0;
      o_done   <= 1'b1;
      t_q      <= '0;
      enc_q    <= enc_q;
      d_q      <= d_q;
      nrd_q    <= nrd_q;
      nout_q   <= nout_q;
      lead_q   <= lead_q;
      dv1_q    <= 1'b0;
      dv2_q    <= 1'b0;
      dv3_q    <= 1'b0;
      dv4_q    <= 1'b0;
      acc_q    <= acc_q;
      cnt_q    <= acc_q;
      o_wr     <= 1'b0;
      o_wr_idx <= o_wr_idx;
      wr_n_q   <= wr_n_q;
    end else begin
      o_busy   <= 1'b1;
      o_done   <= 1'b0;
      t_q      <= t_q + 8'd1;
      enc_q    <= enc_q;
      d_q      <= d_q;
      nrd_q    <= nrd_q + {6'b0, o_rd};
      nout_q   <= nout_q + {7'b0, o_emit && !enc_q};
      lead_q   <= lead_q + (9'd64 & {9{o_rd}}) - (9'(d2) & {9{o_emit && !enc_q}});
      dv1_q    <= o_rd;
      dv2_q    <= dv1_q;
      dv3_q    <= dv2_q;
      dv4_q    <= dv3_q;
      acc_q    <= acc_run;
      cnt_q    <= cnt_run;
      o_wr     <= o_emit;
      o_wr_idx <= wr_n_q;
      wr_n_q   <= wr_n_q + {6'b0, o_emit};
    end
  end
endmodule
`default_nettype wire
