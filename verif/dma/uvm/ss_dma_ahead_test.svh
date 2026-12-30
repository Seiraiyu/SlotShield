// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_dma_ahead_test (dma-ahead; ss 7.C, design 1828 "DMA and driver path"): descriptors read ahead,
// behind a port as slow as PF_PCIE's (2.5 us a read, four at a time). At each ring size a full ring is
// posted before one doorbell, so the reads are known: a ring of 32 takes four reads of eight in each
// channel, a smaller ring one. Then doorbells that leave part of a group of eight, and random traffic
// round the ring. The scoreboard checks every read: only posted slots, in order, never past a group's
// or the ring's end; and that statuses, which now overlap the next buffers' data, are right.
class ss_dma_ahead_test extends ss_dma_base_test;
  `uvm_component_utils(ss_dma_ahead_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task body();
    ss_dma_host  h = env.host;
    int unsigned l2[4] = '{1, 2, 3, 5};
    env.mem.set_timing(0, 0);
    env.mem.set_port(250, 4);
    foreach (l2[i]) begin
      int unsigned want = (l2[i] < 3) ? 1 : (1 << (l2[i] - 3));
      h.init(l2[i], l2[i]);
      repeat (h.h_size()) h.post_packet(512, 1);
      h.step(512, 512, 1'b1);                      // one doorbell a channel, each for the whole ring
      h.finish(512, 512);
      h.check((env.sb.h_reads == want) && (env.sb.c_reads == want),
              $sformatf("a full ring of %0d is read in %0d reads a channel (H2C %0d, C2H %0d)", h.h_size(), want,
                        env.sb.h_reads, env.sb.c_reads));
      // Three, then six more: the second doorbell's six cross a group's end, so they take two reads.
      if (l2[i] == 5) begin
        int unsigned r = env.sb.h_reads;
        repeat (3) h.post_packet(64, 1);
        h.step(64, 64, 1'b1);
        h.finish(64, 64);
        repeat (6) h.post_packet(64, 1);
        h.step(64, 64, 1'b1);
        h.finish(64, 64);
        h.check(env.sb.h_reads == r + 3, $sformatf("3 and then 6 descriptors: 3 reads (%0d)", env.sb.h_reads - r));
      end
      h.traffic(40, 8, 1600, 2, 64, 2048);
    end
  endtask
endclass
