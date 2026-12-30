// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_dma_reg_block: the DMA's BAR0 map as a uvm_reg model, offsets from ssDmaPkg (design 1670,
// "Register map"). Frontdoor only: ss_axi_reg_adapter on BAR0's sequencer; no backdoor paths.
// Left out of the built-in sequences (decision 19): CYCLES (counts every cycle: no reset test, no
// bit-bash), CTRL (bit 8 starts a soft reset: no bit-bash), each RING_LOG2 (see ss_dma_chan_block).
// LINK's reset value is the bench's i_link, 0x11.
// IRQ_PEND (v3) is volatile and W1C, so it is left out of the bit-bash: dma-irq checks it. LINK[15:8] is
// the bench's i_irq_hw (0 unless +irq_hw=).
class ss_dma_reg_block extends uvm_reg_block;
  `uvm_object_utils(ss_dma_reg_block)
  ss_dma_reg        id, scratch, link, ctrl, status, cycles, irq_en, irq_pend, irq_hold;
  ss_dma_reg        eng_count, eng_en, eng_status, eng_reset, eng_faults, eng_jobs[8];   // ss 7.D
  uvm_reg_field     h_en, c_en, rst, h_busy, c_busy, h_halt, c_halt;
  ss_dma_chan_block h2c, c2h;

  function new(string name = "ss_dma_reg_block");
    super.new(name, UVM_NO_COVERAGE);
  endfunction

  protected function ss_dma_reg mk(string name, bit [8:0] idx);
    ss_dma_reg r = ss_dma_reg::type_id::create(name);
    r.configure(this);
    default_map.add_reg(r, 64'(idx) * 8, "RW");
    return r;
  endfunction

  virtual function void build();
    uvm_reg_field unused;
    default_map = create_map("map", 0, 8, UVM_LITTLE_ENDIAN, 1);
    id      = mk("id", ssDmaPkg::R_ID);
    unused  = id.add("id", 64, 0, "RO", 0, ssDmaPkg::ID_VALUE);
    scratch = mk("scratch", ssDmaPkg::R_SCRATCH);
    unused  = scratch.add("scratch", 64, 0, "RW", 0, 0);
    link    = mk("link", ssDmaPkg::R_LINK);
    unused  = link.add("ltssm", 5, 0, "RO", 0, 64'h11);
    unused  = link.add("irq_hw", 8, 8, "RO", 0, 64'h00);
    ctrl    = mk("ctrl", ssDmaPkg::R_CTRL);
    h_en    = ctrl.add("h_en", 1, 0, "RW", 0, 0);
    c_en    = ctrl.add("c_en", 1, 1, "RW", 0, 0);
    rst     = ctrl.add("rst", 1, 8, "W1S", 1, 0);
    status  = mk("status", ssDmaPkg::R_STATUS);
    h_busy  = status.add("h_busy", 1, 0, "RO", 1, 0);
    c_busy  = status.add("c_busy", 1, 1, "RO", 1, 0);
    h_halt  = status.add("h_halt", 1, 8, "RO", 1, 0);
    c_halt  = status.add("c_halt", 1, 9, "RO", 1, 0);
    cycles  = mk("cycles", ssDmaPkg::R_CYCLES);
    unused  = cycles.add("cycles", 64, 0, "RO", 1, 0);
    irq_en   = mk("irq_en", ssDmaPkg::R_IRQ_EN);
    unused   = irq_en.add("en", 2, 0, "RW", 0, 0);
    irq_pend = mk("irq_pend", ssDmaPkg::R_IRQ_PEND);
    unused   = irq_pend.add("pend", 2, 0, "W1C", 1, 0);
    irq_hold = mk("irq_hold", ssDmaPkg::R_IRQ_HOLD);
    unused   = irq_hold.add("us", 10, 0, "RW", 0, 0);
    // The engines (ss 7.D). The reset values are the ones ss_dma_twin's fixed eng_t gives: only dma-regs
    // runs the built-in sequences. ENG_RESET reads 0 and only pulses: no bit-bash.
    eng_count  = mk("eng_count", ssDmaPkg::R_ENG_COUNT);
    unused     = eng_count.add("count", 4, 0, "RO", 0, 6);
    eng_en     = mk("eng_en", ssDmaPkg::R_ENG_EN);
    unused     = eng_en.add("en", 6, 0, "RW", 0, 6'h3F);
    eng_status = mk("eng_status", ssDmaPkg::R_ENG_STATUS);
    unused     = eng_status.add("busy", 8, 0, "RO", 0, 8'h2A);
    unused     = eng_status.add("off", 8, 8, "RO", 0, 8'h11);
    eng_reset  = mk("eng_reset", ssDmaPkg::R_ENG_RESET);
    unused     = eng_reset.add("rst", 8, 0, "WO", 1, 0);
    eng_faults = mk("eng_faults", ssDmaPkg::R_ENG_FAULTS);
    unused     = eng_faults.add("faults", 64, 0, "RO", 0, 64'h0000_0605_0403_0201);
    for (int unsigned i = 0; i < 8; i++) begin
      eng_jobs[i] = mk($sformatf("eng_jobs%0d", i), 9'(ssDmaPkg::R_ENG_JOBS + i));
      unused      = eng_jobs[i].add("jobs", 32, 0, "RO", 0,
                                    (i == 0) ? 64'hAA : ((i > 5) ? 64'h0 : 64'(32'h1000_0001 * i)));
    end
    h2c = ss_dma_chan_block::type_id::create("h2c");
    h2c.configure(this);
    h2c.build();
    default_map.add_submap(h2c.default_map, 64'({ssDmaPkg::R_H2C_BLK, 3'd0}) * 8);
    c2h = ss_dma_chan_block::type_id::create("c2h");
    c2h.configure(this);
    c2h.build();
    default_map.add_submap(c2h.default_map, 64'({ssDmaPkg::R_C2H_BLK, 3'd0}) * 8);
    uvm_resource_db#(bit)::set({"REG::", cycles.get_full_name()}, "NO_REG_TESTS", 1);
    uvm_resource_db#(bit)::set({"REG::", ctrl.get_full_name()}, "NO_REG_BIT_BASH_TEST", 1);
    uvm_resource_db#(bit)::set({"REG::", eng_reset.get_full_name()}, "NO_REG_BIT_BASH_TEST", 1);
    uvm_resource_db#(bit)::set({"REG::", irq_pend.get_full_name()}, "NO_REG_BIT_BASH_TEST", 1);
    lock_model();
  endfunction
endclass
