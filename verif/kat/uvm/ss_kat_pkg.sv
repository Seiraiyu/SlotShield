// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_kat_pkg: the DUT-independent UVM KAT environment (design 1595, "The UVM KAT
// environment"; ss 1.B). A DUT's agent turns its ports into ss_kat_items at three
// analysis ports (what was sent, what crossed the request side, what came back),
// and this package does the rest:
//   ss_kat_item           one job: op, inputs, expected outputs, DUT outputs, cycle stamps
//   ss_kat_nist_seq       every case of one or more NIST vector files (ss_kat_vec_pkg)
//   ss_kat_rand_seq       +kat_rand=N seeded jobs: keygen -> encaps -> decaps -> tampered decaps
//   ss_kat_scoreboard     DUT vs NIST, DUT vs golden model, golden model vs NIST, every one counted
//   ss_kat_latency_check  every job of a kind takes the same cycles; tampered decaps = decaps;
//                         record_kind() for non-KAT kinds, public-data exclusions (SlotShield #20)
// Frontdoor only (CLAUDE.md, RyuSimAlt #750). Verification code: never ships.
`include "uvm_macros.svh"

package ss_kat_pkg;
  import uvm_pkg::*;
  import ss_golden_pkg::*;
  import ss_kat_vec_pkg::*;

  typedef bit [8*SS_SEED_BYTES-1:0] seed_t;
  typedef bit [8*SS_EK_BYTES-1:0]   ek_t;
  typedef bit [8*SS_DK_BYTES-1:0]   dk_t;
  typedef bit [8*SS_CT_BYTES-1:0]   ct_t;
  typedef bit [8*SS_K_BYTES-1:0]    k_t;

  // "a:b:c" (a plusarg value) -> its non-empty parts. ':' and not ',' because ci/run's TOML
  // reader doesn't allow commas inside strings (ci/lib/toml.sh), and no /src path holds a ':'.
  function automatic void split_list(string s, ref string parts[$]);
    int from = 0;
    parts.delete();
    for (int i = 0; i <= s.len(); i++)
      if (i == s.len() || s[i] == ":") begin
        if (i > from) parts.push_back(s.substr(from, i - 1));
        from = i + 1;
      end
  endfunction

  // A test's precondition: the golden model is linked and computes SHA3-256 right.
  function automatic void ss_kat_require_golden();
    int sel = ss_golden_selftest();
    if (sel == 0) `uvm_fatal("GOLDEN", "golden model not linked: ss_golden_selftest() returned 0")
    if (sel != SS_GOLDEN_MAGIC)
      `uvm_fatal("GOLDEN", $sformatf("golden model self-test failed (returned 'h%08h)", sel))
  endfunction

  class ss_kat_item extends uvm_sequence_item;
    `uvm_object_utils(ss_kat_item)

    // The job.
    ss_kat_op_e op;
    bit         tampered;    // decaps on a ciphertext with one bit flipped (ss_kat_rand_seq)
    string      origin;      // "NIST keygen tcId=26 tgId=2 rev=0", "rand seed=1 job=7 ..."
    seed_t      d, z, m;     // inputs, FIPS 203 names; only the op's own are meaningful
    ek_t        ek;
    dk_t        dk;
    ct_t        ct;

    // Expected outputs known without the golden model: NIST's, or (random decaps) encaps' K.
    bit         has_exp;
    string      exp_src = "NIST";
    ek_t        exp_ek;
    dk_t        exp_dk;
    ct_t        exp_ct;
    k_t         exp_k;
    bit         exp_ok;      // ek/dk checks: expected to pass
    bit         has_k_not;   // tampered decaps: the DUT's K must differ from k_not (the honest K)
    k_t         k_not;

    // What the DUT returned (filled by the agent's response monitor).
    ek_t        out_ek;
    dk_t        out_dk;
    ct_t        out_ct;
    k_t         out_k;
    bit         out_ok;

    // Cycle stamps from the agent's monitors (same clock, both counting from time 0).
    longint unsigned t_req_done;   // the cycle the last request byte was taken
    longint unsigned t_rsp_done;   // the cycle the last response byte was taken
    longint unsigned rsp_stalls;   // cycles the response was offered and the bench held it
    longint unsigned public_cycles; // cycles the DUT spent on public-data work (e.g. SampleNTT on rho),
                                    // excluded from the latency check (SlotShield #20, route A); the stub leaves 0

    function new(string name = "ss_kat_item");
      super.new(name);
    endfunction

    // The latency check's grouping (plan ss 1.B, decision 4).
    function string kind();
      if (op == SS_KAT_DECAPS && tampered) return "decaps-tampered";
      return op_name(op);
    endfunction

    virtual function string convert2string();
      return $sformatf("%s job (%s)", kind(), origin);
    endfunction

    // Same op and same values in the fields that op reads.
    function bit same_inputs(ss_kat_item o);
      if (o.op != op) return 0;
      case (op)
        SS_KAT_KEYGEN:  return o.d == d && o.z == z;
        SS_KAT_ENCAPS:  return o.ek == ek && o.m == m;
        SS_KAT_DECAPS:  return o.dk == dk && o.ct == ct;
        SS_KAT_EKCHECK: return o.ek == ek;
        default:        return o.dk == dk;
      endcase
    endfunction
  endclass

  typedef uvm_sequencer #(ss_kat_item) ss_kat_sequencer;

  // Every case of each file in `files`; want_cases[i] is files[i]'s count from VENDOR.md.
  class ss_kat_nist_seq extends uvm_sequence #(ss_kat_item);
    `uvm_object_utils(ss_kat_nist_seq)
    string       files[$];
    int unsigned want_cases[$];
    int unsigned n_sent;

    function new(string name = "ss_kat_nist_seq");
      super.new(name);
    endfunction

    virtual task body();
      if (files.size() == 0 || files.size() != want_cases.size())
        `uvm_fatal("KAT_ARGS", $sformatf("%0d vector files but %0d case counts", files.size(), want_cases.size()))
      foreach (files[f]) begin
        string why = load(files[f], 0);
        if (why != "") `uvm_fatal("KAT_VECTORS", why)
        if (cur_cases != want_cases[f])
          `uvm_error("KAT_CASES", $sformatf("case count: %s has %0d, +kat_cases says %0d (VENDOR.md)",
                                            files[f], cur_cases, want_cases[f]))
        `uvm_info("KAT_FILE", $sformatf("%s: %0d %s cases", files[f], cur_cases, op_name(cur_op)), UVM_LOW)
        for (int unsigned i = 0; i < cur_cases; i++) begin
          ss_kat_case_t c = get_case(i);
          req = ss_kat_item::type_id::create($sformatf("nist_%s_%0d", op_name(c.op), c.tcid));
          req.op      = c.op;
          req.origin  = $sformatf("NIST %s tcId=%0d tgId=%0d rev=%0d", op_name(c.op), c.tcid, c.tgid, c.revision);
          req.d  = c.d;  req.z  = c.z;  req.m  = c.m;
          req.ek = c.ek; req.dk = c.dk; req.ct = c.ct;
          req.has_exp = 1'b1;
          case (c.op)
            SS_KAT_KEYGEN: begin req.exp_ek = c.ek; req.exp_dk = c.dk; end
            SS_KAT_ENCAPS: begin req.exp_ct = c.ct; req.exp_k  = c.k;  end
            SS_KAT_DECAPS: req.exp_k  = c.k;
            default:       req.exp_ok = c.flag;
          endcase
          start_item(req);
          finish_item(req);
          n_sent++;
        end
      end
    endtask
  endclass

  // n_jobs seeded random jobs, in whole chains of four (plan ss 1.B, decision 5).
  class ss_kat_rand_seq extends uvm_sequence #(ss_kat_item);
    `uvm_object_utils(ss_kat_rand_seq)
    int unsigned n_jobs = 200;
    int unsigned seed   = 1;
    int unsigned n_sent;

    function new(string name = "ss_kat_rand_seq");
      super.new(name);
    endfunction

    local function seed_t rand_bytes32();
      seed_t r;
      for (int i = 0; i < 8; i++) r[32*i +: 32] = $urandom;
      return r;
    endfunction

    local function ss_kat_item make(ss_kat_op_e op, int unsigned j);
      ss_kat_item it = ss_kat_item::type_id::create($sformatf("rand_%0d", j));
      it.op     = op;
      it.origin = $sformatf("rand seed=%0d job=%0d", seed, j);
      return it;
    endfunction

    local task send(ss_kat_item it);
      start_item(it);
      finish_item(it);
      n_sent++;
    endtask

    virtual task body();
      int unsigned sig = 0;
      process::self().srandom(seed);
      for (int unsigned j = 0; j + 4 <= n_jobs; j += 4) begin
        ss_kat_item  kg, en, de, dt;
        ek_t         ek;
        dk_t         dk;
        ct_t         ct, ct_bad;
        k_t          k;
        int unsigned flip = $urandom_range(8*SS_CT_BYTES - 1);
        kg = make(SS_KAT_KEYGEN, j);
        kg.d = rand_bytes32();
        kg.z = rand_bytes32();
        ss_golden_mlkem768_keygen(kg.d, kg.z, ek, dk);
        en = make(SS_KAT_ENCAPS, j + 1);
        en.ek = ek;
        en.m  = rand_bytes32();
        ss_golden_mlkem768_encaps(en.ek, en.m, ct, k);
        de = make(SS_KAT_DECAPS, j + 2);
        de.dk = dk;
        de.ct = ct;
        de.has_exp = 1'b1;
        de.exp_src = "encaps K";
        de.exp_k   = k;
        ct_bad = ct;
        ct_bad[flip] = ~ct_bad[flip];
        dt = make(SS_KAT_DECAPS, j + 3);
        dt.tampered  = 1'b1;
        dt.origin    = $sformatf("%s, ciphertext bit %0d flipped", dt.origin, flip);
        dt.dk        = dk;
        dt.ct        = ct_bad;
        dt.has_k_not = 1'b1;
        dt.k_not     = k;
        send(kg); send(en); send(de); send(dt);
        sig = (sig * 31) ^ kg.d[31:0] ^ flip;
      end
      // A re-run with the same +seed must print the same line (Task 18's determinism check).
      `uvm_info("SEQ_SIG", $sformatf("jobs=%0d seed=%0d sig='h%08h", n_sent, seed, sig), UVM_LOW)
    endtask
  endclass

  // How the latency check treats a kind (SlotShield #20, route B).
  typedef enum {SS_LAT_EQUAL, SS_LAT_REPORT_ONLY} ss_lat_policy_e;

  // Fails in report_phase unless every job of a kind took the same cycles (design 1595).
  // UVM runs report_phase bottom-up, so its errors are counted before ss_base_test's.
  //   record_kind(kind, cycles, what)  the primitive: any string kind (ss 3.C's NTT, INTT, ...)
  //   record(item, cycles)             a KAT job: kind from item.kind(), minus item.public_cycles
  //   set_policy(kind, p)              SS_LAT_EQUAL (default) or SS_LAT_REPORT_ONLY, for a kind whose
  //                                    time legitimately depends on public data only
  // Whatever is excluded (public cycles, report-only kinds) is printed, so a reviewer sees it.
  class ss_kat_latency_check extends uvm_component;
    `uvm_component_utils(ss_kat_latency_check)
    int unsigned n_checks;
    // kind -> latency in cycles -> the first job seen with it
    protected string           jobs[string][longint unsigned];
    protected ss_lat_policy_e  policy[string];
    protected longint unsigned public_total[string];
    protected int unsigned     public_jobs[string];

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    function void set_policy(string kind, ss_lat_policy_e p);
      policy[kind] = p;
    endfunction

    function void record_kind(string kind, longint unsigned cycles, string what);
      if (!jobs.exists(kind) || !jobs[kind].exists(cycles)) jobs[kind][cycles] = what;
    endfunction

    function void record(ss_kat_item it, longint unsigned cycles);
      string k = it.kind();
      if (it.public_cycles != 0) begin
        if (!public_total.exists(k)) begin public_total[k] = 0; public_jobs[k] = 0; end
        public_total[k] += it.public_cycles;
        public_jobs[k]++;
      end
      record_kind(k, cycles - it.public_cycles, it.convert2string());
    endfunction

    protected function bit is_equal_kind(string k);
      return !policy.exists(k) || policy[k] == SS_LAT_EQUAL;
    endfunction

    // A copy, because foreach takes an array name, not a select (IEEE 1800-2017 12.7.3).
    protected function string spread(string k);
      string m[longint unsigned] = jobs[k];
      string s = "";
      foreach (m[c]) s = {s, $sformatf(" %0d cycles (e.g. %s);", c, m[c])};
      return s;
    endfunction

    virtual function void report_phase(uvm_phase phase);
      longint unsigned a, b;
      foreach (public_total[k])
        `uvm_info("LATENCY", $sformatf("%s: %0d public-data cycles excluded over %0d jobs", k, public_total[k], public_jobs[k]), UVM_LOW)
      foreach (jobs[k]) begin
        if (!is_equal_kind(k)) begin
          `uvm_info("LATENCY", $sformatf("%s: report only, not checked:%s", k, spread(k)), UVM_LOW)
          continue;
        end
        n_checks++;
        if (jobs[k].num() != 1)
          `uvm_error("LATENCY", $sformatf("%s jobs took %0d different latencies:%s", k, jobs[k].num(), spread(k)))
        else begin
          void'(jobs[k].first(a));
          `uvm_info("LATENCY", $sformatf("%s: every job took %0d cycles", k, a), UVM_LOW)
        end
      end
      // Implicit rejection must not be visible in timing.
      if (jobs.exists("decaps") && jobs.exists("decaps-tampered") &&
          is_equal_kind("decaps") && is_equal_kind("decaps-tampered")) begin
        n_checks++;
        void'(jobs["decaps"].first(a));
        void'(jobs["decaps-tampered"].first(b));
        if (jobs["decaps"].num() != 1 || jobs["decaps-tampered"].num() != 1 || a != b)
          `uvm_error("LATENCY", $sformatf("decaps on a tampered ciphertext differs from decaps:%s versus%s",
                                          spread("decaps"), spread("decaps-tampered")))
      end
    endfunction
  endclass

  class ss_kat_scoreboard extends uvm_scoreboard;
    `uvm_component_utils(ss_kat_scoreboard)
    uvm_tlm_analysis_fifo #(ss_kat_item) sent_fifo;  // what the sequence asked for (the driver)
    uvm_tlm_analysis_fifo #(ss_kat_item) req_fifo;   // what crossed the request side (a monitor)
    uvm_tlm_analysis_fifo #(ss_kat_item) rsp_fifo;   // what the DUT answered (a monitor)
    ss_kat_latency_check lat;                        // set by the env
    int unsigned n_checks;
    int unsigned n_jobs;
    int unsigned n_expected;                         // set by the test once its sequence has ended

    function new(string name, uvm_component parent);
      super.new(name, parent);
      sent_fifo = new("sent_fifo", this);
      req_fifo  = new("req_fifo", this);
      rsp_fifo  = new("rsp_fifo", this);
    endfunction

    virtual task run_phase(uvm_phase phase);
      ss_kat_item s, q, r;
      forever begin
        rsp_fifo.get(r);
        req_fifo.get(q);
        sent_fifo.get(s);
        check_job(s, q, r);
        n_jobs++;
      end
    endtask

    // One counted comparison of two n-byte fields.
    protected function void one(string who, string what, field_t got, field_t exp, int unsigned n);
      int d = first_diff(got, exp, n);
      n_checks++;
      if (d >= 0)
        `uvm_error("KAT_MISMATCH", $sformatf("%s: %s: first differing byte %0d of %0d (got 'h%02h, expected 'h%02h)",
                                             who, what, d, n, got[8*d +: 8], exp[8*d +: 8]))
    endfunction

    // The design's three comparisons for one output field.
    protected function void three(ss_kat_item s, string f, int unsigned n, field_t dut, field_t gold, field_t exp);
      string who = s.convert2string();
      one(who, {f, ": DUT vs golden model"}, dut, gold, n);
      if (s.has_exp) begin
        one(who, {f, ": DUT vs ", s.exp_src}, dut, exp, n);
        one(who, {f, ": golden model vs ", s.exp_src}, gold, exp, n);
      end
    endfunction

    // s: sent; q: the request as seen; r: the response.
    protected function void check_job(ss_kat_item s, ss_kat_item q, ss_kat_item r);
      ek_t g_ek;
      dk_t g_dk;
      ct_t g_ct;
      k_t  g_k;
      bit  g_ok;
      n_checks++;
      if (!q.same_inputs(s))
        `uvm_error("KAT_WIRE", $sformatf("%s: the request on the wire (%s) is not the one sent", s.convert2string(), op_name(q.op)))
      if (r.op != s.op)
        `uvm_error("KAT_WIRE", $sformatf("%s: the response is for op %s", s.convert2string(), op_name(r.op)))
      case (s.op)
        SS_KAT_KEYGEN: begin
          ss_golden_mlkem768_keygen(q.d, q.z, g_ek, g_dk);
          three(s, "ek", SS_EK_BYTES, field_t'(r.out_ek), field_t'(g_ek), field_t'(s.exp_ek));
          three(s, "dk", SS_DK_BYTES, field_t'(r.out_dk), field_t'(g_dk), field_t'(s.exp_dk));
        end
        SS_KAT_ENCAPS: begin
          ss_golden_mlkem768_encaps(q.ek, q.m, g_ct, g_k);
          three(s, "c", SS_CT_BYTES, field_t'(r.out_ct), field_t'(g_ct), field_t'(s.exp_ct));
          three(s, "k", SS_K_BYTES,  field_t'(r.out_k),  field_t'(g_k),  field_t'(s.exp_k));
        end
        SS_KAT_DECAPS: begin
          ss_golden_mlkem768_decaps(q.dk, q.ct, g_k);
          three(s, "k", SS_K_BYTES, field_t'(r.out_k), field_t'(g_k), field_t'(s.exp_k));
          if (s.has_k_not) begin
            n_checks++;
            if (r.out_k == s.k_not)
              `uvm_error("KAT_REJECT", $sformatf("%s: K equals the honest K: implicit rejection did not happen", s.convert2string()))
          end
        end
        SS_KAT_EKCHECK: begin
          g_ok = ss_golden_mlkem768_ek_check(q.ek) != 0;
          three(s, "verdict", 1, field_t'(r.out_ok), field_t'(g_ok), field_t'(s.exp_ok));
        end
        default: begin
          g_ok = ss_golden_mlkem768_dk_check(q.dk) != 0;
          three(s, "verdict", 1, field_t'(r.out_ok), field_t'(g_ok), field_t'(s.exp_ok));
        end
      endcase
      s.public_cycles = r.public_cycles;   // reported by the DUT side; 0 for the stub
      lat.record(s, r.t_rsp_done - q.t_req_done - r.rsp_stalls);
    endfunction

    // Not a counted check: a test that sends nothing must still end "made no checks".
    virtual function void check_phase(uvm_phase phase);
      if (n_jobs != n_expected || !sent_fifo.is_empty() || !req_fifo.is_empty() || !rsp_fifo.is_empty())
        `uvm_error("SB_COUNT", $sformatf("checked %0d of %0d jobs; left over: %0d sent, %0d requests, %0d responses",
                                         n_jobs, n_expected, sent_fifo.used(), req_fifo.used(), rsp_fifo.used()))
    endfunction
  endclass

endpackage
