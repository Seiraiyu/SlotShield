// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsPolyBank2: one polynomial bank with two read and two write ports, built from two 64-word
// SsPolyRam halves (plan 3.A decision 1, Q2344; plan 3.B decision 1). Word w lives in half ^w
// (the parity of its address) at address w[6:1]. Contract: two ports used in the same cycle
// address words of different parity, which every NTT butterfly pair does (w and w + 2^k with bit
// k of w clear). Each port is routed by its own address parity; a write port by its enable too,
// so one port may write while the other idles anywhere. Read data RD_LAT edges after the address.
// Addresses and enables are public; the contents are secret.
`default_nettype none
module SsPolyBank2 #(
  parameter int unsigned RD_LAT = ssPolyPkg::RD_LAT
) (
  input  var logic        i_clk,
  input  var logic [6:0]  i_rd_addr_a,
  input  var logic [6:0]  i_rd_addr_b,
  output var logic [23:0] o_rd_data_a_sec,
  output var logic [23:0] o_rd_data_b_sec,
  input  var logic        i_wr_en_a,
  input  var logic [6:0]  i_wr_addr_a,
  input  var logic [23:0] i_wr_data_a_sec,
  input  var logic        i_wr_en_b,
  input  var logic [6:0]  i_wr_addr_b,
  input  var logic [23:0] i_wr_data_b_sec
);
  import ssPolyPkg::*;

  logic        ra_p;                 // read port a's half; port b reads the other
  logic        ra_p1_q, ra_p2_q;     // ... delayed to the read data
  logic        ra_p_d;
  logic        ta0, ta1;             // half 0 / half 1 takes write port a this cycle
  logic        h_wr_en [2];
  logic [5:0]  h_wr_addr [2];
  logic [23:0] h_wr_data_sec [2];
  logic [5:0]  h_rd_addr [2];
  logic [23:0] h_rd_data_sec [2];

  always_comb begin
    ra_p            = ^i_rd_addr_a;
    h_rd_addr[0]    = ra_p ? i_rd_addr_b[6:1] : i_rd_addr_a[6:1];
    h_rd_addr[1]    = ra_p ? i_rd_addr_a[6:1] : i_rd_addr_b[6:1];
    ta0             = i_wr_en_a && !(^i_wr_addr_a);
    ta1             = i_wr_en_a && (^i_wr_addr_a);
    h_wr_en[0]      = ta0 || (i_wr_en_b && !(^i_wr_addr_b));
    h_wr_en[1]      = ta1 || (i_wr_en_b && (^i_wr_addr_b));
    h_wr_addr[0]    = ta0 ? i_wr_addr_a[6:1] : i_wr_addr_b[6:1];
    h_wr_addr[1]    = ta1 ? i_wr_addr_a[6:1] : i_wr_addr_b[6:1];
    h_wr_data_sec[0] = f_sel24(ta0, i_wr_data_b_sec, i_wr_data_a_sec);
    h_wr_data_sec[1] = f_sel24(ta1, i_wr_data_b_sec, i_wr_data_a_sec);
    o_rd_data_a_sec = f_sel24(ra_p_d, h_rd_data_sec[0], h_rd_data_sec[1]);
    o_rd_data_b_sec = f_sel24(ra_p_d, h_rd_data_sec[1], h_rd_data_sec[0]);
  end

  always_ff @(posedge i_clk) begin
    ra_p1_q <= ra_p;
    ra_p2_q <= ra_p1_q;
  end

  generate
    if (RD_LAT == 1) begin: l_lat1
      assign ra_p_d = ra_p1_q;
    end else begin: l_lat2
      assign ra_p_d = ra_p2_q;
    end
  endgenerate

  generate
    for (genvar hi = 0; hi < 2; hi++) begin: l_half
      SsPolyRam #(.DEPTH(64), .AW(6), .RD_LAT(RD_LAT)) u_ram (
        .i_clk(i_clk), .i_wr_en(h_wr_en[hi]), .i_wr_addr(h_wr_addr[hi]), .i_wr_data_sec(h_wr_data_sec[hi]),
        .i_rd_addr(h_rd_addr[hi]), .o_rd_data_sec(h_rd_data_sec[hi])
      );
    end
  endgenerate
endmodule
`default_nettype wire
