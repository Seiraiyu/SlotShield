// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsMlkemCmp: the word-region micro-ops and the engine's three check flags (design 1738,
// "Implicit rejection, without a branch", "Input checks and output masking"; plan 5.B decision 7).
//   CMP     flag |= (n words at a != n words at b): diff_sec ORs a ^ b over every word, no early exit
//   SELECT  d = a ^ ((a ^ b) & flag): K = K' or K-bar by mask arithmetic (Algorithm 18)
//   MASK    d = d & ~flag: zero c, K under a failed 7.2 or 7.3 check
//   COPY    d = a
// Word k is read at t = 1 + k (t = 1 the cycle after i_start; MASK reads d through role A), arrives
// at t = 3 + k and is written at t = 4 + k. o_done at t = n + 4: ssMlkemPkg::LAT_MOVE_C = 4.
// The flags (ek: 7.2, dk: 7.3, reject: c' != c) are secret. They are cleared when a job begins and
// set by CMP and by DECODE's modulus check (i_dec_*). Their only readers are SELECT's and MASK's
// masks and o_status_sec, the status byte, which leaves the engine as data in the response. reject
// has one reader, SELECT: o_status_sec reads ek and dk only.
`default_nettype none
module SsMlkemCmp (
  input  var logic                   i_clk,
  input  var logic                   i_rst_n,
  input  var logic                   i_clr_flags,  // a job begins
  input  var logic                   i_start,
  input  var ssMlkemPkg::uop_kind_e  i_kind,       // U_CMP, U_SELECT, U_MASK or U_COPY
  input  var logic [8:0]             i_n,
  input  var ssMlkemPkg::space_e     i_a_sp,
  input  var logic [8:0]             i_a_addr,
  input  var ssMlkemPkg::space_e     i_b_sp,
  input  var logic [8:0]             i_b_addr,
  input  var ssMlkemPkg::space_e     i_d_sp,
  input  var logic [8:0]             i_d_addr,
  input  var ssMlkemPkg::flag_e      i_flag,
  input  var logic                   i_dec_done,   // a DECODE finished; its flag and modulus bit:
  input  var ssMlkemPkg::flag_e      i_dec_flag,
  input  var logic                   i_dec_bad_sec,
  output var logic                   o_busy,
  output var logic                   o_done,
  output var ssMlkemPkg::space_e     o_a_sp,
  output var logic [8:0]             o_a_addr,
  input  var logic [63:0]            i_a_data_sec,
  output var ssMlkemPkg::space_e     o_b_sp,
  output var logic [8:0]             o_b_addr,
  input  var logic [63:0]            i_b_data_sec,
  output var logic                   o_d_en,
  output var ssMlkemPkg::space_e     o_d_sp,
  output var logic [8:0]             o_d_addr,
  output var logic [63:0]            o_d_data_sec,
  output var logic [7:0]             o_status_sec
);
  import ssMlkemPkg::*;

  uop_kind_e   kind_q;
  flag_e       flag_q;
  logic [8:0]  n_q, t_q, rd_k_q;
  space_e      a_sp_q, b_sp_q, d_sp_q;
  logic [8:0]  a_addr_q, b_addr_q, d_addr_q;
  logic        rd, dv1_q, dv2_q;
  logic [8:0]  k1_q, k2_q;               // the word index, delayed to its data
  logic        is_cmp, is_sel, is_mask, is_copy, fin_cmp;
  logic        ek_sec_q, dk_sec_q, rej_sec_q;
  logic        fsel_sec;                 // the micro-op's flag
  logic [63:0] fmask_sec, wd_sec;
  logic [63:0] diff_sec_q;
  logic        dec_ek, dec_dk, cmp_ek, cmp_dk, cmp_rej;

  always_comb begin
    is_cmp    = (kind_q == U_CMP);
    is_sel    = (kind_q == U_SELECT);
    is_mask   = (kind_q == U_MASK);
    is_copy   = (kind_q == U_COPY);
    rd        = o_busy && (rd_k_q < n_q);
    fin_cmp   = o_busy && is_cmp && (t_q == n_q + 9'd3);
    fsel_sec  = (ek_sec_q & (flag_q == FL_EK)) | (dk_sec_q & (flag_q == FL_DK)) | (rej_sec_q & (flag_q == FL_REJECT));
    fmask_sec = {64{fsel_sec}};
    wd_sec    = (i_a_data_sec & {64{is_copy}})
              | ((i_a_data_sec ^ ((i_a_data_sec ^ i_b_data_sec) & fmask_sec)) & {64{is_sel}})
              | ((i_a_data_sec & ~fmask_sec) & {64{is_mask}});
    o_a_sp    = is_mask ? d_sp_q : a_sp_q;
    o_a_addr  = (is_mask ? d_addr_q : a_addr_q) + rd_k_q;
    o_b_sp    = b_sp_q;
    o_b_addr  = b_addr_q + rd_k_q;
    dec_ek    = i_dec_done && (i_dec_flag == FL_EK);
    dec_dk    = i_dec_done && (i_dec_flag == FL_DK);
    cmp_ek    = fin_cmp && (flag_q == FL_EK);
    cmp_dk    = fin_cmp && (flag_q == FL_DK);
    cmp_rej   = fin_cmp && (flag_q == FL_REJECT);
    o_status_sec = {6'b0, dk_sec_q & ~ek_sec_q, ek_sec_q};   // ST_DK_INVALID, ST_EK_INVALID or ST_OK
  end

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      o_busy   <= 1'b0;
      o_done   <= 1'b0;
      kind_q   <= U_COPY;
      flag_q   <= FL_NONE;
      n_q      <= '0;
      t_q      <= '0;
      rd_k_q   <= '0;
      a_sp_q   <= SP_IBUF;
      b_sp_q   <= SP_IBUF;
      d_sp_q   <= SP_OBUF;
      a_addr_q <= '0;
      b_addr_q <= '0;
      d_addr_q <= '0;
      dv1_q    <= 1'b0;
      dv2_q    <= 1'b0;
      k1_q     <= '0;
      k2_q     <= '0;
      o_d_en   <= 1'b0;
      o_d_sp   <= SP_OBUF;
      o_d_addr <= '0;
    end else if (!o_busy) begin
      o_busy   <= i_start;
      o_done   <= 1'b0;
      kind_q   <= i_start ? i_kind : kind_q;
      flag_q   <= i_start ? i_flag : flag_q;
      n_q      <= i_start ? i_n : n_q;
      t_q      <= {8'b0, i_start};
      rd_k_q   <= '0;
      a_sp_q   <= i_start ? i_a_sp : a_sp_q;
      b_sp_q   <= i_start ? i_b_sp : b_sp_q;
      d_sp_q   <= i_start ? i_d_sp : d_sp_q;
      a_addr_q <= i_start ? i_a_addr : a_addr_q;
      b_addr_q <= i_start ? i_b_addr : b_addr_q;
      d_addr_q <= i_start ? i_d_addr : d_addr_q;
      dv1_q    <= 1'b0;
      dv2_q    <= 1'b0;
      k1_q     <= '0;
      k2_q     <= '0;
      o_d_en   <= 1'b0;
      o_d_sp   <= o_d_sp;
      o_d_addr <= o_d_addr;
    end else if (t_q == n_q + 9'd3) begin
      // The last write is on the port this cycle (CMP: the flag is set at this edge): finish.
      o_busy   <= 1'b0;
      o_done   <= 1'b1;
      kind_q   <= kind_q;
      flag_q   <= flag_q;
      n_q      <= n_q;
      t_q      <= '0;
      rd_k_q   <= rd_k_q;
      a_sp_q   <= a_sp_q;
      b_sp_q   <= b_sp_q;
      d_sp_q   <= d_sp_q;
      a_addr_q <= a_addr_q;
      b_addr_q <= b_addr_q;
      d_addr_q <= d_addr_q;
      dv1_q    <= 1'b0;
      dv2_q    <= 1'b0;
      k1_q     <= k1_q;
      k2_q     <= k2_q;
      o_d_en   <= 1'b0;
      o_d_sp   <= o_d_sp;
      o_d_addr <= o_d_addr;
    end else begin
      o_busy   <= 1'b1;
      o_done   <= 1'b0;
      kind_q   <= kind_q;
      flag_q   <= flag_q;
      n_q      <= n_q;
      t_q      <= t_q + 9'd1;
      rd_k_q   <= rd_k_q + {8'b0, rd};
      a_sp_q   <= a_sp_q;
      b_sp_q   <= b_sp_q;
      d_sp_q   <= d_sp_q;
      a_addr_q <= a_addr_q;
      b_addr_q <= b_addr_q;
      d_addr_q <= d_addr_q;
      dv1_q    <= rd;
      dv2_q    <= dv1_q;
      k1_q     <= rd_k_q;
      k2_q     <= k1_q;
      o_d_en   <= dv2_q && !is_cmp;
      o_d_sp   <= d_sp_q;
      o_d_addr <= d_addr_q + k2_q;
    end
  end

  always_ff @(posedge i_clk) begin
    o_d_data_sec <= wd_sec;
    if (!o_busy) begin
      diff_sec_q <= '0;
    end else if (dv2_q) begin
      diff_sec_q <= diff_sec_q | (i_a_data_sec ^ i_b_data_sec);
    end else begin
      diff_sec_q <= diff_sec_q;
    end
  end

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      ek_sec_q  <= 1'b0;
      dk_sec_q  <= 1'b0;
      rej_sec_q <= 1'b0;
    end else if (i_clr_flags) begin
      ek_sec_q  <= 1'b0;
      dk_sec_q  <= 1'b0;
      rej_sec_q <= 1'b0;
    end else begin
      ek_sec_q  <= ek_sec_q  | (i_dec_bad_sec & dec_ek) | ((|diff_sec_q) & cmp_ek);
      dk_sec_q  <= dk_sec_q  | (i_dec_bad_sec & dec_dk) | ((|diff_sec_q) & cmp_dk);
      rej_sec_q <= rej_sec_q | ((|diff_sec_q) & cmp_rej);
    end
  end
endmodule
`default_nettype wire
