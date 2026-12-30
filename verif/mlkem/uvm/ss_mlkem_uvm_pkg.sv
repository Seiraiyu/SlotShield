// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_uvm_pkg: the ML-KEM-768 engine's UVM KAT environment (design 1738, "Engine UVM (the KAT
// gate)"; plan 5.B), built as verif/kat/README.md's "How to add a DUT" says: this package is the
// per-DUT side (agent, cycle check, tests); ss 1's ss_kat_pkg (sequences, scoreboard, latency check)
// is reused unchanged. One class per .svh. Bench tops: ss_mlkem_uvm_tb (one engine), ss_mlkem_ni_tb
// (two in lockstep). Tests (+UVM_TESTNAME=, one job each):
//   ss_mlkem_smoke_test   mlkem-smoke         ss_mlkem_errors_test  mlkem-uvm-errors
//   ss_mlkem_nist_test    mlkem-uvm-nist-s<k> ss_mlkem_ni_test      mlkem-uvm-ni (ss_mlkem_ni_tb)
//   ss_mlkem_rand_test    mlkem-uvm-rand      ss_mlkem_pairs_test   mlkem-uvm-pairs
//   ss_mlkem_rate_test    mlkem-uvm-rate      ss_mlkem_resets_test  mlkem-uvm-resets-s<k>
// Frontdoor only: the ports, no uvm_hdl paths. Verification code: never ships. No time units are
// declared (env 1.B's rule).
`include "uvm_macros.svh"

package ss_mlkem_uvm_pkg;
  import uvm_pkg::*;
  import ss_uvm_pkg::*;
  import ss_golden_pkg::*;
  import ss_kat_vec_pkg::*;
  import ss_kat_pkg::*;
  import ss_mlkem_model_pkg::*;

  `include "ss_mlkem_item.svh"
  `include "ss_mlkem_frame.svh"
  `include "ss_mlkem_driver.svh"
  `include "ss_mlkem_monitor.svh"
  `include "ss_mlkem_agent.svh"
  `include "ss_mlkem_timeline.svh"
  `include "ss_mlkem_cycle_check.svh"
  `include "ss_mlkem_env.svh"
  `include "ss_mlkem_seqs.svh"
  `include "ss_mlkem_tests.svh"
endpackage
