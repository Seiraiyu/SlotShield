// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_dma_base_test: every DMA test's frame. Builds the env, sets the phase timeout to 2.5M cycles
// (decision 22), seeds the host model from +seed, sets up host memory, waits out reset, runs body(),
// and counts the scoreboard's and the host's checks.
class ss_dma_base_test extends ss_base_test;
  `uvm_component_utils(ss_dma_base_test)
  // 25_000_000 default units = 2.5M cycles of the 10-unit clock.
  localparam time SS_DMA_TIMEOUT = 25_000_000;
  ss_dma_env env;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    uvm_root::get().set_timeout(SS_DMA_TIMEOUT, 1);
    env = ss_dma_env::type_id::create("env", this);
  endfunction

  virtual function int unsigned extra_checks();
    return env.sb.n_checks + env.host.n_checks;
  endfunction

  virtual task body();
  endtask

  virtual task run_phase(uvm_phase phase);
    phase.raise_objection(this);
    env.host.seed(ss_tb_pkg::tb_seed);
    env.host.setup();
    wait (env.bar.drv.vif.rst_n === 1'b1);
    env.host.cycles(4);
    body();
    phase.drop_objection(this);
  endtask
endclass
