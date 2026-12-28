// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_dma_env: BAR0's master agent with the register model on its sequencer (frontdoor adapter, and a
// predictor fed by BAR0's monitor, so raw bursts update the mirror too); the DMA port's passive
// agent feeding the scoreboard; the host model. The test hands it the memory API before build.
class ss_dma_env extends uvm_env;
  `uvm_component_utils(ss_dma_env)
  ss_axi_mst_agent                 bar;
  ss_axi_slv_agent                 dma;
  ss_dma_scoreboard                sb;
  ss_dma_reg_block                 rm;
  ss_axi_reg_adapter               adapter;
  uvm_reg_predictor #(ss_axi_item) pred;
  ss_dma_host                      host;
  ss_dma_mem_api                   mem;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(ss_dma_mem_api)::get(this, "", "mem", mem))
      `uvm_fatal("NOMEM", "ss_dma_env: no 'mem' (ss_dma_mem_api) in uvm_config_db")
    bar  = ss_axi_mst_agent::type_id::create("bar", this);
    dma  = ss_axi_slv_agent::type_id::create("dma", this);
    sb   = ss_dma_scoreboard::type_id::create("sb", this);
    pred = uvm_reg_predictor#(ss_axi_item)::type_id::create("pred", this);
    rm   = ss_dma_reg_block::type_id::create("rm");
    rm.build();
    adapter = ss_axi_reg_adapter::type_id::create("adapter");
    host    = ss_dma_host::type_id::create("host");
    sb.mem  = mem;
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    rm.default_map.set_sequencer(bar.sqr, adapter);
    rm.default_map.set_auto_predict(0);
    pred.map     = rm.default_map;
    pred.adapter = adapter;
    bar.mon.ap.connect(pred.bus_in);
    dma.mon.ap.connect(sb.dma_imp);
    host.rm  = rm;
    host.mem = mem;
    host.sb  = sb;
    host.vif = bar.drv.vif;
  endfunction
endclass
