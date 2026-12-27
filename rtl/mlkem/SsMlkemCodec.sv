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
// The fixed latencies are SsMlkemCodecCtrl's: 132 cycles for ENCODE, 133 for DECODE, every d.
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
  // poly side: ENCODE reads role F port a, DECODE writes role D port a
  output var logic [6:0]          o_p_rd_addr,
  input  var logic [23:0]         i_p_rd_data_sec,
  output var logic                o_p_wr_en,
  output var logic [6:0]          o_p_wr_addr,
  output var logic [23:0]         o_p_wr_data_sec,
  // word side: DECODE reads role A, ENCODE writes role D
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
      src_addr_q <= '0;
      dst_sp_q   <= SP_OBUF;
      dst_addr_q <= '0;
    end else if (i_start && !o_busy) begin
      src_sp_q   <= i_src_sp;
      src_addr_q <= i_src_addr;
      dst_sp_q   <= i_dst_sp;
      dst_addr_q <= i_dst_addr;
    end else begin
      src_sp_q   <= src_sp_q;
      src_addr_q <= src_addr_q;
      dst_sp_q   <= dst_sp_q;
      dst_addr_q <= dst_addr_q;
    end
  end

  always_comb begin
    dmask     = (12'd1 << d) - 12'd1;
    pbits_sec = {12'b0, i_p_rd_data_sec[11:0] & dmask} |
                ({12'b0, i_p_rd_data_sec[23:12] & dmask} << d);
    // The accumulator after this cycle's output (DECODE drops 2d bits), then this cycle's input
    // appended at bit cnt: ENCODE a poly word's 2d bits, DECODE a 64-bit buffer word.
    base_sec  = acc_sec_q >> ({3'b0, d, 1'b0} & {8{emit && !enc}});
    ins_sec   = (({168'b0, pbits_sec} << cnt) & {192{enc}}) | (({128'b0, i_w_rd_data_sec} << cnt) & {192{!enc}});
    nxt_sec   = base_sec | (ins_sec & {192{dv}});
    c0_sec    = acc_sec_q[11:0] & dmask;
    c1_sec    = 12'(acc_sec_q[23:0] >> d) & dmask;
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
      bad_sec_q <= bad_sec_q | ((y0_sec[13] | y1_sec[13]) & (emit && !enc && (d == 4'd12)));
    end
  end
endmodule
`default_nettype wire
