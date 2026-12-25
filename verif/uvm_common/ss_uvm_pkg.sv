// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_uvm_pkg: SlotShield's UVM base (env 1.B, design 1536, "UVM smoke test").
// Every UVM test extends ss_base_test, and every bench top ends in ss_run(); together they
// tie UVM to ss_tb_pkg's result contract:
//  - ss_fatal_catcher turns any UVM_FATAL into TB_RESULT + $fatal, with errors= counting
//    the UVM errors before it too. Stock uvm-core ends a fatal with $finish: exit 0 and
//    no TB_RESULT line, which the judges fail (they need TB_RESULT ... errors=0;
//    subaya-platform #1172) but without saying why. ss_run() installs it before
//    run_test(), so it also catches a fatal raised before any test exists (an unknown
//    +UVM_TESTNAME: neg-uvm-bogus-test).
//  - The phase timeout (SS_PHASE_TIMEOUT) turns a hang into PH_TIMEOUT, a fatal.
//  - report_phase hands the test's checks, extra_checks() (a scoreboard's) and the
//    UVM_ERROR + UVM_FATAL counts so far to ss_tb_pkg::tb_add; ss_run() hands over any
//    reported after it (final_phase: neg-uvm-late-error). Each is counted once.
// The bench top calls ss_tb_pkg::tb_start, sets its uvm_config_db entries, then calls
// ss_run(): finish_on_completion off, run_test(), the last count, ss_tb_pkg::tb_done().
// No time units are declared (uvm-core declares none): SS_PHASE_TIMEOUT is in the
// default unit, the same unit as the benches' #5 half-period.
`include "uvm_macros.svh"

package ss_uvm_pkg;
  import uvm_pkg::*;

  // 200_000 default units = 20_000 cycles of a 10-unit clock.
  localparam time SS_PHASE_TIMEOUT = 200_000;

  // UVM_ERROR + UVM_FATAL reports already handed to ss_tb_pkg, so each is counted once.
  int unsigned ss_folded_errors = 0;

  // Hands ss_tb_pkg the reports not yet counted. The guard keeps the unsigned
  // subtraction from wrapping (a reset_severity_counts() or a new report server
  // would make n smaller), which tb_add's modular add would turn into a false pass.
  function automatic void ss_fold_errors();
    uvm_report_server rs = uvm_report_server::get_server();
    int unsigned      n  = rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL);
    if (n > ss_folded_errors) ss_tb_pkg::tb_add(0, n - ss_folded_errors);
    ss_folded_errors = n;
  endfunction

  class ss_fatal_catcher extends uvm_report_catcher;
    `uvm_object_utils(ss_fatal_catcher)

    function new(string name = "ss_fatal_catcher");
      super.new(name);
    endfunction

    virtual function action_e catch();
      // The fatal's errors= counts the errors reported before it, plus the fatal
      // itself (tb_fail adds 1): never less than 1. Catchers run before the server
      // counts the report (uvm_report_server.svh:649 vs :695), so nothing is counted twice.
      if (get_severity() == UVM_FATAL) begin
        ss_fold_errors();
        ss_tb_pkg::tb_fail($sformatf("UVM_FATAL [%s] %s", get_id(), get_message()));
      end
      return THROW;
    endfunction
  endclass

  // One catcher for the whole run, installed before run_test() (ss_run) or, for a top
  // that doesn't call ss_run, by ss_base_test's build_phase.
  ss_fatal_catcher ss_catcher;

  function automatic void ss_install_catcher();
    if (ss_catcher == null) begin
      ss_catcher = ss_fatal_catcher::type_id::create("ss_catcher");
      uvm_report_cb::add(null, ss_catcher);
    end
  endfunction

  // Every UVM bench top's last step, after ss_tb_pkg::tb_start and its uvm_config_db sets.
  task automatic ss_run();
    ss_install_catcher();
    uvm_root::get().set_finish_on_completion(0);
    run_test();
    ss_fold_errors();
    ss_tb_pkg::tb_done();
  endtask

  class ss_base_test extends uvm_test;
    `uvm_component_utils(ss_base_test)

    protected int unsigned   m_checks;

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      ss_install_catcher();
      uvm_root::get().set_timeout(SS_PHASE_TIMEOUT, 1);
    endfunction

    // One counted check made by the test itself; a failure is UVM_ERROR "CHECK_FAILED".
    function void ss_check(bit ok, string what);
      m_checks++;
      if (!ok) `uvm_error("CHECK_FAILED", what)
    endfunction

    // Checks counted elsewhere (a scoreboard); a test with an env overrides it.
    virtual function int unsigned extra_checks();
      return 0;
    endfunction

    virtual function void report_phase(uvm_phase phase);
      super.report_phase(phase);
      ss_tb_pkg::tb_add(m_checks + extra_checks(), 0);
      ss_fold_errors();
    endfunction
  endclass

endpackage
