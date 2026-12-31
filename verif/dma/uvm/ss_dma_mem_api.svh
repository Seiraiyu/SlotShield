// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_dma_mem_api: how a class reaches the twins' ss_dma_host_mem models. A package class may not name
// a module instance, so ss_dma_uvm_tb declares the concrete class (ss_dma_mem_impl) inside itself
// and hands one to the test through uvm_config_db (decision 18; probe sim 23435). b selects twin B.
// These are host memory and model settings, the IOMMU's stand-in (plan 4.A decision 8), not
// register backdoors: every register is still reached through BAR0.
virtual class ss_dma_mem_api extends uvm_object;
  function new(string name = "ss_dma_mem_api");
    super.new(name);
  endfunction
  pure virtual function void wr64(bit b, longint unsigned a, logic [63:0] d);
  pure virtual function logic [63:0] rd64(bit b, longint unsigned a);
  pure virtual function void allow(longint unsigned lo, longint unsigned bytes);       // both twins
  pure virtual function void set_ring(bit c2h, longint unsigned lo, longint unsigned bytes);
  pure virtual function void set_err(longint unsigned a, bit rd, bit wr);
  pure virtual function void clear_err();
  pure virtual function void set_timing(int unsigned stall_pct, int unsigned lat_max);
  // PF_PCIE's port: cycles from a read's address to its data, and reads accepted ahead (ss 7.C).
  pure virtual function void set_port(int unsigned lat, int unsigned reads);
  // Both twins: C2H's FIFO runs dry in the middle of its next burst, until turned off (ss 7.C).
  pure virtual function void starve(bit on);
  // The same, but the data comes back in the very cycle C2H gives up, with WREADY low. starve(0) ends it.
  pure virtual function void starve_late();
  pure virtual function int unsigned starve_late_hits();    // times that cycle was met, WVALID high
  pure virtual function bit twin_on();                                              // +twin
  pure virtual function longint unsigned lockstep_cycles();                         // cycles compared
  pure virtual function longint unsigned irq_count();                               // twin A's o_irq pulses (ss 6.B)
  pure virtual function int unsigned eng_rst_count(int unsigned k);                 // cycles with o_eng_rst[k] high (ss 7.D)
endclass
