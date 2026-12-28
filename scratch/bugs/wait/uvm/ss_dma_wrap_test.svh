// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_dma_wrap_test (dma-ring-wrap): +packets= small packets (default 200) through 2-entry rings, so
// both rings wrap every other descriptor (ss_dma_tb's wrap).
class ss_dma_wrap_test extends ss_dma_base_test;
  `uvm_component_utils(ss_dma_wrap_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task body();
    ss_dma_traffic_seq seq = ss_dma_traffic_seq::type_id::create("seq");
    int unsigned       n;
    seq.host   = env.host;
    seq.h_log2 = 1;
    seq.c_log2 = 1;
    seq.npk    = $value$plusargs("packets=%d", n) ? n : 200;
    seq.maxl   = 256;
    seq.maxk   = 2;
    seq.cmax   = 128;
    env.mem.set_timing(20, 5);
    seq.start(env.bar.sqr);
  endtask
endclass
