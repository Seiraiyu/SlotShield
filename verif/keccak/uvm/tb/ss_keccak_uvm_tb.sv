// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_keccak_uvm_tb: the UVM KAT env on SsKeccakCore (design 1630; plan ss 2.C Task 7). Pick the test
// with +UVM_TESTNAME= (ss_keccak_uvm_pkg). Ends through ss_tb_pkg::tb_done(), the same result
// contract as every bench. LEAK = 1 puts SsKeccakLeakyWrap in the core's place
// (ss_keccak_uvm_leak_tb, neg-keccak-uvm-leak).
`include "uvm_macros.svh"

module ss_keccak_uvm_tb #(
  parameter bit LEAK = 1'b0
);
  import uvm_pkg::*;
  import ss_keccak_uvm_pkg::*;

  logic clk   = 1'b0;
  logic rst_n = 1'b0;
  always #5 clk = ~clk;

  ss_keccak_if kif (.clk(clk), .rst_n(rst_n));

  generate
    if (LEAK) begin: l_leak
      SsKeccakLeakyWrap u_dut (
        .i_clk(clk), .i_rst_n(rst_n), .i_cmd_valid(kif.cmd_valid), .o_cmd_ready(kif.cmd_ready),
        .i_cmd_mode(ssKeccakPkg::mode_e'(kif.cmd_mode)), .i_in_valid(kif.in_valid), .o_in_ready(kif.in_ready),
        .i_in_data_sec(kif.in_data), .i_in_last(kif.in_last), .i_in_bytes(kif.in_bytes),
        .o_out_valid(kif.out_valid), .i_out_ready(kif.out_ready), .o_out_data_sec(kif.out_data),
        .i_stop(kif.stop));
    end else begin: l_core
      SsKeccakCore u_dut (
        .i_clk(clk), .i_rst_n(rst_n), .i_cmd_valid(kif.cmd_valid), .o_cmd_ready(kif.cmd_ready),
        .i_cmd_mode(ssKeccakPkg::mode_e'(kif.cmd_mode)), .i_in_valid(kif.in_valid), .o_in_ready(kif.in_ready),
        .i_in_data_sec(kif.in_data), .i_in_last(kif.in_last), .i_in_bytes(kif.in_bytes),
        .o_out_valid(kif.out_valid), .i_out_ready(kif.out_ready), .o_out_data_sec(kif.out_data),
        .i_stop(kif.stop));
    end
  endgenerate

  // A hard stop past the UVM phase timeout (10M cycles).
  ss_tb_watchdog #(.MAX_CYCLES(12_000_000)) u_wd (.i_clk(clk));

  initial begin
    repeat (3) @(negedge clk);
    rst_n = 1'b1;
  end

  initial begin
    string test;
    if (!$value$plusargs("UVM_TESTNAME=%s", test)) test = "none";
    ss_tb_pkg::tb_start(LEAK ? "ss_keccak_uvm_leak_tb" : "ss_keccak_uvm_tb", test);
    void'($urandom(ss_tb_pkg::tb_seed));
    uvm_config_db#(virtual ss_keccak_if)::set(null, "uvm_test_top.env.agent*", "vif", kif);
    uvm_root::get().set_finish_on_completion(0);
    run_test();
    ss_tb_pkg::tb_done();
  end
endmodule
