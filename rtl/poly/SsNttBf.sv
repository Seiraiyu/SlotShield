// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsNttBf: one NTT/INTT butterfly, BF_LAT = MUL_LAT + 2 = 7 clock edges from (a, b, zeta) to (a', b') in every
// mode (plan 3.B decision 3; FIPS 203 Algorithms 9, 10):
//   stage 1    a, b, a + b, b - a registered (f_addq, f_subq); zeta registered
//   stages 2-6 m1 = x * y (SsModMul): CT x = b, GS x = b - a; y = zeta, or 1652 in GS_LAST
//              m2 = (a + b) * 3303 (SsModMul), used only in GS_LAST; p = a (CT) or a + b (GS) delayed
//   stage 7    CT: (p + m1, p - m1)   GS: (p, m1)   GS_LAST: (m2, m1)
// The mode is public and constant through a layer; every coefficient signal is secret and is only
// combined arithmetically. zeta is a public table entry.
`default_nettype none
module SsNttBf (
  input  var logic                i_clk,
  input  var ssPolyPkg::bf_mode_e i_mode,
  input  var logic [11:0]         i_a_sec,
  input  var logic [11:0]         i_b_sec,
  input  var logic [11:0]         i_zeta,
  output var logic [11:0]         o_a_sec,
  output var logic [11:0]         o_b_sec
);
  import ssPolyPkg::*;

  logic [11:0] a1_sec_q, b1_sec_q, s1_sec_q, d1_sec_q;   // stage 1
  logic [11:0] z1_q;
  logic [11:0] mx_sec, my;                                // multiplier 1's operands
  logic [11:0] p1_sec, pd_sec;                            // the carried operand, stage 1 and stage 6
  logic [11:0] m1_sec, m2_sec;                            // stage 6

  always_ff @(posedge i_clk) begin
    a1_sec_q <= i_a_sec;
    b1_sec_q <= i_b_sec;
    s1_sec_q <= f_addq(i_a_sec, i_b_sec);
    d1_sec_q <= f_subq(i_b_sec, i_a_sec);
    z1_q     <= i_zeta;
  end

  always_comb begin
    case (i_mode)
      BF_CT: begin
        mx_sec = b1_sec_q;
        my     = z1_q;
        p1_sec = a1_sec_q;
      end
      BF_GS: begin
        mx_sec = d1_sec_q;
        my     = z1_q;
        p1_sec = s1_sec_q;
      end
      default: begin // BF_GS_LAST
        mx_sec = d1_sec_q;
        my     = INTT_FZ;
        p1_sec = s1_sec_q;
      end
    endcase
  end

  SsModMul u_m1 (.i_clk(i_clk), .i_a_sec(mx_sec), .i_b_sec(my), .o_r_sec(m1_sec));
  SsModMul u_m2 (.i_clk(i_clk), .i_a_sec(s1_sec_q), .i_b_sec(INTT_F), .o_r_sec(m2_sec));
  SsPolyDelay #(.W(12), .N(MUL_LAT)) u_p (.i_clk(i_clk), .i_d_sec(p1_sec), .o_q_sec(pd_sec));

  always_ff @(posedge i_clk) begin
    case (i_mode)
      BF_CT: begin
        o_a_sec <= f_addq(pd_sec, m1_sec);
        o_b_sec <= f_subq(pd_sec, m1_sec);
      end
      BF_GS: begin
        o_a_sec <= pd_sec;
        o_b_sec <= m1_sec;
      end
      default: begin // BF_GS_LAST
        o_a_sec <= m2_sec;
        o_b_sec <= m1_sec;
      end
    endcase
  end
endmodule
`default_nettype wire
