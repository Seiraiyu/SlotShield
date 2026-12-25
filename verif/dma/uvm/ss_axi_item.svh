// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_axi_item: one AXI4 burst, either direction. The BAR0 driver takes it as a request and fills
// in the response; both monitors publish one per finished burst (a read at its last R beat, a write
// at its B).
class ss_axi_item extends uvm_sequence_item;
  `uvm_object_utils(ss_axi_item)

  bit        write;
  bit [3:0]  id;
  bit [31:0] addr;
  bit [7:0]  len;          // beats - 1
  bit [1:0]  burst = 2'b01; // 0 FIXED, 1 INCR
  bit [63:0] data[$];      // write: the beats sent; read: the beats returned
  bit [7:0]  strb[$];      // write only
  bit [1:0]  resp;         // write: BRESP; read: the first non-OKAY RRESP, else OKAY
  bit [3:0]  rsp_id;       // BID or RID as returned
  bit        rlast_ok = 1'b1; // read: RLAST on the last beat and on no other

  function new(string name = "ss_axi_item");
    super.new(name);
  endfunction

  virtual function string convert2string();
    return $sformatf("%s id %0d addr %08h len %0d burst %0d resp %0d beats %0d",
                     write ? "WR" : "RD", id, addr, len, burst, resp, data.size());
  endfunction
endclass
