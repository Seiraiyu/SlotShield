// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_golden_fips202_tb: proves the golden model's FIPS 202 entry points against
// NIST before any Keccak RTL uses them as an oracle (design 1630, "Golden model
// additions"; plan ss 2.A). Plain SV on the env 1 result contract, no UVM. Plusargs:
//   +test=sha3_256|sha3_512|shake128|shake256  every case of that mode's SSKH file
//         f1600                                the DPI permutation against NIST and the sponge
//         trace                                random ML-KEM-768 jobs, every recorded Keccak call replayed
//   +vectors=/src/verif/kat/vectors/fips202_<mode>.hex, +cases=<n> (VENDOR.md)
//   +corrupt=<r>    flip bit 0 of record r's expected output (1-based): negative job only
//   +trace_rand=<n> jobs for +test=trace (default 8); +seed=<n> (default 1)
`include "ss_tb_defs.svh"

module ss_golden_fips202_tb;
  import ss_tb_pkg::*;
  import ss_golden_pkg::*;
  import ss_kat202_vec_pkg::*;

  localparam int unsigned MAXW = 2048;  // words: an 8,238-byte message, a 2,400-byte trace call

  logic        clk = 1'b0;
  string       test, path;
  int unsigned want_cases, corrupt;
  int unsigned n_run = 0;
  bit [63:0]   msg_w [0:MAXW-1];        // the hash input of the call being checked
  bit [63:0]   exp_w [0:MAXW-1];        // its expected output

  always #5 clk = ~clk;
  ss_tb_watchdog #(.MAX_CYCLES(100_000)) u_wd (.i_clk(clk));

  function automatic bit [63:0] byte_mask(int unsigned nb);
    return (nb >= 8) ? 64'hFFFF_FFFF_FFFF_FFFF : (64'h1 << (8 * nb)) - 64'h1;
  endfunction

  function automatic int unsigned rate_of(int mode);
    case (mode)
      SS_MODE_SHA3_512: return 72;
      SS_MODE_SHAKE128: return 168;
      default:          return 136;  // SHA3-256, SHAKE256
    endcase
  endfunction

  function automatic string mode_name(int mode);
    case (mode)
      SS_MODE_SHA3_256: return "SHA3-256";
      SS_MODE_SHA3_512: return "SHA3-512";
      SS_MODE_SHAKE128: return "SHAKE128";
      SS_MODE_SHAKE256: return "SHAKE256";
      default:          return $sformatf("mode %0d", mode);
    endcase
  endfunction

  // One hash of msg_w (mb bytes) through the golden streaming sponge, its first ob
  // output bytes against exp_w. One check; a failure names the case and the first bad word.
  function automatic void check_sponge(int mode, int unsigned mb, int unsigned ob, string origin);
    int          h;
    int          bad = -1;
    bit [63:0]   w, got_bad, exp_bad;
    int unsigned mw = k202_words(mb);
    int unsigned ow = k202_words(ob);
    if (mw > MAXW || ow > MAXW) tb_fail($sformatf("%s: %0d or %0d words, more than %0d", origin, mw, ow, MAXW));
    h = ss_golden_sponge_new(mode);
    if (h < 0) tb_fail($sformatf("no golden sponge free: ss_golden_sponge_new(%0d) returned %0d", mode, h));
    for (int unsigned k = 0; k < mw; k++)
      ss_golden_sponge_absorb(h, msg_w[k], (k == mw - 1 && mb % 8 != 0) ? int'(mb % 8) : 8);
    ss_golden_sponge_finish(h);
    for (int unsigned k = 0; k < ow; k++) begin
      bit [63:0] m = byte_mask((k == ow - 1 && ob % 8 != 0) ? ob % 8 : 8);
      ss_golden_sponge_squeeze(h, w);
      if (bad < 0 && ((w ^ exp_w[k]) & m) != 64'h0) begin
        bad     = int'(k);
        got_bad = w & m;
        exp_bad = exp_w[k] & m;
      end
    end
    ss_golden_sponge_free(h);
    `SS_CHECK(bad < 0, $sformatf("%s: first differing output word %0d of %0d (got 'h%016h, expected 'h%016h)",
                                 origin, bad, ow, got_bad, exp_bad))
  endfunction

  task automatic run_vectors(int mode);
    string why;
    if (!$value$plusargs("vectors=%s", path)) tb_fail("no +vectors=<file>");
    if (!$value$plusargs("cases=%d", want_cases)) tb_fail("no +cases=<n>");
    why = k202_load(path, mode);
    if (why != "") tb_fail(why);
    `SS_CHECK_EQ(k202_cases, want_cases, "case count: file header vs +cases (VENDOR.md)")
    for (int unsigned r = 0; r < k202_cases; r++) begin
      for (int unsigned k = 0; k < k202_words(k202_msg_bytes(r)); k++) msg_w[k] = k202_msg_word(r, k);
      for (int unsigned k = 0; k < k202_words(k202_out_bytes(r)); k++) exp_w[k] = k202_md_word(r, k);
      if (corrupt == r + 1) exp_w[0][0] = ~exp_w[0][0];
      check_sponge(mode, k202_msg_bytes(r), k202_out_bytes(r), k202_origin(r));
      n_run++;
      @(negedge clk);  // let time pass, so the watchdog can see a stuck run
    end
    `SS_CHECK_EQ(n_run, want_cases, "records run vs +cases")
  endtask

  // The permutation entry point: lane order against NIST, then against the sponge.
  task automatic run_f1600();
    bit [1599:0] s, t, u;
    bit [63:0]   w;
    int          h;
    s = '0;
    s[7:0] = 8'h1F;           // SHAKE's domain bits 1111 and pad10*1's first 1, at byte 0
    s[64*20 + 63] = 1'b1;     // pad10*1's last 1: bit 7 of byte 167, the last byte of the 168-byte rate
    ss_golden_keccak_f1600(s, t);
    // NIST ACVP SHAKE-128-1.0 tcId 1392: SHAKE128("", 128 bits) = 7F9C2BA4E88F827D 616045507605853E
    `SS_CHECK_EQ(t[63:0],   64'h7D82_8FE8_A42B_9C7F, "f1600 lane 0 vs NIST SHAKE128 empty message (tcId 1392)")
    `SS_CHECK_EQ(t[127:64], 64'h3E85_0576_5045_6061, "f1600 lane 1 vs NIST SHAKE128 empty message (tcId 1392)")
    // Every rate lane of one and of two permutations against the sponge's SHAKE128(""):
    // squeeze words 0-20 are f(s)'s lanes 0-20, and words 21-41 are f(f(s))'s.
    ss_golden_keccak_f1600(t, u);
    h = ss_golden_sponge_new(SS_MODE_SHAKE128);
    if (h < 0) tb_fail("no golden sponge free");
    ss_golden_sponge_finish(h);
    for (int l = 0; l < 21; l++) begin
      ss_golden_sponge_squeeze(h, w);
      `SS_CHECK_EQ(w, t[64*l +: 64], $sformatf("sponge word %0d vs f1600 lane %0d", l, l))
    end
    for (int l = 0; l < 21; l++) begin
      ss_golden_sponge_squeeze(h, w);
      `SS_CHECK_EQ(w, u[64*l +: 64], $sformatf("sponge word %0d vs f1600(f1600) lane %0d", 21 + l, l))
    end
    ss_golden_sponge_free(h);
  endtask

  // Every Keccak call recorded since ss_golden_trace_begin(), replayed through the sponge.
  function automatic void replay(string op, int unsigned j, int want_calls);
    int          n = ss_golden_trace_end();
    int          mode, ib, ob;
    int unsigned perms = 0;
    int unsigned in_w = 0;
    int unsigned out_w = 0;
    if (n < 0) tb_fail($sformatf("trace overflow: %s job %0d", op, j));
    `SS_CHECK_EQ(n, want_calls, $sformatf("%s job %0d: Keccak calls recorded", op, j))
    for (int i = 0; i < n; i++) begin
      ss_golden_trace_call(i, mode, ib, ob);
      if (mode < 0 || mode > 3) tb_fail($sformatf("%s job %0d call %0d: mode %0d (never finished)", op, j, i + 1, mode));
      if (k202_words(ib) > MAXW || k202_words(ob) > MAXW) tb_fail($sformatf("%s job %0d call %0d too long", op, j, i + 1));
      for (int k = 0; k < int'(k202_words(ib)); k++) ss_golden_trace_in_word(i, k, msg_w[k]);
      for (int k = 0; k < int'(k202_words(ob)); k++) ss_golden_trace_out_word(i, k, exp_w[k]);
      check_sponge(mode, ib, ob, $sformatf("trace %s job %0d call %0d/%0d (%s in=%0dB out=%0dB)",
                                           op, j, i + 1, n, mode_name(mode), ib, ob));
      perms += ib / rate_of(mode) + 1 + ((ob > 0) ? (ob + rate_of(mode) - 1) / rate_of(mode) - 1 : 0);
      in_w  += k202_words(ib);
      out_w += k202_words(ob);
    end
    $display("TRACE op=%s job=%0d calls=%0d permutations=%0d in_words=%0d out_words=%0d",
             op, j, n, perms, in_w, out_w);
  endfunction

  // Random ML-KEM-768 jobs, as the card will see them: host-supplied seeds (the 2026-12-17 pivot).
  task automatic run_trace();
    int unsigned            n_rand, seed;
    bit [8*SS_SEED_BYTES-1:0] d, z, m;
    bit [8*SS_EK_BYTES-1:0]   ek;
    bit [8*SS_DK_BYTES-1:0]   dk;
    bit [8*SS_CT_BYTES-1:0]   ct, ct_bad;
    bit [8*SS_K_BYTES-1:0]    k, k2, k3;
    if (!$value$plusargs("trace_rand=%d", n_rand)) n_rand = 8;
    if (!$value$plusargs("seed=%d", seed)) seed = 1;
    void'($urandom(seed));
    for (int unsigned j = 0; j < n_rand; j++) begin
      for (int i = 0; i < 8; i++) begin
        d[32*i +: 32] = $urandom;
        z[32*i +: 32] = $urandom;
        m[32*i +: 32] = $urandom;
      end
      ss_golden_trace_begin();
      ss_golden_mlkem768_keygen(d, z, ek, dk);
      replay("keygen", j, 17);            // G, 9 SampleNTT, 6 PRF, H(ek)
      ss_golden_trace_begin();
      ss_golden_mlkem768_encaps(ek, m, ct, k);
      replay("encaps", j, 18);            // H(ek), G, 9 SampleNTT, 7 PRF
      ss_golden_trace_begin();
      ss_golden_mlkem768_decaps(dk, ct, k2);
      replay("decaps", j, 18);            // G, J, 9 SampleNTT, 7 PRF
      `SS_CHECK_EQ(k2, k, $sformatf("job %0d: decaps K equals encaps K", j))
      ct_bad = ct;
      // Local index: RyuSim evaluates a compound assignment's left-hand index twice
      // (Seiraiyu/RyuSimAlt#898; IEEE 1800-2017 11.4.1: it is evaluated once). Revert in ss 2W.
      begin int unsigned flip = $urandom_range(8*SS_CT_BYTES - 1); ct_bad[flip] ^= 1'b1; end
      ss_golden_trace_begin();
      ss_golden_mlkem768_decaps(dk, ct_bad, k3);
      replay("decaps-tampered", j, 18);   // the same calls: implicit rejection always computes J
      `SS_CHECK(k3 != k, $sformatf("job %0d: tampered decaps K differs from encaps K", j))
      @(negedge clk);
    end
  endtask

  initial begin
    int sel;
    if (!$value$plusargs("test=%s", test)) test = "sha3_256";
    tb_start("ss_golden_fips202_tb", test);
    sel = ss_golden_selftest();
    if (sel == 0) tb_fail("golden model not linked: ss_golden_selftest() returned 0");
    if (sel != SS_GOLDEN_MAGIC)
      tb_fail($sformatf("golden model self-test failed: SHA3-256 of the empty string is wrong (returned 'h%08h)", sel));
    if (!$value$plusargs("corrupt=%d", corrupt)) corrupt = 0;
    case (test)
      "sha3_256": run_vectors(SS_MODE_SHA3_256);
      "sha3_512": run_vectors(SS_MODE_SHA3_512);
      "shake128": run_vectors(SS_MODE_SHAKE128);
      "shake256": run_vectors(SS_MODE_SHAKE256);
      "f1600":    run_f1600();
      "trace":    run_trace();
      default:    tb_fail($sformatf("unknown +test=%s", test));
    endcase
    tb_done();
  end

endmodule
