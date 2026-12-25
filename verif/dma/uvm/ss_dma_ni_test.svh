// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_dma_ni_test (dma-noninterference): the lockstep comparison runs in every test; this one aims at
// it (decision 21). Three rounds of 20 random packets, each with the twins' payloads as far apart as
// they can be: A all zeros against B all ones, A random against B = ~A, and A against A ^ random.
// Every public control signal must match on every cycle (ss_dma_uvm_tb), and the test checks the
// comparison really ran over the whole test.
class ss_dma_ni_test extends ss_dma_base_test;
  `uvm_component_utils(ss_dma_ni_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task body();
    ss_dma_host      h = env.host;
    int unsigned     modes[3] = '{1, 2, 0};
    longint unsigned c0;
    ss_check(env.mem.twin_on(), "both twins are running (+twin is not 0)");
    c0 = env.mem.lockstep_cycles();
    env.mem.set_timing(30, 10);
    foreach (modes[i]) begin
      h.payload_mode = modes[i];
      h.init(4, 4);
      h.traffic(20, 8, 2048, 3, 8, 2048);
    end
    ss_check(env.mem.lockstep_cycles() > c0 + 1000,
             $sformatf("the lockstep comparison ran: %0d cycles compared", env.mem.lockstep_cycles() - c0));
  endtask
endclass
