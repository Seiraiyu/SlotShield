// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// Reproducer: a package class calls, through a virtual interface, an interface function that calls a function of a sibling module instance by
// an absolute hierarchical name (IEEE 1800-2017 23.6, 23.8). Expected: checks=2 errors=0.
`include "ss_tb_defs.svh"
module hier_mem;
  logic [63:0] mem [4];
  function automatic void wr(int unsigned a, logic [63:0] d);
    mem[a] = d;
  endfunction
  function automatic logic [63:0] rd(int unsigned a);
    return mem[a];
  endfunction
endmodule

interface hier_ifc;
  function automatic void wr(int unsigned a, logic [63:0] d);
    hier_vif_fn_tb.u_mem.wr(a, d);
  endfunction
  function automatic logic [63:0] rd(int unsigned a);
    return hier_vif_fn_tb.u_mem.rd(a);
  endfunction
endinterface

package hier_vif_pkg;
  class user;
    virtual hier_ifc vif;
    function void put(int unsigned a, logic [63:0] d);
      vif.wr(a, d);
    endfunction
    function logic [63:0] get(int unsigned a);
      return vif.rd(a);
    endfunction
  endclass
endpackage

module hier_vif_fn_tb;
  hier_mem u_mem ();
  hier_ifc u_if ();
  initial begin
    hier_vif_pkg::user c;
    ss_tb_pkg::tb_start("hier_vif_fn_tb", "repro");
    c = new();
    c.vif = u_if;
    c.put(1, 64'h1234);
    `SS_CHECK_EQ(c.get(1), 64'h1234, "read back through the virtual interface")
    `SS_CHECK_EQ(u_mem.mem[1], 64'h1234, "the module's memory holds it")
    ss_tb_pkg::tb_done();
  end
endmodule
