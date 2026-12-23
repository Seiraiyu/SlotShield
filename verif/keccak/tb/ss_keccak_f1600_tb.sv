// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_keccak_f1600_tb: SsKeccakF1600 against the golden permutation (design 1630 "Plain-SV benches";
// plan ss 2.B Task 3). Plain SV on the env 1 result contract. +test=perm:
//   the zero state, then +perms=<n> (default 200) random states: each is loaded, started, and must
//   finish with o_done exactly PERM_CYCLES (24) cycles after i_start, o_last high exactly once, and
//   o_state_sec equal to ss_golden_keccak_f1600 of the state;
//   then i_clear halfway through a permutation: the state is zero and idle at once, and the next
//   permutation is still right.
`include "ss_tb_defs.svh"

module ss_keccak_f1600_tb;
  import ss_tb_pkg::*;
  import ss_golden_pkg::*;
  import ssKeccakPkg::*;

  logic          clk = 1'b0;
  logic          rst_n = 1'b0;
  logic          clear = 1'b0;
  logic          load = 1'b0;
  logic          start = 1'b0;
  logic [1599:0] load_v = '0;
  logic          busy, last, done;
  logic [1599:0] st;
  string         test;

  always #5 clk = ~clk;
  ss_tb_watchdog #(.MAX_CYCLES(200_000)) u_wd (.i_clk(clk));

  SsKeccakF1600 u_dut (.i_clk(clk), .i_rst_n(rst_n), .i_clear(clear), .i_load(load), .i_load_sec(load_v),
                       .i_start(start), .o_busy(busy), .o_last(last), .o_done(done), .o_state_sec(st));

  function automatic bit [1599:0] rand_state();
    bit [1599:0] s;
    for (int i = 0; i < 50; i++) s[32*i +: 32] = $urandom;
    return s;
  endfunction

  // One check: got against want, naming the first differing lane.
  function automatic void check_state(string what, bit [1599:0] got, bit [1599:0] want);
    int bad = -1;
    int l0;
    for (int l = 24; l >= 0; l--) if (got[64*l +: 64] != want[64*l +: 64]) bad = l;
    l0 = (bad < 0) ? 0 : bad;
    `SS_CHECK(bad < 0, $sformatf("%s: first differing lane %0d (x=%0d y=%0d): got 'h%016h, expected 'h%016h",
                                 what, bad, l0 % 5, l0 / 5, got[64*l0 +: 64], want[64*l0 +: 64]))
  endfunction

  // Load s, start, wait for o_done; check the latency, o_last and the result.
  task automatic perm(input bit [1599:0] s, input string what);
    bit [1599:0] want;
    int unsigned n = 0;
    int unsigned lasts = 0;
    ss_golden_keccak_f1600(s, want);
    load   = 1'b1;
    load_v = s;
    @(negedge clk);
    load  = 1'b0;
    start = 1'b1;
    @(negedge clk);              // the cycle after the start cycle
    start = 1'b0;
    n     = 1;
    while (!done && n < 100) begin
      if (last) lasts++;
      @(negedge clk);
      n++;
    end
    `SS_CHECK_EQ(n, PERM_CYCLES, $sformatf("%s: latency, i_start to o_done, in cycles", what))
    `SS_CHECK_EQ(lasts, 1, $sformatf("%s: o_last cycles", what))
    check_state(what, st, want);
    @(negedge clk);
    `SS_CHECK(!done && !busy, $sformatf("%s: o_done is one cycle and the unit is idle after it", what))
  endtask

  task automatic t_perm();
    int unsigned n_perm;
    if (!$value$plusargs("perms=%d", n_perm)) n_perm = 200;
    perm('0, "zero state");
    for (int unsigned i = 0; i < n_perm; i++) perm(rand_state(), $sformatf("random state %0d", i));
    // i_clear halfway through: zero and idle at once, then the next permutation is still right.
    load   = 1'b1;
    load_v = rand_state();
    @(negedge clk);
    load  = 1'b0;
    start = 1'b1;
    @(negedge clk);
    start = 1'b0;
    repeat (11) @(negedge clk);
    clear = 1'b1;
    @(negedge clk);
    clear = 1'b0;
    `SS_CHECK(!busy && !done && st == '0, "i_clear mid-permutation: state zero, unit idle")
    perm(rand_state(), "the permutation after a clear");
  endtask

  initial begin
    if (!$value$plusargs("test=%s", test)) test = "perm";
    tb_start("ss_keccak_f1600_tb", test);
    void'($urandom(tb_seed));
    `SS_CHECK_EQ(ss_golden_selftest(), SS_GOLDEN_MAGIC, "golden model linked")
    repeat (2) @(negedge clk);
    rst_n = 1'b1;
    @(negedge clk);
    case (test)
      "perm":  t_perm();
      default: tb_fail($sformatf("unknown +test=%s", test));
    endcase
    tb_done();
  end
endmodule
