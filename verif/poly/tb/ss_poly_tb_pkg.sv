// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_poly_tb_pkg: helpers shared by the ss 3 plain-SV benches (design 1629, plan 3.A).
// A polynomial is ss_golden_pkg's packed form: coefficient i at bits [12i+11:12i], which is
// also word i/2 of a bank (word i = {c[2i+1], c[2i]}). Q_TB is the bench's own q, written out,
// so no expectation is ever computed from ssPolyPkg, the code under test.
`include "ss_tb_defs.svh"

package ss_poly_tb_pkg;
  import ss_golden_pkg::*;

  localparam int unsigned Q_TB = 3329;
  typedef bit [SS_POLY_BITS-1:0] poly_t;

  function automatic int unsigned coef(poly_t p, int unsigned i);
    return int'(p[12*i +: 12]);
  endfunction

  function automatic poly_t set_coef(poly_t p, int unsigned i, int unsigned v);
    p[12*i +: 12] = v[11:0];
    return p;
  endfunction

  function automatic poly_t const_poly(int unsigned v);
    poly_t p = '0;
    for (int unsigned i = 0; i < 256; i++) p = set_coef(p, i, v);
    return p;
  endfunction

  function automatic poly_t rand_poly();
    poly_t p = '0;
    for (int unsigned i = 0; i < 256; i++) p = set_coef(p, i, $urandom_range(Q_TB - 1, 0));
    return p;
  endfunction

  // The three stream bytes FIPS 203 Algorithm 7 reads as the candidates d1, d2 (each below 4096).
  function automatic bit [23:0] pack_group(int unsigned d1, int unsigned d2);
    return {d2[11:0], d1[11:0]};
  endfunction

  // One check per polynomial; a failure names the first differing coefficient.
  function automatic void check_poly(string what, poly_t got, poly_t exp);
    int unsigned at = 0;
    bit          same = 1'b1;
    for (int unsigned i = 0; i < 256 && same; i++)
      if (got[12*i +: 12] != exp[12*i +: 12]) begin
        same = 1'b0;
        at   = i;
      end
    `SS_CHECK(same, $sformatf("%s: coefficient %0d is %0d, expected %0d", what, at, coef(got, at), coef(exp, at)))
  endfunction

  // One check: every coefficient is below bound (q, or 2^d after Compress_d).
  function automatic void check_below(string what, poly_t p, int unsigned bound);
    int unsigned at = 0;
    bit          ok = 1'b1;
    for (int unsigned i = 0; i < 256 && ok; i++)
      if (coef(p, i) >= bound) begin
        ok = 1'b0;
        at = i;
      end
    `SS_CHECK(ok, $sformatf("%s: coefficient %0d is %0d, not below %0d", what, at, coef(p, at), bound))
  endfunction

  // One check against a documented latency. +lat_skew=<n> adds n to the expectation, only so
  // that neg-poly-latency can show this check failing.
  function automatic void check_latency(string what, int unsigned got, int unsigned exp);
    int unsigned skew;
    if (!$value$plusargs("lat_skew=%d", skew)) skew = 0;
    `SS_CHECK_EQ(got, exp + skew, $sformatf("%s: latency in cycles, i_start to o_done", what))
  endfunction

  // Flips bit 0 of coefficient 0 of operation n's expected value when +corrupt=<n> (neg-poly-corrupt).
  function automatic poly_t maybe_corrupt(int unsigned n, poly_t p);
    int unsigned c;
    if ($value$plusargs("corrupt=%d", c) && c == n) p[0] = ~p[0];
    return p;
  endfunction

  // ---- The golden polynomial trace (design 1629 "UVM KAT-green"; plan ss 3.C) ----
  // A traced building-block call: its kind (ss_golden_pkg's SS_PT_*), d (compress, decompress),
  // inputs f, g and the accumulator a (BASEMUL_ACC), the golden output, the bytes it read (CBD:
  // 128; SAMPLE_NTT: the first SS_XOF_MAX squeezed), and where it came from.
  typedef struct {
    int                    kind;
    int                    d;
    poly_t                 f, g, a, out;
    bit [8*SS_XOF_MAX-1:0] bytes;
    int                    nbytes, used;
    int                    call;      // 0 keygen, 1 encaps, 2 decaps, 3 decaps of a tampered ciphertext
    string                 origin;
  } ptrace_t;

  function automatic string call_name(int call);
    case (call)
      0:       return "keygen";
      1:       return "encaps";
      2:       return "decaps";
      default: return "decaps-tampered";
    endcase
  endfunction

  // Records of each kind per call, from FIPS 203 Algorithms 13-18 (plan ss 3.C decision 3).
  // Order: NTT, INTT, BASEMUL, BASEMUL_ACC, ADD, SUB, COMPRESS, DECOMPRESS, CBD, SAMPLE_NTT.
  function automatic int unsigned expect_count(int call, int kind);
    int unsigned keygen [10] = '{6, 0, 9, 9, 9, 0, 0, 0, 6, 9};
    int unsigned encaps [10] = '{3, 4, 12, 12, 17, 0, 4, 1, 7, 9};
    int unsigned decaps [10] = '{6, 5, 15, 15, 20, 1, 5, 5, 7, 9};
    case (call)
      0:       return keygen[kind];
      1:       return encaps[kind];
      default: return decaps[kind];
    endcase
  endfunction

  // Records of one kind in one chain: keygen, encaps and two decaps.
  function automatic int unsigned chain_count(int kind);
    return expect_count(0, kind) + expect_count(1, kind) + 2 * expect_count(2, kind);
  endfunction

  // Appends the records of the call just made (after ss_golden_ptrace_begin).
  task automatic ptrace_collect(int unsigned chain, int call, ref ptrace_t recs[$]);
    int n = ss_golden_ptrace_end();
    if (n < 0) ss_tb_pkg::tb_fail($sformatf("chain %0d %s: the polynomial trace overflowed", chain, call_name(call)));
    for (int i = 0; i < n; i++) begin
      ptrace_t r;
      ss_golden_ptrace_get(i, r.kind, r.d, r.f, r.g, r.a, r.out, r.nbytes, r.used);
      ss_golden_ptrace_bytes(i, r.bytes);
      r.call   = call;
      r.origin = $sformatf("chain %0d %s op %0d", chain, call_name(call), i);
      recs.push_back(r);
    end
  endtask

  // One chain (plan ss 3.C decision 5): keygen(d, z), encaps(ek, m), decaps(dk, c), and
  // decaps(dk, c') with one random bit of c flipped, which takes FIPS 203's implicit-rejection
  // path. Every building-block call of the four is appended to recs. honest_ok: decaps gave
  // encaps' K, and the tampered decaps did not.
  task automatic trace_chain(int unsigned chain, ref ptrace_t recs[$], output bit honest_ok);
    bit [8*SS_SEED_BYTES-1:0] d, z, m;
    bit [8*SS_EK_BYTES-1:0]   ek;
    bit [8*SS_DK_BYTES-1:0]   dk;
    bit [8*SS_CT_BYTES-1:0]   c, ct;
    bit [8*SS_K_BYTES-1:0]    k, k_dec, k_tam;
    int unsigned              flip;
    for (int i = 0; i < SS_SEED_BYTES / 4; i++) begin
      d[32*i +: 32] = $urandom;
      z[32*i +: 32] = $urandom;
      m[32*i +: 32] = $urandom;
    end
    ss_golden_ptrace_begin();
    ss_golden_mlkem768_keygen(d, z, ek, dk);
    ptrace_collect(chain, 0, recs);
    ss_golden_ptrace_begin();
    ss_golden_mlkem768_encaps(ek, m, c, k);
    ptrace_collect(chain, 1, recs);
    ss_golden_ptrace_begin();
    ss_golden_mlkem768_decaps(dk, c, k_dec);
    ptrace_collect(chain, 2, recs);
    // The index is drawn first: a compound assignment would evaluate it twice (RyuSimAlt #898).
    flip     = $urandom_range(8 * SS_CT_BYTES - 1, 0);
    ct       = c;
    ct[flip] = ~ct[flip];
    ss_golden_ptrace_begin();
    ss_golden_mlkem768_decaps(dk, ct, k_tam);
    ptrace_collect(chain, 3, recs);
    honest_ok = (k_dec == k) && (k_tam != k);
  endtask

  // The records whose kind is in the bit mask `kinds`, from chains [first, first + chains):
  // +chain_first=<F> (default 0), +chains=<N> (default 8). Chains before F are drawn and
  // dropped, so every shard of a job sees the same chains (plan ss 3.C decision 4).
  task automatic trace_ops(int unsigned kinds, ref ptrace_t ops[$], output int unsigned chains);
    ptrace_t     recs[$];
    int unsigned first;
    bit          ok;
    if (!$value$plusargs("chain_first=%d", first)) first = 0;
    if (!$value$plusargs("chains=%d", chains)) chains = 8;
    for (int unsigned c = 0; c < first + chains; c++) begin
      recs.delete();
      trace_chain(c, recs, ok);
      if (c >= first) begin
        `SS_CHECK(ok, $sformatf("chain %0d: decaps gave encaps' K, and the tampered decaps did not", c))
        foreach (recs[i])
          if (kinds[recs[i].kind]) ops.push_back(recs[i]);
      end
    end
  endtask

  // a + b and a - b mod q, coefficient by coefficient (the bench's own arithmetic).
  function automatic poly_t add_q(poly_t f, poly_t g);
    poly_t h = '0;
    for (int unsigned i = 0; i < 256; i++) h = set_coef(h, i, (coef(f, i) + coef(g, i)) % Q_TB);
    return h;
  endfunction

  function automatic poly_t sub_q(poly_t f, poly_t g);
    poly_t h = '0;
    for (int unsigned i = 0; i < 256; i++) h = set_coef(h, i, (coef(f, i) + Q_TB - coef(g, i)) % Q_TB);
    return h;
  endfunction

  // Record r's answer from a fresh call of its golden entry point (add and sub in the bench's own
  // arithmetic): what the trace must equal. used: SampleNTT's bytes consumed, else 0. A d other than
  // 1, 4 or 10, or an unknown kind, gives '0; callers check those fields themselves. Shared by
  // ss_golden_poly_tb's trace test and ss_poly_kat_pkg's scoreboard (plan ss 3.C Task 11).
  function automatic poly_t ptrace_expect(ptrace_t r, output int used);
    poly_t e = '0;
    used = 0;
    case (r.kind)
      SS_PT_NTT:         ss_golden_ntt(r.f, e);
      SS_PT_INTT:        ss_golden_ntt_inv(r.f, e);
      SS_PT_BASEMUL:     ss_golden_basemul(r.f, r.g, e);
      SS_PT_BASEMUL_ACC: begin
        ss_golden_basemul(r.f, r.g, e);
        e = add_q(r.a, e);
      end
      SS_PT_ADD:         e = add_q(r.f, r.g);
      SS_PT_SUB:         e = sub_q(r.f, r.g);
      SS_PT_COMPRESS:
        if (r.d == 1 || r.d == 4 || r.d == 10)
          for (int unsigned i = 0; i < 256; i++) e = set_coef(e, i, ss_golden_compress(coef(r.f, i), r.d));
      SS_PT_DECOMPRESS:
        if (r.d == 1 || r.d == 4 || r.d == 10)
          for (int unsigned i = 0; i < 256; i++) e = set_coef(e, i, ss_golden_decompress(coef(r.f, i), r.d));
      SS_PT_CBD:         ss_golden_cbd2(r.bytes[8*SS_CBD_BYTES-1:0], e);
      SS_PT_SAMPLE_NTT:  used = ss_golden_sample_ntt_stream(r.bytes, SS_XOF_MAX, e);
      default:           e = '0;
    endcase
    return e;
  endfunction
endpackage
