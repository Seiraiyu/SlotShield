// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_golden_poly_tb: checks the golden model's polynomial entry points against facts that do not
// come from the model's own code, before any RTL is compared with them (design 1629, plan 3.A
// Task 1). Plain SV on the env 1 result contract. +test=
//   roundtrip   NTT(1) is (1, 0) in every pair; INTT(NTT(f)) = f for 200 random f
//   schoolbook  INTT(NTT(f) o NTT(g)) = f*g in Z_q[X]/(X^256 + 1), computed by schoolbook, 20 pairs
//   compress    d = 1, 4, 10, every x in [0, q): Compress_d(x) < 2^d, Decompress_d(.) < q, and
//               |Decompress_d(Compress_d(x)) - x| mod+- q <= round(q / 2^(d+1))   (FIPS 203 (4.9))
//   cbd         byte patterns with known coefficients
//   sample      a hand-built stream samples to 0..255; a short one reports 0; 50 random seeds:
//               the seeded and stream samplers agree, coefficients < q, bytes used a multiple of 3
//   trace       +chains=<n> (default 20) traced keygen/encaps/decaps chains: every record against a
//               fresh call, every count per call against FIPS 203, and decaps' K (plan ss 3.C)
`include "ss_tb_defs.svh"

module ss_golden_poly_tb;
  import ss_tb_pkg::*;
  import ss_golden_pkg::*;
  import ss_poly_tb_pkg::*;

  logic  clk = 1'b0;
  string test;

  always #5 clk = ~clk;
  ss_tb_watchdog #(.MAX_CYCLES(10_000)) u_wd (.i_clk(clk));

  // f*g in Z_q[X]/(X^256 + 1): the product the NTT must agree with (FIPS 203 §4.3).
  function automatic poly_t negacyclic(poly_t f, poly_t g);
    int unsigned r [256];
    poly_t       h = '0;
    for (int unsigned k = 0; k < 256; k++) r[k] = 0;
    for (int unsigned i = 0; i < 256; i++)
      for (int unsigned j = 0; j < 256; j++) begin
        int unsigned p = (coef(f, i) * coef(g, j)) % Q_TB;
        if (i + j < 256) r[i + j] = (r[i + j] + p) % Q_TB;
        else r[i + j - 256] = (r[i + j - 256] + Q_TB - p) % Q_TB;
      end
    for (int unsigned k = 0; k < 256; k++) h = set_coef(h, k, r[k]);
    return h;
  endfunction

  task automatic t_roundtrip();
    poly_t f, fh, g;
    ss_golden_ntt(set_coef('0, 0, 1), fh);
    g = '0;
    for (int unsigned i = 0; i < 128; i++) g = set_coef(g, 2 * i, 1);
    check_poly("NTT(1)", fh, g);
    for (int unsigned n = 0; n < 200; n++) begin
      f = rand_poly();
      ss_golden_ntt(f, fh);
      ss_golden_ntt_inv(fh, g);
      check_poly($sformatf("INTT(NTT(f)), case %0d", n), g, f);
    end
  endtask

  task automatic t_schoolbook();
    poly_t f, g, fh, gh, hh, h;
    for (int unsigned n = 0; n < 20; n++) begin
      f = rand_poly();
      g = rand_poly();
      ss_golden_ntt(f, fh);
      ss_golden_ntt(g, gh);
      ss_golden_basemul(fh, gh, hh);
      ss_golden_ntt_inv(hh, h);
      check_poly($sformatf("NTT product vs schoolbook, case %0d", n), h, negacyclic(f, g));
    end
  endtask

  task automatic t_compress();
    int unsigned ds [3] = '{1, 4, 10};
    foreach (ds[k]) begin
      int unsigned d = ds[k];
      int unsigned bound = (Q_TB + (1 << d)) >> (d + 1);   // round(q / 2^(d+1)): 832, 104, 2
      int unsigned bad = 0;
      int unsigned first = 0;
      for (int unsigned x = 0; x < Q_TB; x++) begin
        int unsigned c = ss_golden_compress(x, d);
        int unsigned y = ss_golden_decompress(c, d);
        int unsigned e = (y >= x) ? y - x : x - y;
        if (Q_TB - e < e) e = Q_TB - e;
        if (c >= (1 << d) || y >= Q_TB || e > bound) begin
          if (bad == 0) first = x;
          bad++;
        end
      end
      `SS_CHECK_EQ(bad, 0, $sformatf("Compress/Decompress d=%0d on every x (first bad x=%0d)", d, first))
    end
  endtask

  task automatic t_cbd();
    // Nibble b3b2b1b0 gives (b0 + b1) - (b2 + b3): 0x33 -> 2, 2; 0xCC -> q-2, q-2; 0x31 -> 1, 2.
    int unsigned pat [5] = '{'h00, 'h33, 'hCC, 'h31, 'hFF};
    int unsigned lo  [5] = '{0, 2, Q_TB - 2, 1, 0};
    int unsigned hi  [5] = '{0, 2, Q_TB - 2, 2, 0};
    bit [8*SS_CBD_BYTES-1:0] b;
    poly_t f, g;
    foreach (pat[k]) begin
      b = '0;
      for (int unsigned i = 0; i < SS_CBD_BYTES; i++) b[8*i +: 8] = pat[k][7:0];
      ss_golden_cbd2(b, f);
      g = '0;
      for (int unsigned i = 0; i < 128; i++) begin
        g = set_coef(g, 2 * i, lo[k]);
        g = set_coef(g, 2 * i + 1, hi[k]);
      end
      check_poly($sformatf("CBD2 of bytes 'h%02h", pat[k]), f, g);
    end
  endtask

  task automatic t_sample();
    bit [8*SS_XOF_MAX-1:0]      s;
    bit [8*SS_RHO_IN_BYTES-1:0] seed;
    poly_t                      f, g;
    int                         used, used2;
    // Group k < 128 encodes d1 = 2k, d2 = 2k + 1, so the result is 0, 1, ..., 255.
    s = '0;
    for (int unsigned k = 0; k < 128; k++) s[24*k +: 24] = pack_group(2 * k, 2 * k + 1);
    used = ss_golden_sample_ntt_stream(s, 384, f);
    `SS_CHECK_EQ(used, 384, "hand-built stream: bytes used")
    g = '0;
    for (int unsigned i = 0; i < 256; i++) g = set_coef(g, i, i);
    check_poly("hand-built stream", f, g);
    `SS_CHECK_EQ(ss_golden_sample_ntt_stream(s, 383, f), 0, "383 bytes cannot give 256 coefficients")
    for (int unsigned n = 0; n < 50; n++) begin
      for (int unsigned i = 0; i < SS_RHO_IN_BYTES; i++) seed[8*i +: 8] = 8'($urandom);
      used = ss_golden_sample_ntt_seed(seed, s, f);
      `SS_CHECK(used > 0 && used % 3 == 0, $sformatf("seed %0d: bytes used %0d", n, used))
      check_below($sformatf("seed %0d", n), f, Q_TB);
      used2 = ss_golden_sample_ntt_stream(s, used, g);
      `SS_CHECK_EQ(used2, used, $sformatf("seed %0d: stream sampler bytes used", n))
      check_poly($sformatf("seed %0d: seeded vs stream sampler", n), g, f);
    end
  endtask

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

  // Record k against a fresh call of the same entry point; add and sub in the bench's own
  // arithmetic. +trace_corrupt=<k> flips bit 0 of record k's output first (neg-golden-poly-trace).
  task automatic check_rec(ptrace_t r, int unsigned k);
    poly_t e = '0;
    poly_t out = r.out;
    int    used, ck;
    if ($value$plusargs("trace_corrupt=%d", ck) && ck == k) out[0] = ~out[0];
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
      SS_PT_COMPRESS: begin
        `SS_CHECK(r.d == 1 || r.d == 4 || r.d == 10, $sformatf("%s: d is %0d", r.origin, r.d))
        for (int unsigned i = 0; i < 256; i++) e = set_coef(e, i, ss_golden_compress(coef(r.f, i), r.d));
      end
      SS_PT_DECOMPRESS: begin
        `SS_CHECK(r.d == 1 || r.d == 4 || r.d == 10, $sformatf("%s: d is %0d", r.origin, r.d))
        for (int unsigned i = 0; i < 256; i++) e = set_coef(e, i, ss_golden_decompress(coef(r.f, i), r.d));
      end
      SS_PT_CBD: begin
        `SS_CHECK_EQ(r.nbytes, SS_CBD_BYTES, $sformatf("%s: CBD bytes", r.origin))
        ss_golden_cbd2(r.bytes[8*SS_CBD_BYTES-1:0], e);
      end
      SS_PT_SAMPLE_NTT: begin
        `SS_CHECK(r.used > 0 && r.used <= SS_XOF_MAX,
                  $sformatf("%s: %0d bytes used, within the %0d a bench feeds", r.origin, r.used, SS_XOF_MAX))
        used = ss_golden_sample_ntt_stream(r.bytes, SS_XOF_MAX, e);
        `SS_CHECK_EQ(used, r.used, $sformatf("%s: bytes used", r.origin))
      end
      default: tb_fail($sformatf("%s: unknown kind %0d", r.origin, r.kind));
    endcase
    check_poly($sformatf("%s (kind %0d, d %0d)", r.origin, r.kind, r.d), out, e);
  endtask

  task automatic t_trace();
    ptrace_t     recs[$];
    int unsigned chains, k = 0;
    int unsigned n [4][10];
    bit          ok;
    if (!$value$plusargs("chains=%d", chains)) chains = 20;
    for (int unsigned c = 0; c < chains; c++) begin
      recs.delete();
      trace_chain(c, recs, ok);
      `SS_CHECK(ok, $sformatf("chain %0d: decaps gave encaps' K, and the tampered decaps did not", c))
      for (int a = 0; a < 4; a++)
        for (int b = 0; b < 10; b++) n[a][b] = 0;
      foreach (recs[i]) begin
        if (recs[i].kind >= 0 && recs[i].kind < SS_PT_KINDS) n[recs[i].call][recs[i].kind]++;
        check_rec(recs[i], k);
        k++;
      end
      for (int a = 0; a < 4; a++)
        for (int b = 0; b < SS_PT_KINDS; b++)
          `SS_CHECK_EQ(n[a][b], expect_count(a, b), $sformatf("chain %0d %s: records of kind %0d", c, call_name(a), b))
    end
  endtask

  initial begin
    if (!$value$plusargs("test=%s", test)) test = "roundtrip";
    tb_start("ss_golden_poly_tb", test);
    void'($urandom(tb_seed));
    `SS_CHECK_EQ(ss_golden_selftest(), SS_GOLDEN_MAGIC, "golden model linked")
    case (test)
      "roundtrip":  t_roundtrip();
      "schoolbook": t_schoolbook();
      "compress":   t_compress();
      "cbd":        t_cbd();
      "sample":     t_sample();
      "trace":      t_trace();
      default:      tb_fail($sformatf("unknown +test=%s", test));
    endcase
    tb_done();
  end
endmodule
