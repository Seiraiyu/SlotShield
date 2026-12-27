// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsPolyElem: h = f + g, f - g (mod q), Compress_d(f) or Decompress_d(f), d in {1, 4, 10}, over one
// polynomial, two coefficients a cycle (design 1629 "The units"; FIPS 203 (4.7), (4.8)). Banks F
// and G are read at the same address; g is ignored by compress and decompress. A fixed
// ELEM_CYCLES (135) at the default RD_LAT for every op and every input. Datapath, per coefficient lane:
//   stage 1  f + g mod q, f - g mod q (f_addq, f_subq); n = f * 2^(d+1) + q; y = f mod 2^d
//   stage 2  the four partial products of n * COMP_M (COMP_M = ceil(2^34 / 2q)), each 17 x 17 bits
//            or less; q*y + 2^(d-1)
//   stage 3  n * COMP_M, the sum of the partial products
//   stage 4  the op's result: sum, difference, (n*COMP_M >> 34) mod 2^d, or (q*y + 2^(d-1)) >> d
// Stages 2 and 3 were one stage in plan 3.A. libero-poly-synth build 814 failed timing at 5.0 ns
// there (-2.121 ns): the 23 x 22 product became three cascaded MACCs with no output register. Split
// at bit 17, each partial product fits one MACC_PA (18 x 18 signed) and is registered.
// floor(n / 2q) = (n * COMP_M) >> 34 is exact for every n this unit forms (all x in [0, q), d <= 10),
// which is what poly-compress checks exhaustively. Compress_d(x) = floor((2^(d+1) x + q) / 2q) mod 2^d.
// d and the op are public; every coefficient signal is secret and only ever combined arithmetically.
`default_nettype none
module SsPolyElem #(
  parameter int unsigned RD_LAT = ssPolyPkg::RD_LAT   // address to data at the unit: 2 in ss 3, 3 in the engine
) (
  input  var logic                i_clk,
  input  var logic                i_rst_n,
  input  var logic                i_start,
  input  var ssPolyPkg::elem_op_e i_op,
  output var logic                o_busy,
  output var logic                o_done,
  output var logic [6:0]          o_rd_addr,
  input  var logic [23:0]         i_f_data_sec,
  input  var logic [23:0]         i_g_data_sec,
  output var logic                o_wr_en,
  output var logic [6:0]          o_wr_addr,
  output var logic [23:0]         o_wr_data_sec
);
  import ssPolyPkg::*;

  elem_op_e    op;        // latched by the controller: constant through a pass
  logic [3:0]  d;         // public
  logic [10:0] mask_d;    // 2^d - 1
  logic [11:0] lane_sec_q [2];

  SsPolyElemCtrl #(.RD_LAT(RD_LAT)) u_ctrl (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_start(i_start), .i_op(i_op), .o_busy(o_busy), .o_done(o_done),
    .o_op(op), .o_rd_addr(o_rd_addr), .o_wr_en(o_wr_en), .o_wr_addr(o_wr_addr)
  );

  always_comb begin
    d      = f_elem_d(op);
    mask_d = (11'd1 << d) - 11'd1;
  end

  generate
    for (genvar gi = 0; gi < 2; gi++) begin: l_lane
      logic [11:0] f_sec;
      logic [11:0] g_sec;
      logic [11:0] sum1_sec_q, diff1_sec_q, sum2_sec_q, diff2_sec_q, sum3_sec_q, diff3_sec_q;
      logic [22:0] n1_sec_q;
      logic [9:0]  y1_sec_q;
      logic [33:0] pll2_sec_q;     // n[16:0]  * COMP_M[16:0]
      logic [21:0] plh2_sec_q;     // n[16:0]  * COMP_M[21:17]
      logic [22:0] phl2_sec_q;     // n[22:17] * COMP_M[16:0]
      logic [10:0] phh2_sec_q;     // n[22:17] * COMP_M[21:17]
      logic [44:0] cprod3_sec_q;   // n * COMP_M
      logic [21:0] dprod2_sec_q, dprod3_sec_q;
      logic [10:0] comp_sec;
      logic [21:0] dsh_sec;
      logic [11:0] res_sec;

      always_comb begin
        f_sec    = i_f_data_sec[12*gi +: 12];
        g_sec    = i_g_data_sec[12*gi +: 12];
        comp_sec = cprod3_sec_q[44:34] & mask_d;
        dsh_sec  = dprod3_sec_q >> d;
        case (op)
          ELEM_ADD:                           res_sec = sum3_sec_q;
          ELEM_SUB:                           res_sec = diff3_sec_q;
          ELEM_COMP1, ELEM_COMP4, ELEM_COMP10: res_sec = {1'b0, comp_sec};
          default:                            res_sec = dsh_sec[11:0];
        endcase
      end

      always_ff @(posedge i_clk) begin
        sum1_sec_q   <= f_addq(f_sec, g_sec);
        diff1_sec_q  <= f_subq(f_sec, g_sec);
        n1_sec_q     <= ({11'b0, f_sec} << (d + 4'd1)) + {10'b0, Q};
        y1_sec_q     <= f_sec[9:0] & mask_d[9:0];
        sum2_sec_q   <= sum1_sec_q;
        diff2_sec_q  <= diff1_sec_q;
        pll2_sec_q   <= n1_sec_q[16:0] * COMP_M[16:0];
        plh2_sec_q   <= n1_sec_q[16:0] * COMP_M[21:17];
        phl2_sec_q   <= n1_sec_q[22:17] * COMP_M[16:0];
        phh2_sec_q   <= n1_sec_q[22:17] * COMP_M[21:17];
        dprod2_sec_q <= (y1_sec_q * Q) + (22'd1 << (d - 4'd1));
        sum3_sec_q   <= sum2_sec_q;
        diff3_sec_q  <= diff2_sec_q;
        cprod3_sec_q <= {11'b0, pll2_sec_q} + ({23'b0, plh2_sec_q} << 17) + ({22'b0, phl2_sec_q} << 17)
          + ({34'b0, phh2_sec_q} << 34);
        dprod3_sec_q <= dprod2_sec_q;
        lane_sec_q[gi] <= res_sec;
      end
    end
  endgenerate

  assign o_wr_data_sec = {lane_sec_q[1], lane_sec_q[0]};
endmodule
`default_nettype wire
