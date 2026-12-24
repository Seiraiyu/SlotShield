// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_axi_burst_seq: one raw BAR0 burst, for what one register access can't say: bursts, FIXED
// bursts, aliases outside the map, unmapped offsets. After start(), `it` holds the response.
class ss_axi_burst_seq extends uvm_sequence #(ss_axi_item);
  `uvm_object_utils(ss_axi_burst_seq)
  bit         write;
  bit [31:0]  addr;
  bit [1:0]   burst = 2'b01;
  bit [7:0]   len;              // reads: beats - 1 (writes take data.size())
  bit [63:0]  data[$];
  bit [7:0]   strb[$];
  ss_axi_item it;

  function new(string name = "ss_axi_burst_seq");
    super.new(name);
  endfunction

  virtual task body();
    it = ss_axi_item::type_id::create("burst");
    it.write = write;
    it.id    = 4'($urandom);
    it.addr  = addr;
    it.burst = burst;
    it.len   = write ? 8'(data.size() - 1) : len;
    it.data  = data;
    it.strb  = strb;
    start_item(it);
    finish_item(it);
  endtask
endclass
