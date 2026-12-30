// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsMlkemCodec: ByteEncode_d and ByteDecode_d (FIPS 203 Algorithms 5 and 6) for d = 1, 4, 10, 12,
// between a polynomial slot (24-bit words, word i = {c[2i+1], c[2i]}) and 64-bit buffer words (byte j
// at bits [8j+7:8j]) (design 1738, "Components"; plan 5.B decision 6). Both are the same bit stream:
// coefficient i's d bits follow coefficient i-1's, least significant first, so a 64-bit word is the
// next 64 bits of that stream. The controller (SsMlkemCodecCtrl) schedules everything from d and a
// counter; this datapath only shifts by its public counts.
//   ENCODE  each coefficient's low d bits (the polynomial already holds Compress_d values, or values
//           below q for d = 12) are appended; every 64 bits make a word.
//   DECODE  each 2d bits make two coefficients. Every coefficient is reduced mod q with ss 3's
//           branch-free f_csubq (a no-op below q), and for d = 12 the FIPS 203 7.2 modulus flag
//           o_bad_sec ORs in (value >= q), as the sign bit of (q - 1 - value). The flag stays secret:
//           it only ever reaches SsMlkemCmp's flag register and, from there, data masks and the status.
// The fixed latencies are SsMlkemCodecCtrl's: 134 cycles for ENCODE, 133 for DECODE, every d.
// The d-dependent mask and shifts are a one-hot select of constant shifts, decoded once from the
// public d when an op starts (plan 5.B Task 20, contingency D, after Libero build 928).
`default_nettype none
module SsMlkemCodec (
  input  var logic                i_clk,
  input  var logic                i_rst_n,
  input  var logic                i_start,
  input  var logic                i_enc,
  input  var logic [3:0]          i_d,
  input  var ssMlkemPkg::space_e  i_src_sp,     // DECODE: the buffer region's space and first word
  input  var logic [8:0]          i_src_addr,
  input  var ssMlkemPkg::space_e  i_dst_sp,     // ENCODE: the buffer region's space and first word
  input  var logic [8:0]          i_dst_addr,
  output var logic                o_busy,
  output var logic                o_done,
  output var logic                o_bad_sec,    // DECODE, d = 12: some value was >= q (7.2)
  // poly side: ENCODE reads slot a, DECODE writes slot d (SsMlkemPolyFile's cd ports)
  output var logic [6:0]          o_p_rd_addr,
  input  var logic [23:0]         i_p_rd_data_sec,
  output var logic                o_p_wr_en,
  output var logic [6:0]          o_p_wr_addr,
  output var logic [23:0]         o_p_wr_data_sec,
  // word side: DECODE reads, ENCODE writes (SsMlkemWords' cd ports)
  output var ssMlkemPkg::space_e  o_w_rd_sp,
  output var logic [8:0]          o_w_rd_addr,
  input  var logic [63:0]         i_w_rd_data_sec,
  output var logic                o_w_wr_en,
  output var ssMlkemPkg::space_e  o_w_wr_sp,
  output var logic [8:0]          o_w_wr_addr,
  output var logic [63:0]         o_w_wr_data_sec
);
  import ssPolyPkg::*;
  import ssMlkemPkg::*;

  logic        enc, rd, dv, emit, wr;
  logic [3:0]  d;
  logic [6:0]  rd_idx, wr_idx;
  logic [7:0]  cnt;
  space_e      src_sp_q, dst_sp_q;
  logic [8:0]  src_addr_q, dst_addr_q;
  logic [11:0] dmask;                      // the low d bits
  logic [11:0] dmask_q;                    // (1 << d) - 1, latched at start (public)
  logic [3:0]  doh_q;                      // d one-hot, latched at start (public): [0] 1, [1] 4, [2] 10, [3] 12
  logic        dec_emit;                   // DECODE drops 2d bits this cycle
  logic [11:0] plo_sec, phi_sec;           // ENCODE: the word's two coefficients, masked to d bits
  logic [23:0] pbits_sec;                  // ENCODE: this poly word's 2d bits
  logic [191:0] acc_sec_q, base_sec, ins_sec, nxt_sec;
  logic [11:0] c0_sec, c1_sec;             // DECODE: the two coefficients leaving now
  logic [13:0] y0_sec, y1_sec;             // q - 1 - c: negative when c >= q
  logic        bad_sec_q;
  logic [63:0] wword_sec_q;
  logic [23:0] pword_sec_q;

  SsMlkemCodecCtrl u_ctrl (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_start(i_start), .i_enc(i_enc), .i_d(i_d),
    .o_busy(o_busy), .o_done(o_done), .o_enc(enc), .o_d(d), .o_rd(rd), .o_rd_idx(rd_idx),
    .o_dv(dv), .o_cnt(cnt), .o_emit(emit), .o_wr(wr), .o_wr_idx(wr_idx)
  );

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      src_sp_q   <= SP_IBUF;
      dmask_q    <= '0;
      doh_q      <= '0;
      src_addr_q <= '0;
      dst_sp_q   <= SP_OBUF;
      dst_addr_q <= '0;
    end else if (i_start && !o_busy) begin
      src_sp_q   <= i_src_sp;
      dmask_q    <= 12'((13'd1 << i_d) - 13'd1);
      doh_q      <= {i_d == 4'd12, i_d == 4'd10, i_d == 4'd4, i_d == 4'd1};
      src_addr_q <= i_src_addr;
      dst_sp_q   <= i_dst_sp;
      dst_addr_q <= i_dst_addr;
    end else begin
      src_sp_q   <= src_sp_q;
      src_addr_q <= src_addr_q;
      dmask_q    <= dmask_q;
      doh_q      <= doh_q;
      dst_sp_q   <= dst_sp_q;
      dst_addr_q <= dst_addr_q;
    end
  end

  always_comb begin
    dmask     = dmask_q;
    dec_emit  = emit && !enc;
    plo_sec   = i_p_rd_data_sec[11:0] & dmask;
    phi_sec   = i_p_rd_data_sec[23:12] & dmask;
    pbits_sec = {12'b0, plo_sec}
              | (({12'b0, phi_sec} << 1) & {24{doh_q[0]}})
              | (({12'b0, phi_sec} << 4) & {24{doh_q[1]}})
              | (({12'b0, phi_sec} << 10) & {24{doh_q[2]}})
              | (({12'b0, phi_sec} << 12) & {24{doh_q[3]}});
    // The accumulator after this cycle's output (DECODE drops 2d bits), then this cycle's input
    // appended at bit cnt: ENCODE a poly word's 2d bits, DECODE a 64-bit buffer word.
    base_sec  = (acc_sec_q & {192{!dec_emit}})
              | ((acc_sec_q >> 2) & {192{dec_emit && doh_q[0]}})
              | ((acc_sec_q >> 8) & {192{dec_emit && doh_q[1]}})
              | ((acc_sec_q >> 20) & {192{dec_emit && doh_q[2]}})
              | ((acc_sec_q >> 24) & {192{dec_emit && doh_q[3]}});
    ins_sec   = (({168'b0, pbits_sec} << cnt) & {192{enc}}) | (({128'b0, i_w_rd_data_sec} << cnt) & {192{!enc}});
    nxt_sec   = base_sec | (ins_sec & {192{dv}});
    c0_sec    = acc_sec_q[11:0] & dmask;
    c1_sec    = 12'(((acc_sec_q[23:0] >> 1) & {24{doh_q[0]}})
              | ((acc_sec_q[23:0] >> 4) & {24{doh_q[1]}})
              | ((acc_sec_q[23:0] >> 10) & {24{doh_q[2]}})
              | ((acc_sec_q[23:0] >> 12) & {24{doh_q[3]}})) & dmask;
    y0_sec    = {1'b0, Q - 13'd1} - {2'b0, c0_sec};
    y1_sec    = {1'b0, Q - 13'd1} - {2'b0, c1_sec};
    o_p_rd_addr     = rd_idx;
    o_w_rd_sp       = src_sp_q;
    o_w_rd_addr     = src_addr_q + {2'b0, rd_idx};
    o_p_wr_en       = wr && !enc;
    o_p_wr_addr     = wr_idx;
    o_p_wr_data_sec = pword_sec_q;
    o_w_wr_en       = wr && enc;
    o_w_wr_sp       = dst_sp_q;
    o_w_wr_addr     = dst_addr_q + {2'b0, wr_idx};
    o_w_wr_data_sec = wword_sec_q;
    o_bad_sec       = bad_sec_q;
  end

  // ENCODE: a full word leaves the low 64 bits of the merged accumulator. DECODE: the poly word
  // is the accumulator's low 2d bits, reduced mod q. Every select here is on a public control.
  always_ff @(posedge i_clk) begin
    if (!o_busy) begin
      acc_sec_q <= '0;
    end else if (enc && emit) begin
      acc_sec_q <= nxt_sec >> 64;
    end else begin
      acc_sec_q <= nxt_sec;
    end
    wword_sec_q <= nxt_sec[63:0];
    pword_sec_q <= {f_csubq({1'b0, c1_sec}), f_csubq({1'b0, c0_sec})};
  end

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      bad_sec_q <= 1'b0;
    end else if (i_start && !o_busy) begin
      bad_sec_q <= 1'b0;
    end else begin
      bad_sec_q <= bad_sec_q | ((y0_sec[13] | y1_sec[13]) & (dec_emit && doh_q[3]));
    end
  end
endmodule
`default_nettype wire
