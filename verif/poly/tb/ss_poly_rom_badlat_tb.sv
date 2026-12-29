// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_poly_rom_badlat_tb: the negative for the ROMs' RD_LAT guard (PR #68 review, finding 6).
// SsNttZetaRom and SsPolyGammaRom support RD_LAT 1 to 4; any other value takes their l_bad branch,
// whose $error is an elaboration-time error (IEEE 1800-2017 20.11), so this bench must not build.
// Run by neg-mlkem-rom-badlat (ci/jobs.negative.toml), which passes only on that failure. If a
// simulator elaborates it anyway, the bench fails at time 0 with a different message.
`include "ss_tb_defs.svh"

module ss_poly_rom_badlat_tb;
  import ss_tb_pkg::*;

  logic        clk = 1'b0;
  logic [6:0]  idx = '0;
  logic [11:0] zeta, gamma;

  SsNttZetaRom   #(.RD_LAT(5)) u_z (.i_clk(clk), .i_idx(idx), .o_zeta(zeta));
  SsPolyGammaRom #(.RD_LAT(5)) u_g (.i_clk(clk), .i_idx(idx), .o_gamma(gamma));

  initial begin
    tb_start("ss_poly_rom_badlat_tb", "badlat");
    tb_fail("the ROMs elaborated with RD_LAT 5: the guard did not stop elaboration");
  end
endmodule
