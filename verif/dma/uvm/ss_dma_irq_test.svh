// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_dma_irq_test (dma-irq; ss 6.B, design 1765 "Completion interrupts in the DMA"): IRQ_EN and
// IRQ_PEND through BAR0 and the register model, and o_irq counted at twin A's port
// (ss_dma_mem_api.irq_count()). The twin's a_irq_edge and a_irq_pulse SVA check that every pulse
// is one cycle on a rising edge of |(IRQ_PEND & IRQ_EN). In order: the ID, reset values and
// access types; LINK[15:8] shows the bench's i_irq_hw (+irq_hw=); no pulse while IRQ_EN is 0;
// the edge an IRQ_EN write makes with something pending; no pulse while IRQ_PEND stays set; RW1C;
// the NAPI loop (reap, clear, reap) under random traffic losing nothing; a halt raises
// IRQ_PEND[1] and one pulse; soft reset clears both registers. And IRQ_HOLD (v4, ss 7.C): the first
// interrupt goes at once, the next waits for the hold-off, one whose cause is cleared never goes.
class ss_dma_irq_test extends ss_dma_base_test;
  `uvm_component_utils(ss_dma_irq_test)

  protected longint unsigned seen;   // irq_count() at the last pulses() call

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Pulses since the last call.
  protected function longint unsigned pulses();
    longint unsigned n = env.mem.irq_count();
    pulses = n - seen;
    seen = n;
  endfunction

  // Read IRQ_PEND until it equals want (a completion lands a few hundred cycles after its doorbell).
  protected task wait_pend(uvm_reg_data_t want, string what);
    uvm_reg_data_t v = 64'hFF;
    for (int i = 0; (i < 400) && (v != want); i++) env.host.rd(env.rm.irq_pend, v);
    ss_check(v == want, $sformatf("%s (IRQ_PEND = %0h)", what, v));
  endtask

  // One packet of len bytes in one H2C descriptor, its C2H buffer, both doorbells.
  protected task one_packet(int unsigned len);
    env.host.post_packet(len, 1);
    env.host.step(len, len, 1'b1);
  endtask

  virtual task body();
    ss_dma_host      h  = env.host;
    ss_dma_reg_block rm = env.rm;
    uvm_reg_data_t   v;
    int unsigned     hw = 0;
    longint unsigned msi = 0, lost = 0, eops = 0;
    void'($value$plusargs("irq_hw=%h", hw));
    seen = env.mem.irq_count();

    // The ID, reset values, access types, LINK[15:8].
    h.expect_reg(rm.id, 64'h5353_5043_0000_0004, "ID reads SSPC v4");
    h.expect_reg(rm.irq_en, 0, "IRQ_EN resets to 0");
    h.expect_reg(rm.irq_pend, 0, "IRQ_PEND resets to 0");
    h.expect_reg(rm.link, {48'd0, 8'(hw), 8'h11}, "LINK[15:8] shows i_irq_hw, LINK[4:0] the LTSSM");
    h.wr(rm.irq_en, 64'hFFFF_FFFF_FFFF_FFFF);
    h.expect_reg(rm.irq_en, 64'h3, "IRQ_EN keeps bits [1:0]");
    h.wr(rm.irq_en, 0);
    h.wr(rm.irq_pend, 64'hFFFF_FFFF_FFFF_FFFF);
    h.expect_reg(rm.irq_pend, 0, "IRQ_PEND is not set by a write");
    ss_check(pulses() == 0, "no pulse from register writes alone");

    // IRQ_EN 0: a completion sets IRQ_PEND[0] and makes no pulse.
    h.init(4, 3);
    h.expect_reg(rm.irq_en, 0, "IRQ_EN is 0 after init's soft reset");
    one_packet(64);
    wait_pend(64'h1, "an EOP completion sets IRQ_PEND[0]");
    ss_check(pulses() == 0, "no pulse while IRQ_EN is 0");

    // Enabling with something pending is an edge: one pulse. The same write again is not.
    h.wr(rm.irq_en, 64'h1);
    h.cycles(4);
    ss_check(pulses() == 1, "IRQ_EN[0] written with IRQ_PEND[0] set: one pulse");
    h.wr(rm.irq_en, 64'h1);
    h.cycles(4);
    ss_check(pulses() == 0, "the same IRQ_EN written again: no pulse");

    // While IRQ_PEND[0] stays set, more completions make no pulse.
    for (int i = 0; i < 4; i++) one_packet(64);
    h.finish(64, 64);
    ss_check(pulses() == 0, "four more completions with IRQ_PEND[0] set: no pulse");

    // RW1C: 1 clears, 0 and a clear bit change nothing, and a clear makes no pulse.
    h.wr(rm.irq_pend, 64'h2);
    h.expect_reg(rm.irq_pend, 64'h1, "writing 1 to a clear bit changes nothing");
    h.wr(rm.irq_pend, 64'h0);
    h.expect_reg(rm.irq_pend, 64'h1, "writing 0 changes nothing");
    h.wr(rm.irq_pend, 64'h1);
    h.expect_reg(rm.irq_pend, 64'h0, "writing 1 clears IRQ_PEND[0]");
    ss_check(pulses() == 0, "clearing makes no pulse");
    one_packet(64);
    wait_pend(64'h1, "the next completion sets IRQ_PEND[0] again");
    ss_check(pulses() == 1, "and makes one pulse: a new edge");
    h.finish(64, 64);

    // The NAPI loop under random traffic (design 1765, "When the card fires"). After every step
    // the bench's host has reaped what was finished (sb.reap() in step). If IRQ_PEND[0] reads 1,
    // the "handler" counts the pulses since its last clear, clears IRQ_PEND[0], and the next
    // step reaps again. With IRQ_EN[0] set, IRQ_PEND[0] can only become 1 after a clear through
    // a set, which is a rising edge, so a pulse must have come: none came means an interrupt
    // was lost.
    h.init(4, 3);
    h.wr(rm.irq_en, 64'h1);
    void'(pulses());
    begin
      int unsigned p = 0;
      while ((p < 300) || (h.sb.h_done != h.h_tail) || (h.sb.c_cons < h.tot_bytes)) begin
        bit posted = 1'b0;
        while ((p < 300) && (h.h_size() - (h.h_tail - h.sb.h_done) >= 2) && (h.trnd() % 4 != 0)) begin
          h.post_packet(8 * h.urange(1, 64), h.urange(1, 2));
          p++;
          eops++;
          posted = 1'b1;
        end
        h.step(8, 512, posted);
        h.rd(rm.irq_pend, v);
        if (v[0]) begin
          longint unsigned n = pulses();
          if (n == 0) lost++;
          msi += n;
          h.wr(rm.irq_pend, 64'h1);
          h.rd(rm.irq_pend, v);   // the driver's read-back after its clear (plan 6.B Decision 3)
        end
      end
    end
    h.finish(8, 512);
    msi += pulses();
    ss_check(lost == 0, $sformatf("NAPI loop: IRQ_PEND[0] never set without a pulse since the last clear (%0d pulses, %0d packets)", msi, eops));
    ss_check((msi > 10) && (msi <= eops), $sformatf("NAPI loop: %0d pulses for %0d packets: some, never more than completions", msi, eops));

    // The hold-off, 10 us = 1000 cycles. The twin's a_irq_edge checks each pulse's cycle.
    h.expect_reg(rm.irq_hold, 0, "IRQ_HOLD is 0 so far");
    h.init(4, 3);
    h.wr(rm.irq_hold, 64'd10);
    h.wr(rm.irq_en, 64'h1);
    void'(pulses());
    one_packet(64);
    wait_pend(64'h1, "hold-off: a completion");
    h.cycles(4);
    ss_check(pulses() == 1, "hold-off: the first interrupt goes at once");
    h.wr(rm.irq_pend, 64'h1);
    one_packet(64);
    wait_pend(64'h1, "hold-off: a second completion within it");
    h.cycles(4);
    ss_check(pulses() == 0, "hold-off: no interrupt yet");
    h.cycles(1000);
    ss_check(pulses() == 1, "hold-off: it goes when the hold-off is over");
    h.wr(rm.irq_pend, 64'h1);
    one_packet(64);
    wait_pend(64'h1, "hold-off: a third completion");
    h.wr(rm.irq_pend, 64'h1);
    h.cycles(1100);
    ss_check(pulses() == 0, "hold-off: cleared before it was over, so nothing goes");
    one_packet(64);
    wait_pend(64'h1, "hold-off: a fourth, long after");
    h.cycles(4);
    ss_check(pulses() == 1, "hold-off: at once again");
    h.finish(64, 64);
    h.soft_reset();
    h.expect_reg(rm.irq_hold, 0, "soft reset clears IRQ_HOLD");

    // A halt: a zeroed H2C descriptor halts H2C with ERR_LEN (as dma-regs does). IRQ_PEND[1] sets
    // and, with IRQ_EN[1], one pulse. Fault on purpose: the scoreboard's wire checks are off.
    h.init(4, 3, 1'b0);
    h.wr(rm.irq_en, 64'h2);
    void'(pulses());
    h.h_tail = 1;
    h.wr(rm.h2c.tail, 1);
    h.expect_halt(1'b0, ssDmaPkg::ERR_LEN, 0, "zeroed descriptor");
    h.expect_reg(rm.irq_pend, 64'h2, "a halt sets IRQ_PEND[1]");
    ss_check(pulses() == 1, "the halt makes one pulse");

    // Soft reset clears both registers and makes no pulse.
    h.soft_reset();
    h.expect_reg(rm.irq_en, 0, "soft reset clears IRQ_EN");
    h.expect_reg(rm.irq_pend, 0, "soft reset clears IRQ_PEND");
    ss_check(pulses() == 0, "soft reset makes no pulse");
  endtask
endclass
