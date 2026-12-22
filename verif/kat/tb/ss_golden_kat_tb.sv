// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_golden_kat_tb: proves the golden model reproduces every NIST ACVP
// ML-KEM-768 case (design 1595, "Proving the golden model"). Plain SV on the
// env 1 result contract, no UVM. Plusargs:
//   +test=keygen|encaps|decaps|ekcheck|dkcheck   which ACVP function
//   +vectors=/src/verif/kat/vectors/mlkem768_<test>.hex
//   +cases=<n>      the case count from VENDOR.md; the file's header must agree
//   +corrupt=<tcId> flip bit 0 of that case's expected K (or ek, or verdict): negative job only
`include "ss_tb_defs.svh"

module ss_golden_kat_tb;
  import ss_tb_pkg::*;
  import ss_golden_pkg::*;

  localparam int unsigned MEM_BYTES = 1 << 18;  // the largest file (decaps) is 186,804 bytes
  localparam int unsigned HDR = 16;
  localparam int unsigned MAXB = 8 * SS_MAX_BYTES;

  typedef bit [MAXB-1:0] field_t;

  bit [7:0]    mem [0:MEM_BYTES-1];
  logic        clk = 1'b0;
  string       test, path;
  int unsigned code, want_cases, n_cases, rec_len, corrupt;
  int unsigned done_cases = 0;

  always #5 clk = ~clk;
  ss_tb_watchdog #(.MAX_CYCLES(10_000)) u_wd (.i_clk(clk));

  function automatic int unsigned rd32(int unsigned off);
    return {mem[off+3], mem[off+2], mem[off+1], mem[off]};
  endfunction

  // n bytes from off, byte i at bits [8i+7:8i] (ss_golden_pkg's byte order).
  function automatic field_t field(int unsigned off, int unsigned n);
    field_t v = '0;
    for (int unsigned i = 0; i < n; i++) v[8*i +: 8] = mem[off+i];
    return v;
  endfunction

  function automatic field_t maybe_corrupt(int unsigned tcid, field_t v);
    if (corrupt != 0 && tcid == corrupt) v[0] = ~v[0];
    return v;
  endfunction

  // One check per field; a failure names the case, the field and the first differing byte.
  function automatic void check_field(string what, int unsigned tcid, field_t got, field_t exp, int unsigned n);
    int d = -1;
    int unsigned at;
    for (int unsigned i = 0; i < n && d < 0; i++) if (got[8*i +: 8] != exp[8*i +: 8]) d = int'(i);
    at = (d < 0) ? 0 : d;
    `SS_CHECK(d < 0, $sformatf("tcId=%0d field=%s: first differing byte %0d of %0d (got 'h%02h, expected 'h%02h)",
                                tcid, what, d, n, got[8*at +: 8], exp[8*at +: 8]))
  endfunction

  function automatic int unsigned code_of(string t);
    case (t)
      "keygen":  return 1;
      "encaps":  return 2;
      "decaps":  return 3;
      "ekcheck": return 4;
      "dkcheck": return 5;
      default:   tb_fail($sformatf("unknown +test=%s", t));
    endcase
    return 0;
  endfunction

  function automatic int unsigned rec_len_of(int unsigned c);
    case (c)
      1: return 8 + 2*SS_SEED_BYTES + SS_EK_BYTES + SS_DK_BYTES;                // 3656
      2: return 8 + SS_EK_BYTES + SS_SEED_BYTES + SS_CT_BYTES + SS_K_BYTES;     // 2344
      3: return 8 + 2*SS_SEED_BYTES + SS_DK_BYTES + SS_CT_BYTES + SS_K_BYTES;   // 3592
      4: return 8 + SS_EK_BYTES;                                                // 1192
      default: return 8 + SS_DK_BYTES;                                          // 2408
    endcase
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

  function automatic void load(int unsigned c);
    int fd = $fopen(path, "r");
    int unsigned end_at;
    if (fd == 0) tb_fail($sformatf("vector file not loaded: cannot open %s", path));
    $fclose(fd);
    $readmemh(path, mem);
    if ({mem[0], mem[1], mem[2], mem[3]} != 32'h53534B56)
      tb_fail($sformatf("vector file not loaded: no SSKV header in %s", path));
    if (mem[4] != 8'd1 || mem[5] != 8'(c))
      tb_fail($sformatf("vector format mismatch: version %0d function %0d, expected version 1 function %0d",
                        mem[4], mem[5], c));
    n_cases = rd32(8);
    rec_len = rd32(12);
    if (rec_len != rec_len_of(c))
      tb_fail($sformatf("vector format mismatch: record length %0d, expected %0d", rec_len, rec_len_of(c)));
    end_at = HDR + n_cases * rec_len;
    if (end_at + 4 > MEM_BYTES) tb_fail($sformatf("vector file too large: %0d bytes", end_at + 4));
    if ({mem[end_at], mem[end_at+1], mem[end_at+2], mem[end_at+3]} != 32'h454E4421)
      tb_fail($sformatf("vector file truncated: no END! trailer after %0d records", n_cases));
    `SS_CHECK_EQ(n_cases, want_cases, "case count: file header vs +cases (VENDOR.md)")
  endfunction

  function automatic void run_case(int unsigned c, int unsigned off);
    int unsigned tcid = rd32(off);
    bit [7:0]    flag = mem[off+7];
    int unsigned p = off + 8;
    bit [8*SS_EK_BYTES-1:0] ek;
    bit [8*SS_DK_BYTES-1:0] dk;
    bit [8*SS_CT_BYTES-1:0] ct;
    bit [8*SS_K_BYTES-1:0]  k;
    int verdict;
    case (c)
      1: begin  // keygen: d, z -> ek, dk
        ss_golden_mlkem768_keygen(field(p, 32), field(p+32, 32), ek, dk);
        check_field("ek", tcid, field_t'(ek), maybe_corrupt(tcid, field(p+64, SS_EK_BYTES)), SS_EK_BYTES);
        check_field("dk", tcid, field_t'(dk), field(p+64+SS_EK_BYTES, SS_DK_BYTES), SS_DK_BYTES);
      end
      2: begin  // encaps: ek, m -> c, K
        ss_golden_mlkem768_encaps(field(p, SS_EK_BYTES), field(p+SS_EK_BYTES, 32), ct, k);
        check_field("c", tcid, field_t'(ct), field(p+SS_EK_BYTES+32, SS_CT_BYTES), SS_CT_BYTES);
        check_field("k", tcid, field_t'(k), maybe_corrupt(tcid, field(p+SS_EK_BYTES+32+SS_CT_BYTES, 32)), 32);
      end
      3: begin  // decaps: dk (or the seed d, z), c -> K
        dk = field(p+64, SS_DK_BYTES);
        if (flag[0]) begin  // FIPS203-tr1 seed key format: expand d, z with KeyGen first
          bit [8*SS_DK_BYTES-1:0] dk_seed;
          ss_golden_mlkem768_keygen(field(p, 32), field(p+32, 32), ek, dk_seed);
          check_field("dk from seed", tcid, field_t'(dk_seed), field_t'(dk), SS_DK_BYTES);
          dk = dk_seed;
        end
        ss_golden_mlkem768_decaps(dk, field(p+64+SS_DK_BYTES, SS_CT_BYTES), k);
        check_field("k", tcid, field_t'(k), maybe_corrupt(tcid, field(p+64+SS_DK_BYTES+SS_CT_BYTES, 32)), 32);
      end
      4: begin  // ekcheck: ek -> pass/fail (FIPS 203 §7.2)
        verdict = ss_golden_mlkem768_ek_check(field(p, SS_EK_BYTES));
        check_field("ek_check verdict", tcid, field_t'(verdict), maybe_corrupt(tcid, field_t'(flag[0])), 1);
      end
      default: begin  // dkcheck: dk -> pass/fail (FIPS 203 §7.3)
        verdict = ss_golden_mlkem768_dk_check(field(p, SS_DK_BYTES));
        check_field("dk_check verdict", tcid, field_t'(verdict), maybe_corrupt(tcid, field_t'(flag[0])), 1);
      end
    endcase
  endfunction

  initial begin
    int sel;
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
    load(code);
    for (int unsigned i = 0; i < n_cases; i++) begin
      run_case(code, HDR + i * rec_len);
      done_cases++;
      @(negedge clk);  // let time pass, so the watchdog can see a stuck run
    end
    `SS_CHECK_EQ(done_cases, want_cases, "cases run vs +cases")
    tb_done();
  end

endmodule
