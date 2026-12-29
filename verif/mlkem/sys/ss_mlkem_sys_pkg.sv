// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_sys_pkg: the engine behind ss 4's DMA rings (design 1738, "System UVM"; plan 5.C). Nothing
// here drives the engine: jobs are written into host memory, posted as descriptors and rung through
// BAR0, and answers are read back out of host memory, as the driver will do on the kit. It is made of
// two existing environments:
//   ss 4's (ss_dma_uvm_pkg)     BAR0 agent and register model, host model, wire and memory checks
//   ss 5.B's (ss_mlkem_uvm_pkg) job packets, the cycle check, KAT sequences, ss 1's scoreboard
// Bench top: ss_mlkem_sys_tb. Tests (+UVM_TESTNAME=):
//   ss_mlkem_sys_smoke_test  mlkem-sys-smoke, neg-mlkem-sys-corrupt
//   ss_mlkem_sys_nist_test   mlkem-sys-nist-s<k>
// Frontdoor only. Verification code: never ships. No time units are declared (env 1.B's rule).
`include "uvm_macros.svh"

package ss_mlkem_sys_pkg;
  import uvm_pkg::*;
  import ss_uvm_pkg::*;
  import ss_golden_pkg::*;
  import ss_kat_vec_pkg::*;
  import ss_kat_pkg::*;
  import ss_mlkem_model_pkg::*;
  import ss_dma_uvm_pkg::*;
  import ss_mlkem_uvm_pkg::*;

  `include "ss_mlkem_sys_sb.svh"
  `include "ss_mlkem_sys_host.svh"
  `include "ss_mlkem_sys_driver.svh"
  `include "ss_mlkem_sys_env.svh"
  `include "ss_mlkem_sys_tests.svh"
endpackage
