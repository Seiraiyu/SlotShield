// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_poly_ntt_lat3_tb: ss_poly_ntt_tb with one extra read register between the banks and SsNttCore,
// the read latency it sees inside the engine (SsMlkemPolyFile's register; plan 5.B Task 18).
// The same +test= cases and checks, at NTT_CYCLES + 7.
module ss_poly_ntt_lat3_tb;
  ss_poly_ntt_tb #(.XLAT(1)) u_tb ();
endmodule
