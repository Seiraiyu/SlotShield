// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_kat_stub_uvm_pkg: SsKatStub's agent, env and tests (ss 1.B); the worked example of
// the per-DUT side of the KAT env (design 1595, "The DUT side is per DUT").
// Tests (+UVM_TESTNAME=):
//   ss_kat_lat_unit_test   the latency check alone (string kinds, public-data exclusions), no DUT
//   ss_kat_stub_nist_test  +kat_vectors=<f>[,<f>...] +kat_cases=<n>[,<n>...]  every NIST case
//   ss_kat_stub_rand_test  +kat_rand=<jobs> (default 200) +seed=<n>           seeded random chains
// Drivers and monitors work at negedges (env 1.B's rule); no time units are declared.
`include "uvm_macros.svh"

package ss_kat_stub_uvm_pkg;
  import uvm_pkg::*;
  import ss_uvm_pkg::*;
  import ss_golden_pkg::*;
  import ss_kat_vec_pkg::*;
  import ss_kat_stub_pkg::*;
  import ss_kat_pkg::*;

  // 40_000_000 default units = 4M cycles of the 10-unit clock (plan ss 1.B, decision 10).
  localparam time SS_KAT_TIMEOUT = 40_000_000;

  function automatic void push(ref bit [7:0] b[$], input field_t v, input int unsigned n);
    for (int unsigned i = 0; i < n; i++) b.push_back(v[8*i +: 8]);
  endfunction

  function automatic field_t pull(const ref bit [7:0] b[$], input int unsigned off, input int unsigned n);
    field_t v = '0;
    for (int unsigned i = 0; i < n; i++) v[8*i +: 8] = b[off + i];
    return v;
  endfunction

  function automatic void req_frame(ss_kat_item it, ref bit [7:0] b[$]);
    b.delete();
    b.push_back(8'(it.op));
    case (it.op)
      SS_KAT_KEYGEN:  begin push(b, field_t'(it.d), 32); push(b, field_t'(it.z), 32); end
      SS_KAT_ENCAPS:  begin push(b, field_t'(it.ek), SS_EK_BYTES); push(b, field_t'(it.m), 32); end
      SS_KAT_DECAPS:  begin push(b, field_t'(it.dk), SS_DK_BYTES); push(b, field_t'(it.ct), SS_CT_BYTES); end
      SS_KAT_EKCHECK: push(b, field_t'(it.ek), SS_EK_BYTES);
      default:        push(b, field_t'(it.dk), SS_DK_BYTES);
    endcase
  endfunction

  class ss_kat_stub_driver extends uvm_driver #(ss_kat_item);
    `uvm_component_utils(ss_kat_stub_driver)
    virtual ss_stream_if vif;
    uvm_analysis_port #(ss_kat_item) sent_ap;

    function new(string name, uvm_component parent);
      super.new(name, parent);
      sent_ap = new("sent_ap", this);
    endfunction

    virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual ss_stream_if)::get(this, "", "req_vif", vif))
        `uvm_fatal("NOVIF", "ss_kat_stub_driver: no 'req_vif' in uvm_config_db")
    endfunction

    // One frame per item, one byte per cycle while ready; a byte is taken when vif.fire is seen.
    virtual task run_phase(uvm_phase phase);
      bit [7:0] b[$];
      vif.valid = 1'b0;
      vif.data  = '0;
      wait (vif.rst_n === 1'b1);
      @(negedge vif.clk);
      forever begin
        seq_item_port.get_next_item(req);
        sent_ap.write(req);
        req_frame(req, b);
        foreach (b[i]) begin
          vif.valid = 1'b1;
          vif.data  = b[i];
          do @(negedge vif.clk); while (vif.fire !== 1'b1);
        end
        vif.valid = 1'b0;
        seq_item_port.item_done();
      end
    endtask
  endclass

  // Turns frames on one stream back into items. is_rsp selects the response layout.
  class ss_kat_stub_monitor extends uvm_monitor;
    `uvm_component_utils(ss_kat_stub_monitor)
    virtual ss_stream_if vif;
    bit    is_rsp;
    string vif_name = "req_vif";
    uvm_analysis_port #(ss_kat_item) ap;

    function new(string name, uvm_component parent);
      super.new(name, parent);
      ap = new("ap", this);
    endfunction

    virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual ss_stream_if)::get(this, "", vif_name, vif))
        `uvm_fatal("NOVIF", $sformatf("ss_kat_stub_monitor: no '%s' in uvm_config_db", vif_name))
    endfunction

    protected function ss_kat_item decode(const ref bit [7:0] b[$]);
      ss_kat_item t = ss_kat_item::type_id::create(is_rsp ? "rsp" : "req");
      t.op = ss_kat_op_e'(b[0]);
      if (!is_rsp)
        case (t.op)
          SS_KAT_KEYGEN:  begin t.d  = pull(b, 1, 32); t.z = pull(b, 33, 32); end
          SS_KAT_ENCAPS:  begin t.ek = pull(b, 1, SS_EK_BYTES); t.m = pull(b, 1 + SS_EK_BYTES, 32); end
          SS_KAT_DECAPS:  begin t.dk = pull(b, 1, SS_DK_BYTES); t.ct = pull(b, 1 + SS_DK_BYTES, SS_CT_BYTES); end
          SS_KAT_EKCHECK: t.ek = pull(b, 1, SS_EK_BYTES);
          default:        t.dk = pull(b, 1, SS_DK_BYTES);
        endcase
      else
        case (t.op)
          SS_KAT_KEYGEN:  begin t.out_ek = pull(b, 1, SS_EK_BYTES); t.out_dk = pull(b, 1 + SS_EK_BYTES, SS_DK_BYTES); end
          SS_KAT_ENCAPS:  begin t.out_ct = pull(b, 1, SS_CT_BYTES); t.out_k = pull(b, 1 + SS_CT_BYTES, SS_K_BYTES); end
          SS_KAT_DECAPS:  t.out_k = pull(b, 1, SS_K_BYTES);
          default:        t.out_ok = b[1][0];
        endcase
      return t;
    endfunction

    virtual task run_phase(uvm_phase phase);
      longint unsigned cyc = 0, stalls = 0;
      int unsigned     want = 0;
      bit [7:0]        b[$];
      ss_kat_item      t;
      forever begin
        @(negedge vif.clk);
        cyc++;
        if (vif.rst_n !== 1'b1) continue;
        if (vif.stall === 1'b1) stalls++;
        if (vif.fire === 1'b1) begin
          b.push_back(vif.fire_data);
          if (b.size() == 1) begin
            want = 1 + (is_rsp ? rsp_bytes(b[0]) : req_bytes(b[0]));
            if (want == 1) begin
              `uvm_error("KAT_FRAME", $sformatf("%s frame with unknown op 'h%02h", is_rsp ? "response" : "request", b[0]))
              b.delete();
              continue;
            end
          end
          if (b.size() == want) begin
            t = decode(b);
            if (is_rsp) begin
              t.t_rsp_done = cyc;
              t.rsp_stalls = stalls;
            end else
              t.t_req_done = cyc;
            ap.write(t);
            b.delete();
            stalls = 0;
          end
        end
      end
    endtask
  endclass

  class ss_kat_stub_agent extends uvm_agent;
    `uvm_component_utils(ss_kat_stub_agent)
    ss_kat_sequencer    sqr;
    ss_kat_stub_driver  drv;
    ss_kat_stub_monitor req_mon;
    ss_kat_stub_monitor rsp_mon;

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      sqr     = ss_kat_sequencer::type_id::create("sqr", this);
      drv     = ss_kat_stub_driver::type_id::create("drv", this);
      req_mon = ss_kat_stub_monitor::type_id::create("req_mon", this);
      rsp_mon = ss_kat_stub_monitor::type_id::create("rsp_mon", this);
      rsp_mon.is_rsp   = 1'b1;
      rsp_mon.vif_name = "rsp_vif";
    endfunction

    virtual function void connect_phase(uvm_phase phase);
      drv.seq_item_port.connect(sqr.seq_item_export);
    endfunction
  endclass

  class ss_kat_stub_env extends uvm_env;
    `uvm_component_utils(ss_kat_stub_env)
    ss_kat_stub_agent    agent;
    ss_kat_scoreboard    sb;
    ss_kat_latency_check lat;

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      agent = ss_kat_stub_agent::type_id::create("agent", this);
      sb    = ss_kat_scoreboard::type_id::create("sb", this);
      lat   = ss_kat_latency_check::type_id::create("lat", this);
    endfunction

    virtual function void connect_phase(uvm_phase phase);
      agent.drv.sent_ap.connect(sb.sent_fifo.analysis_export);
      agent.req_mon.ap.connect(sb.req_fifo.analysis_export);
      agent.rsp_mon.ap.connect(sb.rsp_fifo.analysis_export);
      sb.lat = lat;
    endfunction
  endclass

  class ss_kat_stub_base_test extends ss_base_test;
    `uvm_component_utils(ss_kat_stub_base_test)
    ss_kat_stub_env env;

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      uvm_root::get().set_timeout(SS_KAT_TIMEOUT, 1);   // the KAT runs are long (decision 10)
      env = ss_kat_stub_env::type_id::create("env", this);
    endfunction

    virtual function int unsigned extra_checks();
      return env.sb.n_checks + env.lat.n_checks;
    endfunction

    // A subclass runs its sequence and sets env.sb.n_expected.
    virtual task run_jobs();
    endtask

    virtual task run_phase(uvm_phase phase);
      phase.raise_objection(this);
      ss_kat_require_golden();
      run_jobs();
      wait (env.sb.n_jobs == env.sb.n_expected);   // every response checked; the phase timeout catches a hang
      phase.drop_objection(this);
    endtask
  endclass

  class ss_kat_stub_nist_test extends ss_kat_stub_base_test;
    `uvm_component_utils(ss_kat_stub_nist_test)

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    virtual task run_jobs();
      ss_kat_nist_seq seq = ss_kat_nist_seq::type_id::create("seq");
      string v, c;
      string counts[$];
      if (!$value$plusargs("kat_vectors=%s", v)) `uvm_fatal("KAT_ARGS", "no +kat_vectors=<file>[,<file>...]")
      if (!$value$plusargs("kat_cases=%s", c))   `uvm_fatal("KAT_ARGS", "no +kat_cases=<n>[,<n>...]")
      split_commas(v, seq.files);
      split_commas(c, counts);
      foreach (counts[i]) seq.want_cases.push_back(counts[i].atoi());
      seq.start(env.agent.sqr);
      env.sb.n_expected = seq.n_sent;
    endtask
  endclass

  class ss_kat_stub_rand_test extends ss_kat_stub_base_test;
    `uvm_component_utils(ss_kat_stub_rand_test)

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    virtual task run_jobs();
      ss_kat_rand_seq seq = ss_kat_rand_seq::type_id::create("seq");
      int unsigned n;
      if ($value$plusargs("kat_rand=%d", n)) seq.n_jobs = n;
      seq.seed = ss_tb_pkg::tb_seed;
      seq.start(env.agent.sqr);
      env.sb.n_expected = seq.n_sent;
    endtask
  endclass

  // ss_kat_latency_check on its own, no DUT (SlotShield #20; ss 3.C plan 1662, Q2380): string kinds
  // through record_kind(), a public-data exclusion through record(), and a report-only kind.
  //   green: checks=4 (NTT, INTT, BASEMUL, keygen)   +lat_unequal: "NTT jobs took 2 different latencies"
  class ss_kat_lat_unit_test extends ss_base_test;
    `uvm_component_utils(ss_kat_lat_unit_test)
    ss_kat_latency_check lat;

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      lat = ss_kat_latency_check::type_id::create("lat", this);
    endfunction

    virtual function int unsigned extra_checks();
      return lat.n_checks;
    endfunction

    virtual task run_phase(uvm_phase phase);
      ss_kat_item a, b;
      phase.raise_objection(this);
      lat.record_kind("NTT", 100, "ntt 0");
      lat.record_kind("NTT", $test$plusargs("lat_unequal") ? 101 : 100, "ntt 1");
      lat.record_kind("INTT", 120, "intt 0");
      lat.record_kind("INTT", 120, "intt 1");
      lat.record_kind("BASEMUL", 80, "basemul 0");
      // Route B: a kind whose time depends on public data only is reported, not checked.
      lat.set_policy("SampleNTT", SS_LAT_REPORT_ONLY);
      lat.record_kind("SampleNTT", 300, "sample 0");
      lat.record_kind("SampleNTT", 342, "sample 1");
      // Route A: two keygens whose raw latencies differ only by their declared public cycles.
      a = ss_kat_item::type_id::create("a");
      a.op = SS_KAT_KEYGEN; a.origin = "unit keygen 0"; a.public_cycles = 50;
      b = ss_kat_item::type_id::create("b");
      b.op = SS_KAT_KEYGEN; b.origin = "unit keygen 1"; b.public_cycles = 30;
      lat.record(a, 150);
      lat.record(b, 130);
      #10;
      phase.drop_objection(this);
    endtask
  endclass

endpackage
