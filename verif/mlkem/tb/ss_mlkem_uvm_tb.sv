// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_uvm_tb: the engine's UVM bench (plan 5.B): SsMlkemTop inside SsMlkemLeakyWrap (which is
// SsMlkemTop exactly unless +leak or +flip is given: the negatives), at its two AXI4-Stream ports.
// Pick the test with +UVM_TESTNAME= (ss_mlkem_uvm_pkg). Response back-pressure: tready low on
// rsp_if.bp_pct percent of cycles (default 25), changed at negedges. The wipe check watches the
// sequencer; its counts go to req_if for the test's end check. Ends through ss_tb_pkg::tb_done(), the same result contract as every bench.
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

  // +drop_wipe (neg-mlkem-uvm-nowipe): the checker never sees a wipe, so it must fail.
  bit drop_wipe = 1'b0;
  initial drop_wipe = $test$plusargs("drop_wipe");
  int unsigned wipes, owed;
  ss_mlkem_wipe_check u_wipe (
    .clk(clk), .rst_n(u_dut.u_top.rst_e_n_q),
    .en(u_dut.u_top.u_eng.u_seq.o_wipe_en && !drop_wipe), .addr(u_dut.u_top.u_eng.u_seq.o_wipe_addr),
    .job_begin(u_dut.u_top.u_eng.u_seq.o_job_begin), .wipe_req(u_dut.u_top.u_eng.u_seq.i_wipe_req),
    .o_wipes(wipes), .o_owed(owed)
  );

  // The polynomial slots' port contract (sim 28866). Its count goes to req_if for the test's end check.
  // +drop_role (neg-mlkem-uvm-norole): the checker is held in reset and sees nothing, so the test must fail.
  bit drop_role = 1'b0;
  initial drop_role = $test$plusargs("drop_role");
  int unsigned role_writes;
  ss_mlkem_role_check u_role (
    .clk(clk), .rst_n(u_dut.u_top.rst_e_n_q && !drop_role), .kind(u_dut.u_top.u_eng.uop.kind), .op(u_dut.u_top.u_eng.uop.op),
    .sel_f(u_dut.u_top.u_eng.u_pf.i_sel_f), .sel_g(u_dut.u_top.u_eng.u_pf.i_sel_g), .sel_d(u_dut.u_top.u_eng.u_pf.i_sel_d),
    .f_ra_a(u_dut.u_top.u_eng.u_pf.i_f_rd_addr_a), .f_ra_b(u_dut.u_top.u_eng.u_pf.i_f_rd_addr_b),
    .g_ra_a(u_dut.u_top.u_eng.u_pf.i_g_rd_addr_a),
    .d_ra_a(u_dut.u_top.u_eng.u_pf.i_d_rd_addr_a), .d_ra_b(u_dut.u_top.u_eng.u_pf.i_d_rd_addr_b),
    .f_we(u_dut.u_top.u_eng.u_pf.i_f_wr_en), .d_we_a(u_dut.u_top.u_eng.u_pf.i_d_wr_en_a), .d_we_b(u_dut.u_top.u_eng.u_pf.i_d_wr_en_b),
    .f_wr_a({u_dut.u_top.u_eng.u_pf.i_f_wr_addr_a, u_dut.u_top.u_eng.u_pf.i_f_wr_data_a_sec}),
    .f_wr_b({u_dut.u_top.u_eng.u_pf.i_f_wr_addr_b, u_dut.u_top.u_eng.u_pf.i_f_wr_data_b_sec}),
    .d_wr_a({u_dut.u_top.u_eng.u_pf.i_d_wr_addr_a, u_dut.u_top.u_eng.u_pf.i_d_wr_data_a_sec}),
    .d_wr_b({u_dut.u_top.u_eng.u_pf.i_d_wr_addr_b, u_dut.u_top.u_eng.u_pf.i_d_wr_data_b_sec}),
    .o_writes(role_writes)
  );

  always @(wipes or owed) begin
    req_if.wipe_done = wipes;
    req_if.wipe_owed = owed;
  end
  always @(role_writes) req_if.role_writes = role_writes;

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
