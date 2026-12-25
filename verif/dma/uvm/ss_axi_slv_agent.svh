// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_axi_slv_agent: the DMA port's side. Passive: ss_dma_host_mem (in each twin) stays the memory and
// the responder (plan 4.A decision 9: reuse), and this agent's monitor publishes every burst on twin
// A's DMA port to the scoreboard.
class ss_axi_slv_agent extends uvm_agent;
  `uvm_component_utils(ss_axi_slv_agent)
  ss_axi_monitor mon;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    mon = ss_axi_monitor::type_id::create("mon", this);
  endfunction
endclass
