// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_dma_traffic_seq: npk random packets through both channels from empty rings, and the drain
// checks after them (ss_dma_host::traffic). Its BAR0 accesses run through the register model on
// the sequencer it starts on.
class ss_dma_traffic_seq extends uvm_sequence #(ss_axi_item);
  `uvm_object_utils(ss_dma_traffic_seq)
  ss_dma_host  host;
  int unsigned h_log2 = 5, c_log2 = 5;
  int unsigned npk = 16, minl = 8, maxl = 4096, maxk = 4, cmin = 8, cmax = 4096;

  function new(string name = "ss_dma_traffic_seq");
    super.new(name);
  endfunction

  virtual task body();
    host.init(h_log2, c_log2);
    host.traffic(npk, minl, maxl, maxk, cmin, cmax);
  endtask
endclass
