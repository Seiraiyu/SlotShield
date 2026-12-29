// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_poly_basemul_lat4_tb: ss_poly_basemul_tb with two extra read registers between the banks and SsPolyBasemul,
// the read latency it sees inside the engine (SsMlkemPolyFile's address and data registers; plan 5.B
// Task 20, contingency E). The same +test= cases and checks, at BM_CYCLES + 2.
module ss_poly_basemul_lat4_tb;
  ss_poly_basemul_tb #(.XLAT(2)) u_tb ();
endmodule
