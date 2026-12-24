// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_golden_kat_tb: proves the golden model reproduces every NIST ACVP
// ML-KEM-768 case (design 1595, "Proving the golden model"). Plain SV on the
// env 1 result contract, no UVM. Reads vectors through ss_kat_vec_pkg (ss 1.B),
// the same reader the UVM KAT env uses. Plusargs:
//   +test=keygen|encaps|decaps|ekcheck|dkcheck   which ACVP function
//   +vectors=/src/verif/kat/vectors/mlkem768_<test>.hex
//   +cases=<n>      the case count from VENDOR.md; the file's header must agree
//   +corrupt=<tcId> flip bit 0 of that case's expected K (or ek, or verdict): negative job only
`include "ss_tb_defs.svh"

module ss_golden_kat_tb;
  import ss_tb_pkg::*;
  import ss_golden_pkg::*;
  import ss_kat_vec_pkg::*;

  logic        clk = 1'b0;
  string       test, path;
  int unsigned code, want_cases, corrupt;
  int unsigned done_cases = 0;

  always #5 clk = ~clk;
  ss_tb_watchdog #(.MAX_CYCLES(10_000)) u_wd (.i_clk(clk));

  function automatic field_t maybe_corrupt(int unsigned tcid, field_t v);
    if (corrupt != 0 && tcid == corrupt) v[0] = ~v[0];
    return v;
  endfunction

  // One check per field; a failure names the case, the field and the first differing byte.
  function automatic void check_field(string what, int unsigned tcid, field_t got, field_t exp, int unsigned n);
    int          d  = first_diff(got, exp, n);
    int unsigned at = (d < 0) ? 0 : d;
    `SS_CHECK(d < 0, $sformatf("tcId=%0d field=%s: first differing byte %0d of %0d (got 'h%02h, expected 'h%02h)",
                                tcid, what, d, n, got[8*at +: 8], exp[8*at +: 8]))
  endfunction

  // The DPI round trip: catches a marshalling fault before any crypto is blamed.
  function automatic void check_echo();
    field_t in, out, want;
    for (int unsigned i = 0; i < SS_MAX_BYTES; i++) begin
      in[8*i +: 8]   = 8'((i * 7 + 3) & 'hff);
      want[8*i +: 8] = 8'(((i * 7 + 3) ^ i) & 'hff);
    end
    ss_golden_echo(in, out);
    check_field("dpi echo", 0, out, want, SS_MAX_BYTES);
  endfunction

  function automatic void run_case(int unsigned i);
    ss_kat_case_t t = get_case(i);
    bit [8*SS_EK_BYTES-1:0] ek;
    bit [8*SS_DK_BYTES-1:0] dk;
    bit [8*SS_CT_BYTES-1:0] ct;
    bit [8*SS_K_BYTES-1:0]  k;
    int verdict;
    case (t.op)
      SS_KAT_KEYGEN: begin  // d, z -> ek, dk
        ss_golden_mlkem768_keygen(t.d, t.z, ek, dk);
        check_field("ek", t.tcid, field_t'(ek), maybe_corrupt(t.tcid, field_t'(t.ek)), SS_EK_BYTES);
        check_field("dk", t.tcid, field_t'(dk), field_t'(t.dk), SS_DK_BYTES);
      end
      SS_KAT_ENCAPS: begin  // ek, m -> c, K
        ss_golden_mlkem768_encaps(t.ek, t.m, ct, k);
        check_field("c", t.tcid, field_t'(ct), field_t'(t.ct), SS_CT_BYTES);
        check_field("k", t.tcid, field_t'(k), maybe_corrupt(t.tcid, field_t'(t.k)), SS_K_BYTES);
      end
      SS_KAT_DECAPS: begin  // dk (or the seed d, z), c -> K
        dk = t.dk;
        if (t.flag) begin  // FIPS203-tr1 seed key format: expand d, z with KeyGen first
          bit [8*SS_DK_BYTES-1:0] dk_seed;
          ss_golden_mlkem768_keygen(t.d, t.z, ek, dk_seed);
          check_field("dk from seed", t.tcid, field_t'(dk_seed), field_t'(t.dk), SS_DK_BYTES);
          dk = dk_seed;
        end
        ss_golden_mlkem768_decaps(dk, t.ct, k);
        check_field("k", t.tcid, field_t'(k), maybe_corrupt(t.tcid, field_t'(t.k)), SS_K_BYTES);
      end
      SS_KAT_EKCHECK: begin  // ek -> pass/fail (FIPS 203 §7.2)
        verdict = ss_golden_mlkem768_ek_check(t.ek);
        check_field("ek_check verdict", t.tcid, field_t'(verdict), maybe_corrupt(t.tcid, field_t'(t.flag)), 1);
      end
      default: begin  // dkcheck: dk -> pass/fail (FIPS 203 §7.3)
        verdict = ss_golden_mlkem768_dk_check(t.dk);
        check_field("dk_check verdict", t.tcid, field_t'(verdict), maybe_corrupt(t.tcid, field_t'(t.flag)), 1);
      end
    endcase
  endfunction

  initial begin
    int    sel;
    string why;
    if (!$value$plusargs("test=%s", test)) test = "keygen";
    tb_start("ss_golden_kat_tb", test);
    sel = ss_golden_selftest();
    if (sel == 0) tb_fail("golden model not linked: ss_golden_selftest() returned 0");
    if (sel != SS_GOLDEN_MAGIC)
      tb_fail($sformatf("golden model self-test failed: SHA3-256 of the empty string is wrong (returned 'h%08h)", sel));
    check_echo();
    if (!$value$plusargs("vectors=%s", path)) tb_fail("no +vectors=<file>");
    if (!$value$plusargs("cases=%d", want_cases)) tb_fail("no +cases=<n>");
    if (!$value$plusargs("corrupt=%d", corrupt)) corrupt = 0;
    code = code_of(test);
    if (code == 0) tb_fail($sformatf("unknown +test=%s", test));
    why = load(path, code);
    if (why != "") tb_fail(why);
    `SS_CHECK_EQ(cur_cases, want_cases, "case count: file header vs +cases (VENDOR.md)")
    for (int unsigned i = 0; i < cur_cases; i++) begin
      run_case(i);
      done_cases++;
      @(negedge clk);  // let time pass, so the watchdog can see a stuck run
    end
    `SS_CHECK_EQ(done_cases, want_cases, "cases run vs +cases")
    tb_done();
  end

endmodule
