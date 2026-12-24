// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_uvm_pkg: SlotShield's UVM base (env 1.B, design 1536, "UVM smoke test").
// Every UVM test extends ss_base_test, which ties UVM to ss_tb_pkg's result contract:
//  - ss_fatal_catcher turns any UVM_FATAL into TB_RESULT + $fatal. Stock uvm-core
//    ends a fatal with $finish, whose exit status 0 would read as a pass on
//    Subaya's PR check.
//  - The phase timeout (SS_PHASE_TIMEOUT) turns a hang into PH_TIMEOUT, a fatal.
//  - report_phase hands the test's checks, extra_checks() (a scoreboard's) and the
//    UVM_ERROR + UVM_FATAL counts to ss_tb_pkg::tb_add.
// The bench top calls ss_tb_pkg::tb_start, runs run_test() with
// finish_on_completion off, then calls ss_tb_pkg::tb_done().
// No time units are declared (uvm-core declares none): SS_PHASE_TIMEOUT is in the
// default unit, the same unit as the benches' #5 half-period.
`include "uvm_macros.svh"

package ss_uvm_pkg;
  import uvm_pkg::*;

  // 200_000 default units = 20_000 cycles of a 10-unit clock.
  localparam time SS_PHASE_TIMEOUT = 200_000;

  class ss_fatal_catcher extends uvm_report_catcher;
    `uvm_object_utils(ss_fatal_catcher)

    function new(string name = "ss_fatal_catcher");
      super.new(name);
    endfunction

    virtual function action_e catch();
      if (get_severity() == UVM_FATAL)
        ss_tb_pkg::tb_fail($sformatf("UVM_FATAL [%s] %s", get_id(), get_message()));
      return THROW;
    endfunction
  endclass

  class ss_base_test extends uvm_test;
    `uvm_component_utils(ss_base_test)

    protected int unsigned   m_checks;
    protected ss_fatal_catcher m_catcher;

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    virtual function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      m_catcher = ss_fatal_catcher::type_id::create("m_catcher");
      uvm_report_cb::add(null, m_catcher);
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
      uvm_report_server rs;
      super.report_phase(phase);
      rs = uvm_report_server::get_server();
      ss_tb_pkg::tb_add(m_checks + extra_checks(),
                        rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL));
    endfunction
  endclass

endpackage
