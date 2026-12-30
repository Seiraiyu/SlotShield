// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_uvm_tb: the engine's UVM bench (plan 5.B): SsMlkemTop inside SsMlkemLeakyWrap (which is
// SsMlkemTop exactly unless +leak or +flip is given: the negatives), at its two AXI4-Stream ports.
// Pick the test with +UVM_TESTNAME= (ss_mlkem_uvm_pkg). Response back-pressure: tready low on
// rsp_if.bp_pct percent of cycles (default 25), changed at negedges. The ownership and wipe
// checks (ss_mlkem_checks.svh) hand their counts to req_if for the test's end check. Ends through ss_tb_pkg::tb_done(), the same result contract as every bench.
`include "uvm_macros.svh"
`include "ss_mlkem_checks.svh"

module ss_mlkem_uvm_tb;
  import uvm_pkg::*;
  import ss_mlkem_uvm_pkg::*;

  logic clk   = 1'b0;
  logic rst_n = 1'b0;
  always #5 clk = ~clk;

  ss_mlkem_axis_if req_if (.clk(clk), .rst_n(rst_n));
  ss_mlkem_axis_if rsp_if (.clk(clk), .rst_n(rst_n));
  assign rsp_if.clr = req_if.clr;  // the response monitor drops an answer that a soft reset cut off

  SsMlkemLeakyWrap u_dut (
    .i_clk(clk), .i_rst_n(rst_n), .i_clr(req_if.clr),
    .i_tvalid(req_if.tvalid), .o_tready(req_if.tready), .i_tdata_sec(req_if.tdata), .i_tlast(req_if.tlast),
    .o_tvalid(rsp_if.tvalid), .i_tready(rsp_if.tready), .o_tdata_sec(rsp_if.tdata), .o_tlast(rsp_if.tlast)
  );

  // +drop_wipe (neg-mlkem-uvm-nowipe): the wipe checks never see a wipe, so they must fail. +drop_role
  // (neg-mlkem-uvm-norole): the ownership check is held in reset and sees nothing, so the test must fail.
  bit drop_wipe = 1'b0, drop_role = 1'b0;
  initial begin
    drop_wipe = $test$plusargs("drop_wipe");
    drop_role = $test$plusargs("drop_role");
  end
  `SS_MLKEM_CHECKS(a, u_dut.u_top, drop_wipe, drop_role)
  always @(a_wipes or a_owed) begin
    req_if.wipe_done = a_wipes;
    req_if.wipe_owed = a_owed;
  end
  always @(a_writes) req_if.role_writes = a_writes;
  always @(a_overlap) req_if.overlaps = a_overlap;
  always @(a_inside) req_if.doing = a_inside;

  // A hard stop past the UVM phase timeout (40M cycles).
  ss_tb_watchdog #(.MAX_CYCLES(50_000_000)) u_wd (.i_clk(clk));

  initial rsp_if.tready = 1'b0;
  always @(negedge clk) rsp_if.tready = ($urandom_range(99) >= rsp_if.bp_pct);

  initial begin
    repeat (3) @(negedge clk);
    rst_n = 1'b1;
  end

  initial begin
    string test;
    if (!$value$plusargs("UVM_TESTNAME=%s", test)) test = "none";
    ss_tb_pkg::tb_start("ss_mlkem_uvm_tb", test);
    uvm_config_db#(virtual ss_mlkem_axis_if)::set(null, "uvm_test_top*", "req_vif", req_if);
    uvm_config_db#(virtual ss_mlkem_axis_if)::set(null, "uvm_test_top*", "rsp_vif", rsp_if);
    ss_uvm_pkg::ss_run();
  end
endmodule
