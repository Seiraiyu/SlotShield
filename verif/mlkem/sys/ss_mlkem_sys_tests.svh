// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// The system tests (plan 5.C). ss_mlkem_sys_base_test sets up host memory, reads BAR0's ID, brings the
// rings up, runs body(), then requires: every KAT job checked, everything posted finished (HEADs, byte
// counts and STATUS, ss_dma_host::finish), every wipe the engine owed done, the
// slot port checker to have been watching, and every engine to have done its part (check_engines).

// 200_000_000 default units = 20M cycles of the 10-unit clock; the bench's watchdog stops at 25M.
localparam time SS_SYS_TIMEOUT = 200_000_000;

class ss_mlkem_sys_base_test extends ss_base_test;
  `uvm_component_utils(ss_mlkem_sys_base_test)
  ss_mlkem_sys_env         env;
  virtual ss_mlkem_axis_if req_vif;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    uvm_root::get().set_timeout(SS_SYS_TIMEOUT, 1);
    env = ss_mlkem_sys_env::type_id::create("env", this);
    if (!uvm_config_db#(virtual ss_mlkem_axis_if)::get(this, "", "req_vif", req_vif))
      `uvm_fatal("NOVIF", "ss_mlkem_sys_base_test: no 'req_vif'")
  endfunction

  virtual function int unsigned extra_checks();
    return env.sb.n_checks + env.host.n_checks + env.kat_sb.n_checks + env.lat.n_checks + env.cyc.n_checks;
  endfunction

  virtual task body();
  endtask

  // A KAT sequence of n jobs has ended: wait for every answer to reach host memory and be checked.
  task drain(int unsigned n);
    env.kat_sb.n_expected += n;
    env.drv.wait_idle();
    wait (env.kat_sb.n_jobs == env.kat_sb.n_expected);
  endtask

  task check_wipes();
    for (int unsigned c = 0; c < 4 * ssMlkemPkg::BUF_WORDS && req_vif.wipe_done != req_vif.wipe_owed; c++)
      @(posedge req_vif.clk);
    ss_check(req_vif.wipe_owed > 0 && req_vif.wipe_done == req_vif.wipe_owed,
             $sformatf("wipes: %0d done of %0d owed", req_vif.wipe_done, req_vif.wipe_owed));
  endtask

  // The slot port checker was watching (the engine benches' check_roles).
  function void check_roles();
    ss_check(req_vif.role_writes > SS_MLKEM_MIN_ROLE_WRITES,
             $sformatf("the role checker watched the slot writes: %0d cycles", req_vif.role_writes));
    `uvm_info("ROLE", $sformatf("role checker: %0d cycles with a slot write", req_vif.role_writes), UVM_LOW)
  endfunction

  // A cluster that sent every job to one engine would give right answers too. So each engine must have answered
  // at least a quarter of its fair share since the last soft reset (ENG_JOBS), and written its polynomial slots.
  task check_engines();
    uvm_reg_data_t   n, j;
    longint unsigned sum = 0, jobs [8];
    env.host.rd(env.host.rm.eng_count, n);
    ss_check(n == 2, $sformatf("%0d engines", n));
    for (int unsigned k = 0; k < n && k < 8; k++) begin
      env.host.rd(env.host.rm.eng_jobs[k], j);
      jobs[k] = j;
      sum += j;
    end
    for (int unsigned k = 0; k < n && k < 8; k++) begin
      ss_check(jobs[k] > 0 && 4 * n * jobs[k] >= sum,
               $sformatf("engine %0d answered %0d of the last %0d jobs", k, jobs[k], sum));
      ss_check(req_vif.eng_writes[k] > 1000,
               $sformatf("engine %0d: %0d cycles with a slot write", k, req_vif.eng_writes[k]));
      `uvm_info("ENGINE", $sformatf("engine %0d: %0d of the last %0d jobs, %0d cycles with a slot write", k, jobs[k], sum,
                                    req_vif.eng_writes[k]), UVM_LOW)
    end
  endtask

  virtual task run_phase(uvm_phase phase);
    phase.raise_objection(this);
    ss_kat_require_golden();
    env.host.seed(ss_tb_pkg::tb_seed);
    env.host.setup();
    env.dmae.mem.set_timing(20, 10);   // 20% stalls, 0-10 cycles of read latency
    wait (env.host.vif.rst_n === 1'b1);
    env.host.cycles(4);
    env.host.expect_reg(env.host.rm.id, 64'h5353_5043_0000_0004, "BAR0 ID reads SSPC v4");
    env.host.init(5, 5);
    env.host.wr(env.host.rm.eng_en, 1);   // scratch: only engine 0 is ever used
    env.sb.jobs_restart();
    env.drv.go();
    body();
    env.drv.wait_idle();
    env.drv.hold();
    check_engines();
    env.host.finish(env.drv.cmin, env.drv.cmax);
    check_wipes();
    check_roles();
    phase.drop_objection(this);
  endtask
endclass

// mlkem-sys-smoke: seven KAT jobs, the completion interrupt, a framing error and a good job after it,
// a request over exactly 3 descriptors, an answer over 8 buffers, a soft reset in the middle of a
// decaps and seven KAT jobs after that.
class ss_mlkem_sys_smoke_test extends ss_mlkem_sys_base_test;
  `uvm_component_utils(ss_mlkem_sys_smoke_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  task send_raw(bit [63:0] w[$]);
    ss_mlkem_raw_seq seq = ss_mlkem_raw_seq::type_id::create("raw");
    seq.words = w;
    seq.start(env.sqr);
  endtask

  task raw(string what, bit [63:0] w[$], bit [7:0] status);
    int unsigned n = env.sb.n_done;
    send_raw(w);
    env.drv.wait_idle();
    ss_check(env.sb.n_done == n + 1, {what, ": one answer in host memory"});
    ss_check(env.sb.last_status == status,
             $sformatf("%s: status 'h%02h, expected 'h%02h", what, env.sb.last_status, status));
  endtask

  virtual task body();
    ss_mlkem_smoke_seq seq   = ss_mlkem_smoke_seq::type_id::create("seq");
    ss_mlkem_smoke_seq after = ss_mlkem_smoke_seq::type_id::create("after");
    ss_dma_reg_block   rm  = env.host.rm;
    bit [63:0]         w[$];
    longint unsigned   irq0;
    int unsigned       n;
    seq.start(env.sqr);
    drain(seq.n_sent);
    // The engine's answers raise the DMA's completion interrupt (ss 6.B): one pulse on enabling with
    // IRQ_PEND[0] set, one for the next answer after a clear.
    irq0 = env.dmae.mem.irq_count();
    env.host.expect_reg(rm.irq_pend, 1, "the answers set IRQ_PEND[0]");
    env.host.wr(rm.irq_en, 1);
    env.host.wr(rm.irq_pend, 1);
    good_packet(SS_KAT_KEYGEN, 32'h0BAD_0001, w);
    w[0][15:0] = 16'h0000;
    raw("bad magic", w, ssMlkemPkg::ST_BAD_HEADER);
    // The answer's status is in host memory before the DMA has its write response, and only that raises the
    // interrupt. 100 cycles are ample for it, and a pulse too many would show as well.
    env.host.cycles(100);
    ss_check(env.dmae.mem.irq_count() == irq0 + 2, "one interrupt pulse on enable, one for the answer");
    good_packet(SS_KAT_KEYGEN, 32'h600D_0001, w);
    raw("a good keygen after the error", w, ssMlkemPkg::ST_OK);
    // One request over exactly 3 descriptors, then one answer over many buffers: a keygen's 3600 bytes
    // fill seven of 512 and part of an eighth. raw() waits for idle, so the knobs change between jobs.
    env.drv.mink = 3;
    n = env.host.h_tail;
    good_packet(SS_KAT_DECAPS, 32'h600D_0003, w);
    raw("a decaps over 3 descriptors", w, ssMlkemPkg::ST_OK);
    ss_check(env.host.h_tail == n + 3, "the decaps went out over exactly 3 H2C descriptors");
    env.drv.mink = 1;
    env.drv.cmin = 512;
    env.drv.cmax = 512;
    n = env.sb.c_done;
    good_packet(SS_KAT_KEYGEN, 32'h600D_0004, w);
    raw("a keygen into 512-byte buffers", w, ssMlkemPkg::ST_OK);
    ss_check(env.sb.c_done == n + 8, "the keygen's answer filled exactly 8 C2H buffers");
    env.drv.cmin = 64;
    env.drv.cmax = 4096;
    // Soft reset through CTRL, 3000 cycles into a decaps: no answer, the engine wipes, and the rings
    // and the engine work again.
    n = env.sb.n_sreq;
    good_packet(SS_KAT_DECAPS, 32'hDEAD_0001, w);
    send_raw(w);
    while (env.sb.n_sreq == n) env.host.cycles(8);
    env.host.cycles(3000);
    env.drv.hold();
    ss_check(env.sb.n_done != env.sb.n_posted, "the decaps was still running at the soft reset");
    env.host.init(5, 5);
    env.sb.jobs_restart();
    env.cyc.flush();                   // the dropped decaps never answers
    env.drv.go();
    after.start(env.sqr);              // every op again, with a new key, scored like the first seven
    drain(after.n_sent);
  endtask
endclass

// mlkem-sys-reset (PR #84 review, finding 1): a soft reset through CTRL while a keygen's answer is on its
// way out. With C2H buffers for only its first words the answer stops behind the full 64-beat FIFO, so
// the reset lands with a chosen beat offered: an early one, a middle one, the one before the last and the
// last. Once more with room for the whole answer, so the reset is asked for while beats move. After
// each, the next job must be right in host memory. No delays here: this shows the logic of a reset at
// these beats, not that the engine's clear is in time (ss_mlkem_clr_tb and the timing report).
class ss_mlkem_sys_reset_test extends ss_mlkem_sys_base_test;
  `uvm_component_utils(ss_mlkem_sys_reset_test)
  virtual ss_mlkem_axis_if rsp_vif;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual ss_mlkem_axis_if)::get(this, "", "rsp_vif", rsp_vif))
      `uvm_fatal("NOVIF", "ss_mlkem_sys_reset_test: no 'rsp_vif'")
  endfunction

  // room: bytes of C2H buffer for the answer; beat: the beat that must be stuck, or -1 for moving beats.
  task reset_at(int unsigned room, int beat);
    ss_mlkem_raw_seq   good = ss_mlkem_raw_seq::type_id::create("good");
    ss_dma_reg_block   rm   = env.host.rm;
    bit [63:0]         w[$];
    longint unsigned   a;
    int                n = 0, still = 0;
    int unsigned       done;
    env.drv.wait_idle();
    env.drv.hold();
    good_packet(SS_KAT_KEYGEN, 32'hDEAD_0000 + room, w);
    env.host.post_job(w, 1, 1'b0);
    if (room != 0) begin
      a = env.host.alloc(1'b1, room);
      env.host.put_desc(1'b1, env.host.c_tail, a, room, 1'b0);
      env.sb.post_c2h(a, room);
      env.host.c_tail++;
      env.host.wr(rm.c2h.tail, env.host.c_tail & 16'hFFFF);
    end
    env.host.wr(rm.h2c.tail, env.host.h_tail & 16'hFFFF);
    for (int c = 0; c < 40_000 && still < 40 && !(beat < 0 && n >= 8); c++) begin
      env.host.cycles(1);
      if (rsp_vif.fire) n++;
      still = rsp_vif.stall ? still + 1 : 0;
    end
    if (beat < 0) ss_check(n >= 8, "the answer was moving when the reset was asked for");
    else ss_check(still == 40 && n == beat, $sformatf("beat %0d of the answer is stuck (expected %0d)", n, beat));
    ss_check(beat != ssMlkemPkg::RSP_WORDS_KEYGEN - 1 || rsp_vif.tlast, "the stuck beat is the last");
    env.host.init(5, 5);
    env.sb.jobs_restart();
    env.cyc.flush();                   // the dropped keygen never answers
    env.drv.go();
    done = env.sb.n_done;
    good_packet(SS_KAT_DECAPS, 32'h600D_0000 + room, w);
    good.words = w;
    good.start(env.sqr);
    env.drv.wait_idle();
    ss_check(env.sb.n_done == done + 1 && env.sb.last_status == ssMlkemPkg::ST_OK,
             $sformatf("a good decaps after a reset at beat %0d", beat));
  endtask

  virtual task body();
    ss_mlkem_smoke_seq seq = ss_mlkem_smoke_seq::type_id::create("seq");
    reset_at(0, 64);
    reset_at(8 * 136, 200);
    reset_at(8 * 384, 448);
    reset_at(8 * 385, 449);
    reset_at(4096, -1);
    seq.start(env.sqr);
    drain(seq.n_sent);
  endtask
endclass

// mlkem-sys-engines (plan 7.D): the ENG_* registers against a real cluster of two, through the rings.
//   1. engines are reset at random times under a stream of jobs: every job gets exactly one answer, either
//      the right one or ST_ENGINE_FAULT (may_fault), and nothing else on the card notices
//   2. with only one engine on, only that engine computes; with none, every job gets ST_ENGINE_FAULT
//   3. after a soft reset both work again, ENG_EN is kept, and KAT jobs score as always
// The waits between resets are arguments of a task, not a repeat's count (RyuSimAlt #1014).
class ss_mlkem_sys_engines_test extends ss_mlkem_sys_base_test;
  `uvm_component_utils(ss_mlkem_sys_engines_test)
  localparam int unsigned N_JOBS = 60, N_RESETS = 24;
  protected bit [31:0] tag = 32'hE000_0000;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // n random good jobs, posted as fast as the driver takes them. They needn't be answered yet.
  task jobs(int unsigned n);
    for (int unsigned i = 0; i < n; i++) begin
      ss_mlkem_raw_seq seq = ss_mlkem_raw_seq::type_id::create("job");
      bit [63:0]       w[$];
      ss_kat_op_e      op;
      case (env.host.urange(0, 2))
        0:       op = SS_KAT_KEYGEN;
        1:       op = SS_KAT_ENCAPS;
        default: op = SS_KAT_DECAPS;
      endcase
      good_packet(op, tag, w);
      tag++;
      seq.words = w;
      seq.start(env.sqr);
    end
  endtask

  // BAR0 belongs to the driver's pump: park it for the one register access. The engines run on.
  task poke(uvm_reg r, uvm_reg_data_t v);
    env.drv.hold();
    env.host.wr(r, v);
    env.drv.go();
  endtask

  task count(output uvm_reg_data_t j0, output uvm_reg_data_t j1);
    env.drv.wait_idle();
    env.drv.hold();
    env.host.rd(env.host.rm.eng_jobs[0], j0);
    env.host.rd(env.host.rm.eng_jobs[1], j1);
    env.drv.go();
  endtask

  virtual task body();
    ss_mlkem_smoke_seq seq = ss_mlkem_smoke_seq::type_id::create("seq");
    ss_dma_reg_block   rm  = env.host.rm;
    uvm_reg_data_t     a0, a1, b0, b1;
    int unsigned       f;
    env.drv.hold();
    env.host.expect_reg(rm.eng_count, 2, "two engines");
    env.host.expect_reg(rm.eng_en, 3, "both on after reset");
    env.host.expect_reg(rm.eng_status, 0, "neither busy nor off");
    env.drv.go();
    // 1
    env.sb.may_fault = 1'b1;
    fork
      jobs(N_JOBS);
      begin
        for (int unsigned i = 0; i < N_RESETS; i++) begin
          env.host.cycles(env.host.urange(3000, 20000));
          poke(rm.eng_reset, env.host.urange(1, 3));
        end
      end
    join
    count(a0, a1);
    ss_check(env.sb.n_done == env.sb.n_posted, "every job has one answer");
    ss_check(env.sb.n_fault >= N_RESETS / 4 && a0 + a1 >= N_JOBS / 4 && a0 + a1 + env.sb.n_fault == N_JOBS,
             $sformatf("%0d jobs: %0d and %0d computed, %0d met a reset", N_JOBS, a0, a1, env.sb.n_fault));
    `uvm_info("ENGINES", $sformatf("%0d jobs: %0d and %0d computed, %0d met a reset, %0d answers overtook an older job's",
                                   N_JOBS, a0, a1, env.sb.n_fault, env.sb.n_overtook), UVM_LOW)
    env.sb.may_fault = 1'b0;
    env.drv.hold();
    ss_check(req_vif.eng_resets >= N_RESETS, $sformatf("ss_cluster_rst_check saw %0d resets", req_vif.eng_resets));
    env.host.expect_reg(rm.eng_faults, 0, "a host's reset is no fault");
    env.host.expect_reg(rm.eng_status, 0, "neither engine is off");
    env.drv.go();
    // 2
    poke(rm.eng_en, 2);
    jobs(6);
    count(b0, b1);
    ss_check(b0 == a0 && b1 == a1 + 6, "with engine 1 alone on, it computed all six");
    env.sb.may_fault = 1'b1;
    f = env.sb.n_fault;
    poke(rm.eng_en, 0);
    jobs(4);
    count(a0, a1);
    ss_check(a0 == b0 && a1 == b1 && env.sb.n_fault == f + 4, "with none on, four jobs got ST_ENGINE_FAULT");
    env.sb.may_fault = 1'b0;
    // 3
    poke(rm.eng_en, 3);
    env.drv.wait_idle();
    env.drv.hold();
    env.host.init(5, 5);
    env.sb.jobs_restart();
    env.cyc.flush();
    env.host.expect_reg(rm.eng_en, 3, "ENG_EN outlives a soft reset");
    env.host.expect_reg(rm.eng_jobs[1], 0, "ENG_JOBS doesn't");
    env.drv.go();
    seq.start(env.sqr);
    drain(seq.n_sent);
  endtask
endclass

// mlkem-sys-nist-s<k>: the NIST cases of +kat_vectors, shard k of +kat_shards.
class ss_mlkem_sys_nist_test extends ss_mlkem_sys_base_test;
  `uvm_component_utils(ss_mlkem_sys_nist_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task body();
    ss_mlkem_nist_seq seq = ss_mlkem_nist_seq::type_id::create("seq");
    seq.from_plusargs();
    seq.start(env.sqr);
    drain(seq.n_sent);
  endtask
endclass
