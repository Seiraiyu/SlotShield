// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_dma_smoke_test (dma-smoke, the block's pr smoke from Task 18): ss_dma_tb's smoke packets: 12
// packets over 16 H2C descriptors (ML-KEM sizes, 4 KiB crossings, scatter-gather both ways).
class ss_dma_smoke_test extends ss_dma_base_test;
  `uvm_component_utils(ss_dma_smoke_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task body();
    int unsigned lens[12] = '{8, 64, 1184, 2400, 1088, 32, 4096, 4104, 16, 64, 2048, 512};
    int unsigned ks[12]   = '{1, 1, 1, 3, 1, 1, 1, 2, 1, 2, 1, 1};
    env.host.expect_reg(env.rm.id, 64'h5353_5043_0000_0003, "ID reads SSPC v3 (ss 6.B)");
    env.mem.set_timing(0, 2);
    env.host.init(4, 3);
    foreach (lens[i]) env.host.post_packet(lens[i], ks[i]);
    env.host.step(64, 2048, 1'b1);
    env.host.finish(64, 2048);
  endtask
endclass
