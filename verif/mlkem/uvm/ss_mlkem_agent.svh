// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_agent: the engine's two ports (plan 5.B): the sequencer and driver on the request port,
// one monitor on each port. set_raw() switches both monitors between the KAT path and raw_ap.
class ss_mlkem_agent extends uvm_agent;
  `uvm_component_utils(ss_mlkem_agent)
  ss_kat_sequencer sqr;
  ss_mlkem_driver  drv;
  ss_mlkem_monitor req_mon;
  ss_mlkem_monitor rsp_mon;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    sqr     = ss_kat_sequencer::type_id::create("sqr", this);
    drv     = ss_mlkem_driver::type_id::create("drv", this);
    req_mon = ss_mlkem_monitor::type_id::create("req_mon", this);
    rsp_mon = ss_mlkem_monitor::type_id::create("rsp_mon", this);
    rsp_mon.is_rsp   = 1'b1;
    rsp_mon.vif_name = "rsp_vif";
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    drv.seq_item_port.connect(sqr.seq_item_export);
  endfunction

  function void set_raw(bit on);
    req_mon.raw_mode = on;
    rsp_mon.raw_mode = on;
  endfunction
endclass
