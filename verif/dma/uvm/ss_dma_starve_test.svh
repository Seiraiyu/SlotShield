// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_dma_starve_test (dma-starve; ss 7.C, design 1828 "C2H can no longer hang"): a C2H burst whose data
// stops at beat 16 of 32 (the bench forces it: ss_dma_uvm_tb). C2H must wait, then finish the burst
// with zeros, take its B, write an ERR status, halt with ERR_STARVED, and let a soft reset bring it
// back. Twice, then clean traffic. Before ss 7.C the soft reset waited for ever.
class ss_dma_starve_test extends ss_dma_base_test;
  `uvm_component_utils(ss_dma_starve_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task body();
    ss_dma_host      h = env.host;
    bit [31:0]       st;
    int unsigned     bad;
    longint unsigned dst = ss_dma_host::DST;
    env.mem.set_timing(10, 5);
    for (int k = 0; k < 2; k++) begin
      h.init(3, 3, 1'b0);
      for (int unsigned i = 0; i < 136; i++) begin
        h.mem_wr(ss_dma_host::SRC + 8 * i, {32'hC0DE_0000 + k, i + 1});
        h.mem_wr(dst + 8 * i, 64'hFFFF_FFFF_FFFF_FFFF);
      end
      h.put_desc(1'b0, 0, ss_dma_host::SRC, 1088, 1'b1);
      h.put_desc(1'b1, 0, dst, 4096, 1'b0);
      env.mem.starve(1'b1);
      h.wr(env.rm.c2h.tail, 1);
      h.wr(env.rm.h2c.tail, 1);
      h.expect_halt(1'b1, ssDmaPkg::ERR_STARVED, 0, "a starved C2H burst");
      st = h.status(1'b1, 0);
      h.check((st & 32'hE000_0000) == (ssDmaPkg::ST_DONE | ssDmaPkg::ST_ERR),
              $sformatf("starved: the status has DONE and ERR, not EOP (got %08h)", st));
      bad = 0;
      for (int unsigned i = 0; i < 136; i++) begin
        logic [63:0] want = (i < 16) ? {32'hC0DE_0000 + k, i + 1} : (i < 32) ? 64'd0 : 64'hFFFF_FFFF_FFFF_FFFF;
        if (env.mem.rd64(1'b0, dst + 8 * i) !== want) bad++;
      end
      h.check(bad == 0, $sformatf("starved: 16 words of data, 16 of zeros, nothing after (%0d wrong)", bad));
      env.mem.starve(1'b0);
      h.cycles(2);
      h.init(3, 3);
      h.traffic(8, 8, 2048, 2, 64, 1024);
    end
  endtask
endclass
