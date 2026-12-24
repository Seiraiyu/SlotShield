// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_dma_sg_test (dma-sg-random): +packets= random packets (default 100), 8 B-4 KiB, each over 1-4
// H2C buffers; C2H buffers 8 B-4 KiB; 30% stalls and read latency up to 20 cycles (ss_dma_tb's sg).
class ss_dma_sg_test extends ss_dma_base_test;
  `uvm_component_utils(ss_dma_sg_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task body();
    ss_dma_traffic_seq seq = ss_dma_traffic_seq::type_id::create("seq");
    int unsigned       n;
    seq.host = env.host;
    if ($value$plusargs("packets=%d", n)) seq.npk = n;
    else seq.npk = 100;
    env.mem.set_timing(30, 20);
    seq.start(env.bar.sqr);
  endtask
endclass
