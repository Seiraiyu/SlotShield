// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_dma_bp_test (dma-backpressure): 16 KiB of H2C posted with no C2H buffers, so the loopback fills
// and H2C must stop; then C2H buffers are posted and everything drains under 60% stalls
// (ss_dma_tb's backpressure).
class ss_dma_bp_test extends ss_dma_base_test;
  `uvm_component_utils(ss_dma_bp_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task body();
    ss_dma_host h = env.host;
    env.mem.set_timing(60, 10);
    h.init(3, 3);
    for (int i = 0; i < 8; i++) h.post_packet(2048, 1);
    h.wr(env.rm.h2c.tail, h.h_tail);
    h.cycles(4000);
    env.sb.reap();
    h.check(env.sb.h_done < 8, $sformatf("H2C stalled with no C2H buffers (%0d of 8 done)", env.sb.h_done));
    h.expect_reg(env.rm.c2h.head, 0, "C2H did nothing with no descriptors");
    h.expect_reg(env.rm.status, 64'h1, "STATUS: H2C busy, C2H idle");
    h.finish(256, 2048);
  endtask
endclass
