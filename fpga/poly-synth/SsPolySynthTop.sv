// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsPolySynthTop: one set of ss 3 polynomial units for Libero's area and timing measurement at
// 5.0 ns (design 1629 "Target clock and budget"; plan 3.B decision 10). Measured, never programmed.
// A 32-bit LFSR, with the i_seed pin folded in, fills each unit's input banks (128 cycles); a public
// sequencer then starts every unit together and waits until all are idle; repeat, alternating
// NTT/INTT and mul/acc. Every unit's write data, addresses and enables fold into a 24-bit register,
// and on into 8 pins, so nothing is constant and nothing is trimmed. CBD and SampleNTT take their
// XOF streams from the LFSR. Output banks are omitted: banks are budgeted separately (design 1629).
`default_nettype none
module SsPolySynthTop (
  input  var logic       i_clk,
  input  var logic       i_rst_n,
  input  var logic       i_seed,
  output var logic [7:0] o_fold
);
  import ssPolyPkg::*;

  logic [31:0] lfsr_q;
  logic        fill_q, start_q, tog_q;
  logic [6:0]  fcnt_q;
  logic [23:0] fill_sec;
  logic [23:0] fold_sec_q;
  logic        any_busy;
  elem_op_e    el_op;

  // NTT: banks X (filled on port a while the core is idle) and Y.
  logic        nt_busy, nt_done, nt_x_we, nt_y_we;
  logic [6:0]  nt_rd_a, nt_rd_b, nt_wr_a, nt_wr_b, x_wr_a;
  logic [23:0] nt_wd_a_sec, nt_wd_b_sec, x_wd_a_sec;
  logic [23:0] xq_a_sec, xq_b_sec, yq_a_sec, yq_b_sec;
  // basemul: banks F, G, A; elem: banks F, G.
  logic        bm_busy, bm_done, bm_we, el_busy, el_done, el_we;
  logic [6:0]  bm_rd, bm_wa, el_rd, el_wa;
  logic [23:0] bm_wd_sec, el_wd_sec, bf_sec, bg_sec, ba_sec, ef_sec, eg_sec;
  // CBD and SampleNTT: no input banks.
  logic        cb_busy, cb_done, cb_rdy, cb_we, sn_busy, sn_done, sn_rdy, sn_we;
  logic [6:0]  cb_wa, sn_wa;
  logic [23:0] cb_wd_sec, sn_wd;

  // x^32 + x^22 + x^2 + x + 1, Galois form, the seed pin XORed into bit 0.
  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      lfsr_q <= 32'h0000_0001;
    end else begin
      lfsr_q <= {lfsr_q[30:0], 1'b0} ^ (32'h0040_0007 & {32{lfsr_q[31]}}) ^ {31'b0, i_seed};
    end
  end

  // The sequencer: fill for 128 cycles, start everything, wait for all idle, refill.
  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      fill_q  <= 1'b1;
      fcnt_q  <= '0;
      start_q <= 1'b0;
      tog_q   <= 1'b0;
    end else if (fill_q) begin
      fill_q  <= (fcnt_q != 7'd127);
      fcnt_q  <= fcnt_q + 7'd1;
      start_q <= (fcnt_q == 7'd127);
      tog_q   <= tog_q;
    end else if (!start_q && !any_busy) begin
      fill_q  <= 1'b1;
      fcnt_q  <= '0;
      start_q <= 1'b0;
      tog_q   <= !tog_q;
    end else begin
      fill_q  <= 1'b0;
      fcnt_q  <= fcnt_q;
      start_q <= 1'b0;
      tog_q   <= tog_q;
    end
  end

  always_comb begin
    fill_sec   = lfsr_q[23:0];
    any_busy   = nt_busy || bm_busy || el_busy || cb_busy || sn_busy;
    el_op      = elem_op_e'(lfsr_q[2:0]);
    x_wr_a     = fill_q ? fcnt_q : nt_wr_a;
    x_wd_a_sec = f_sel24(fill_q, nt_wd_a_sec, fill_sec);
  end

  SsPolyBank2 u_x (.i_clk(i_clk), .i_rd_addr_a(nt_rd_a), .i_rd_addr_b(nt_rd_b), .o_rd_data_a_sec(xq_a_sec),
                    .o_rd_data_b_sec(xq_b_sec), .i_wr_en_a(nt_x_we || fill_q), .i_wr_addr_a(x_wr_a),
                    .i_wr_data_a_sec(x_wd_a_sec), .i_wr_en_b(nt_x_we), .i_wr_addr_b(nt_wr_b),
                    .i_wr_data_b_sec(nt_wd_b_sec));
  SsPolyBank2 u_y (.i_clk(i_clk), .i_rd_addr_a(nt_rd_a), .i_rd_addr_b(nt_rd_b), .o_rd_data_a_sec(yq_a_sec),
                    .o_rd_data_b_sec(yq_b_sec), .i_wr_en_a(nt_y_we), .i_wr_addr_a(nt_wr_a),
                    .i_wr_data_a_sec(nt_wd_a_sec), .i_wr_en_b(nt_y_we), .i_wr_addr_b(nt_wr_b),
                    .i_wr_data_b_sec(nt_wd_b_sec));
  SsNttCore u_ntt (.i_clk(i_clk), .i_rst_n(i_rst_n), .i_start(start_q), .i_inv(tog_q), .i_src(1'b0),
                    .o_busy(nt_busy), .o_done(nt_done), .o_rd_addr_a(nt_rd_a), .o_rd_addr_b(nt_rd_b),
                    .i_x_rd_data_a_sec(xq_a_sec), .i_x_rd_data_b_sec(xq_b_sec),
                    .i_y_rd_data_a_sec(yq_a_sec), .i_y_rd_data_b_sec(yq_b_sec),
                    .o_x_wr_en(nt_x_we), .o_y_wr_en(nt_y_we), .o_wr_addr_a(nt_wr_a), .o_wr_addr_b(nt_wr_b),
                    .o_wr_data_a_sec(nt_wd_a_sec), .o_wr_data_b_sec(nt_wd_b_sec));

  SsPolyRam u_bf (.i_clk(i_clk), .i_wr_en(fill_q), .i_wr_addr(fcnt_q), .i_wr_data_sec(fill_sec),
                  .i_rd_addr(bm_rd), .o_rd_data_sec(bf_sec));
  SsPolyRam u_bg (.i_clk(i_clk), .i_wr_en(fill_q), .i_wr_addr(fcnt_q), .i_wr_data_sec(~fill_sec),
                  .i_rd_addr(bm_rd), .o_rd_data_sec(bg_sec));
  SsPolyRam u_ba (.i_clk(i_clk), .i_wr_en(fill_q), .i_wr_addr(fcnt_q), .i_wr_data_sec(lfsr_q[31:8]),
                  .i_rd_addr(bm_rd), .o_rd_data_sec(ba_sec));
  SsPolyBasemul u_bm (.i_clk(i_clk), .i_rst_n(i_rst_n), .i_start(start_q), .i_acc(tog_q), .o_busy(bm_busy),
                      .o_done(bm_done), .o_rd_addr(bm_rd), .i_f_data_sec(bf_sec), .i_g_data_sec(bg_sec),
                      .i_a_data_sec(ba_sec), .o_wr_en(bm_we), .o_wr_addr(bm_wa), .o_wr_data_sec(bm_wd_sec));

  SsPolyRam u_ef (.i_clk(i_clk), .i_wr_en(fill_q), .i_wr_addr(fcnt_q), .i_wr_data_sec(lfsr_q[27:4]),
                  .i_rd_addr(el_rd), .o_rd_data_sec(ef_sec));
  SsPolyRam u_eg (.i_clk(i_clk), .i_wr_en(fill_q), .i_wr_addr(fcnt_q), .i_wr_data_sec(~lfsr_q[31:8]),
                  .i_rd_addr(el_rd), .o_rd_data_sec(eg_sec));
  SsPolyElem u_el (.i_clk(i_clk), .i_rst_n(i_rst_n), .i_start(start_q), .i_op(el_op), .o_busy(el_busy),
                    .o_done(el_done), .o_rd_addr(el_rd), .i_f_data_sec(ef_sec), .i_g_data_sec(eg_sec),
                    .o_wr_en(el_we), .o_wr_addr(el_wa), .o_wr_data_sec(el_wd_sec));

  SsPolyCbd u_cb (.i_clk(i_clk), .i_rst_n(i_rst_n), .i_start(start_q), .o_busy(cb_busy), .o_done(cb_done),
                  .i_xof_valid(lfsr_q[0]), .i_xof_data_sec({lfsr_q, ~lfsr_q}), .o_xof_ready(cb_rdy),
                  .o_wr_en(cb_we), .o_wr_addr(cb_wa), .o_wr_data_sec(cb_wd_sec));
  SsPolySampleNtt u_sn (.i_clk(i_clk), .i_rst_n(i_rst_n), .i_start(start_q), .o_busy(sn_busy),
                        .o_done(sn_done), .i_xof_valid(lfsr_q[1]), .i_xof_data({~lfsr_q, lfsr_q}),
                        .o_xof_ready(sn_rdy), .o_wr_en(sn_we), .o_wr_addr(sn_wa), .o_wr_data(sn_wd));

  // Everything a unit drives reaches a pin through this fold.
  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      fold_sec_q <= '0;
    end else begin
      fold_sec_q <= fold_sec_q ^ nt_wd_a_sec ^ nt_wd_b_sec ^ bm_wd_sec ^ el_wd_sec ^ cb_wd_sec ^ sn_wd
                    ^ {nt_wr_a, nt_wr_b, bm_wa, 3'b0} ^ {el_wa, cb_wa, sn_wa, 3'b0}
                    ^ {16'b0, nt_x_we, nt_y_we, bm_we, el_we, cb_we, sn_we, cb_rdy, sn_rdy}
                    ^ {16'b0, nt_done, bm_done, el_done, cb_done, sn_done, 3'b0};
    end
  end

  assign o_fold = fold_sec_q[7:0] ^ fold_sec_q[15:8] ^ fold_sec_q[23:16];
endmodule
`default_nettype wire
