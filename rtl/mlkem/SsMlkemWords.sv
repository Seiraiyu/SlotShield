// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsMlkemWords: the engine's word memories, IBUF (512), OBUF (512) and the seed file (32), and their
// ports (design 1738, "Components"; plan 5.B decision 3). Three operand roles, driven by whichever
// unit the sequencer started, and two frame ports:
//   role A  read  (space, address): HASH's absorb source, DECODE's source, CMP/SELECT/COPY's a, MASK's d
//   role B  read  (space, address): CMP/SELECT's b
//   role D  write (space, address, data): HASH's output, ENCODE's output, SELECT/MASK/COPY's d
//   frame   IBUF write (the job coming in), OBUF read (the response going out, while i_fr_rd_sel)
//   wipe    every word of every memory written zero (WIPE; ssMlkemPkg's BUF_WORDS cycles)
// Read data comes RD_LAT (2) edges after the address. Rules the program generator enforces (plan 5.B
// decision 3): no micro-op writes IBUF, and roles A and B never read IBUF together or OBUF together,
// so each RAM needs one read port. Role A wins a clash, which the generator makes unreachable.
// Spaces and addresses are public; every data signal is secret, and selected by masks only.
`default_nettype none
module SsMlkemWords (
  input  var logic                   i_clk,
  input  var logic                   i_rst_n,
  input  var logic                   i_wipe_en,
  input  var logic [8:0]             i_wipe_addr,
  input  var logic                   i_fr_wr_en,
  input  var logic [8:0]             i_fr_wr_addr,
  input  var logic [63:0]            i_fr_wr_data_sec,
  input  var logic                   i_fr_rd_sel,
  input  var logic [8:0]             i_fr_rd_addr,
  output var logic [63:0]            o_fr_rd_data_sec,
  input  var ssMlkemPkg::space_e     i_a_sp,
  input  var logic [8:0]             i_a_addr,
  output var logic [63:0]            o_a_data_sec,
  input  var ssMlkemPkg::space_e     i_b_sp,
  input  var logic [8:0]             i_b_addr,
  output var logic [63:0]            o_b_data_sec,
  input  var logic                   i_d_en,
  input  var ssMlkemPkg::space_e     i_d_sp,
  input  var logic [8:0]             i_d_addr,
  input  var logic [63:0]            i_d_data_sec
);
  import ssMlkemPkg::*;

  logic        ib_we, ob_we, sd_we;
  logic [8:0]  ib_wa, ob_wa, ib_ra, ob_ra;
  logic [4:0]  sd_wa;
  logic [63:0] ib_wd_sec, ob_wd_sec, sd_wd_sec;
  logic [63:0] ib_rd_sec, ob_rd_sec, sd_rd_a_sec, sd_rd_b_sec;
  space_e      a_sp1_q, a_sp2_q, b_sp1_q, b_sp2_q;   // each role's space, delayed to its read data
  logic        a_ib, a_ob, a_sd, b_ib, b_ob, b_sd;   // the same, decoded

  always_comb begin
    ib_we     = i_wipe_en || i_fr_wr_en;
    ib_wa     = i_wipe_en ? i_wipe_addr : i_fr_wr_addr;
    ib_wd_sec = i_fr_wr_data_sec & {64{!i_wipe_en}};
    ob_we     = i_wipe_en || (i_d_en && (i_d_sp == SP_OBUF));
    ob_wa     = i_wipe_en ? i_wipe_addr : i_d_addr;
    ob_wd_sec = i_d_data_sec & {64{!i_wipe_en}};
    sd_we     = (i_wipe_en && (i_wipe_addr < 9'(SEED_WORDS))) || (i_d_en && (i_d_sp == SP_SEED));
    sd_wa     = i_wipe_en ? i_wipe_addr[4:0] : i_d_addr[4:0];
    sd_wd_sec = i_d_data_sec & {64{!i_wipe_en}};
    ib_ra     = (i_a_sp == SP_IBUF) ? i_a_addr : i_b_addr;
    if (i_fr_rd_sel) begin
      ob_ra = i_fr_rd_addr;
    end else if (i_a_sp == SP_OBUF) begin
      ob_ra = i_a_addr;
    end else begin
      ob_ra = i_b_addr;
    end
    a_ib = (a_sp2_q == SP_IBUF);
    a_ob = (a_sp2_q == SP_OBUF);
    a_sd = (a_sp2_q == SP_SEED);
    b_ib = (b_sp2_q == SP_IBUF);
    b_ob = (b_sp2_q == SP_OBUF);
    b_sd = (b_sp2_q == SP_SEED);
    o_a_data_sec = (ib_rd_sec & {64{a_ib}}) | (ob_rd_sec & {64{a_ob}}) | (sd_rd_a_sec & {64{a_sd}});
    o_b_data_sec = (ib_rd_sec & {64{b_ib}}) | (ob_rd_sec & {64{b_ob}}) | (sd_rd_b_sec & {64{b_sd}});
    o_fr_rd_data_sec = ob_rd_sec;
  end

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      a_sp1_q <= SP_IBUF;
      a_sp2_q <= SP_IBUF;
      b_sp1_q <= SP_IBUF;
      b_sp2_q <= SP_IBUF;
    end else begin
      a_sp1_q <= i_a_sp;
      a_sp2_q <= a_sp1_q;
      b_sp1_q <= i_b_sp;
      b_sp2_q <= b_sp1_q;
    end
  end

  SsMlkemBuf #(.DEPTH(BUF_WORDS), .AW(9)) u_ibuf (
    .i_clk(i_clk), .i_wr_en(ib_we), .i_wr_addr(ib_wa), .i_wr_data_sec(ib_wd_sec),
    .i_rd_addr(ib_ra), .o_rd_data_sec(ib_rd_sec)
  );
  SsMlkemBuf #(.DEPTH(BUF_WORDS), .AW(9)) u_obuf (
    .i_clk(i_clk), .i_wr_en(ob_we), .i_wr_addr(ob_wa), .i_wr_data_sec(ob_wd_sec),
    .i_rd_addr(ob_ra), .o_rd_data_sec(ob_rd_sec)
  );
  SsMlkemSeeds u_seeds (
    .i_clk(i_clk), .i_wr_en(sd_we), .i_wr_addr(sd_wa), .i_wr_data_sec(sd_wd_sec),
    .i_rd_addr_a(i_a_addr[4:0]), .o_rd_data_a_sec(sd_rd_a_sec),
    .i_rd_addr_b(i_b_addr[4:0]), .o_rd_data_b_sec(sd_rd_b_sec)
  );
endmodule
`default_nettype wire
