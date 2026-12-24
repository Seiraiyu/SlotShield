// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_kat_stub_tb: the UVM KAT env on SsKatStub (ss 1.B, design 1595). Pick the test with
// +UVM_TESTNAME= (ss_kat_stub_uvm_pkg). Ends through ss_tb_pkg::tb_done(), the same
// result contract as every bench.
`include "uvm_macros.svh"

module ss_kat_stub_tb;
  import uvm_pkg::*;
  import ss_kat_stub_uvm_pkg::*;

  logic clk   = 1'b0;
  logic rst_n = 1'b0;
  always #5 clk = ~clk;

  ss_stream_if req_if (.clk(clk), .rst_n(rst_n));
  ss_stream_if rsp_if (.clk(clk), .rst_n(rst_n));

  SsKatStub u_dut (
    .i_clk(clk), .i_rst_n(rst_n),
    .i_req_valid(req_if.valid), .o_req_ready(req_if.ready), .i_req_data(req_if.data),
    .o_rsp_valid(rsp_if.valid), .i_rsp_ready(rsp_if.ready), .o_rsp_data(rsp_if.data)
  );

  // A hard stop past the UVM phase timeout (4M cycles).
  ss_tb_watchdog #(.MAX_CYCLES(5_000_000)) u_wd (.i_clk(clk));

  // Response back-pressure: ready about 3 cycles in 4, changed at negedges. The latency
  // check subtracts these stalls (plan ss 1.B, decision 3).
  initial rsp_if.ready = 1'b0;
  always @(negedge clk) rsp_if.ready = ($urandom_range(3) != 0);

  initial begin
    repeat (3) @(negedge clk);
    rst_n = 1'b1;
  end

  initial begin
    string test;
    if (!$value$plusargs("UVM_TESTNAME=%s", test)) test = "none";
    ss_tb_pkg::tb_start("ss_kat_stub_tb", test);
    uvm_config_db#(virtual ss_stream_if)::set(null, "uvm_test_top.env.agent*", "req_vif", req_if);
    uvm_config_db#(virtual ss_stream_if)::set(null, "uvm_test_top.env.agent*", "rsp_vif", rsp_if);
    uvm_root::get().set_finish_on_completion(0);
    run_test();
    ss_tb_pkg::tb_done();
  end
endmodule
