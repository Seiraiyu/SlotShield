// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_tb_pkg: SlotShield's testbench result contract (env 1, design 1536, "Result contract").
//   tb_start(tb, test)  reads +seed=<n> (default 1) and prints TB_START
//   check(...)          used by `SS_CHECK / `SS_CHECK_EQ: counts checks and errors
//   tb_done()           prints TB_RESULT, then $fatal on zero checks or any error, else $finish
//   tb_fail(why)        prints TB_RESULT and $fatal now (watchdog; 1.B: UVM fatals)
//   tb_add(checks, errors)  fold checks and errors counted elsewhere (UVM) into the totals
// Every failure must end in $fatal, which ends the run with a non-zero status
// (IEEE 1800-2017 20.10). Subaya's PR check and ci/run also require the TB_RESULT
// line with errors=0 (subaya-platform #1172), so errors= must count every error.
package ss_tb_pkg;

  string       tb_name  = "unnamed";
  string       tb_test  = "none";
  int unsigned tb_seed  = 1;
  int unsigned n_checks = 0;
  int unsigned n_errors = 0;

  function automatic void tb_start(string tb, string test);
    int unsigned s;
    tb_name = tb;
    tb_test = test;
    if (!$value$plusargs("seed=%d", s)) s = 1;
    tb_seed = s;
    $display("TB_START tb=%s test=%s seed=%0d", tb_name, tb_test, tb_seed);
  endfunction

  function automatic void check(bit ok, string msg, string file, int line);
    n_checks++;
    if (!ok) begin
      n_errors++;
      $error("CHECK FAILED %s:%0d: %s", file, line, msg);
    end
  endfunction

  function automatic void tb_add(int unsigned checks, int unsigned errors);
    n_checks += checks;
    n_errors += errors;
  endfunction

  function automatic void result_line();
    $display("TB_RESULT tb=%s test=%s seed=%0d checks=%0d errors=%0d",
             tb_name, tb_test, tb_seed, n_checks, n_errors);
  endfunction

  function automatic void tb_fail(string why);
    n_errors++;
    result_line();
    $fatal(1, "%s", why);
  endfunction

  task automatic tb_done();
    result_line();
    if (n_checks == 0) $fatal(1, "%s made no checks", tb_name);
    if (n_errors != 0) $fatal(1, "%s: %0d of %0d checks failed", tb_name, n_errors, n_checks);
    $finish;
  endtask

endpackage
