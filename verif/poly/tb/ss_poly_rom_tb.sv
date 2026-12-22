// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_poly_rom_tb: SsNttZetaRom and SsPolyGammaRom against values the bench computes itself
// (design 1629 "lint-sv", plan 3.B Task 1). +test=all: for every i in [0, 128), zeta(i) =
// 17^BitRev7(i) mod q (FIPS 203 Appendix A, first table) and gamma(i) = 17^(2 BitRev7(i) + 1)
// mod q (Appendix A, second table; Algorithm 12), each read RD_LAT = 1 cycle after its index.
`include "ss_tb_defs.svh"

module ss_poly_rom_tb;
  import ss_tb_pkg::*;

  localparam int unsigned Q_TB = 3329;   // the bench's own q

  logic        clk = 1'b0;
  logic [6:0]  idx = '0;
  logic [11:0] zeta, gamma;
  string       test;

  always #5 clk = ~clk;
  ss_tb_watchdog #(.MAX_CYCLES(10_000)) u_wd (.i_clk(clk));

  SsNttZetaRom   u_z (.i_clk(clk), .i_idx(idx), .o_zeta(zeta));
  SsPolyGammaRom u_g (.i_clk(clk), .i_idx(idx), .o_gamma(gamma));

  function automatic int unsigned bitrev7(int unsigned i);
    int unsigned r = 0;
    for (int unsigned b = 0; b < 7; b++) r |= ((i >> b) & 1) << (6 - b);
    return r;
  endfunction

  // 17^e mod q by repeated multiplication: slow, obvious, and independent of any table.
  function automatic int unsigned pow17(int unsigned e);
    int unsigned r = 1;
    for (int unsigned k = 0; k < e; k++) r = (r * 17) % Q_TB;
    return r;
  endfunction

  task automatic t_all();
    for (int unsigned i = 0; i < 128; i++) begin
      idx = i[6:0];
      @(negedge clk);
      `SS_CHECK_EQ(int'(zeta), pow17(bitrev7(i)), $sformatf("zeta(%0d) = 17^BitRev7(%0d) mod q", i, i))
      `SS_CHECK_EQ(int'(gamma), pow17(2 * bitrev7(i) + 1), $sformatf("gamma(%0d) = 17^(2 BitRev7(%0d) + 1) mod q", i, i))
    end
  endtask

  initial begin
    if (!$value$plusargs("test=%s", test)) test = "all";
    tb_start("ss_poly_rom_tb", test);
    if (ssPolyPkg::RD_LAT != 1) tb_fail("the bench reads one cycle after the index: ssPolyPkg::RD_LAT must be 1");
    @(negedge clk);
    if (test == "all") t_all();
    else tb_fail($sformatf("unknown +test=%s", test));
    tb_done();
  end
endmodule
