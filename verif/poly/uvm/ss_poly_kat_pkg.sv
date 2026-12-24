// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_poly_kat_pkg: the UVM poly KAT env (design 1629, "UVM KAT-green"; plan ss 3.C Phase 7).
// Every polynomial operation that ML-KEM-768 performs on a NIST test case (ss_kat_vec_pkg) is
// traced from the golden model (ss_golden_ptrace_*, 3.C.0) and replayed into the ss 3 unit that
// does it, frontdoor only (CLAUDE.md, RyuSimAlt #750):
//   ss_poly_item        one traced op (ss_poly_tb_pkg::ptrace_t), what crossed the unit's
//                       ports, what it answered, its cycles and writes
//   ss_poly_jobs        the traced ops of a run, one queue per unit
//   ss_poly_driver      loads the input banks (or feeds the XOF stream), starts, reads the result back
//   ss_poly_req_monitor what was loaded, the op started and the XOF beats taken
//   ss_poly_rsp_monitor cycles start -> done, result-bank writes, the result read back
//   ss_poly_scoreboard  per unit: wire, trace vs fresh golden call, DUT vs trace, range, writes,
//                       exact latency; and every op's cycles to ss_kat_pkg's latency check
//   tests               ss_poly_nist_test (+kat_vectors, +kat_cases), ss_poly_rand_test (+poly_rand)
//                       both take +poly_kinds=<kind>[:<kind>...] (default: all)
// Negatives (bench side, plan Task 15): +poly_flip=<n> flips bit 0 of the n-th result a unit
// returns (from 0, per unit); +poly_leak=<n> adds one cycle to the n-th op's measured latency.
// One package file, as ss_kat_pkg is (ss 1.B's precedent). Drivers and monitors work at negedges;
// no time units are declared. Verification code: never ships.
`include "uvm_macros.svh"

package ss_poly_kat_pkg;
  import uvm_pkg::*;
  import ss_uvm_pkg::*;
  import ss_golden_pkg::*;
  import ss_kat_vec_pkg::*;
  import ss_kat_pkg::*;
  import ss_poly_tb_pkg::*;
  import ssPolyPkg::*;

  // 100_000_000 default units = 10M cycles of the 10-unit clock (plan ss 3.C decision 12).
  localparam time SS_POLY_TIMEOUT = 100_000_000;

  // The units, in the env's agent order.
  typedef enum int {SS_PU_NTT = 0, SS_PU_BASEMUL, SS_PU_ELEM, SS_PU_CBD, SS_PU_SAMPLE_NTT, SS_PU_N} ss_poly_unit_e;

  function automatic string unit_name(int u);
    case (u)
      SS_PU_NTT:     return "ntt";
      SS_PU_BASEMUL: return "basemul";
      SS_PU_ELEM:    return "elem";
      SS_PU_CBD:     return "cbd";
      default:       return "sample_ntt";
    endcase
  endfunction

  function automatic int unit_of(int kind);
    case (kind)
      SS_PT_NTT, SS_PT_INTT:              return SS_PU_NTT;
      SS_PT_BASEMUL, SS_PT_BASEMUL_ACC:   return SS_PU_BASEMUL;
      SS_PT_CBD:                          return SS_PU_CBD;
      SS_PT_SAMPLE_NTT:                   return SS_PU_SAMPLE_NTT;
      default:                            return SS_PU_ELEM;
    endcase
  endfunction

  function automatic bit uses_banks(int kind);
    return kind != SS_PT_CBD && kind != SS_PT_SAMPLE_NTT;
  endfunction

  // The unit's op code for a record: i_inv, i_acc, or the elem_op_e.
  function automatic bit [3:0] op_of(ptrace_t r);
    case (r.kind)
      SS_PT_INTT, SS_PT_BASEMUL_ACC: return 4'd1;
      SS_PT_ADD:        return 4'(ELEM_ADD);
      SS_PT_SUB:        return 4'(ELEM_SUB);
      SS_PT_COMPRESS:   return r.d == 1 ? 4'(ELEM_COMP1) : (r.d == 4 ? 4'(ELEM_COMP4) : 4'(ELEM_COMP10));
      SS_PT_DECOMPRESS: return r.d == 1 ? 4'(ELEM_DECOMP1) : (r.d == 4 ? 4'(ELEM_DECOMP4) : 4'(ELEM_DECOMP10));
      default:          return 4'd0;
    endcase
  endfunction

  // The latency check's kind. Ops traced from a tampered decaps share their kind with the honest
  // ones, so implicit rejection showing in timing reads as two latencies (plan decision 14).
  function automatic string kind_name(ptrace_t r);
    case (r.kind)
      SS_PT_NTT:         return "ntt";
      SS_PT_INTT:        return "intt";
      SS_PT_BASEMUL:     return "basemul";
      SS_PT_BASEMUL_ACC: return "basemul-acc";
      SS_PT_ADD:         return "elem-add";
      SS_PT_SUB:         return "elem-sub";
      SS_PT_COMPRESS:    return $sformatf("elem-comp%0d", r.d);
      SS_PT_DECOMPRESS:  return $sformatf("elem-decomp%0d", r.d);
      SS_PT_CBD:         return "cbd";
      SS_PT_SAMPLE_NTT:  return "sample-ntt";
      default:           return "unknown";
    endcase
  endfunction

  // +poly_kinds names -> SS_PT_* bit mask; 0 for an unknown name.
  function automatic int unsigned kind_bits(string n);
    case (n)
      "ntt":         return 32'd1 << SS_PT_NTT;
      "intt":        return 32'd1 << SS_PT_INTT;
      "basemul":     return 32'd1 << SS_PT_BASEMUL;
      "basemul-acc": return 32'd1 << SS_PT_BASEMUL_ACC;
      "add":         return 32'd1 << SS_PT_ADD;
      "sub":         return 32'd1 << SS_PT_SUB;
      "compress":    return 32'd1 << SS_PT_COMPRESS;
      "decompress":  return 32'd1 << SS_PT_DECOMPRESS;
      "cbd":         return 32'd1 << SS_PT_CBD;
      "sample-ntt":  return 32'd1 << SS_PT_SAMPLE_NTT;
      "all":         return (32'd1 << SS_PT_KINDS) - 1;
      default:       return 0;
    endcase
  endfunction

  // Exact cycles start -> done (ssPolyPkg); SampleNTT's depend on the public bytes it used.
  function automatic longint unsigned exp_cycles(ptrace_t r);
    case (r.kind)
      SS_PT_NTT, SS_PT_INTT:            return NTT_CYCLES;
      SS_PT_BASEMUL, SS_PT_BASEMUL_ACC: return BM_CYCLES;
      SS_PT_CBD:                        return CBD_CYCLES;
      SS_PT_SAMPLE_NTT:                 return r.used / 3 + SNTT_CYCLES_C;
      default:                          return ELEM_CYCLES;
    endcase
  endfunction

  // Cycles excluded from the latency check as public-data work (SlotShield #20, route A):
  // SampleNTT's one cycle per 3-byte group of the stream from rho.
  function automatic longint unsigned public_cycles_of(ptrace_t r);
    return r.kind == SS_PT_SAMPLE_NTT ? r.used / 3 : 0;
  endfunction

  function automatic int first_coef_diff(poly_t a, poly_t b);
    for (int i = 0; i < 256; i++)
      if (coef(a, i) != coef(b, i)) return i;
    return -1;
  endfunction

  class ss_poly_item extends uvm_sequence_item;
    `uvm_object_utils(ss_poly_item)

    ptrace_t         rec;       // the traced op: kind, d, inputs, golden output, bytes, origin
    int unsigned     seq_no;    // its place in its unit's queue, from 0

    // As seen on the unit's ports (ss_poly_req_monitor).
    bit [3:0]              op;
    poly_t                 f, g, a;
    bit [8*SS_XOF_MAX-1:0] bytes;
    int unsigned           beats;

    // What the unit did (ss_poly_rsp_monitor).
    poly_t           out;
    longint unsigned cycles;
    int unsigned     wr_res, wr_src;

    function new(string name = "ss_poly_item");
      super.new(name);
    endfunction

    function string kind();
      return kind_name(rec);
    endfunction

    virtual function string convert2string();
      return $sformatf("%s op (%s)", kind(), rec.origin);
    endfunction
  endclass

  typedef uvm_sequencer #(ss_poly_item) ss_poly_sequencer;

  // Sends a prepared queue of one unit's ops.
  class ss_poly_queue_seq extends uvm_sequence #(ss_poly_item);
    `uvm_object_utils(ss_poly_queue_seq)
    ss_poly_item items[$];

    function new(string name = "ss_poly_queue_seq");
      super.new(name);
    endfunction

    virtual task body();
      foreach (items[i]) begin
        req = items[i];
        start_item(req);
        finish_item(req);
      end
    endtask
  endclass

  // The traced ops of a run, one queue per unit, filtered by kind.
  class ss_poly_jobs;
    ss_poly_item q[SS_PU_N][$];
    int unsigned kinds;

    function new(int unsigned k);
      kinds = k;
    endfunction

    function void add(ptrace_t r);
      ss_poly_item it;
      int u;
      if (!kinds[r.kind]) return;
      if (r.kind == SS_PT_SAMPLE_NTT && (r.used == 0 || r.used > SS_XOF_MAX))
        `uvm_fatal("POLY_TRACE", $sformatf("%s: SampleNTT used %0d bytes; the bench feeds at most %0d",
                                           r.origin, r.used, SS_XOF_MAX))
      u = unit_of(r.kind);
      it = ss_poly_item::type_id::create($sformatf("%s_%0d", unit_name(u), q[u].size()));
      it.rec    = r;
      it.seq_no = q[u].size();
      q[u].push_back(it);
    endfunction

    // The records of the ML-KEM call just made (after ss_golden_ptrace_begin), origin "<tag> op <i>".
    function void take(string tag);
      int n = ss_golden_ptrace_end();
      if (n < 0) `uvm_fatal("POLY_TRACE", $sformatf("%s: the polynomial trace overflowed", tag))
      for (int i = 0; i < n; i++) begin
        ptrace_t r;
        ss_golden_ptrace_get(i, r.kind, r.d, r.f, r.g, r.a, r.out, r.nbytes, r.used);
        ss_golden_ptrace_bytes(i, r.bytes);
        r.origin = $sformatf("%s op %0d", tag, i);
        add(r);
      end
    endfunction

    function int unsigned total();
      int unsigned t = 0;
      for (int u = 0; u < SS_PU_N; u++) t += q[u].size();
      return t;
    endfunction
  endclass

  class ss_poly_scoreboard extends uvm_scoreboard;
    `uvm_component_utils(ss_poly_scoreboard)
    uvm_tlm_analysis_fifo #(ss_poly_item) sent_fifo;
    uvm_tlm_analysis_fifo #(ss_poly_item) req_fifo;
    uvm_tlm_analysis_fifo #(ss_poly_item) rsp_fifo;
    ss_kat_latency_check lat;     // set by the env; shared by every unit
    int unsigned n_checks;
    int unsigned n_jobs;
    int unsigned n_expected;      // set by the test before its sequences start

    function new(string name, uvm_component parent);
      super.new(name, parent);
      sent_fifo = new("sent_fifo", this);
      req_fifo  = new("req_fifo", this);
      rsp_fifo  = new("rsp_fifo", this);
    endfunction

    virtual task run_phase(uvm_phase phase);
      ss_poly_item s, q, r;
      forever begin
        rsp_fifo.get(r);
        req_fifo.get(q);
        sent_fifo.get(s);
        check_op(s, q, r);
        n_jobs++;
      end
    endtask

    protected function void check(bit ok, string id, string what);
      n_checks++;
      if (!ok) `uvm_error(id, what)
    endfunction

    // s: sent; q: the request as seen; r: what the unit did.
    protected function void check_op(ss_poly_item s, ss_poly_item q, ss_poly_item r);
      string           who = s.convert2string();
      ptrace_t         t   = s.rec;
      poly_t           e;
      int              used, d;
      int unsigned     bound = Q_TB;
      bit              wire_ok;
      longint unsigned want = exp_cycles(t);

      // 1. The request on the wire is the traced op's.
      wire_ok = q.op == op_of(t);
      if (uses_banks(t.kind)) begin
        wire_ok &= q.f == t.f;
        if (t.kind != SS_PT_NTT && t.kind != SS_PT_INTT && t.kind != SS_PT_COMPRESS && t.kind != SS_PT_DECOMPRESS)
          wire_ok &= q.g == t.g;
        if (t.kind == SS_PT_BASEMUL_ACC) wire_ok &= q.a == t.a;
      end else begin
        for (int unsigned i = 0; i < 8 * q.beats && i < SS_XOF_MAX; i++) wire_ok &= q.bytes[8*i +: 8] == t.bytes[8*i +: 8];
        if (t.kind == SS_PT_CBD) wire_ok &= q.beats == SS_CBD_BYTES / 8;
        else                     wire_ok &= 8 * q.beats >= t.used && 8 * q.beats <= t.used + 16;
      end
      check(wire_ok, "POLY_WIRE", $sformatf("%s: the request on the unit's ports (op %0d, %0d beats) is not the traced one",
                                            who, q.op, q.beats));

      // 2. The trace is the golden model's answer (a fresh call of the same entry point).
      e = ptrace_expect(t, used);
      d = first_coef_diff(e, t.out);
      check(d < 0 && (t.kind != SS_PT_SAMPLE_NTT || used == t.used), "POLY_TRACE",
            $sformatf("%s: the trace differs from a fresh golden call (coefficient %0d; bytes used %0d vs %0d)",
                      who, d, used, t.used));

      // 3. The unit's answer is the trace's.
      d = first_coef_diff(r.out, t.out);
      check(d < 0, "POLY_MISMATCH", $sformatf("%s: DUT vs traced golden model: first differing coefficient %0d (got %0d, expected %0d)",
                                              who, d, d < 0 ? 0 : coef(r.out, d), d < 0 ? 0 : coef(t.out, d)));

      // 4. Every coefficient in range: below 2^d after Compress_d, else below q.
      if (t.kind == SS_PT_COMPRESS) bound = 1 << t.d;
      d = -1;
      for (int i = 0; i < 256 && d < 0; i++) if (coef(r.out, i) >= bound) d = i;
      check(d < 0, "POLY_RANGE", $sformatf("%s: coefficient %0d is %0d, not below %0d", who, d, d < 0 ? 0 : coef(r.out, d), bound));

      // 5. Bank writes: NTT 256 to the result bank and 192 to the source (layers 0-6); else 128.
      if (t.kind == SS_PT_NTT || t.kind == SS_PT_INTT)
        check(r.wr_res == 256 && r.wr_src == 192, "POLY_WRITES",
              $sformatf("%s: %0d result-bank and %0d source-bank write cycles, expected 256 and 192", who, r.wr_res, r.wr_src));
      else
        check(r.wr_res == 128, "POLY_WRITES", $sformatf("%s: %0d result-bank writes, expected 128", who, r.wr_res));

      // 6. Exact latency (ssPolyPkg); then the kind's one-latency check.
      check(r.cycles == want, "POLY_LATENCY", $sformatf("%s: %0d cycles, expected %0d", who, r.cycles, want));
      lat.record_kind(s.kind(), r.cycles - public_cycles_of(t), who);
    endfunction

    // Not a counted check: a run that sends nothing must still end "made no checks".
    virtual function void check_phase(uvm_phase phase);
      if (n_jobs != n_expected || !sent_fifo.is_empty() || !req_fifo.is_empty() || !rsp_fifo.is_empty())
        `uvm_error("SB_COUNT", $sformatf("%s: checked %0d of %0d ops; left over: %0d sent, %0d requests, %0d responses",
                                         get_name(), n_jobs, n_expected, sent_fifo.used(), req_fifo.used(), rsp_fifo.used()))
    endfunction
  endclass

endpackage
