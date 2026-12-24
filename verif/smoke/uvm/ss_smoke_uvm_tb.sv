// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_smoke_uvm_tb: env 1.B's UVM smoke bench (design 1536). Pick the test
// with +UVM_TESTNAME=<test> (see ss_smoke_uvm_pkg). Ends through
// ss_tb_pkg::tb_done(), so it follows the same result contract as plain benches.
`include "uvm_macros.svh"

module ss_smoke_uvm_tb;
  import uvm_pkg::*;
  import ss_smoke_uvm_pkg::*;

  logic clk   = 1'b0;
  logic rst_n = 1'b0;
  always #5 clk = ~clk;

  ss_stream_if in_if  (.clk(clk), .rst_n(rst_n));
  ss_stream_if out_if (.clk(clk), .rst_n(rst_n));

  SsSmokeIncr #(.W(8)) u_dut (
    .i_clk(clk), .i_rst_n(rst_n),
    .i_valid(in_if.valid),  .o_ready(in_if.ready),  .i_data(in_if.data),
    .o_valid(out_if.valid), .i_ready(out_if.ready), .o_data(out_if.data)
  );

  // A hard stop well past the UVM phase timeout (20_000 cycles).
  ss_tb_watchdog #(.MAX_CYCLES(1_000_000)) u_wd (.i_clk(clk));

  // Output back-pressure: ready about 3 cycles in 4, changed at negedges.
  initial out_if.ready = 1'b0;
  always @(negedge clk) out_if.ready = ($urandom_range(3) != 0);

  initial begin
    repeat (3) @(negedge clk);
    rst_n = 1'b1;
  end

  initial begin
    string test;
    if (!$value$plusargs("UVM_TESTNAME=%s", test)) test = "none";
    ss_tb_pkg::tb_start("ss_smoke_uvm_tb", test);
    uvm_config_db#(virtual ss_stream_if)::set(null, "uvm_test_top.env.in_agent*",  "vif", in_if);
    uvm_config_db#(virtual ss_stream_if)::set(null, "uvm_test_top.env.out_agent*", "vif", out_if);
    uvm_root::get().set_finish_on_completion(0);
    run_test();
    ss_tb_pkg::tb_done();
  end
endmodule
