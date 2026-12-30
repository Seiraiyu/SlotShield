// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_ni_tb: lockstep non-interference (design 1738, "The dynamic backstop", layer 3; plan
// 5.B). Two engines, A and B, from the same reset. The driver gives both the same handshake (tvalid,
// tlast) and A's packet on tdata, the twin's on tdata_b: same op and public inputs, different
// secrets. Both responses see the same tready. On every cycle every handshake at the four ports
// (tready in, tvalid and tlast out) must match; a mismatch is an $error, an ss_tb_pkg error and a
// count in req_if.ni_errors. A is checked by the KAT scoreboard as in ss_mlkem_uvm_tb; B's data is
// not looked at, only its timing. +UVM_TESTNAME=ss_mlkem_ni_test.
`include "uvm_macros.svh"
`include "ss_mlkem_checks.svh"

module ss_mlkem_ni_tb;
  import uvm_pkg::*;
  import ss_mlkem_uvm_pkg::*;

  logic        clk   = 1'b0;
  logic        rst_n = 1'b0;
  logic        b_tready, b_tvalid, b_tlast;
  logic [63:0] b_tdata;
  always #5 clk = ~clk;

  ss_mlkem_axis_if req_if (.clk(clk), .rst_n(rst_n));
  ss_mlkem_axis_if rsp_if (.clk(clk), .rst_n(rst_n));
  assign rsp_if.clr = req_if.clr;  // the response monitor drops an answer that a soft reset cut off

  SsMlkemLeakyWrap u_a (
    .i_clk(clk), .i_rst_n(rst_n), .i_clr(req_if.clr),
    .i_tvalid(req_if.tvalid), .o_tready(req_if.tready), .i_tdata_sec(req_if.tdata), .i_tlast(req_if.tlast),
    .o_tvalid(rsp_if.tvalid), .i_tready(rsp_if.tready), .o_tdata_sec(rsp_if.tdata), .o_tlast(rsp_if.tlast)
  );
  SsMlkemLeakyWrap u_b (
    .i_clk(clk), .i_rst_n(rst_n), .i_clr(req_if.clr),
    .i_tvalid(req_if.tvalid), .o_tready(b_tready), .i_tdata_sec(req_if.tdata_b), .i_tlast(req_if.tlast),
    .o_tvalid(b_tvalid), .i_tready(rsp_if.tready), .o_tdata_sec(b_tdata), .o_tlast(b_tlast)
  );

  // The ownership and wipe checks on both twins: A's counts to req_if, B's to rsp_if. +drop_role
  // (neg-mlkem-ni-norole) holds B's ownership check in reset, so the test must fail on B alone.
  bit drop_role = 1'b0;
  initial drop_role = $test$plusargs("drop_role");
  `SS_MLKEM_CHECKS(a, u_a.u_top, 1'b0, 1'b0)
  `SS_MLKEM_CHECKS(b, u_b.u_top, 1'b0, drop_role)
  always @(a_wipes or a_owed or b_wipes or b_owed) begin
    req_if.wipe_done = a_wipes;
    req_if.wipe_owed = a_owed;
    rsp_if.wipe_done = b_wipes;
    rsp_if.wipe_owed = b_owed;
  end
  always @(a_writes) req_if.role_writes = a_writes;
  always @(b_writes) rsp_if.role_writes = b_writes;
  always @(a_overlap) req_if.overlaps = a_overlap;
  always @(a_inside) req_if.doing = a_inside;

  initial begin
    req_if.ni_cycles = 0;
    req_if.ni_errors = 0;
  end
  always @(posedge clk) begin
    if (rst_n) begin
      req_if.ni_cycles++;
      if (b_tready !== req_if.tready || b_tvalid !== rsp_if.tvalid || b_tlast !== rsp_if.tlast) begin
        req_if.ni_errors++;
        if (req_if.ni_errors <= 10)
          $error("NONINTERFERENCE: cycle %0d: A tready %b tvalid %b tlast %b, B %b %b %b", req_if.ni_cycles,
                 req_if.tready, rsp_if.tvalid, rsp_if.tlast, b_tready, b_tvalid, b_tlast);
        ss_tb_pkg::tb_add(0, 1);
      end
    end
  end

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
    ss_tb_pkg::tb_start("ss_mlkem_ni_tb", test);
    uvm_config_db#(virtual ss_mlkem_axis_if)::set(null, "uvm_test_top*", "req_vif", req_if);
    uvm_config_db#(virtual ss_mlkem_axis_if)::set(null, "uvm_test_top*", "rsp_vif", rsp_if);
    ss_uvm_pkg::ss_run();
  end
endmodule
