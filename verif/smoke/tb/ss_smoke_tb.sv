// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_smoke_tb: env 1's plain SystemVerilog smoke test (design 1536). Checks
// SsSmokeCounter against a model in the bench. +test= picks the scenario:
//   count       the green job (plain-smoke): reset, 300 counts (wraps at 256), hold, clear
//   fail_check  one deliberately wrong check            -> CHECK FAILED
//   no_checks   ends without checking anything         -> made no checks
//   hang        waits forever                          -> WATCHDOG
//   bad_assert  a failing assertion with no action block -> ERROR: Assertion (ci/run backstop)
`include "ss_tb_defs.svh"

module ss_smoke_tb;
  import ss_tb_pkg::*;

  localparam int unsigned W = 8;

  logic         clk   = 1'b0;
  logic         rst_n = 1'b0;
  logic         en    = 1'b0;
  logic         clr   = 1'b0;
  logic [W-1:0] count;
  logic [W-1:0] model = '0;
  logic         bad_assert_on = 1'b0;
  string        test;

  // Deliberately no action block (+test=bad_assert only): it proves ci/run's
  // backstop for a failed assertion that RyuSim lets exit 0. Every other
  // concurrent assertion in SlotShield must have `else $error(...)`.
  a_bad_assert_probe: assert property (@(posedge clk) !bad_assert_on);

  always #5 clk = ~clk;

  SsSmokeCounter #(.WIDTH(W)) u_dut (
    .i_clk(clk), .i_rst_n(rst_n), .i_en(en), .i_clr(clr), .o_count(count)
  );
  ss_tb_watchdog #(.MAX_CYCLES(10_000)) u_wd (.i_clk(clk));

  // Apply en/clr at a negedge, let one posedge pass, then check the DUT against the model.
  task automatic step(input logic e, input logic c, input string what);
    en  = e;
    clr = c;
    @(negedge clk);
    if (c)      model = '0;
    else if (e) model = model + 1'b1;
    `SS_CHECK_EQ(count, model, what)
  endtask

  initial begin
    if (!$value$plusargs("test=%s", test)) test = "count";
    tb_start("ss_smoke_tb", test);
    @(negedge clk);

    case (test)
      "count": begin
        `SS_CHECK_EQ(count, W'(0), "held in reset")
        rst_n = 1'b1;
        for (int i = 0; i < 300; i++) step(1'b1, 1'b0, $sformatf("count, step %0d", i));
        for (int i = 0; i < 5; i++)   step(1'b0, 1'b0, $sformatf("hold, step %0d", i));
        step(1'b1, 1'b1, "clear wins over enable");
        for (int i = 0; i < 3; i++)   step(1'b1, 1'b0, $sformatf("count after clear, step %0d", i));
      end
      "fail_check": begin
        `SS_CHECK_EQ(W'(1), W'(2), "deliberate mismatch (neg-sim-fail-check)")
      end
      "no_checks": begin
      end
      "hang": begin
        wait (1'b0);
      end
      "bad_assert": begin
        bad_assert_on = 1'b1;
        repeat (3) @(posedge clk);
        @(negedge clk);
        bad_assert_on = 1'b0;
        `SS_CHECK(1'b1, "one passing check, so TB_RESULT reads errors=0")
      end
      default: $fatal(1, "unknown +test=%s", test);
    endcase
    tb_done();
  end
endmodule
