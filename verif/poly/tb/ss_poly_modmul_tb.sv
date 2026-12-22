// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_poly_modmul_tb: SsModMul on every (a, b) with a in [+a_lo, +a_hi) and b in [0, q), one pair a
// cycle (design 1629 "Multiplication: Barrett reduction, proven exhaustively", plan 3.A Task 7).
// The poly-modmul-<n> jobs shard a over [0, q). Each product is expected exactly LAT cycles after
// its operands, so a change in latency fails every product.
`include "ss_tb_defs.svh"

module ss_poly_modmul_tb;
  import ss_tb_pkg::*;
  import ss_poly_tb_pkg::*;

  localparam int unsigned LAT = 4;   // ssPolyPkg::MUL_LAT, written out: the documented latency

  logic        clk = 1'b0;
  logic [11:0] a = '0;
  logic [11:0] b = '0;
  logic [11:0] r;
  string       test;

  always #5 clk = ~clk;
  ss_tb_watchdog #(.MAX_CYCLES(4_000_000)) u_wd (.i_clk(clk));
  SsModMul u_dut (.i_clk(clk), .i_a_sec(a), .i_b_sec(b), .o_r_sec(r));

  task automatic t_exhaustive(int unsigned lo, int unsigned hi);
    int unsigned     ea [LAT];
    int unsigned     eb [LAT];
    int unsigned     er [LAT];
    int unsigned     fa = 0, fb = 0, fr = 0, fe = 0;
    longint unsigned total = longint'(hi - lo) * Q_TB;
    longint unsigned n = 0, bad = 0;
    for (longint unsigned k = 0; k < total + LAT; k++) begin
      @(negedge clk);
      // r now holds the product of the pair presented LAT negedges ago, in slot k mod LAT.
      if (k >= LAT) begin
        int unsigned slot = int'(k % LAT);
        n++;
        if (int'(r) != er[slot]) begin
          if (bad == 0) begin
            fa = ea[slot];
            fb = eb[slot];
            fr = int'(r);
            fe = er[slot];
          end
          bad++;
        end
      end
      if (k < total) begin
        int unsigned x = lo + int'(k / Q_TB);
        int unsigned y = int'(k % Q_TB);
        int unsigned slot = int'(k % LAT);
        a = x[11:0];
        b = y[11:0];
        ea[slot] = x;
        eb[slot] = y;
        er[slot] = (x * y) % Q_TB;
      end
    end
    `SS_CHECK_EQ(n, total, "products checked")
    `SS_CHECK_EQ(bad, 64'd0, $sformatf("a*b mod q for a in [%0d, %0d) (first bad: %0d*%0d gave %0d, expected %0d)",
                                       lo, hi, fa, fb, fr, fe))
  endtask

  initial begin
    int unsigned lo, hi;
    if (!$value$plusargs("test=%s", test)) test = "exhaustive";
    tb_start("ss_poly_modmul_tb", test);
    if (!$value$plusargs("a_lo=%d", lo)) lo = 0;
    if (!$value$plusargs("a_hi=%d", hi)) hi = Q_TB;
    `SS_CHECK_EQ(LAT, ssPolyPkg::MUL_LAT, "the bench's latency is ssPolyPkg::MUL_LAT")
    if (test == "exhaustive") t_exhaustive(lo, hi);
    else tb_fail($sformatf("unknown +test=%s", test));
    tb_done();
  end
endmodule
