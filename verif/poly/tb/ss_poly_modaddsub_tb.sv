// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_poly_modaddsub_tb: ssPolyPkg's branch-free helpers on every input (design 1629 "Add, subtract
// and the correction", plan 3.A Task 5). +test=all: f_csubq on every x in [0, 2q); f_addq and
// f_subq on every (a, b) in [0, q)^2, against arithmetic written out in the bench.
`include "ss_tb_defs.svh"

module ss_poly_modaddsub_tb;
  import ss_tb_pkg::*;
  import ss_poly_tb_pkg::*;

  logic  clk = 1'b0;
  string test;

  always #5 clk = ~clk;
  ss_tb_watchdog #(.MAX_CYCLES(10_000)) u_wd (.i_clk(clk));

  task automatic t_all();
    longint unsigned n = 0, bad_c = 0, bad_a = 0, bad_s = 0;
    int unsigned     ca = 0, aa = 0, ab = 0, sa = 0, sb = 0;
    for (int unsigned x = 0; x < 2 * Q_TB; x++)
      if (int'(ssPolyPkg::f_csubq(x[12:0])) != x % Q_TB) begin
        if (bad_c == 0) ca = x;
        bad_c++;
      end
    `SS_CHECK_EQ(bad_c, 64'd0, $sformatf("f_csubq on every x in [0, 2q) (first bad x=%0d)", ca))
    for (int unsigned a = 0; a < Q_TB; a++)
      for (int unsigned b = 0; b < Q_TB; b++) begin
        int unsigned s = int'(ssPolyPkg::f_addq(a[11:0], b[11:0]));
        int unsigned d = int'(ssPolyPkg::f_subq(a[11:0], b[11:0]));
        n++;
        if (s != (a + b) % Q_TB) begin
          if (bad_a == 0) begin
            aa = a;
            ab = b;
          end
          bad_a++;
        end
        if (d != (a + Q_TB - b) % Q_TB) begin
          if (bad_s == 0) begin
            sa = a;
            sb = b;
          end
          bad_s++;
        end
      end
    `SS_CHECK_EQ(n, 64'(Q_TB) * 64'(Q_TB), "pairs checked")
    `SS_CHECK_EQ(bad_a, 64'd0, $sformatf("f_addq on every pair (first bad a=%0d b=%0d)", aa, ab))
    `SS_CHECK_EQ(bad_s, 64'd0, $sformatf("f_subq on every pair (first bad a=%0d b=%0d)", sa, sb))
  endtask

  initial begin
    if (!$value$plusargs("test=%s", test)) test = "all";
    tb_start("ss_poly_modaddsub_tb", test);
    if (test == "all") t_all();
    else tb_fail($sformatf("unknown +test=%s", test));
    tb_done();
  end
endmodule
