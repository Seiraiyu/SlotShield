// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_keccak_uvm_pkg: the UVM KAT env for SsKeccakCore (design 1630, "The UVM KAT environment";
// plan ss 2.C Tasks 5-7). Built on ss 1.B's shared pieces: ss_uvm_pkg's base test and result
// contract, ss_kat_vec_pkg (the ML-KEM vector reader) and ss_kat_latency_check (record_kind).
//   ss_keccak_item        one Keccak job: mode, message words, output words wanted, expected output
//   ss_keccak_driver      command, message with gaps (+in_gap=<pct>), output with back-pressure
//                         (+out_bp=<pct>), then i_stop; an item with abort_at > 0 is abandoned there
//   ss_keccak_req_monitor what crossed i_cmd_* and i_in_*
//   ss_keccak_rsp_monitor what crossed o_out_*, and when; +dut_flip=<n> flips bit 0 of job n's first
//                         output word as reported (neg-keccak-uvm-flip)
//   ss_keccak_acvp_seq    every case of one SSKH file (2.A's ss_kat202_vec_pkg)
//   ss_keccak_mlkem_seq   every Keccak call the golden model makes on every case of one NIST
//                         ML-KEM-768 file, recorded by 2.A's tracer; golden ML-KEM checked against NIST
//   ss_keccak_rand_seq    random modes and lengths, with aborts mid-absorb and mid-squeeze
//   ss_keccak_scoreboard  DUT vs NIST or the recorded call, DUT vs golden sponge, golden vs NIST or
//                         recorded, the request on the wire vs what was sent, cycles vs the formula;
//                         every completed job's cycles go to ss_kat_latency_check::record_kind
// Tests (+UVM_TESTNAME=): ss_keccak_acvp_test, ss_keccak_mlkem_test, ss_keccak_rand_test,
// ss_keccak_none_test (sends nothing: neg-keccak-uvm-nocheck).
// Frontdoor only (CLAUDE.md, RyuSimAlt #750). Verification code: never ships. No package-scope
// variables (RyuSimAlt #812/#815).
`include "uvm_macros.svh"

package ss_keccak_uvm_pkg;
  import uvm_pkg::*;
  import ss_uvm_pkg::*;
  import ss_golden_pkg::*;
  import ss_kat202_vec_pkg::*;
  import ss_kat_vec_pkg::*;
  import ss_kat_pkg::*;
  import ssKeccakPkg::*;

  // 100_000_000 default units = 10M cycles of the 10-unit clock; the longest job (mlkem-decaps,
  // 936 calls) is about 0.2M cycles with gaps and back-pressure.
  localparam time SS_KECCAK_TIMEOUT = 100_000_000;

  function automatic string kmode_name(mode_e m);
    case (m)
      MODE_SHA3_256: return "SHA3-256";
      MODE_SHA3_512: return "SHA3-512";
      MODE_SHAKE128: return "SHAKE128";
      default:       return "SHAKE256";
    endcase
  endfunction

  // The cycle formula (SsKeccakCore's header; plan ss 2.B's plain bench, the same function).
  function automatic int unsigned kformula(mode_e m, int unsigned nw, int unsigned last_bytes, int unsigned ow);
    int unsigned rl = f_rate_lanes(m);
    int unsigned mb = 8 * (nw - 1) + last_bytes;
    int unsigned b  = (mb + 1 + 8 * rl - 1) / (8 * rl);
    int unsigned s  = (ow + rl - 1) / rl - 1;
    return 1 + nw + ((last_bytes == 8) ? 1 : 0) + 24 * b + ow + 24 * s;
  endfunction

  class ss_keccak_item extends uvm_sequence_item;
    `uvm_object_utils(ss_keccak_item)

    // The job, as the sequence asks for it.
    mode_e           mode;
    bit [63:0]       msg_w[$];        // every word is sent; the last carries last_bytes valid bytes
    int unsigned     last_bytes;      // 0..8
    int unsigned     out_words;       // words to take before i_stop
    int unsigned     out_last_bytes = 8;  // bytes of the last output word that count (NIST digests)
    int unsigned     abort_at;        // > 0: pulse i_stop in this cycle of the job instead (rand only)
    string           origin;          // "NIST SHA3-256 record 26 tcId=211 ...", "NIST decaps tcId=5 call 4/18: ..."

    // Expected output known without the golden sponge: NIST's digest, or the recorded call's output.
    bit              has_exp;
    string           exp_src = "NIST";
    bit [63:0]       exp_w[$];

    // Filled by the driver (abort) and the monitors.
    string           abort_phase;     // "absorb", "squeeze" or "permute", when abort_at > 0
    bit              aborted;
    bit [63:0]       out_w[$];
    longint unsigned t_cmd;           // the cycle the command was taken
    longint unsigned t_last;          // the cycle the last wanted word was taken
    longint unsigned stalls;          // cycles the bench caused between them

    function new(string name = "ss_keccak_item");
      super.new(name);
    endfunction

    function int unsigned msg_bytes();
      return 8 * (msg_w.size() - 1) + last_bytes;
    endfunction

    // The latency check's grouping: one shape, one cycle count (design 1630; plan ss 2.C decision 3).
    // The word count is in it because a whole-word message can end in a full or an empty last word.
    function string kind();
      return $sformatf("%s in=%0dB/%0dw out=%0dw", kmode_name(mode), msg_bytes(), msg_w.size(), out_words);
    endfunction

    virtual function string convert2string();
      return $sformatf("%s (%s)", kind(), origin);
    endfunction
  endclass

  typedef uvm_sequencer #(ss_keccak_item) ss_keccak_sequencer;

  class ss_keccak_driver extends uvm_driver #(ss_keccak_item);
    `uvm_component_utils(ss_keccak_driver)
    virtual ss_keccak_if vif;
    uvm_analysis_port #(ss_keccak_item) sent_ap;
    int unsigned gap_pct;
    int unsigned bp_pct;

    function new(string name, uvm_component parent);
      super.new(name, parent);
      sent_ap = new("sent_ap", this);
    endfunction

    virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual ss_keccak_if)::get(this, "", "vif", vif))
        `uvm_fatal("NOVIF", "ss_keccak_driver: no 'vif' in uvm_config_db")
      if (!$value$plusargs("in_gap=%d", gap_pct)) gap_pct = 0;
      if (!$value$plusargs("out_bp=%d", bp_pct))  bp_pct  = 0;
    endfunction

    // One job, at negedges, as 2.B's plain bench drives it.
    protected task drive(ss_keccak_item it);
      int unsigned sent = 0;
      int unsigned got  = 0;
      int unsigned cyc  = 1;
      int unsigned nw   = it.msg_w.size();
      bit          in_x;
      while (vif.cmd_ready !== 1'b1) @(negedge vif.clk);
      vif.cmd_valid = 1'b1;
      vif.cmd_mode  = 2'(it.mode);
      @(negedge vif.clk);
      vif.cmd_valid = 1'b0;
      while (got < it.out_words) begin
        cyc++;
        if (it.abort_at != 0 && cyc == it.abort_at) begin
          it.abort_phase = (vif.in_ready === 1'b1) ? "absorb" : ((vif.out_valid === 1'b1) ? "squeeze" : "permute");
          break;
        end
        if (sent < nw) begin
          if (!vif.in_valid) vif.in_valid = ($urandom_range(99, 0) >= gap_pct);
          vif.in_data  = it.msg_w[sent];
          vif.in_last  = (sent == nw - 1);
          vif.in_bytes = (sent == nw - 1) ? 4'(it.last_bytes) : 4'd8;
        end else
          vif.in_valid = 1'b0;
        vif.out_ready = ($urandom_range(99, 0) >= bp_pct);
        in_x = vif.in_valid && vif.in_ready;
        if (vif.out_valid && vif.out_ready) got++;
        if (cyc > 200_000) `uvm_fatal("KECCAK_HANG", $sformatf("%s: not finished within 200000 cycles", it.convert2string()))
        @(negedge vif.clk);
        if (in_x) begin
          sent++;
          vif.in_valid = 1'b0;
        end
      end
      vif.in_valid  = 1'b0;
      vif.out_ready = 1'b0;
      vif.stop      = 1'b1;
      @(negedge vif.clk);
      vif.stop = 1'b0;
    endtask

    virtual task run_phase(uvm_phase phase);
      vif.cmd_valid = 1'b0;
      vif.cmd_mode  = '0;
      vif.in_valid  = 1'b0;
      vif.in_data   = '0;
      vif.in_last   = 1'b0;
      vif.in_bytes  = '0;
      vif.out_ready = 1'b0;
      vif.stop      = 1'b0;
      wait (vif.rst_n === 1'b1);
      @(negedge vif.clk);
      forever begin
        seq_item_port.get_next_item(req);
        sent_ap.write(req);
        drive(req);
        seq_item_port.item_done();
      end
    endtask
  endclass

  // What crossed the request side: one item per job, closed when the bench pulses i_stop.
  class ss_keccak_req_monitor extends uvm_monitor;
    `uvm_component_utils(ss_keccak_req_monitor)
    virtual ss_keccak_if vif;
    uvm_analysis_port #(ss_keccak_item) ap;

    function new(string name, uvm_component parent);
      super.new(name, parent);
      ap = new("ap", this);
    endfunction

    virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual ss_keccak_if)::get(this, "", "vif", vif))
        `uvm_fatal("NOVIF", "ss_keccak_req_monitor: no 'vif' in uvm_config_db")
    endfunction

    virtual task run_phase(uvm_phase phase);
      ss_keccak_item t;
      forever begin
        @(negedge vif.clk);
        if (vif.rst_n !== 1'b1) continue;
        if (vif.cmd_fire === 1'b1) begin
          t = ss_keccak_item::type_id::create("req");
          t.mode = mode_e'(vif.cmd_fire_mode);
        end
        if (vif.in_fire === 1'b1 && t != null) begin
          t.msg_w.push_back(vif.in_fire_data);
          if (vif.in_fire_last === 1'b1) t.last_bytes = vif.in_fire_bytes;
        end
        if (vif.stop_q === 1'b1 && t != null) begin
          ap.write(t);
          t = null;
        end
      end
    endtask
  endclass

  // What came back, and when. cycles = t_last - t_cmd + 1, as SsKeccakCore's formula counts them.
  class ss_keccak_rsp_monitor extends uvm_monitor;
    `uvm_component_utils(ss_keccak_rsp_monitor)
    virtual ss_keccak_if vif;
    uvm_analysis_port #(ss_keccak_item) ap;
    int unsigned flip_job;   // +dut_flip=<n>: 1-based; 0 = none
    int unsigned n_jobs;

    function new(string name, uvm_component parent);
      super.new(name, parent);
      ap = new("ap", this);
    endfunction

    virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual ss_keccak_if)::get(this, "", "vif", vif))
        `uvm_fatal("NOVIF", "ss_keccak_rsp_monitor: no 'vif' in uvm_config_db")
      if (!$value$plusargs("dut_flip=%d", flip_job)) flip_job = 0;
    endfunction

    virtual task run_phase(uvm_phase phase);
      longint unsigned cyc = 0;
      ss_keccak_item   t;
      forever begin
        @(negedge vif.clk);
        cyc++;
        if (vif.rst_n !== 1'b1) continue;
        if (vif.cmd_fire === 1'b1) begin
          t = ss_keccak_item::type_id::create("rsp");
          t.t_cmd = cyc;
        end
        if (t == null) continue;
        if (vif.in_stall === 1'b1 || vif.out_stall === 1'b1) t.stalls++;
        if (vif.out_fire === 1'b1) begin
          t.out_w.push_back(vif.out_fire_data);
          t.t_last = cyc;
        end
        if (vif.stop_q === 1'b1) begin
          n_jobs++;
          if (n_jobs == flip_job && t.out_w.size() > 0) t.out_w[0][0] = ~t.out_w[0][0];
          ap.write(t);
          t = null;
        end
      end
    endtask
  endclass

  class ss_keccak_agent extends uvm_agent;
    `uvm_component_utils(ss_keccak_agent)
    ss_keccak_sequencer   sqr;
    ss_keccak_driver      drv;
    ss_keccak_req_monitor req_mon;
    ss_keccak_rsp_monitor rsp_mon;

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      sqr     = ss_keccak_sequencer::type_id::create("sqr", this);
      drv     = ss_keccak_driver::type_id::create("drv", this);
      req_mon = ss_keccak_req_monitor::type_id::create("req_mon", this);
      rsp_mon = ss_keccak_rsp_monitor::type_id::create("rsp_mon", this);
    endfunction

    virtual function void connect_phase(uvm_phase phase);
      drv.seq_item_port.connect(sqr.seq_item_export);
    endfunction
  endclass

  // Every case of one SSKH file: the message and NIST's digest (design 1630, "FIPS 202 vectors").
  class ss_keccak_acvp_seq extends uvm_sequence #(ss_keccak_item);
    `uvm_object_utils(ss_keccak_acvp_seq)
    string       path;
    mode_e       mode;
    int unsigned want_cases;
    int unsigned n_cases;   // cases in the file, for the test's case-count check
    int unsigned n_sent;

    function new(string name = "ss_keccak_acvp_seq");
      super.new(name);
    endfunction

    virtual task body();
      string       why = k202_load(path, int'(mode));
      int unsigned mb, ob, nw, ow;
      if (why != "") `uvm_fatal("KECCAK_VECTORS", why)
      n_cases = k202_cases;
      for (int unsigned r = 0; r < k202_cases; r++) begin
        req = ss_keccak_item::type_id::create($sformatf("acvp_%0d", r));
        mb = k202_msg_bytes(r);
        ob = k202_out_bytes(r);
        nw = (mb == 0) ? 1 : k202_words(mb);
        ow = k202_words(ob);
        req.mode = mode;
        if (mb == 0) req.msg_w.push_back(64'h0);
        else for (int unsigned k = 0; k < nw; k++) req.msg_w.push_back(k202_msg_word(r, k));
        req.last_bytes     = mb - 8 * (nw - 1);
        req.out_words      = ow;
        req.out_last_bytes = ob - 8 * (ow - 1);
        req.has_exp        = 1'b1;
        for (int unsigned k = 0; k < ow; k++) req.exp_w.push_back(k202_md_word(r, k));
        req.origin = $sformatf("NIST %s %s", kmode_name(mode), k202_origin(r));
        start_item(req);
        finish_item(req);
        n_sent++;
      end
    endtask
  endclass

  // Every Keccak call of every case of one NIST ML-KEM-768 file (design 1630, "What KAT-green means
  // for this core", part 2). Per case: arm 2.A's recorder, run the golden ML-KEM function, check its
  // result against NIST and its call count, then send every recorded call with its recorded output.
  class ss_keccak_mlkem_seq extends uvm_sequence #(ss_keccak_item);
    `uvm_object_utils(ss_keccak_mlkem_seq)
    string       path;
    int unsigned want_cases;
    int unsigned n_cases;
    int unsigned n_sent;
    int unsigned n_checks;   // golden ML-KEM vs NIST, and call counts; added to the test's checks

    function new(string name = "ss_keccak_mlkem_seq");
      super.new(name);
    endfunction

    protected function void chk(bit ok, string what);
      n_checks++;
      if (!ok) `uvm_error("KECCAK_GOLDEN", what)
    endfunction

    virtual task body();
      string         why = ss_kat_vec_pkg::load(path, 0);
      ss_kat_case_t  c;
      ss_keccak_item q[$];
      ek_t           ek;
      dk_t           dk;
      ct_t           ct;
      k_t            k;
      int            n, md, ib, ob, want_calls;
      string         fn;
      if (why != "") `uvm_fatal("KECCAK_VECTORS", why)
      n_cases = ss_kat_vec_pkg::cur_cases;
      for (int unsigned i = 0; i < ss_kat_vec_pkg::cur_cases; i++) begin
        c  = ss_kat_vec_pkg::get_case(i);
        fn = ss_kat_vec_pkg::op_name(c.op);
        ss_golden_trace_begin();
        case (c.op)
          SS_KAT_KEYGEN: begin
            ss_golden_mlkem768_keygen(c.d, c.z, ek, dk);
            want_calls = 17;   // G, 9 SampleNTT, 6 PRF, H(ek)
          end
          SS_KAT_ENCAPS: begin
            ss_golden_mlkem768_encaps(c.ek, c.m, ct, k);
            want_calls = 18;   // H(ek), G, 9 SampleNTT, 7 PRF
          end
          SS_KAT_DECAPS: begin
            ss_golden_mlkem768_decaps(c.dk, c.ct, k);
            want_calls = 18;   // G, J, 9 SampleNTT, 7 PRF
          end
          default: `uvm_fatal("KECCAK_VECTORS", $sformatf("%s: %s files have no Keccak replay here", path, fn))
        endcase
        n = ss_golden_trace_end();
        if (n < 0) `uvm_fatal("KECCAK_TRACE", $sformatf("trace overflow: NIST %s tcId=%0d", fn, c.tcid))
        case (c.op)
          SS_KAT_KEYGEN: begin
            chk(ek == c.ek, $sformatf("NIST keygen tcId=%0d: golden ek differs from NIST's", c.tcid));
            chk(dk == c.dk, $sformatf("NIST keygen tcId=%0d: golden dk differs from NIST's", c.tcid));
          end
          SS_KAT_ENCAPS: begin
            chk(ct == c.ct, $sformatf("NIST encaps tcId=%0d: golden c differs from NIST's", c.tcid));
            chk(k == c.k,   $sformatf("NIST encaps tcId=%0d: golden K differs from NIST's", c.tcid));
          end
          default:
            chk(k == c.k, $sformatf("NIST decaps tcId=%0d: golden K differs from NIST's", c.tcid));
        endcase
        chk(n == want_calls, $sformatf("NIST %s tcId=%0d: %0d Keccak calls recorded, expected %0d", fn, c.tcid, n, want_calls));
        // Read every record before sending: the scoreboard's golden sponge runs while items are in flight.
        q.delete();
        for (int r = 0; r < n; r++) begin
          ss_keccak_item it = ss_keccak_item::type_id::create($sformatf("%s_%0d_%0d", fn, c.tcid, r));
          int unsigned   nw, ow;
          bit [63:0]     w;
          ss_golden_trace_call(r, md, ib, ob);
          if (md < 0 || md > 3 || ib <= 0 || ob <= 0)
            `uvm_fatal("KECCAK_TRACE", $sformatf("NIST %s tcId=%0d call %0d: mode %0d, %0d bytes in, %0d out", fn, c.tcid, r + 1, md, ib, ob))
          nw = k202_words(ib);
          ow = k202_words(ob);
          it.mode = mode_e'(md);
          for (int kk = 0; kk < int'(nw); kk++) begin ss_golden_trace_in_word(r, kk, w);  it.msg_w.push_back(w); end
          for (int kk = 0; kk < int'(ow); kk++) begin ss_golden_trace_out_word(r, kk, w); it.exp_w.push_back(w); end
          it.last_bytes     = ib - 8 * (nw - 1);
          it.out_words      = ow;
          it.out_last_bytes = ob - 8 * (ow - 1);
          it.has_exp        = 1'b1;
          it.exp_src        = "the recorded call";
          it.origin = $sformatf("NIST %s tcId=%0d call %0d/%0d: %s in=%0dB out=%0dB", fn, c.tcid, r + 1, n,
                                kmode_name(it.mode), ib, ob);
          q.push_back(it);
        end
        foreach (q[j]) begin
          req = q[j];
          start_item(req);
          finish_item(req);
          n_sent++;
        end
      end
    endtask
  endclass

  // Random jobs (2.B's keccak-rand, in UVM): every mode, 0 .. 3 blocks + 8 bytes in (both last-word
  // forms for a whole-word length), 1 .. 4 blocks out; about one job in ten abandoned by i_stop at a
  // random cycle. Golden sponge only. The job after an abort must be right.
  class ss_keccak_rand_seq extends uvm_sequence #(ss_keccak_item);
    `uvm_object_utils(ss_keccak_rand_seq)
    int unsigned n_jobs = 400;
    int unsigned seed   = 1;
    int unsigned n_sent;

    function new(string name = "ss_keccak_rand_seq");
      super.new(name);
    endfunction

    virtual task body();
      int unsigned rl, mb, nw, lb, ow;
      mode_e       m;
      process::self().srandom(seed);
      for (int unsigned j = 0; j < n_jobs; j++) begin
        req = ss_keccak_item::type_id::create($sformatf("rand_%0d", j));
        m  = mode_e'($urandom_range(3, 0));
        rl = f_rate_lanes(m);
        mb = $urandom_range(3 * 8 * rl + 8, 0);
        if (mb == 0 || (mb % 8 == 0 && $urandom_range(1, 0) == 1)) begin
          nw = mb / 8 + 1;   // an empty last word
          lb = 0;
        end else begin
          nw = (mb + 7) / 8;
          lb = mb - 8 * (nw - 1);
        end
        for (int unsigned k = 0; k < nw; k++) req.msg_w.push_back({$urandom, $urandom});   // bytes past mb are junk
        ow = $urandom_range(4 * rl, 1);
        req.mode       = m;
        req.last_bytes = lb;
        req.out_words  = ow;
        if ($urandom_range(9, 0) == 0) req.abort_at = $urandom_range(kformula(m, nw, lb, ow), 2);
        req.origin = $sformatf("rand seed=%0d job=%0d", seed, j);
        start_item(req);
        finish_item(req);
        n_sent++;
      end
    endtask
  endclass

  class ss_keccak_scoreboard extends uvm_scoreboard;
    `uvm_component_utils(ss_keccak_scoreboard)
    uvm_tlm_analysis_fifo #(ss_keccak_item) sent_fifo;
    uvm_tlm_analysis_fifo #(ss_keccak_item) req_fifo;
    uvm_tlm_analysis_fifo #(ss_keccak_item) rsp_fifo;
    ss_kat_latency_check lat;    // set by the env
    int unsigned n_checks;
    int unsigned n_jobs;
    int unsigned n_expected;     // set by the test once its sequence has ended
    int unsigned n_abort_in;
    int unsigned n_abort_out;
    longint unsigned core_cycles;   // net cycles of every completed job (the KECCAK line)

    function new(string name, uvm_component parent);
      super.new(name, parent);
      sent_fifo = new("sent_fifo", this);
      req_fifo  = new("req_fifo", this);
      rsp_fifo  = new("rsp_fifo", this);
    endfunction

    virtual task run_phase(uvm_phase phase);
      ss_keccak_item s, q, r;
      forever begin
        rsp_fifo.get(r);
        req_fifo.get(q);
        sent_fifo.get(s);
        check_job(s, q, r);
        n_jobs++;
      end
    endtask

    protected function void chk(bit ok, string id, string what);
      n_checks++;
      if (!ok) `uvm_error(id, what)
    endfunction

    // Word-by-word, rather than == on two queues.
    protected function bit same_words(const ref bit [63:0] a[$], const ref bit [63:0] b[$]);
      if (a.size() != b.size()) return 1'b0;
      foreach (a[k]) if (a[k] != b[k]) return 1'b0;
      return 1'b1;
    endfunction

    // got vs want over n words, the last masked to last_bytes.
    protected function void words(string who, string what, const ref bit [63:0] got[$], const ref bit [63:0] want[$],
                                  input int unsigned n, input int unsigned last_bytes);
      int        bad = -1;
      bit [63:0] m;
      if (got.size() < n || want.size() < n) begin
        chk(1'b0, "KECCAK_MISMATCH", $sformatf("%s: %s: %0d and %0d words, expected %0d", who, what, got.size(), want.size(), n));
        return;
      end
      for (int unsigned k = 0; k < n && bad < 0; k++) begin
        m = (k == n - 1 && last_bytes < 8) ? (64'h1 << (8 * last_bytes)) - 64'h1 : '1;
        if (((got[k] ^ want[k]) & m) != 64'h0) bad = int'(k);
      end
      chk(bad < 0, "KECCAK_MISMATCH", $sformatf("%s: %s: first differing word %0d of %0d (got 'h%016h, expected 'h%016h)",
                                                who, what, bad, n, (bad < 0) ? 64'h0 : got[bad], (bad < 0) ? 64'h0 : want[bad]));
    endfunction

    // s: sent; q: the request as seen on the wire; r: the response.
    protected function void check_job(ss_keccak_item s, ss_keccak_item q, ss_keccak_item r);
      string       who = s.convert2string();
      bit [63:0]   gold[$];
      int          h;
      int unsigned nw = s.msg_w.size();
      int unsigned cyc, want_cyc;
      if (s.abort_at != 0 && s.abort_phase != "") begin
        // Abandoned: nothing to check but that the next job is right. Count where it was.
        if (s.abort_phase == "absorb")  n_abort_in++;
        if (s.abort_phase == "squeeze") n_abort_out++;
        return;
      end
      // The request on the wire is the one sent, so an agent bug can't pass as a DUT bug.
      chk(q.mode == s.mode && same_words(q.msg_w, s.msg_w) && q.last_bytes == s.last_bytes, "KECCAK_WIRE",
          $sformatf("%s: the request on the wire (%s, %0d words, last %0d bytes) is not the one sent",
                    who, kmode_name(q.mode), q.msg_w.size(), q.last_bytes));
      // The golden sponge on the words as they crossed the wire, fed exactly as the DUT is.
      h = ss_golden_sponge_new(int'(q.mode));
      if (h < 0) `uvm_fatal("GOLDEN", $sformatf("no golden sponge free: ss_golden_sponge_new returned %0d", h))
      for (int unsigned k = 0; k < q.msg_w.size(); k++)
        ss_golden_sponge_absorb(h, q.msg_w[k], (k == q.msg_w.size() - 1) ? int'(q.last_bytes) : 8);
      ss_golden_sponge_finish(h);
      for (int unsigned k = 0; k < s.out_words; k++) begin
        bit [63:0] w;
        ss_golden_sponge_squeeze(h, w);
        gold.push_back(w);
      end
      ss_golden_sponge_free(h);
      words(who, "DUT vs the golden sponge", r.out_w, gold, s.out_words, s.out_last_bytes);
      if (s.has_exp) begin
        words(who, {"DUT vs ", s.exp_src}, r.out_w, s.exp_w, s.out_words, s.out_last_bytes);
        words(who, {"golden sponge vs ", s.exp_src}, gold, s.exp_w, s.out_words, s.out_last_bytes);
      end
      // Exact latency: the cycles from the command to the last word taken, less the bench's stalls.
      cyc      = int'(r.t_last - r.t_cmd + 1 - r.stalls);
      want_cyc = kformula(s.mode, nw, s.last_bytes, s.out_words);
      chk(cyc == want_cyc, "KECCAK_LATENCY",
          $sformatf("%s: latency (cycles less bench stalls) vs the cycle formula: got %0d, expected %0d", who, cyc, want_cyc));
      lat.record_kind(s.kind(), cyc, who);
      core_cycles += cyc;
    endfunction

    // Not a counted check: a test that sends nothing must still end "made no checks".
    virtual function void check_phase(uvm_phase phase);
      if (n_jobs != n_expected || !sent_fifo.is_empty() || !req_fifo.is_empty() || !rsp_fifo.is_empty())
        `uvm_error("SB_COUNT", $sformatf("checked %0d of %0d jobs; left over: %0d sent, %0d requests, %0d responses",
                                         n_jobs, n_expected, sent_fifo.used(), req_fifo.used(), rsp_fifo.used()))
    endfunction
  endclass

  class ss_keccak_env extends uvm_env;
    `uvm_component_utils(ss_keccak_env)
    ss_keccak_agent      agent;
    ss_keccak_scoreboard sb;
    ss_kat_latency_check lat;

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      agent = ss_keccak_agent::type_id::create("agent", this);
      sb    = ss_keccak_scoreboard::type_id::create("sb", this);
      lat   = ss_kat_latency_check::type_id::create("lat", this);
    endfunction

    virtual function void connect_phase(uvm_phase phase);
      agent.drv.sent_ap.connect(sb.sent_fifo.analysis_export);
      agent.req_mon.ap.connect(sb.req_fifo.analysis_export);
      agent.rsp_mon.ap.connect(sb.rsp_fifo.analysis_export);
      sb.lat = lat;
    endfunction
  endclass

  class ss_keccak_base_test extends ss_base_test;
    `uvm_component_utils(ss_keccak_base_test)
    ss_keccak_env env;
    int unsigned  seq_checks;   // checks a sequence made (golden ML-KEM vs NIST)

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      uvm_root::get().set_timeout(SS_KECCAK_TIMEOUT, 1);
      env = ss_keccak_env::type_id::create("env", this);
    endfunction

    virtual function int unsigned extra_checks();
      return env.sb.n_checks + env.lat.n_checks + seq_checks;
    endfunction

    // A subclass runs its sequence and sets env.sb.n_expected.
    virtual task run_jobs();
    endtask

    virtual task run_phase(uvm_phase phase);
      phase.raise_objection(this);
      ss_kat_require_golden();
      run_jobs();
      wait (env.sb.n_jobs == env.sb.n_expected);
      phase.drop_objection(this);
    endtask

    virtual function void report_phase(uvm_phase phase);
      super.report_phase(phase);
      $display("KECCAK jobs=%0d core_cycles=%0d", env.sb.n_jobs, env.sb.core_cycles);
    endfunction
  endclass

  // +vectors=<SSKH file> +cases=<n> +keccak_mode=sha3_256|sha3_512|shake128|shake256
  class ss_keccak_acvp_test extends ss_keccak_base_test;
    `uvm_component_utils(ss_keccak_acvp_test)

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    virtual task run_jobs();
      ss_keccak_acvp_seq seq = ss_keccak_acvp_seq::type_id::create("seq");
      string m;
      if (!$value$plusargs("vectors=%s", seq.path))     `uvm_fatal("KECCAK_ARGS", "no +vectors=<file>")
      if (!$value$plusargs("cases=%d", seq.want_cases)) `uvm_fatal("KECCAK_ARGS", "no +cases=<n>")
      if (!$value$plusargs("keccak_mode=%s", m))        `uvm_fatal("KECCAK_ARGS", "no +keccak_mode=<mode>")
      case (m)
        "sha3_256": seq.mode = MODE_SHA3_256;
        "sha3_512": seq.mode = MODE_SHA3_512;
        "shake128": seq.mode = MODE_SHAKE128;
        "shake256": seq.mode = MODE_SHAKE256;
        default:    `uvm_fatal("KECCAK_ARGS", $sformatf("unknown +keccak_mode=%s", m))
      endcase
      seq.start(env.agent.sqr);
      ss_check(seq.n_cases == seq.want_cases,
               $sformatf("case count: %s has %0d, +cases says %0d (VENDOR.md)", seq.path, seq.n_cases, seq.want_cases));
      env.sb.n_expected = seq.n_sent;
    endtask
  endclass

  // +kat_vectors=<one ML-KEM-768 keygen, encaps or decaps file> +kat_cases=<n>
  class ss_keccak_mlkem_test extends ss_keccak_base_test;
    `uvm_component_utils(ss_keccak_mlkem_test)

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    virtual task run_jobs();
      ss_keccak_mlkem_seq seq = ss_keccak_mlkem_seq::type_id::create("seq");
      if (!$value$plusargs("kat_vectors=%s", seq.path))     `uvm_fatal("KECCAK_ARGS", "no +kat_vectors=<file>")
      if (!$value$plusargs("kat_cases=%d", seq.want_cases)) `uvm_fatal("KECCAK_ARGS", "no +kat_cases=<n>")
      seq.start(env.agent.sqr);
      ss_check(seq.n_cases == seq.want_cases,
               $sformatf("case count: %s has %0d, +kat_cases says %0d (VENDOR.md)", seq.path, seq.n_cases, seq.want_cases));
      seq_checks = seq.n_checks;
      env.sb.n_expected = seq.n_sent;
    endtask
  endclass

  // +jobs=<n> (default 400) +seed=<n>; gaps and back-pressure come from +in_gap/+out_bp.
  class ss_keccak_rand_test extends ss_keccak_base_test;
    `uvm_component_utils(ss_keccak_rand_test)

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    virtual task run_jobs();
      ss_keccak_rand_seq seq = ss_keccak_rand_seq::type_id::create("seq");
      int unsigned n;
      if ($value$plusargs("jobs=%d", n)) seq.n_jobs = n;
      seq.seed = ss_tb_pkg::tb_seed;
      seq.start(env.agent.sqr);
      env.sb.n_expected = seq.n_sent;
    endtask

    virtual function void check_phase(uvm_phase phase);
      super.check_phase(phase);
      ss_check(env.sb.n_abort_in > 0 && env.sb.n_abort_out > 0,
               $sformatf("aborts happened both mid-absorb (%0d) and mid-squeeze (%0d)", env.sb.n_abort_in, env.sb.n_abort_out));
    endfunction
  endclass

  // Sends nothing: neg-keccak-uvm-nocheck must end "made no checks".
  class ss_keccak_none_test extends ss_keccak_base_test;
    `uvm_component_utils(ss_keccak_none_test)

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    virtual task run_jobs();
      env.sb.n_expected = 0;
    endtask
  endclass

endpackage
