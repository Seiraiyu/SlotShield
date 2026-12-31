// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_cluster_slow_tb: ss_cluster_tb with two engines and a deadline that KEYGEN and ENCAPS meet and DECAPS doesn't
// (+test=slow). It is how the deadline is tested without breaking an engine.
module ss_cluster_slow_tb;
  ss_cluster_tb #(.N_ENG(2), .DEADLINE(6500)) u_tb ();
endmodule
