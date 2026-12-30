// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_dma_uvm_pkg: the ss 4 DMA's UVM environment (design 1670, "Testing approach"; plan 4.A Tasks
// 14-16), one class per .svh. ss_dma_uvm_tb is its bench top. Tests (+UVM_TESTNAME=, one job each):
//   ss_dma_regs_test    dma-regs             ss_dma_bp_test      dma-backpressure
//   ss_dma_smoke_test   dma-smoke            ss_dma_errors_test  dma-errors
//   ss_dma_sg_test      dma-sg-random        ss_dma_ni_test      dma-noninterference
//   ss_dma_wrap_test    dma-ring-wrap
//   ss_dma_irq_test     dma-irq (ss 6.B)     ss_dma_ahead_test   dma-ahead (ss 7.C)
//   ss_dma_starve_test  dma-starve (ss 7.C)
// Frontdoor only: registers through BAR0 and the register model; no uvm_hdl paths. Verification code:
// never ships. No time units are declared (env 1.B's rule).
`include "uvm_macros.svh"

package ss_dma_uvm_pkg;
  import uvm_pkg::*;
  import ss_uvm_pkg::*;

  `include "ss_axi_item.svh"
  `include "ss_axi_mst_driver.svh"
  `include "ss_axi_monitor.svh"
  `include "ss_axi_mst_agent.svh"
  `include "ss_axi_slv_agent.svh"
  `include "ss_dma_mem_api.svh"
  `include "ss_dma_reg.svh"
  `include "ss_dma_chan_block.svh"
  `include "ss_dma_reg_block.svh"
  `include "ss_axi_reg_adapter.svh"
  `include "ss_dma_scoreboard.svh"
  `include "ss_dma_host.svh"
  `include "ss_dma_env.svh"
  `include "ss_axi_burst_seq.svh"
  `include "ss_dma_traffic_seq.svh"
  `include "ss_dma_base_test.svh"
  `include "ss_dma_regs_test.svh"
  `include "ss_dma_smoke_test.svh"
  `include "ss_dma_sg_test.svh"
  `include "ss_dma_wrap_test.svh"
  `include "ss_dma_bp_test.svh"
  `include "ss_dma_errors_test.svh"
  `include "ss_dma_ni_test.svh"
  `include "ss_dma_irq_test.svh"
  `include "ss_dma_ahead_test.svh"
  `include "ss_dma_starve_test.svh"
endpackage
