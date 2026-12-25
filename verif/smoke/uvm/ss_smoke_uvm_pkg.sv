// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_smoke_uvm_pkg: env 1.B's UVM smoke env (design 1536, "UVM smoke test").
// One active agent drives SsSmokeIncr's input, a passive agent watches its
// output, and the scoreboard checks every output against input + 1.
// Tests (+UVM_TESTNAME=):
//   ss_smoke_test          the green job: n_items (default 64, +n_items=) random items
//   ss_smoke_err_test      the scoreboard's model is off by one -> SB_MISMATCH errors
//   ss_smoke_fatal_test    raises uvm_fatal SS_FATAL mid-run    -> the catcher's $fatal
//   ss_smoke_hang_test     never drops its objection            -> PH_TIMEOUT
//   ss_smoke_nocheck_test  sends no items                       -> made no checks
//   ss_backdoor_probe_test uvm_hdl check_path/read/deposit on the DUT (RyuSimAlt#750)
`include "uvm_macros.svh"

package ss_smoke_uvm_pkg;
  import uvm_pkg::*;
  import ss_uvm_pkg::*;

  // Default time units, as everywhere (ss_uvm_pkg): 200 = 20 cycles of the 10-unit clock.
  localparam time SS_DRAIN = 200;

  class ss_stream_item extends uvm_sequence_item;
    `uvm_object_utils(ss_stream_item)
    rand bit [7:0] data;

    function new(string name = "ss_stream_item");
      super.new(name);
    endfunction

    virtual function string convert2string();
      return $sformatf("data='h%02h", data);
    endfunction
  endclass

  typedef uvm_sequencer #(ss_stream_item) ss_stream_sequencer;

  class ss_smoke_seq extends uvm_sequence #(ss_stream_item);
    `uvm_object_utils(ss_smoke_seq)
    int unsigned n_items = 64;
    bit [7:0]    last_data;

    function new(string name = "ss_smoke_seq");
      super.new(name);
    endfunction

    virtual task body();
      int unsigned sig = 0;
      for (int unsigned i = 0; i < n_items; i++) begin
        req = ss_stream_item::type_id::create($sformatf("item%0d", i));
        start_item(req);
        if (!req.randomize()) `uvm_error("RAND", "ss_stream_item randomize() failed")
        finish_item(req);
        last_data = req.data;
        sig = (sig * 31) ^ req.data;
      end
      // The seed measurement (Task 9) compares this line across runs.
      `uvm_info("SEQ_SIG", $sformatf("items=%0d sig='h%08h", n_items, sig), UVM_LOW)
    endtask
  endclass

  class ss_stream_driver extends uvm_driver #(ss_stream_item);
    `uvm_component_utils(ss_stream_driver)
    virtual ss_stream_if vif;

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual ss_stream_if)::get(this, "", "vif", vif))
        `uvm_fatal("NOVIF", "ss_stream_driver: no 'vif' in uvm_config_db")
    endfunction

    // Drive at a negedge; the item is accepted when vif.fire is seen at a later negedge.
    virtual task run_phase(uvm_phase phase);
      vif.valid = 1'b0;
      vif.data  = '0;
      wait (vif.rst_n === 1'b1);
      @(negedge vif.clk);
      forever begin
        seq_item_port.get_next_item(req);
        vif.valid = 1'b1;
        vif.data  = req.data;
        do @(negedge vif.clk); while (vif.fire !== 1'b1);
        vif.valid = 1'b0;
        seq_item_port.item_done();
      end
    endtask
  endclass

  class ss_stream_monitor extends uvm_monitor;
    `uvm_component_utils(ss_stream_monitor)
    virtual ss_stream_if vif;
    uvm_analysis_port #(ss_stream_item) ap;

    function new(string name, uvm_component parent);
      super.new(name, parent);
      ap = new("ap", this);
    endfunction

    virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual ss_stream_if)::get(this, "", "vif", vif))
        `uvm_fatal("NOVIF", "ss_stream_monitor: no 'vif' in uvm_config_db")
    endfunction

    virtual task run_phase(uvm_phase phase);
      ss_stream_item t;
      forever begin
        @(negedge vif.clk);
        if (vif.rst_n === 1'b1 && vif.fire === 1'b1) begin
          t = ss_stream_item::type_id::create("t");
          t.data = vif.fire_data;
          ap.write(t);
        end
      end
    endtask
  endclass

  class ss_stream_agent extends uvm_agent;
    `uvm_component_utils(ss_stream_agent)
    ss_stream_sequencer sqr;
    ss_stream_driver    drv;
    ss_stream_monitor   mon;

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      mon = ss_stream_monitor::type_id::create("mon", this);
      if (get_is_active() == UVM_ACTIVE) begin
        sqr = ss_stream_sequencer::type_id::create("sqr", this);
        drv = ss_stream_driver::type_id::create("drv", this);
      end
    endfunction

    virtual function void connect_phase(uvm_phase phase);
      if (get_is_active() == UVM_ACTIVE) drv.seq_item_port.connect(sqr.seq_item_export);
    endfunction
  endclass

  class ss_smoke_scoreboard extends uvm_scoreboard;
    `uvm_component_utils(ss_smoke_scoreboard)
    uvm_tlm_analysis_fifo #(ss_stream_item) in_fifo;
    uvm_tlm_analysis_fifo #(ss_stream_item) out_fifo;
    int unsigned n_checks;
    int unsigned n_expected;   // set by the test
    bit [7:0]    offset;       // 0; ss_smoke_err_test sets 1 to break the model

    function new(string name, uvm_component parent);
      super.new(name, parent);
      in_fifo  = new("in_fifo", this);
      out_fifo = new("out_fifo", this);
    endfunction

    virtual task run_phase(uvm_phase phase);
      ss_stream_item i, o;
      bit [7:0] want;
      forever begin
        out_fifo.get(o);
        in_fifo.get(i);
        want = i.data + 8'd1 + offset;
        n_checks++;
        if (o.data !== want)
          `uvm_error("SB_MISMATCH", $sformatf("in 'h%02h: got 'h%02h, expected 'h%02h", i.data, o.data, want))
      end
    endtask

    // Not a counted check: a consistency error only, so a test that sends
    // nothing still ends with "made no checks".
    virtual function void check_phase(uvm_phase phase);
      if (n_checks != n_expected || !in_fifo.is_empty() || !out_fifo.is_empty())
        `uvm_error("SB_COUNT", $sformatf("checked %0d of %0d items; %0d inputs and %0d outputs left over",
                                         n_checks, n_expected, in_fifo.used(), out_fifo.used()))
    endfunction
  endclass

  class ss_smoke_env extends uvm_env;
    `uvm_component_utils(ss_smoke_env)
    ss_stream_agent     in_agent;
    ss_stream_agent     out_agent;
    ss_smoke_scoreboard sb;

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      in_agent  = ss_stream_agent::type_id::create("in_agent", this);
      out_agent = ss_stream_agent::type_id::create("out_agent", this);
      out_agent.is_active = UVM_PASSIVE;
      sb = ss_smoke_scoreboard::type_id::create("sb", this);
    endfunction

    virtual function void connect_phase(uvm_phase phase);
      in_agent.mon.ap.connect(sb.in_fifo.analysis_export);
      out_agent.mon.ap.connect(sb.out_fifo.analysis_export);
    endfunction
  endclass

  class ss_smoke_test extends ss_base_test;
    `uvm_component_utils(ss_smoke_test)
    ss_smoke_env env;
    int unsigned n_items = 64;

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      void'($value$plusargs("n_items=%d", n_items));
      env = ss_smoke_env::type_id::create("env", this);
    endfunction

    virtual function void end_of_elaboration_phase(uvm_phase phase);
      env.sb.n_expected = n_items;
    endfunction

    virtual function int unsigned extra_checks();
      return env.sb.n_checks;
    endfunction

    virtual task run_phase(uvm_phase phase);
      ss_smoke_seq seq;
      phase.raise_objection(this);
      seq = ss_smoke_seq::type_id::create("seq");
      seq.n_items = n_items;
      seq.start(env.in_agent.sqr);
      #(SS_DRAIN);   // let the last item reach the output monitor
      phase.drop_objection(this);
    endtask
  endclass

  class ss_smoke_err_test extends ss_smoke_test;
    `uvm_component_utils(ss_smoke_err_test)
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    virtual function void end_of_elaboration_phase(uvm_phase phase);
      super.end_of_elaboration_phase(phase);
      env.sb.offset = 8'd1;
    endfunction
  endclass

  class ss_smoke_fatal_test extends ss_smoke_test;
    `uvm_component_utils(ss_smoke_fatal_test)
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    virtual task run_phase(uvm_phase phase);
      phase.raise_objection(this);
      #100;
      `uvm_fatal("SS_FATAL", "deliberate UVM_FATAL (neg-uvm-fatal)")
      phase.drop_objection(this);
    endtask
  endclass

  class ss_smoke_hang_test extends ss_smoke_test;
    `uvm_component_utils(ss_smoke_hang_test)
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    virtual task run_phase(uvm_phase phase);
      phase.raise_objection(this);   // never dropped: the phase timeout must end it
    endtask
  endclass

  class ss_smoke_nocheck_test extends ss_smoke_test;
    `uvm_component_utils(ss_smoke_nocheck_test)
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      n_items = 0;
    endfunction
  endclass

  // An error reported after report_phase, where ss_base_test's count no longer sees it
  // (neg-uvm-late-error): it must still reach TB_RESULT's errors=.
  class ss_smoke_late_err_test extends ss_smoke_test;
    `uvm_component_utils(ss_smoke_late_err_test)
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    virtual function void final_phase(uvm_phase phase);
      super.final_phase(phase);
      `uvm_error("LATE_ERROR", "an error reported in final_phase")
    endfunction
  endclass

  // RyuSimAlt#750 on Subaya: the uvm_hdl backdoor through RyuSim's VPI backend.
  class ss_backdoor_probe_test extends ss_smoke_test;
    `uvm_component_utils(ss_backdoor_probe_test)
    localparam string P_DATA  = "ss_smoke_uvm_tb.u_dut.o_data";
    localparam string P_VALID = "ss_smoke_uvm_tb.u_dut.o_valid";

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      n_items = 1;
    endfunction

    virtual task run_phase(uvm_phase phase);
      uvm_hdl_data_t v;
      ss_smoke_seq   seq;
      phase.raise_objection(this);
      #100;   // reset is released at 30; the DUT is idle
      ss_check(uvm_hdl_check_path(P_DATA) == 1, {"uvm_hdl_check_path ", P_DATA});
      ss_check(uvm_hdl_read(P_VALID, v) == 1 && v[0] === 1'b0, "uvm_hdl_read o_valid is 0 while idle");
      ss_check(uvm_hdl_deposit(P_DATA, 'hA5) == 1, "uvm_hdl_deposit o_data = 'hA5");
      #10;
      ss_check(uvm_hdl_read(P_DATA, v) == 1 && v[7:0] === 8'hA5,
               $sformatf("uvm_hdl_read o_data after deposit: got 'h%02h, expected 'hA5", v[7:0]));
      seq = ss_smoke_seq::type_id::create("seq");
      seq.n_items = 1;
      seq.start(env.in_agent.sqr);
      #(SS_DRAIN);
      ss_check(uvm_hdl_read(P_DATA, v) == 1 && v[7:0] === 8'(seq.last_data + 8'd1),
               $sformatf("uvm_hdl_read o_data after one item: got 'h%02h, expected 'h%02h",
                         v[7:0], 8'(seq.last_data + 8'd1)));
      phase.drop_objection(this);
    endtask
  endclass

endpackage
