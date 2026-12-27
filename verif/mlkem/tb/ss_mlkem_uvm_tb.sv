// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_uvm_tb: the engine's UVM bench (plan 5.B): SsMlkemTop inside SsMlkemLeakyWrap (which is
// SsMlkemTop exactly unless +leak or +flip is given: the negatives), at its two AXI4-Stream ports.
// Pick the test with +UVM_TESTNAME= (ss_mlkem_uvm_pkg). Response back-pressure: tready low on
// rsp_if.bp_pct percent of cycles (default 25), changed at negedges. The wipe check watches the
// sequencer. Ends through ss_tb_pkg::tb_done(), the same result contract as every bench.
`include "uvm_macros.svh"

module ss_mlkem_uvm_tb;
  import uvm_pkg::*;
  import ss_mlkem_uvm_pkg::*;

  logic clk   = 1'b0;
  logic rst_n = 1'b0;
  always #5 clk = ~clk;

  ss_mlkem_axis_if req_if (.clk(clk), .rst_n(rst_n));
  ss_mlkem_axis_if rsp_if (.clk(clk), .rst_n(rst_n));

  SsMlkemLeakyWrap u_dut (
    .i_clk(clk), .i_rst_n(rst_n), .i_clr(req_if.clr),
    .i_tvalid(req_if.tvalid), .o_tready(req_if.tready), .i_tdata_sec(req_if.tdata), .i_tlast(req_if.tlast),
    .o_tvalid(rsp_if.tvalid), .i_tready(rsp_if.tready), .o_tdata_sec(rsp_if.tdata), .o_tlast(rsp_if.tlast)
  );

  ss_mlkem_wipe_check u_wipe (
    .clk(clk), .rst_n(u_dut.u_top.rst_e_n_q),
    .en(u_dut.u_top.u_eng.u_seq.o_wipe_en), .addr(u_dut.u_top.u_eng.u_seq.o_wipe_addr)
  );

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
