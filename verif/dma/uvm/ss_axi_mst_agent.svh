// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_axi_mst_agent: BAR0's master: a sequencer and driver for ss_axi_item, and a monitor. The
// register model's frontdoor (ss_axi_reg_adapter) runs on this sequencer.
class ss_axi_mst_agent extends uvm_agent;
  `uvm_component_utils(ss_axi_mst_agent)
  uvm_sequencer #(ss_axi_item) sqr;
  ss_axi_mst_driver            drv;
  ss_axi_monitor               mon;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    sqr = uvm_sequencer#(ss_axi_item)::type_id::create("sqr", this);
    drv = ss_axi_mst_driver::type_id::create("drv", this);
    mon = ss_axi_monitor::type_id::create("mon", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    drv.seq_item_port.connect(sqr.seq_item_export);
  endfunction
endclass
