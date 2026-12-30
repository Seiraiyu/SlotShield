// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// The engine's tests (plan 5.B; +UVM_TESTNAME=, one job each, see ss_mlkem_uvm_pkg's header).

// 400_000_000 default units = 40M cycles of the 10-unit clock: the longest job (rand, NIST shards)
// fits with room; the bench's watchdog stops at 50M.
localparam time SS_MLKEM_TIMEOUT = 400_000_000;

// The role checker must have looked at more slot writes than this (ss_mlkem_top_tb's bound): one NTT
// alone writes for hundreds of cycles, so any test that runs a few whole jobs is far above it.
localparam int unsigned SS_MLKEM_MIN_ROLE_WRITES = 10_000;

// Two or more units were busy for more than this many cycles: the engine really overlapped its micro-ops.
localparam int unsigned SS_MLKEM_MIN_OVERLAP = 5_000;

// 7.B's cycle gate (design 1828): 5,983 x 1.1 + 140. Eight engines at 100 MHz then give 119,000 ops/s.
localparam int unsigned SS_MLKEM_OCC_LIMIT = 6721;

class ss_mlkem_base_test extends ss_base_test;
  `uvm_component_utils(ss_mlkem_base_test)
  ss_mlkem_env env;
  virtual ss_mlkem_axis_if req_vif;
  virtual ss_mlkem_axis_if rsp_vif;
  protected bit two_engines;   // rsp_vif carries twin B's checker counts (ss_mlkem_ni_tb)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    uvm_root::get().set_timeout(SS_MLKEM_TIMEOUT, 1);
    env = ss_mlkem_env::type_id::create("env", this);
    if (!uvm_config_db#(virtual ss_mlkem_axis_if)::get(this, "", "req_vif", req_vif))
      `uvm_fatal("NOVIF", "ss_mlkem_base_test: no 'req_vif'")
    if (!uvm_config_db#(virtual ss_mlkem_axis_if)::get(this, "", "rsp_vif", rsp_vif))
      `uvm_fatal("NOVIF", "ss_mlkem_base_test: no 'rsp_vif'")
  endfunction

  virtual function int unsigned extra_checks();
    return env.sb.n_checks + env.lat.n_checks + env.cyc.n_checks;
  endfunction

  // A subclass sends its KAT jobs and returns how many.
  virtual task run_jobs(output int unsigned n);
    n = 0;
  endtask

  // After the KAT jobs: raw packets, if the test has any.
  virtual task after_jobs();
  endtask

  virtual task run_phase(uvm_phase phase);
    int unsigned n;
    phase.raise_objection(this);
    ss_kat_require_golden();
    run_jobs(n);
    env.sb.n_expected = n;
    wait (env.sb.n_jobs == env.sb.n_expected);   // every response checked; the phase timeout catches a hang
    ss_check(env.cyc.n_jobs == n, $sformatf("the cycle check saw %0d of %0d jobs", env.cyc.n_jobs, n));
    after_jobs();
    check_wipes();
    check_roles();
    phase.drop_objection(this);
  endtask

  // The wipe count (five ss_mlkem_wipe_checks an engine, added up): the last job's wipes run after its
  // response, so wait up to four wipes' time for every owed wipe to finish, then require done == owed on
  // each engine (twin B's counts are on rsp_vif in ss_mlkem_ni_tb, 0 and 0 otherwise). Owed counts, for each
  // memory, the reset wipe and one for every job that used it.
  task check_wipes();
    int unsigned c = 0;
    while ((req_vif.wipe_done != req_vif.wipe_owed || rsp_vif.wipe_done != rsp_vif.wipe_owed)
           && c < 4 * ssMlkemPkg::BUF_WORDS) begin
      @(posedge req_vif.clk);
      c++;
    end
    ss_check(req_vif.wipe_owed > 0 && req_vif.wipe_done == req_vif.wipe_owed,
             $sformatf("wipes: %0d done of %0d owed (resets and jobs, five memories)",
                       req_vif.wipe_done, req_vif.wipe_owed));
    ss_check(rsp_vif.wipe_done == rsp_vif.wipe_owed,
             $sformatf("twin B's wipes: %0d done of %0d owed", rsp_vif.wipe_done, rsp_vif.wipe_owed));
  endtask

  // The role checker reports a bad port itself; this says it was watching (PR #68 review, finding 2).
  task check_roles();
    ss_check(req_vif.role_writes > SS_MLKEM_MIN_ROLE_WRITES,
             $sformatf("the role checker watched the slot writes: %0d cycles", req_vif.role_writes));
    ss_check(req_vif.overlaps > SS_MLKEM_MIN_OVERLAP,
             $sformatf("units ran side by side: %0d cycles with two or more busy", req_vif.overlaps));
    `uvm_info("ROLE", $sformatf("role checker: %0d cycles with a slot write, twin B's %0d; %0d with units side by side",
                                req_vif.role_writes, rsp_vif.role_writes, req_vif.overlaps), UVM_LOW)
    if (two_engines)
      ss_check(rsp_vif.role_writes > SS_MLKEM_MIN_ROLE_WRITES,
               $sformatf("twin B's role checker watched the slot writes: %0d cycles", rsp_vif.role_writes));
  endtask

  // One raw packet; returns the response (null if none came within `wait_cycles`).
  task raw_job(bit [63:0] words[$], int unsigned wait_cycles, output ss_mlkem_item r);
    ss_mlkem_raw_seq seq = ss_mlkem_raw_seq::type_id::create("raw");
    ss_mlkem_item    q;
    seq.words = words;
    seq.start(env.agent.sqr);
    env.raw_req_fifo.get(q);
    r = null;
    fork
      env.raw_rsp_fifo.get(r);
      repeat (wait_cycles) @(negedge rsp_vif.clk);
    join_any
    disable fork;
    if (r != null) env.cyc.check_pair(q, r);
  endtask

  // Packets back to back; every answer must be the model's, in order and on time. Returns the answers.
  task raw_burst(ss_mlkem_burst_seq seq, output ss_mlkem_item rs[$]);
    fork
      seq.start(env.agent.sqr);
    join_none
    rs.delete();
    foreach (seq.items[i]) begin
      ss_mlkem_item q, r;
      env.raw_req_fifo.get(q);
      env.raw_rsp_fifo.get(r);
      env.cyc.check_pair(q, r);
      rs.push_back(r);
    end
  endtask

  // A raw packet that must get a response with this status (and the model's every word).
  task raw_expect(string what, bit [63:0] words[$], bit [7:0] status);
    ss_mlkem_item r;
    raw_job(words, 2_000_000, r);
    ss_check(r != null, {what, ": a response came"});
    if (r != null)
      ss_check(r.status == status, $sformatf("%s: status 'h%02h, expected 'h%02h", what, r.status, status));
  endtask
endclass

// mlkem-smoke: seven KAT jobs (every op, a tampered decaps, a failing ekcheck), then one framing
// error (bad magic) and one good job after it, as raw packets.
class ss_mlkem_smoke_test extends ss_mlkem_base_test;
  `uvm_component_utils(ss_mlkem_smoke_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task run_jobs(output int unsigned n);
    ss_mlkem_smoke_seq seq = ss_mlkem_smoke_seq::type_id::create("seq");
    seq.start(env.agent.sqr);
    n = seq.n_sent;
  endtask

  virtual task after_jobs();
    bit [63:0] w[$];
    env.agent.set_raw(1'b1);
    good_packet(SS_KAT_KEYGEN, 32'h0BAD_0001, w);
    w[0][15:0] = 16'h0000;
    raw_expect("bad magic", w, ssMlkemPkg::ST_BAD_HEADER);
    good_packet(SS_KAT_KEYGEN, 32'h600D_0001, w);
    raw_expect("a good keygen after the error", w, ssMlkemPkg::ST_OK);
  endtask
endclass

// mlkem-uvm-nist[-s<k>]: every NIST case of +kat_vectors (+kat_cases counts), optionally sharded.
class ss_mlkem_nist_test extends ss_mlkem_base_test;
  `uvm_component_utils(ss_mlkem_nist_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task run_jobs(output int unsigned n);
    ss_mlkem_nist_seq seq = ss_mlkem_nist_seq::type_id::create("seq");
    seq.from_plusargs();
    seq.start(env.agent.sqr);
    n = seq.n_sent;
  endtask
endclass

// mlkem-uvm-rand: ss 1's random chains, +kat_rand=<jobs> (default 8) +seed=<n>.
class ss_mlkem_rand_test extends ss_mlkem_base_test;
  `uvm_component_utils(ss_mlkem_rand_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task run_jobs(output int unsigned n);
    ss_kat_rand_seq seq = ss_kat_rand_seq::type_id::create("seq");
    int unsigned j;
    seq.n_jobs = 8;
    if ($value$plusargs("kat_rand=%d", j)) seq.n_jobs = j;
    seq.seed = ss_tb_pkg::tb_seed;
    seq.start(env.agent.sqr);
    n = seq.n_sent;
  endtask
endclass

// mlkem-uvm-errors (design 1738, "Error handling"): every framing error, the check failures, a
// tampered dk, back-to-back jobs, a soft reset mid-job, heavy back-pressure, then good jobs again.
// Raw packets throughout; each response is checked word for word against the model.
class ss_mlkem_errors_test extends ss_mlkem_base_test;
  `uvm_component_utils(ss_mlkem_errors_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task after_jobs();
    bit [63:0]    w[$], g[$];
    bit [7:0]     bad_ops[3] = '{8'd0, 8'd6, 8'hFF};
    env.agent.set_raw(1'b1);
    good_packet(SS_KAT_KEYGEN, 32'hE000_0001, g);
    raw_expect("a good keygen first", g, ssMlkemPkg::ST_OK);
    // Header errors: the rest of the packet is discarded to tlast.
    w = g; w[0][15:0] = 16'h4A54;
    raw_expect("bad magic", w, ssMlkemPkg::ST_BAD_HEADER);
    w = g; w[0][23:16] = 8'd2;
    raw_expect("bad version", w, ssMlkemPkg::ST_BAD_HEADER);
    foreach (bad_ops[i]) begin
      w = g; w[0][31:24] = bad_ops[i];
      raw_expect($sformatf("bad op %0d", bad_ops[i]), w, ssMlkemPkg::ST_BAD_OP);
    end
    w = g; void'(w.pop_back());
    raw_expect("keygen one word short", w, ssMlkemPkg::ST_BAD_LENGTH);
    w = g; w.push_back(64'h1234_5678_9ABC_DEF0);
    raw_expect("keygen one word long", w, ssMlkemPkg::ST_BAD_LENGTH);
    w.delete(); w.push_back(g[0]);
    raw_expect("a header alone", w, ssMlkemPkg::ST_BAD_LENGTH);
    // The FIPS 203 input checks: outputs masked, status set, same timing.
    good_packet(SS_KAT_EKCHECK, 32'hE000_0002, w);
    w[1][11:0] = 12'hFFF;
    raw_expect("ekcheck, a coefficient >= q", w, ssMlkemPkg::ST_EK_INVALID);
    good_packet(SS_KAT_ENCAPS, 32'hE000_0003, w);
    w[1][11:0] = 12'hD01;
    raw_expect("encaps, a coefficient >= q in ek", w, ssMlkemPkg::ST_EK_INVALID);
    good_packet(SS_KAT_DKCHECK, 32'hE000_0004, w);
    w[ssMlkemPkg::IB_DK_H][0] ^= 1'b1;
    raw_expect("dkcheck, h flipped", w, ssMlkemPkg::ST_DK_INVALID);
    good_packet(SS_KAT_DECAPS, 32'hE000_0005, w);
    w[ssMlkemPkg::IB_DK_H][0] ^= 1'b1;
    raw_expect("decaps, h flipped", w, ssMlkemPkg::ST_DK_INVALID);
    // Soft reset mid-job: no response, the engine wipes, the next job is right.
    good_packet(SS_KAT_DECAPS, 32'hE000_0006, w);
    begin
      ss_mlkem_raw_seq seq = ss_mlkem_raw_seq::type_id::create("raw");
      ss_mlkem_item    q;
      seq.words = w;
      seq.start(env.agent.sqr);
      env.raw_req_fifo.get(q);
      repeat (3000) @(negedge req_vif.clk);
      env.agent.drv.soft_reset();
      repeat (40000) @(negedge req_vif.clk);
      ss_check(env.raw_rsp_fifo.is_empty(), "soft reset mid-decaps: no response");
      env.cyc.flush();
    end
    raw_expect("a good keygen after the soft reset", g, ssMlkemPkg::ST_OK);
    // Heavy back-pressure: the latency check subtracts the stalls, so the cycle model still holds.
    rsp_vif.bp_pct = 90;
    good_packet(SS_KAT_ENCAPS, 32'hE000_0007, w);
    raw_expect("encaps under 90% back-pressure", w, ssMlkemPkg::ST_OK);
    good_packet(SS_KAT_KEYGEN, 32'hE000_0008, w);
    raw_expect("keygen under 90% back-pressure", w, ssMlkemPkg::ST_OK);
    rsp_vif.bp_pct = 25;
    // Bad packets among good ones, back to back: each bad one is loaded while a good job computes, takes its
    // turn, and disturbs neither neighbour.
    begin
      ss_mlkem_burst_seq seq = ss_mlkem_burst_seq::type_id::create("burst");
      ss_mlkem_item      rs[$];
      bit [7:0] want[8] = '{ssMlkemPkg::ST_OK, ssMlkemPkg::ST_BAD_HEADER, ssMlkemPkg::ST_OK, ssMlkemPkg::ST_BAD_LENGTH,
                            ssMlkemPkg::ST_BAD_LENGTH, ssMlkemPkg::ST_BAD_OP, ssMlkemPkg::ST_DK_INVALID, ssMlkemPkg::ST_OK};
      good_packet(SS_KAT_DECAPS, 32'hE000_0009, w);
      seq.add(w);
      w = g; w[0][15:0] = 16'h0;
      seq.add(w);
      good_packet(SS_KAT_ENCAPS, 32'hE000_000A, w);
      seq.add(w);
      void'(w.pop_back());                                  // that encaps, one word short
      seq.add(w);
      w.delete(); w.push_back(g[0]);                        // a header alone
      seq.add(w);
      w = g; w[0][31:24] = 8'd9;
      seq.add(w);
      good_packet(SS_KAT_DKCHECK, 32'hE000_000B, w);
      w[ssMlkemPkg::IB_DK_H][0] ^= 1'b1;
      seq.add(w);
      seq.add(g);
      raw_burst(seq, rs);
      foreach (rs[i])
        ss_check(rs[i].status == want[i], $sformatf("back to back packet %0d: status 'h%02h, expected 'h%02h", i,
                                                    rs[i].status, want[i]));
    end
    raw_expect("a good keygen last", g, ssMlkemPkg::ST_OK);
  endtask
endclass

// mlkem-uvm-ni (design 1738, layer 3): twin pairs through ss_mlkem_ni_tb's two engines; every port
// handshake must match on every cycle (the bench counts mismatches in ni_errors).
class ss_mlkem_ni_test extends ss_mlkem_base_test;
  `uvm_component_utils(ss_mlkem_ni_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    two_engines = 1'b1;
  endfunction

  virtual task run_jobs(output int unsigned n);
    ss_mlkem_ni_seq  seq = ss_mlkem_ni_seq::type_id::create("seq");
    longint unsigned c0 = req_vif.ni_cycles;
    int unsigned     k;
    if ($value$plusargs("ni_keys=%d", k)) seq.n_keys = k;
    seq.start(env.agent.sqr);
    n = seq.n_sent;
    wait (env.sb.n_jobs == n);
    ss_check(req_vif.ni_errors == 0, $sformatf("the twins' handshakes differed on %0d cycles", req_vif.ni_errors));
    ss_check(req_vif.ni_cycles > c0 + 10000,
             $sformatf("the lockstep comparison ran: %0d cycles compared", req_vif.ni_cycles - c0));
  endtask
endclass
