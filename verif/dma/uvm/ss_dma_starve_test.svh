// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_dma_starve_test (dma-starve; ss 7.C, design 1828 "C2H can no longer hang"): a C2H burst whose data
// stops at beat 16 of 32 (the bench forces it: ss_dma_uvm_tb). Before ss 7.C the soft reset then waited
// for ever. Each case ends with a soft reset and clean traffic:
//   t_halt   the data never comes: C2H waits, finishes the burst with zeros, takes its B, writes an ERR
//            status and halts with ERR_STARVED. Twice.
//   t_late   the data comes back in the cycle C2H gives up, with WREADY low: WVALID is up on a real
//            beat, which must not turn into zeros (AXI4 A3.2.1; ss_axi4_sva checks it). The burst then
//            goes on, and the packet arrives whole.
//   t_reset  a soft reset is asked for while the burst waits: it finishes once C2H has given up.
class ss_dma_starve_test extends ss_dma_base_test;
  `uvm_component_utils(ss_dma_starve_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // One packet of 136 words into one buffer, its second half held back.
  task start(int unsigned k, bit late);
    ss_dma_host h = env.host;
    h.init(3, 3, 1'b0);
    for (int unsigned i = 0; i < 136; i++) begin
      h.mem_wr(ss_dma_host::SRC + 8 * i, {32'hC0DE_0000 + k, i + 1});
      h.mem_wr(ss_dma_host::DST + 8 * i, 64'hFFFF_FFFF_FFFF_FFFF);
    end
    h.put_desc(1'b0, 0, ss_dma_host::SRC, 1088, 1'b1);
    h.put_desc(1'b1, 0, ss_dma_host::DST, 4096, 1'b0);
    if (late) env.mem.starve_late();
    else env.mem.starve(1'b1);
    h.wr(env.rm.c2h.tail, 1);
    h.wr(env.rm.h2c.tail, 1);
  endtask

  // The buffer: n words of data, then zeros up to word z, then what was there before.
  function void buffer(int unsigned k, int unsigned n, int unsigned z, string what);
    int unsigned bad = 0;
    for (int unsigned i = 0; i < 136; i++) begin
      logic [63:0] want = (i < n) ? {32'hC0DE_0000 + k, i + 1} : (i < z) ? 64'd0 : 64'hFFFF_FFFF_FFFF_FFFF;
      if (env.mem.rd64(1'b0, ss_dma_host::DST + 8 * i) !== want) bad++;
    end
    env.host.check(bad == 0, $sformatf("%s: %0d words of data, zeros up to %0d, nothing after (%0d wrong)", what, n, z, bad));
  endfunction

  task clean();
    env.mem.starve(1'b0);
    env.host.cycles(2);
    env.host.init(3, 3);
    env.host.traffic(8, 8, 2048, 2, 64, 1024);
  endtask

  task t_halt(int unsigned k);
    bit [31:0] st;
    start(k, 1'b0);
    env.host.expect_halt(1'b1, ssDmaPkg::ERR_STARVED, 0, "a starved C2H burst");
    st = env.host.status(1'b1, 0);
    env.host.check((st & 32'hE000_0000) == (ssDmaPkg::ST_DONE | ssDmaPkg::ST_ERR),
                   $sformatf("starved: the status has DONE and ERR, not EOP (got %08h)", st));
    buffer(k, 16, 32, "starved");
    clean();
  endtask

  task t_late(int unsigned k);
    uvm_reg_data_t v = 0;
    bit [31:0]     st;
    int unsigned   hits = env.mem.starve_late_hits();
    start(k, 1'b1);
    for (int i = 0; (i < 1000) && (v[15:0] != 16'd1); i++) env.host.rd(env.rm.c2h.head, v);
    env.host.check(v == 64'd1, "late data: the buffer was finished");
    env.host.check(env.mem.starve_late_hits() == hits + 1, "late data: it came in the cycle C2H gives up, WREADY low");
    st = env.host.status(1'b1, 0);
    env.host.check(st == (ssDmaPkg::ST_DONE | ssDmaPkg::ST_EOP | 32'd1088),
                   $sformatf("late data: the status is that of a good packet (got %08h)", st));
    env.host.expect_reg(env.rm.c2h.err, 0, "late data: no error");
    buffer(k, 136, 136, "late data");
    clean();
  endtask

  task t_reset(int unsigned k);
    uvm_reg_data_t v = 0;
    start(k, 1'b0);
    env.host.cycles(500);                       // well inside the 1,024 cycles C2H waits
    env.host.wr(env.rm.ctrl, 64'h100);
    env.host.cycles(100);
    env.host.rd(env.rm.ctrl, v);
    env.host.check(v[8] == 1'b1, "reset while starving: it waits for the open burst");
    for (int i = 0; (i < 1000) && v[8]; i++) env.host.rd(env.rm.ctrl, v);
    env.host.check(v == 64'd0, "reset while starving: it finishes");
    buffer(k, 16, 32, "reset while starving");
    env.host.check(env.host.status(1'b1, 0) == 32'd0, "reset while starving: no status after the request");
    env.host.expect_reg(env.rm.c2h.err, 0, "reset while starving: C2H ERR 0");
    clean();
  endtask

  virtual task body();
    env.mem.set_timing(10, 5);
    t_halt(0);
    t_halt(1);
    t_late(2);
    t_reset(3);
  endtask
endclass
