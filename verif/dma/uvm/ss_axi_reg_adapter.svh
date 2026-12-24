// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_axi_reg_adapter: the register model's frontdoor. One register access is one single-beat INCR
// burst on BAR0 with a random ID; byte enables become the write strobes. The driver fills the read
// data, the response and the returned ID into the same item (provides_responses = 0). An ID that
// doesn't echo, a missing RLAST or a non-OKAY response makes the access UVM_NOT_OK, which the
// register layer reports as an error.
class ss_axi_reg_adapter extends uvm_reg_adapter;
  `uvm_object_utils(ss_axi_reg_adapter)

  function new(string name = "ss_axi_reg_adapter");
    super.new(name);
    supports_byte_enable = 1;
    provides_responses   = 0;
  endfunction

  virtual function uvm_sequence_item reg2bus(const ref uvm_reg_bus_op rw);
    ss_axi_item it = ss_axi_item::type_id::create("reg");
    it.write = (rw.kind == UVM_WRITE);
    it.id    = 4'($urandom);
    it.addr  = 32'(rw.addr);
    it.len   = 8'd0;
    it.burst = 2'b01;
    if (it.write) begin
      it.data.push_back(rw.data);
      it.strb.push_back(rw.byte_en[7:0]);
    end
    return it;
  endfunction

  virtual function void bus2reg(uvm_sequence_item bus_item, ref uvm_reg_bus_op rw);
    ss_axi_item it;
    if (!$cast(it, bus_item)) `uvm_fatal("ADAPTER", "bus2reg: not an ss_axi_item")
    rw.kind    = it.write ? UVM_WRITE : UVM_READ;
    rw.addr    = it.addr;
    rw.data    = (it.data.size() > 0) ? it.data[0] : '0;
    rw.byte_en = it.write ? it.strb[0] : 8'hFF;
    rw.status  = ((it.resp == 2'b00) && (it.rsp_id == it.id) && it.rlast_ok) ? UVM_IS_OK : UVM_NOT_OK;
  endfunction
endclass
