// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_keccak_core_tb: SsKeccakCore against NIST's FIPS 202 vectors, the golden model and the cycle
// formula (design 1630 "Plain-SV benches"; plan ss 2.B Task 6). Plain SV on the env 1 result
// contract, no UVM. Plusargs:
//   +test=sha3_256|sha3_512|shake128|shake256  every case of that mode's SSKH file (+vectors=, +cases=)
//         trace   +trace_rand=<n> random ML-KEM-768 keygen, encaps, decaps and tampered decaps: every
//                 Keccak call the golden model makes is replayed through the core
//         rand    +jobs=<n> random modes, lengths, input gaps, output back-pressure and aborts
//   +corrupt=<r>  flip bit 0 of record r's NIST answer (1-based): neg-keccak-corrupt only
//   +seed=<n>     (default 1)
// Every job is checked against the golden streaming sponge, against NIST or the recorded call where
// there is one, and against the cycle formula (SsKeccakCore's header): the cycles from the command to
// the last word taken, minus the cycles the bench itself stalled, must equal the formula exactly.
// That is the plain-bench latency check (design 1630 "Constant-time by construction").
// LEAK = 1 puts SsKeccakLeakyWrap in the core's place (ss_keccak_leak_tb, neg-keccak-leak).
`include "ss_tb_defs.svh"

module ss_keccak_core_tb #(
  parameter bit LEAK = 1'b0
);
  import ss_tb_pkg::*;
  import ss_golden_pkg::*;
  import ss_kat202_vec_pkg::*;
  import ssKeccakPkg::*;

  localparam int unsigned MAXW = 2048;   // words: an 8,238-byte message, a 2,400-byte trace call

  logic        clk = 1'b0;
  logic        rst_n = 1'b0;
  logic        cmd_valid = 1'b0;
  logic        cmd_ready;
  mode_e       cmd_mode = MODE_SHA3_256;
  logic        in_valid = 1'b0;
  logic        in_ready;
  logic [63:0] in_data = '0;
  logic        in_last = 1'b0;
  logic [3:0]  in_bytes = '0;
  logic        out_valid;
  logic        out_ready = 1'b0;
  logic [63:0] out_data;
  logic        stop = 1'b0;

  string       test;
  int unsigned corrupt, gap_pct, bp_pct;
  int unsigned n_jobs = 0;
  string       abort_phase;
  bit [63:0]   msg_w  [0:MAXW-1];   // the job's input words
  bit [63:0]   exp_w  [0:MAXW-1];   // NIST's answer, or the recorded call's output
  bit [63:0]   gold_w [0:MAXW-1];   // the golden sponge's output
  bit [63:0]   out_w  [0:MAXW-1];   // what the DUT gave

  always #5 clk = ~clk;
  ss_tb_watchdog #(.MAX_CYCLES(20_000_000)) u_wd (.i_clk(clk));

  generate
    if (LEAK) begin: l_leak
      SsKeccakLeakyWrap u_dut (
        .i_clk(clk), .i_rst_n(rst_n), .i_cmd_valid(cmd_valid), .o_cmd_ready(cmd_ready), .i_cmd_mode(cmd_mode),
        .i_in_valid(in_valid), .o_in_ready(in_ready), .i_in_data_sec(in_data), .i_in_last(in_last),
        .i_in_bytes(in_bytes), .o_out_valid(out_valid), .i_out_ready(out_ready), .o_out_data_sec(out_data),
        .i_stop(stop));
    end else begin: l_core
      SsKeccakCore u_dut (
        .i_clk(clk), .i_rst_n(rst_n), .i_cmd_valid(cmd_valid), .o_cmd_ready(cmd_ready), .i_cmd_mode(cmd_mode),
        .i_in_valid(in_valid), .o_in_ready(in_ready), .i_in_data_sec(in_data), .i_in_last(in_last),
        .i_in_bytes(in_bytes), .o_out_valid(out_valid), .i_out_ready(out_ready), .o_out_data_sec(out_data),
        .i_stop(stop));
    end
  endgenerate

  // Protocol checks (design 1630 "Protocol checks"; K2). A failure counts one error.
  a_out_held: assert property (@(posedge clk) disable iff (!rst_n)
                               (out_valid && !out_ready && !stop) |=> (out_valid && $stable(out_data)))
    else ss_tb_pkg::check(1'b0, "a_out_held: a beat was withdrawn or changed before it was taken", `__FILE__, `__LINE__);
  a_ready_excl: assert property (@(posedge clk) disable iff (!rst_n) !(in_ready && cmd_ready))
    else ss_tb_pkg::check(1'b0, "a_ready_excl: o_in_ready and o_cmd_ready both high", `__FILE__, `__LINE__);
  a_bytes_ok: assert property (@(posedge clk) disable iff (!rst_n) !(in_valid && in_last && in_bytes > 4'd8))
    else ss_tb_pkg::check(1'b0, "a_bytes_ok: the bench sent i_in_bytes > 8", `__FILE__, `__LINE__);

  function automatic string mode_name(mode_e m);
    case (m)
      MODE_SHA3_256: return "SHA3-256";
      MODE_SHA3_512: return "SHA3-512";
      MODE_SHAKE128: return "SHAKE128";
      default:       return "SHAKE256";
    endcase
  endfunction

  // The cycle formula (SsKeccakCore's header; design 1630 "Datapath and control").
  function automatic int unsigned formula(mode_e m, int unsigned nw, int unsigned last_bytes, int unsigned ow);
    int unsigned rl   = f_rate_lanes(m);
    int unsigned mb   = 8 * (nw - 1) + last_bytes;
    int unsigned b    = (mb + 1 + 8 * rl - 1) / (8 * rl);
    int unsigned s    = (ow + rl - 1) / rl - 1;
    return 1 + nw + ((last_bytes == 8) ? 1 : 0) + 24 * b + ow + 24 * s;
  endfunction

  // gold_w[0 .. ow-1]: the golden sponge on msg_w, fed exactly as the DUT is.
  function automatic void golden(mode_e m, int unsigned nw, int unsigned last_bytes, int unsigned ow);
    int h = ss_golden_sponge_new(int'(m));
    if (h < 0) tb_fail($sformatf("no golden sponge free: ss_golden_sponge_new(%0d) returned %0d", int'(m), h));
    for (int unsigned k = 0; k < nw; k++)
      ss_golden_sponge_absorb(h, msg_w[k], (k == nw - 1) ? int'(last_bytes) : 8);
    ss_golden_sponge_finish(h);
    for (int unsigned k = 0; k < ow; k++) ss_golden_sponge_squeeze(h, gold_w[k]);
    ss_golden_sponge_free(h);
  endfunction

  // One check: out_w against exp_w (against_gold = 0) or gold_w (1), the last word masked to ob_last bytes.
  function automatic void compare(string origin, bit against_gold, int unsigned ow, int unsigned ob_last);
    int        bad = -1;
    bit [63:0] m, w, got_bad, want_bad;
    for (int unsigned k = 0; k < ow; k++) begin
      m = (k == ow - 1 && ob_last < 8) ? (64'h1 << (8 * ob_last)) - 64'h1 : 64'hFFFF_FFFF_FFFF_FFFF;
      w = against_gold ? gold_w[k] : exp_w[k];
      if (bad < 0 && ((out_w[k] ^ w) & m) != 64'h0) begin
        bad      = int'(k);
        got_bad  = out_w[k] & m;
        want_bad = w & m;
      end
    end
    `SS_CHECK(bad < 0, $sformatf("%s: vs %s, first differing output word %0d of %0d (got 'h%016h, expected 'h%016h)",
                                 origin, against_gold ? "the golden sponge" : "the expected answer", bad, ow,
                                 got_bad, want_bad))
  endfunction

  // One job through the DUT. msg_w[0 .. nw-1] are sent, the last with last_bytes (0..8) valid bytes;
  // ow words are taken into out_w. Input gaps and output back-pressure at gap_pct/bp_pct. abort_at > 0:
  // pulse i_stop in that cycle instead, and record where the DUT was (abort_phase). cycles counts from
  // the command cycle to the cycle the last word is taken, both included; stalls counts the cycles the
  // bench caused: the DUT ready for a word and none offered, or a beat offered and not taken.
  task automatic run_job(input mode_e m, input int unsigned nw, input int unsigned last_bytes,
                         input int unsigned ow, input int unsigned abort_at,
                         output int unsigned cycles, output int unsigned stalls);
    int unsigned sent = 0;
    int unsigned got  = 0;
    bit          in_x, out_x;
    if (!cmd_ready) tb_fail("the core is not idle at the start of a job");
    cmd_valid = 1'b1;
    cmd_mode  = m;
    cycles    = 1;
    stalls    = 0;
    @(negedge clk);
    cmd_valid = 1'b0;
    while (got < ow) begin
      cycles++;
      if (abort_at != 0 && cycles == abort_at) begin
        abort_phase = in_ready ? "absorb" : (out_valid ? "squeeze" : "permute");
        in_valid  = 1'b0;
        out_ready = 1'b0;
        stop      = 1'b1;
        @(negedge clk);
        stop = 1'b0;
        return;
      end
      if (sent < nw) begin
        if (!in_valid) in_valid = ($urandom_range(99, 0) >= gap_pct);
        in_data  = msg_w[sent];
        in_last  = (sent == nw - 1);
        in_bytes = (sent == nw - 1) ? 4'(last_bytes) : 4'd8;
      end else begin
        in_valid = 1'b0;
      end
      out_ready = ($urandom_range(99, 0) >= bp_pct);
      if (in_ready && !in_valid && sent < nw) stalls++;
      if (out_valid && !out_ready) stalls++;
      in_x  = in_valid && in_ready;
      out_x = out_valid && out_ready;
      if (out_x) begin
        out_w[got] = out_data;
        got++;
      end
      if (cycles > 100_000) tb_fail($sformatf("job %0d did not finish within 100000 cycles", n_jobs + 1));
      @(negedge clk);
      if (in_x) begin
        sent++;
        in_valid = 1'b0;
      end
    end
    out_ready = 1'b0;
    stop      = 1'b1;
    @(negedge clk);
    stop = 1'b0;
  endtask

  // One checked job: the golden sponge, the DUT, then output and latency checks. cyc_out: the job's
  // cycles net of bench stalls (the cost the formula predicts).
  task automatic one(input string origin, input mode_e m, input int unsigned nw, input int unsigned last_bytes,
                     input int unsigned ow, input int unsigned ob_last, input bit has_exp,
                     output int unsigned cyc_out);
    int unsigned cycles, stalls;
    if (nw > MAXW || ow > MAXW) tb_fail($sformatf("%s: %0d or %0d words, more than %0d", origin, nw, ow, MAXW));
    golden(m, nw, last_bytes, ow);
    run_job(m, nw, last_bytes, ow, 0, cycles, stalls);
    n_jobs++;
    if (has_exp) compare(origin, 1'b0, ow, ob_last);
    compare(origin, 1'b1, ow, ob_last);
    cyc_out = cycles - stalls;
    `SS_CHECK_EQ(cyc_out, formula(m, nw, last_bytes, ow),
                 $sformatf("%s: latency (cycles less bench stalls) vs the cycle formula", origin))
  endtask

  // Every case of one SSKH file (design 1630 "FIPS 202 vectors"), no gaps, no back-pressure.
  task automatic run_acvp(mode_e m);
    string       path, why;
    int unsigned want_cases, mb, ob, nw, ow, cyc;
    if (!$value$plusargs("vectors=%s", path)) tb_fail("no +vectors=<file>");
    if (!$value$plusargs("cases=%d", want_cases)) tb_fail("no +cases=<n>");
    why = k202_load(path, int'(m));
    if (why != "") tb_fail(why);
    `SS_CHECK_EQ(k202_cases, want_cases, "case count: file header vs +cases (VENDOR.md)")
    for (int unsigned r = 0; r < k202_cases; r++) begin
      mb = k202_msg_bytes(r);
      ob = k202_out_bytes(r);
      nw = (mb == 0) ? 1 : k202_words(mb);
      ow = k202_words(ob);
      msg_w[0] = '0;
      for (int unsigned k = 0; k < k202_words(mb); k++) msg_w[k] = k202_msg_word(r, k);
      for (int unsigned k = 0; k < ow; k++) exp_w[k] = k202_md_word(r, k);
      if (corrupt == r + 1) exp_w[0][0] = ~exp_w[0][0];
      one(k202_origin(r), m, nw, mb - 8 * (nw - 1), ow, ob - 8 * (ow - 1), 1'b1, cyc);
    end
    `SS_CHECK_EQ(n_jobs, want_cases, "records run vs +cases")
  endtask

  // Every Keccak call recorded since ss_golden_trace_begin(), replayed through the DUT.
  task automatic replay(string op, int unsigned j, int want_calls);
    int          n = ss_golden_trace_end();
    int          md, ib, ob;
    int unsigned nw, ow, cyc;
    int unsigned total = 0;
    if (n < 0) tb_fail($sformatf("trace overflow: %s job %0d", op, j));
    `SS_CHECK_EQ(n, want_calls, $sformatf("%s job %0d: Keccak calls recorded", op, j))
    for (int i = 0; i < n; i++) begin
      ss_golden_trace_call(i, md, ib, ob);
      if (md < 0 || md > 3 || ib <= 0) tb_fail($sformatf("%s job %0d call %0d: mode %0d, %0d bytes in", op, j, i + 1, md, ib));
      nw = k202_words(ib);
      ow = k202_words(ob);
      if (nw > MAXW || ow > MAXW) tb_fail($sformatf("%s job %0d call %0d too long", op, j, i + 1));
      for (int k = 0; k < int'(nw); k++) ss_golden_trace_in_word(i, k, msg_w[k]);
      for (int k = 0; k < int'(ow); k++) ss_golden_trace_out_word(i, k, exp_w[k]);
      one($sformatf("trace %s job %0d call %0d/%0d (%s in=%0dB out=%0dB)", op, j, i + 1, n,
                    mode_name(mode_e'(md)), ib, ob),
          mode_e'(md), nw, ib - 8 * (nw - 1), ow, ob - 8 * (ow - 1), 1'b1, cyc);
      total += cyc;
    end
    $display("KECCAK op=%s job=%0d calls=%0d core_cycles=%0d", op, j, n, total);
  endtask

  // Random ML-KEM-768 jobs with host-supplied seeds (the 2026-12-17 pivot), every Keccak call replayed.
  task automatic run_trace();
    int unsigned              n_rand;
    bit [8*SS_SEED_BYTES-1:0] d, z, m;
    bit [8*SS_EK_BYTES-1:0]   ek;
    bit [8*SS_DK_BYTES-1:0]   dk;
    bit [8*SS_CT_BYTES-1:0]   ct, ct_bad;
    bit [8*SS_K_BYTES-1:0]    k, k2, k3;
    int unsigned              flip;
    if (!$value$plusargs("trace_rand=%d", n_rand)) n_rand = 8;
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
      flip   = $urandom_range(8 * SS_CT_BYTES - 1);   // drawn once, so the bit read is the bit written (RyuSimAlt#898)
      ct_bad = ct;
      ct_bad[flip] ^= 1'b1;
      ss_golden_trace_begin();
      ss_golden_mlkem768_decaps(dk, ct_bad, k3);
      replay($sformatf("decaps-tampered(bit %0d)", flip), j, 18);
      `SS_CHECK(k3 != k, $sformatf("job %0d: tampered decaps K differs from encaps K", j))
    end
  endtask

  // Random jobs: every mode, messages of 0 .. 3 blocks + 8 bytes (both last-word forms when the length
  // is a multiple of 8), 1 .. 4 blocks of output, 25 % input gaps and output back-pressure, and about
  // one job in ten abandoned by i_stop at a random cycle. The job after an abort must be right.
  task automatic run_rand();
    int unsigned n_rand, rl, mb, nw, lb, ow, cyc, cycles, stalls;
    int unsigned n_abort_in = 0;
    int unsigned n_abort_out = 0;
    mode_e       m;
    if (!$value$plusargs("jobs=%d", n_rand)) n_rand = 400;
    gap_pct = 25;
    bp_pct  = 25;
    for (int unsigned j = 0; j < n_rand; j++) begin
      m  = mode_e'($urandom_range(3, 0));
      rl = f_rate_lanes(m);
      mb = $urandom_range(3 * 8 * rl + 8, 0);
      for (int unsigned k = 0; k <= mb / 8; k++) msg_w[k] = {$urandom, $urandom};   // bytes past mb are junk
      if (mb == 0 || (mb % 8 == 0 && $urandom_range(1, 0) == 1)) begin
        nw = mb / 8 + 1;                // an empty last word
        lb = 0;
      end else begin
        nw = (mb + 7) / 8;
        lb = mb - 8 * (nw - 1);
      end
      ow = $urandom_range(4 * rl, 1);
      if ($urandom_range(9, 0) == 0) begin
        run_job(m, nw, lb, ow, $urandom_range(formula(m, nw, lb, ow), 2), cycles, stalls);
        if (abort_phase == "absorb") n_abort_in++;
        if (abort_phase == "squeeze") n_abort_out++;
      end else begin
        one($sformatf("random job %0d (%s msg=%0dB in %0d words, out=%0d words)", j, mode_name(m), mb, nw, ow),
            m, nw, lb, ow, 8, 1'b0, cyc);
      end
    end
    $display("RAND jobs=%0d checked=%0d aborted_in_absorb=%0d aborted_in_squeeze=%0d",
             n_rand, n_jobs, n_abort_in, n_abort_out);
    `SS_CHECK(n_abort_in > 0 && n_abort_out > 0, "aborts happened both mid-absorb and mid-squeeze")
  endtask

  initial begin
    int sel;
    if (!$value$plusargs("test=%s", test)) test = "sha3_256";
    tb_start(LEAK ? "ss_keccak_leak_tb" : "ss_keccak_core_tb", test);
    void'($urandom(tb_seed));
    sel = ss_golden_selftest();
    if (sel != SS_GOLDEN_MAGIC) tb_fail($sformatf("golden model not linked or broken: selftest 'h%08h", sel));
    `SS_CHECK_EQ(int'(MODE_SHA3_256), SS_MODE_SHA3_256, "mode code: SHA3-256")
    `SS_CHECK_EQ(int'(MODE_SHA3_512), SS_MODE_SHA3_512, "mode code: SHA3-512")
    `SS_CHECK_EQ(int'(MODE_SHAKE128), SS_MODE_SHAKE128, "mode code: SHAKE128")
    `SS_CHECK_EQ(int'(MODE_SHAKE256), SS_MODE_SHAKE256, "mode code: SHAKE256")
    if (!$value$plusargs("corrupt=%d", corrupt)) corrupt = 0;
    gap_pct = 0;
    bp_pct  = 0;
    repeat (2) @(negedge clk);
    rst_n = 1'b1;
    @(negedge clk);
    case (test)
      "sha3_256": run_acvp(MODE_SHA3_256);
      "sha3_512": run_acvp(MODE_SHA3_512);
      "shake128": run_acvp(MODE_SHAKE128);
      "shake256": run_acvp(MODE_SHAKE256);
      "trace":    run_trace();
      "rand":     run_rand();
      default:    tb_fail($sformatf("unknown +test=%s", test));
    endcase
    tb_done();
  end
endmodule
