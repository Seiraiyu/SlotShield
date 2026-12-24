// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_dma_chan_block: one channel's registers (design 1670, "Register map"; offsets from ssDmaPkg's
// C_* indices). ss_dma_reg_block maps H2C's at 0x100 and C2H's at 0x200. Access rules the fields
// can't say, so the built-in sequences skip them (decision 19): RING_LOG2 drops a value outside
// 1..12; a TAIL more than a ring ahead of HEAD breaks the host's side of the ring contract, which
// ss_dma_twin's HEAD/TAIL invariants assume (so TAIL is left out of the bit-bash too); RING_BASE
// drops a value with a bit at or above 2^32 set (a whole-write drop, which keeps every field's
// expectation, so RING_BASE stays in the bit-bash); both drop writes while the channel is enabled,
// and the built-in sequences run with both channels off.
class ss_dma_chan_block extends uvm_reg_block;
  `uvm_object_utils(ss_dma_chan_block)
  ss_dma_reg    base, log2, tail, head, bytes, busy, err;
  uvm_reg_field base_f, log2_f, tail_f, head_f, bytes_f, busy_f, err_code, err_idx;

  function new(string name = "ss_dma_chan_block");
    super.new(name, UVM_NO_COVERAGE);
  endfunction

  protected function ss_dma_reg mk(string name, bit [2:0] idx);
    ss_dma_reg r = ss_dma_reg::type_id::create(name);
    r.configure(this);
    default_map.add_reg(r, 64'(idx) * 8, "RW");
    return r;
  endfunction

  virtual function void build();
    uvm_reg_field unused;
    default_map = create_map("map", 0, 8, UVM_LITTLE_ENDIAN, 1);
    base    = mk("base", ssDmaPkg::C_BASE);
    unused  = base.add("lo", 12, 0, "RO", 0, 0);
    base_f  = base.add("base", 20, 12, "RW", 0, 0);
    unused  = base.add("hi", 32, 32, "RO", 0, 0);
    log2    = mk("log2", ssDmaPkg::C_LOG2);
    log2_f  = log2.add("log2", 4, 0, "RW", 0, 1);
    tail    = mk("tail", ssDmaPkg::C_TAIL);
    tail_f  = tail.add("tail", 16, 0, "RW", 0, 0);
    head    = mk("head", ssDmaPkg::C_HEAD);
    head_f  = head.add("head", 16, 0, "RO", 0, 0);
    bytes   = mk("bytes", ssDmaPkg::C_BYTES);
    bytes_f = bytes.add("bytes", 64, 0, "RO", 0, 0);
    busy    = mk("busy", ssDmaPkg::C_BUSY);
    busy_f  = busy.add("busy", 64, 0, "RO", 0, 0);
    err     = mk("err", ssDmaPkg::C_ERR);
    err_code = err.add("code", 8, 0, "RO", 0, 0);
    err_idx  = err.add("idx", 16, 16, "RO", 0, 0);
    uvm_resource_db#(bit)::set({"REG::", log2.get_full_name()}, "NO_REG_BIT_BASH_TEST", 1);
    uvm_resource_db#(bit)::set({"REG::", tail.get_full_name()}, "NO_REG_BIT_BASH_TEST", 1);
  endfunction
endclass
