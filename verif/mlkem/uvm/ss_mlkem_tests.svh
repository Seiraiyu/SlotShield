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

// mlkem-uvm-pairs (plan 7.B): every ordered pair of ops back to back, so each op's answer and wipe overlap
// each op's work, itself included. The 26 jobs of WALK have each of the 25 pairs once. Round 0 has good inputs, round 1
// inputs that fail their checks, round 2 a random mix with no gaps and no back-pressure, round 3 the
// mix under heavy back-pressure, so answers still leave when later jobs finish.
class ss_mlkem_pairs_test extends ss_mlkem_base_test;
  `uvm_component_utils(ss_mlkem_pairs_test)
  localparam int unsigned WALK [26] = '{1, 5, 5, 4, 5, 3, 5, 2, 5, 1, 4, 4, 3, 4, 2, 4, 1, 3, 3, 2, 3, 1, 2, 2, 1, 1};

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task after_jobs();
    bit [63:0]    w[$];
    ss_mlkem_item rs[$];
    int unsigned  gap = env.agent.drv.gap_pct;
    env.agent.set_raw(1'b1);
    for (int unsigned round = 0; round < 4; round++) begin
      ss_mlkem_burst_seq seq = ss_mlkem_burst_seq::type_id::create("pairs");
      env.agent.drv.gap_pct = (round == 2) ? 0 : gap;
      rsp_vif.bp_pct        = (round == 2) ? 0 : (round == 3) ? 90 : 25;
      foreach (WALK[i]) begin
        good_packet(ss_kat_op_e'(WALK[i]), 32'hA000_0000 + 32 * round + i, w);
        if (round == 1 || (round > 1 && $urandom_range(1) == 1)) spoil_packet(w);
        seq.add(w);
      end
      raw_burst(seq, rs);
      ss_check(rs.size() == 26, $sformatf("round %0d: every ordered pair of ops ran back to back", round));
    end
  endtask
endclass

// mlkem-uvm-rate (plan 7.B): the cycle gate, on the RTL. Requests with no gaps and answers never held back, keygen,
// encaps and decaps in turn: the engine is never without work, so the time between answers is what a
// job costs it. +rate_rounds=<n> rounds of three (default 8), measured from the first round's end.
class ss_mlkem_rate_test extends ss_mlkem_base_test;
  `uvm_component_utils(ss_mlkem_rate_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task after_jobs();
    ss_mlkem_burst_seq seq = ss_mlkem_burst_seq::type_id::create("rate");
    ss_mlkem_item      rs[$];
    bit [63:0]         w[$];
    int unsigned       n = 8;
    longint unsigned   cycles;
    void'($value$plusargs("rate_rounds=%d", n));
    env.agent.set_raw(1'b1);
    env.agent.drv.gap_pct = 0;
    rsp_vif.bp_pct        = 0;
    for (int unsigned i = 0; i < 3 * (n + 1); i++) begin
      good_packet(ss_kat_op_e'(1 + i % 3), 32'hB000_0000 + i, w);
      seq.add(w);
    end
    raw_burst(seq, rs);
    cycles = rs[3 * n + 2].t_rsp_done - rs[2].t_rsp_done;
    $display("MLKEM_RATE jobs=%0d cycles=%0d mean_occupancy=%0d limit=%0d", 3 * n, cycles, cycles / (3 * n),
             SS_MLKEM_OCC_LIMIT);
    ss_check(cycles <= longint'(SS_MLKEM_OCC_LIMIT) * 3 * n,
             $sformatf("a keygen, encaps and decaps mix takes %0d cycles a job, limit %0d", cycles / (3 * n),
                       SS_MLKEM_OCC_LIMIT));
  endtask
endclass

// mlkem-uvm-resets-s<k> (plan 7.B): soft resets in the middle of an overlap. A burst of four jobs is stopped by a reset at
// a chosen moment (PLACES), then two jobs must run as if nothing had been there: right answers, on time,
// nothing left of the dropped jobs. +resets=<n> (default 16); +reset_shard=<k> gives each shard its own keys and moments.
class ss_mlkem_resets_test extends ss_mlkem_base_test;
  `uvm_component_utils(ss_mlkem_resets_test)
  localparam int unsigned N_PL = 8;
  // What must be going on (req_vif.doing: [0] loading, [1] computing, [2] sending, [3] an input bank wiping, [4] an
  // output bank wiping, [5] slots wiping), and how much later the reset may come.
  localparam bit [5:0]    PLACE [N_PL] = '{6'b000001, 6'b000011, 6'b000110, 6'b001010, 6'b010010, 6'b100000, 6'b000010,
                                           6'b000111};
  localparam int unsigned LATER [N_PL] = '{20, 60, 40, 300, 300, 90, 4000, 20};

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task after_jobs();
    ss_kat_op_e   ops[4] = '{SS_KAT_KEYGEN, SS_KAT_DECAPS, SS_KAT_ENCAPS, SS_KAT_KEYGEN};
    bit [63:0]    w[$];
    ss_mlkem_item q, r, rs[$];
    int unsigned  n = 16, shard = 0, hits[N_PL];
    void'($value$plusargs("resets=%d", n));
    void'($value$plusargs("reset_shard=%d", shard));
    for (int unsigned i = 0; i < 1000 * shard; i++) void'($urandom);      // another stretch of the same stream
    env.agent.set_raw(1'b1);
    for (int unsigned i = 0; i < n; i++) begin
      ss_mlkem_burst_seq seq  = ss_mlkem_burst_seq::type_id::create("dropped");
      ss_mlkem_burst_seq next = ss_mlkem_burst_seq::type_id::create("next");
      int unsigned       p = i % N_PL, t = 0, later;
      foreach (ops[k]) begin
        good_packet(ops[k], 32'hC000_0000 + 'h1_0000 * shard + 16 * i + k, w);
        seq.add(w);
      end
      fork
        seq.start(env.agent.sqr);
      join_none
      // The first packet must be in before the moment counts: every bank wipes just after a reset too.
      while (p != 0 && !req_vif.doing[1] && t < 100_000) begin
        @(negedge req_vif.clk);
        t++;
      end
      while ((req_vif.doing & PLACE[p]) != PLACE[p] && t < 100_000) begin
        @(negedge req_vif.clk);
        t++;
      end
      ss_check(t < 100_000, $sformatf("reset %0d: the engine reached place %0d", i, p));
      later = $urandom_range(LATER[p]);
      for (int unsigned c = 0; c < later; c++) @(negedge req_vif.clk);
      if ((req_vif.doing & PLACE[p]) == PLACE[p]) hits[p]++;
      seq.stop = 1'b1;
      env.agent.drv.soft_reset();
      while (!seq.done) @(negedge req_vif.clk);
      // Answers that were complete before the reset count; the rest must never come.
      while (env.raw_rsp_fifo.try_get(r)) begin
        env.raw_req_fifo.get(q);
        env.cyc.check_pair(q, r);
      end
      env.raw_req_fifo.flush();
      env.cyc.flush();
      good_packet(SS_KAT_ENCAPS, 32'hD000_0000 + 'h1_0000 * shard + i, w);
      next.add(w);
      good_packet(SS_KAT_KEYGEN, 32'hD100_0000 + 'h1_0000 * shard + i, w);
      next.add(w);
      raw_burst(next, rs);
      ss_check(rs[0].tag == next.items[0].words[0][63:32] && rs[1].tag == next.items[1].words[0][63:32],
               $sformatf("reset %0d: the next answers are the next jobs'", i));
    end
    foreach (hits[p]) begin
      $display("MLKEM_RESETS place=%0d inside=%06b hits=%0d", p, PLACE[p], hits[p]);
      ss_check(hits[p] > 0, $sformatf("a reset hit place %0d", p));
    end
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
