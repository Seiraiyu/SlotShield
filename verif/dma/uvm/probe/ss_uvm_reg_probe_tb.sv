// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_uvm_reg_probe_tb: a RyuSim probe for plan 4.A's gate revision (scratch, not for merge). It asks
// three questions before the plan's UVM code is written against the answers:
//   A  a class reaches a module's functions through a function of an interface (virtual interface)
//   B  a class declared inside the bench module, extending a package class, calls a module's functions
//   C  uvm_reg: a block of RO and RW registers, a frontdoor adapter, a uvm_reg_predictor fed by a
//      monitor, write/read/mirror, and the built-in uvm_reg_hw_reset_seq and uvm_reg_bit_bash_seq
`include "uvm_macros.svh"

// A trivial word bus: one request per cycle, answered at the same posedge (drive and sample at negedges).
interface ss_probe_bus_if (input logic clk, input logic rst_n);
  logic        req;
  logic        we;
  logic [11:0] addr;
  logic [63:0] wdata;
  logic [7:0]  wstrb;
  logic [63:0] rdata;
endinterface

// The memory a host-memory model would be: functions only.
module ss_probe_mem;
  logic [63:0] mem [16];
  function automatic void wr64(int unsigned a, logic [63:0] d);
    mem[a] = d;
  endfunction
  function automatic logic [63:0] rd64(int unsigned a);
    return mem[a];
  endfunction
endmodule

// Pattern A: the interface's functions reach the memory by an absolute hierarchical name.
interface ss_probe_mem_if;
  function automatic void wr64(int unsigned a, logic [63:0] d);
    ss_uvm_reg_probe_tb.u_mem.wr64(a, d);
  endfunction
  function automatic logic [63:0] rd64(int unsigned a);
    return ss_uvm_reg_probe_tb.u_mem.rd64(a);
  endfunction
endinterface

// The register slave: 0x000 ID (RO), 0x008 SCRATCH (RW, strobes), 0x010 CTRL (bits 1:0 RW, rest 0).
module ss_probe_regs (ss_probe_bus_if bus);
  logic [63:0] scratch_q;
  logic [1:0]  ctrl_q;
  always @(posedge bus.clk or negedge bus.rst_n) begin
    if (!bus.rst_n) begin
      scratch_q <= '0;
      ctrl_q    <= '0;
    end else if (bus.req && bus.we) begin
      if (bus.addr == 12'h008)
        for (int b = 0; b < 8; b++) if (bus.wstrb[b]) scratch_q[8*b +: 8] <= bus.wdata[8*b +: 8];
      if ((bus.addr == 12'h010) && bus.wstrb[0]) ctrl_q <= bus.wdata[1:0];
    end
  end
  always_comb begin
    case (bus.addr)
      12'h000: bus.rdata = 64'h5353_5043_0000_0002;
      12'h008: bus.rdata = scratch_q;
      12'h010: bus.rdata = {62'd0, ctrl_q};
      default: bus.rdata = '0;
    endcase
  end
endmodule

package ss_uvm_reg_probe_pkg;
  import uvm_pkg::*;
  import ss_uvm_pkg::*;

  // Pattern B's contract.
  virtual class ss_probe_mem_api extends uvm_object;
    function new(string name = "ss_probe_mem_api");
      super.new(name);
    endfunction
    pure virtual function void wr64(int unsigned a, logic [63:0] d);
    pure virtual function logic [63:0] rd64(int unsigned a);
  endclass

  class ss_probe_item extends uvm_sequence_item;
    `uvm_object_utils(ss_probe_item)
    bit        we;
    bit [11:0] addr;
    bit [63:0] data;
    bit [7:0]  strb;
    function new(string name = "ss_probe_item");
      super.new(name);
    endfunction
    virtual function string convert2string();
      return $sformatf("%s %03h %016h strb %02h", we ? "WR" : "RD", addr, data, strb);
    endfunction
  endclass

  class ss_probe_driver extends uvm_driver #(ss_probe_item);
    `uvm_component_utils(ss_probe_driver)
    virtual ss_probe_bus_if vif;
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual ss_probe_bus_if)::get(this, "", "bus_vif", vif))
        `uvm_fatal("NOVIF", "no bus_vif")
    endfunction
    virtual task run_phase(uvm_phase phase);
      vif.req = 1'b0;
      wait (vif.rst_n === 1'b1);
      forever begin
        seq_item_port.get_next_item(req);
        @(negedge vif.clk);
        vif.req   = 1'b1;
        vif.we    = req.we;
        vif.addr  = req.addr;
        vif.wdata = req.data;
        vif.wstrb = req.strb;
        if (!req.we) begin
          #1;
          req.data = vif.rdata;
        end
        @(negedge vif.clk);
        vif.req = 1'b0;
        seq_item_port.item_done();
      end
    endtask
  endclass

  class ss_probe_monitor extends uvm_monitor;
    `uvm_component_utils(ss_probe_monitor)
    virtual ss_probe_bus_if vif;
    uvm_analysis_port #(ss_probe_item) ap;
    function new(string name, uvm_component parent);
      super.new(name, parent);
      ap = new("ap", this);
    endfunction
    virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual ss_probe_bus_if)::get(this, "", "bus_vif", vif))
        `uvm_fatal("NOVIF", "no bus_vif")
    endfunction
    virtual task run_phase(uvm_phase phase);
      forever begin
        @(posedge vif.clk);
        if (vif.rst_n === 1'b1 && vif.req === 1'b1) begin
          ss_probe_item t = ss_probe_item::type_id::create("mon");
          t.we   = vif.we;
          t.addr = vif.addr;
          t.data = vif.we ? vif.wdata : vif.rdata;
          t.strb = vif.wstrb;
          ap.write(t);
        end
      end
    endtask
  endclass

  class ss_probe_adapter extends uvm_reg_adapter;
    `uvm_object_utils(ss_probe_adapter)
    function new(string name = "ss_probe_adapter");
      super.new(name);
      supports_byte_enable = 1;
      provides_responses   = 0;
    endfunction
    virtual function uvm_sequence_item reg2bus(const ref uvm_reg_bus_op rw);
      ss_probe_item it = ss_probe_item::type_id::create("it");
      it.we   = (rw.kind == UVM_WRITE);
      it.addr = 12'(rw.addr);
      it.data = rw.data;
      it.strb = (rw.kind == UVM_WRITE) ? rw.byte_en[7:0] : 8'hFF;
      return it;
    endfunction
    virtual function void bus2reg(uvm_sequence_item bus_item, ref uvm_reg_bus_op rw);
      ss_probe_item it;
      if (!$cast(it, bus_item)) `uvm_fatal("ADAPTER", "not an ss_probe_item")
      rw.kind    = it.we ? UVM_WRITE : UVM_READ;
      rw.addr    = it.addr;
      rw.data    = it.data;
      rw.byte_en = it.strb;
      rw.status  = UVM_IS_OK;
    endfunction
  endclass

  class ss_probe_reg_id extends uvm_reg;
    `uvm_object_utils(ss_probe_reg_id)
    uvm_reg_field v;
    function new(string name = "ss_probe_reg_id");
      super.new(name, 64, UVM_NO_COVERAGE);
    endfunction
    virtual function void build();
      v = uvm_reg_field::type_id::create("v");
      v.configure(this, 64, 0, "RO", 0, 64'h5353_5043_0000_0002, 1, 0, 1);
    endfunction
  endclass

  class ss_probe_reg_scratch extends uvm_reg;
    `uvm_object_utils(ss_probe_reg_scratch)
    rand uvm_reg_field v;
    function new(string name = "ss_probe_reg_scratch");
      super.new(name, 64, UVM_NO_COVERAGE);
    endfunction
    virtual function void build();
      v = uvm_reg_field::type_id::create("v");
      v.configure(this, 64, 0, "RW", 0, 64'h0, 1, 1, 1);
    endfunction
  endclass

  class ss_probe_reg_ctrl extends uvm_reg;
    `uvm_object_utils(ss_probe_reg_ctrl)
    rand uvm_reg_field en;
    function new(string name = "ss_probe_reg_ctrl");
      super.new(name, 64, UVM_NO_COVERAGE);
    endfunction
    virtual function void build();
      en = uvm_reg_field::type_id::create("en");
      en.configure(this, 2, 0, "RW", 0, 2'h0, 1, 1, 1);
    endfunction
  endclass

  class ss_probe_block extends uvm_reg_block;
    `uvm_object_utils(ss_probe_block)
    rand ss_probe_reg_id      id;
    rand ss_probe_reg_scratch scratch;
    rand ss_probe_reg_ctrl    ctrl;
    function new(string name = "ss_probe_block");
      super.new(name, UVM_NO_COVERAGE);
    endfunction
    virtual function void build();
      default_map = create_map("map", 0, 8, UVM_LITTLE_ENDIAN, 1);
      id = ss_probe_reg_id::type_id::create("id");
      id.configure(this);
      id.build();
      default_map.add_reg(id, 'h000, "RO");
      scratch = ss_probe_reg_scratch::type_id::create("scratch");
      scratch.configure(this);
      scratch.build();
      default_map.add_reg(scratch, 'h008, "RW");
      ctrl = ss_probe_reg_ctrl::type_id::create("ctrl");
      ctrl.configure(this);
      ctrl.build();
      default_map.add_reg(ctrl, 'h010, "RW");
      lock_model();
    endfunction
  endclass

  class ss_probe_test extends ss_base_test;
    `uvm_component_utils(ss_probe_test)
    uvm_sequencer #(ss_probe_item) sqr;
    ss_probe_driver   drv;
    ss_probe_monitor  mon;
    ss_probe_block    rm;
    ss_probe_adapter  adapter;
    uvm_reg_predictor #(ss_probe_item) pred;
    virtual ss_probe_mem_if mem_vif;
    ss_probe_mem_api  mem_api;
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      sqr  = uvm_sequencer#(ss_probe_item)::type_id::create("sqr", this);
      drv  = ss_probe_driver::type_id::create("drv", this);
      mon  = ss_probe_monitor::type_id::create("mon", this);
      pred = uvm_reg_predictor#(ss_probe_item)::type_id::create("pred", this);
      rm   = ss_probe_block::type_id::create("rm");
      rm.build();
      adapter = ss_probe_adapter::type_id::create("adapter");
      if (!uvm_config_db#(virtual ss_probe_mem_if)::get(this, "", "mem_vif", mem_vif))
        `uvm_fatal("NOVIF", "no mem_vif")
      if (!uvm_config_db#(ss_probe_mem_api)::get(this, "", "mem_api", mem_api))
        `uvm_fatal("NOAPI", "no mem_api")
    endfunction
    virtual function void connect_phase(uvm_phase phase);
      drv.seq_item_port.connect(sqr.seq_item_export);
      rm.default_map.set_sequencer(sqr, adapter);
      rm.default_map.set_auto_predict(0);
      pred.map     = rm.default_map;
      pred.adapter = adapter;
      mon.ap.connect(pred.bus_in);
    endfunction
    virtual task run_phase(uvm_phase phase);
      uvm_status_e         st;
      uvm_reg_data_t       v;
      uvm_reg_hw_reset_seq rst_seq;
      uvm_reg_bit_bash_seq bb_seq;
      uvm_report_server    rs;
      int unsigned         e0;
      phase.raise_objection(this);
      rs = uvm_report_server::get_server();
      // A: through the interface's functions.
      mem_vif.wr64(3, 64'hA5A5_0000_1111_2222);
      ss_check(mem_vif.rd64(3) == 64'hA5A5_0000_1111_2222, "A: vif function write then read");
      // B: through the class declared in the module.
      mem_api.wr64(4, 64'h0123_4567_89AB_CDEF);
      ss_check(mem_api.rd64(4) == 64'h0123_4567_89AB_CDEF, "B: module class write then read");
      ss_check(mem_vif.rd64(4) == 64'h0123_4567_89AB_CDEF, "A and B see the same memory");
      // C: uvm_reg.
      wait (mem_vif != null);
      repeat (3) @(negedge drv.vif.clk);
      rm.id.read(st, v);
      ss_check(st == UVM_IS_OK && v == 64'h5353_5043_0000_0002, $sformatf("C: ID read %h", v));
      rm.scratch.write(st, 64'hDEAD_BEEF_0000_0001);
      rm.scratch.read(st, v);
      ss_check(v == 64'hDEAD_BEEF_0000_0001, $sformatf("C: SCRATCH write then read %h", v));
      ss_check(rm.scratch.get_mirrored_value() == 64'hDEAD_BEEF_0000_0001, "C: predictor updated the mirror");
      rm.ctrl.write(st, 64'h3);
      e0 = rs.get_severity_count(UVM_ERROR);
      rm.ctrl.mirror(st, UVM_CHECK);
      ss_check(rs.get_severity_count(UVM_ERROR) == e0, "C: CTRL mirror check clean");
      // The DUT has no reset here, so set the model back to the hardware's state before the reset sequence.
      rm.scratch.write(st, 64'h0);
      rm.ctrl.write(st, 64'h0);
      rst_seq = uvm_reg_hw_reset_seq::type_id::create("rst_seq");
      rst_seq.model = rm;
      rst_seq.start(null);
      ss_check(rs.get_severity_count(UVM_ERROR) == e0, "C: uvm_reg_hw_reset_seq clean");
      bb_seq = uvm_reg_bit_bash_seq::type_id::create("bb_seq");
      bb_seq.model = rm;
      bb_seq.start(null);
      ss_check(rs.get_severity_count(UVM_ERROR) == e0, "C: uvm_reg_bit_bash_seq clean");
      `uvm_info("PROBE", "all three patterns ran", UVM_LOW)
      phase.drop_objection(this);
    endtask
  endclass
endpackage

module ss_uvm_reg_probe_tb;
  import uvm_pkg::*;
  import ss_uvm_reg_probe_pkg::*;

  logic clk   = 1'b0;
  logic rst_n = 1'b0;
  always #5 clk = ~clk;

  ss_probe_bus_if bus (.clk(clk), .rst_n(rst_n));
  ss_probe_mem_if mem_if ();
  ss_probe_mem    u_mem ();
  ss_probe_regs   u_regs (.bus(bus));
  ss_tb_watchdog #(.MAX_CYCLES(200_000)) u_wd (.i_clk(clk));

  // Pattern B: declared in the module, so it may name u_mem.
  class ss_probe_mem_impl extends ss_probe_mem_api;
    function new(string name = "ss_probe_mem_impl");
      super.new(name);
    endfunction
    virtual function void wr64(int unsigned a, logic [63:0] d);
      u_mem.wr64(a, d);
    endfunction
    virtual function logic [63:0] rd64(int unsigned a);
      return u_mem.rd64(a);
    endfunction
  endclass

  initial begin
    repeat (3) @(negedge clk);
    rst_n = 1'b1;
  end

  initial begin
    ss_probe_mem_impl impl;
    string test;
    if (!$value$plusargs("UVM_TESTNAME=%s", test)) test = "none";
    ss_tb_pkg::tb_start("ss_uvm_reg_probe_tb", test);
    impl = new("impl");
    uvm_config_db#(virtual ss_probe_bus_if)::set(null, "uvm_test_top*", "bus_vif", bus);
    uvm_config_db#(virtual ss_probe_mem_if)::set(null, "uvm_test_top", "mem_vif", mem_if);
    uvm_config_db#(ss_probe_mem_api)::set(null, "uvm_test_top", "mem_api", impl);
    uvm_root::get().set_finish_on_completion(0);
    run_test();
    ss_tb_pkg::tb_done();
  end
endmodule
