// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsMlkemWords: the 64-bit word ports of the units that use them, onto the three word memories: the job's
// input bank (IBUF) and output bank (OBUF), which are in SsMlkemBanks, and the seed file, which is here
// (design 1828, "The overlapped engine"; plan 7.B). SsMlkemHashIo, SsMlkemCodec and SsMlkemCmp may run
// together, so each has its own ports:
//   read   hi: HASH, CBD, SAMPLE   cd: DECODE   ma, mb: CMP, SELECT (a and b), MASK, COPY (a)
//   write  hi: HASH                cd: ENCODE   md: SELECT, MASK, COPY
// IBUF and OBUF have one read port each and OBUF one write port. The seed file has one write port and three
// read copies: hi's, cd's and ma's together, and mb's. The generator proves that two units
// never use one of these ports together (mlkem_sched.py, "ports"), so each port is the OR of its users.
// A unit's space and address are left over from its last micro-op until the cycle after its next start,
// so i_*_act says when they count: from the cycle after its start to the cycle after its done. A write's space and
// address count only with its enable. Read data comes RD_LAT (2) edges after the address.
// Spaces, addresses and enables are public; data is secret, selected by masks only.
`default_nettype none
module SsMlkemWords (
  input  var logic                   i_clk,
  input  var logic                   i_rst_n,
  input  var logic                   i_wipe_en,      // the seed file: zero at i_wipe_addr
  input  var logic [6:0]             i_wipe_addr,
  input  var logic                   i_hi_act,
  input  var ssMlkemPkg::space_e     i_hi_sp,
  input  var logic [8:0]             i_hi_addr,
  output var logic [63:0]            o_hi_data_sec,
  input  var logic                   i_cd_act,
  input  var ssMlkemPkg::space_e     i_cd_sp,
  input  var logic [8:0]             i_cd_addr,
  output var logic [63:0]            o_cd_data_sec,
  input  var logic                   i_ma_act,
  input  var ssMlkemPkg::space_e     i_ma_sp,
  input  var logic [8:0]             i_ma_addr,
  output var logic [63:0]            o_ma_data_sec,
  input  var logic                   i_mb_act,
  input  var ssMlkemPkg::space_e     i_mb_sp,
  input  var logic [8:0]             i_mb_addr,
  output var logic [63:0]            o_mb_data_sec,
  input  var logic                   i_hi_we,
  input  var ssMlkemPkg::space_e     i_hi_wsp,
  input  var logic [8:0]             i_hi_wa,
  input  var logic [63:0]            i_hi_wd_sec,
  input  var logic                   i_cd_we,
  input  var ssMlkemPkg::space_e     i_cd_wsp,
  input  var logic [8:0]             i_cd_wa,
  input  var logic [63:0]            i_cd_wd_sec,
  input  var logic                   i_md_we,
  input  var ssMlkemPkg::space_e     i_md_wsp,
  input  var logic [8:0]             i_md_wa,
  input  var logic [63:0]            i_md_wd_sec,
  // the job's banks (SsMlkemBanks)
  output var logic [8:0]             o_ib_rd_addr,
  input  var logic [63:0]            i_ib_rd_data_sec,
  output var logic [8:0]             o_ob_rd_addr,
  input  var logic [63:0]            i_ob_rd_data_sec,
  output var logic                   o_ob_wr_en,
  output var logic [8:0]             o_ob_wr_addr,
  output var logic [63:0]            o_ob_wr_data_sec
);
  import ssMlkemPkg::*;

  localparam int unsigned N_RP = 4;    // hi, cd, ma, mb
  localparam int unsigned N_WP = 3;    // hi, cd, md

  logic [N_RP-1:0] act, r_ib, r_ob, r_sd;              // this port reads IBUF, OBUF, the seed file now
  logic [8:0]      ra [N_RP];
  space_e          rsp [N_RP];
  logic [N_RP-1:0] d_ib1_q, d_ib2_q, d_ob1_q, d_ob2_q, d_sd1_q, d_sd2_q;   // ... delayed to the read data
  logic [63:0]     sd_sec [N_RP];                      // the seed copy each port reads
  logic [63:0]     out_sec [N_RP];
  logic [N_WP-1:0] w_ob, w_sd;                         // this port writes OBUF, the seed file now
  logic [8:0]      wa [N_WP];
  logic [63:0]     wd_sec [N_WP];
  logic            sd_we;
  logic [4:0]      sd_wa, sd_ra_p;
  logic [63:0]     sd_wd_sec, sd_rd_hi_sec, sd_rd_p_sec, sd_rd_b_sec;

  // The OR of the ports' values, each masked by its enable.
  function automatic logic [8:0] f_or_rd(input logic [8:0] v [N_RP], input logic [N_RP-1:0] en);
    f_or_rd = '0;
    for (int unsigned p = 0; p < N_RP; p++) f_or_rd = f_or_rd | (v[p] & {9{en[p]}});
  endfunction

  function automatic logic [8:0] f_or_wa(input logic [8:0] v [N_WP], input logic [N_WP-1:0] en);
    f_or_wa = '0;
    for (int unsigned p = 0; p < N_WP; p++) f_or_wa = f_or_wa | (v[p] & {9{en[p]}});
  endfunction

  function automatic logic [63:0] f_or_wd(input logic [63:0] v [N_WP], input logic [N_WP-1:0] en);
    f_or_wd = '0;
    for (int unsigned p = 0; p < N_WP; p++) f_or_wd = f_or_wd | (v[p] & {64{en[p]}});
  endfunction

  always_comb begin
    act    = {i_mb_act, i_ma_act, i_cd_act, i_hi_act};
    rsp[0] = i_hi_sp;
    rsp[1] = i_cd_sp;
    rsp[2] = i_ma_sp;
    rsp[3] = i_mb_sp;
    ra[0]  = i_hi_addr;
    ra[1]  = i_cd_addr;
    ra[2]  = i_ma_addr;
    ra[3]  = i_mb_addr;
  end

  always_comb begin
    o_ib_rd_addr = f_or_rd(ra, r_ib);
    o_ob_rd_addr = f_or_rd(ra, r_ob);
    sd_ra_p = (i_cd_addr[4:0] & {5{r_sd[1]}}) | (i_ma_addr[4:0] & {5{r_sd[2]}});

    sd_sec[0] = sd_rd_hi_sec;
    sd_sec[1] = sd_rd_p_sec;
    sd_sec[2] = sd_rd_p_sec;
    sd_sec[3] = sd_rd_b_sec;
    o_hi_data_sec = out_sec[0];
    o_cd_data_sec = out_sec[1];
    o_ma_data_sec = out_sec[2];
    o_mb_data_sec = out_sec[3];

    w_ob      = {i_md_we && (i_md_wsp == SP_OBUF), i_cd_we && (i_cd_wsp == SP_OBUF), i_hi_we && (i_hi_wsp == SP_OBUF)};
    w_sd      = {i_md_we && (i_md_wsp == SP_SEED), i_cd_we && (i_cd_wsp == SP_SEED), i_hi_we && (i_hi_wsp == SP_SEED)};
    wa[0]     = i_hi_wa;
    wa[1]     = i_cd_wa;
    wa[2]     = i_md_wa;
    wd_sec[0] = i_hi_wd_sec;
    wd_sec[1] = i_cd_wd_sec;
    wd_sec[2] = i_md_wd_sec;
    o_ob_wr_en       = |w_ob;
    o_ob_wr_addr     = f_or_wa(wa, w_ob);
    o_ob_wr_data_sec = f_or_wd(wd_sec, w_ob);
    sd_we            = (i_wipe_en && (i_wipe_addr < 7'(SEED_WORDS))) || (|w_sd);
    sd_wa            = (i_wipe_addr[4:0] & {5{i_wipe_en}}) | 5'(f_or_wa(wa, w_sd));
    sd_wd_sec        = f_or_wd(wd_sec, w_sd);
  end

  generate
    for (genvar gp = 0; gp < N_RP; gp++) begin: l_rd
      always_comb begin
        r_ib[gp]    = act[gp] && (rsp[gp] == SP_IBUF);
        r_ob[gp]    = act[gp] && (rsp[gp] == SP_OBUF);
        r_sd[gp]    = act[gp] && (rsp[gp] == SP_SEED);
        out_sec[gp] = (i_ib_rd_data_sec & {64{d_ib2_q[gp]}}) | (i_ob_rd_data_sec & {64{d_ob2_q[gp]}})
          | (sd_sec[gp] & {64{d_sd2_q[gp]}});
      end
    end
  endgenerate

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      d_ib1_q <= '0;
      d_ib2_q <= '0;
      d_ob1_q <= '0;
      d_ob2_q <= '0;
      d_sd1_q <= '0;
      d_sd2_q <= '0;
    end else begin
      d_ib1_q <= r_ib;
      d_ib2_q <= d_ib1_q;
      d_ob1_q <= r_ob;
      d_ob2_q <= d_ob1_q;
      d_sd1_q <= r_sd;
      d_sd2_q <= d_sd1_q;
    end
  end

  SsMlkemSeeds u_seeds (
    .i_clk(i_clk), .i_wr_en(sd_we), .i_wr_addr(sd_wa), .i_wr_data_sec(sd_wd_sec),
    .i_rd_addr_a(sd_ra_p), .o_rd_data_a_sec(sd_rd_p_sec),
    .i_rd_addr_b(i_mb_addr[4:0]), .o_rd_data_b_sec(sd_rd_b_sec),
    .i_rd_addr_c(i_hi_addr[4:0]), .o_rd_data_c_sec(sd_rd_hi_sec)
  );
endmodule
`default_nettype wire
