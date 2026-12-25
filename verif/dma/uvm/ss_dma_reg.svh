// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_dma_reg: one 64-bit BAR0 register. Its fields come from add() calls in the block's build(), so
// one class serves the whole map (design 1670, "Register map"). Bits outside every field read 0.
class ss_dma_reg extends uvm_reg;
  `uvm_object_utils(ss_dma_reg)

  function new(string name = "ss_dma_reg");
    super.new(name, 64, UVM_NO_COVERAGE);
  endfunction

  function uvm_reg_field add(string name, int unsigned size, int unsigned lsb, string access,
                             bit is_volatile, uvm_reg_data_t reset);
    uvm_reg_field f = uvm_reg_field::type_id::create(name);
    f.configure(this, size, lsb, access, is_volatile, reset, 1, 0, 0);
    return f;
  endfunction
endclass
