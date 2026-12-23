// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_dma_fifo_tb: plain-SV self-check of SsDmaFifo (plan 4.A) against a queue model, at DEPTH 16 so
// full and empty come often. +test=random: 40,000 cycles of random pushes and pops (each side's
// valid/ready at a random duty that changes every 1,000 cycles), checking every popped beat's data
// and TLAST, o_count, o_ready (full) and o_valid (empty) every cycle, with an i_clr every 7,000
// cycles that must empty it.
`include "ss_tb_defs.svh"

module ss_dma_fifo_tb;
  import ss_tb_pkg::*;

  localparam int unsigned DEPTH = 16;
  localparam int unsigned AW = 4;

  logic clk = 1'b0;
  logic rst_n = 1'b0;
  always #5 clk = ~clk;

  logic          clr = 0, in_valid = 0, in_last = 0, out_ready = 0;
  logic [63:0]   in_data = '0;
  logic          in_ready, out_valid, out_last;
  logic [63:0]   out_data;
  logic [AW:0]   count;
  logic [63:0]   mq_data[$];
  bit            mq_last[$];
  int unsigned   push_pct, pop_pct;

  SsDmaFifo #(.DEPTH(DEPTH), .AW(AW)) u_dut (
    .i_clk(clk), .i_rst_n(rst_n), .i_clr(clr),
    .i_valid(in_valid), .o_ready(in_ready), .i_data_sec(in_data), .i_last(in_last),
    .o_valid(out_valid), .i_ready(out_ready), .o_data_sec(out_data), .o_last(out_last),
    .o_count(count)
  );
  ss_tb_watchdog #(.MAX_CYCLES(100_000)) u_wd (.i_clk(clk));

  initial begin
    string test;
    if (!$value$plusargs("test=%s", test)) test = "random";
    tb_start("ss_dma_fifo_tb", test);
    if (test != "random") tb_fail($sformatf("unknown +test=%s", test));
    void'($urandom(tb_seed));
    repeat (3) @(negedge clk);
    rst_n = 1'b1;
    for (int cyc = 0; cyc < 40_000; cyc++) begin
      if (cyc % 1000 == 0) begin
        push_pct = $urandom_range(95, 5);
        pop_pct = $urandom_range(95, 5);
      end
      // Drive at the negedge.
      @(negedge clk);
      clr = (cyc % 7000 == 6999);
      in_valid = ($urandom_range(99, 0) < push_pct);
      in_data = {$urandom(), $urandom()};
      in_last = $urandom_range(1, 0);
      out_ready = ($urandom_range(99, 0) < pop_pct);
      // Check what the DUT shows this cycle against the model.
      `SS_CHECK_EQ(count, (AW + 1)'(mq_data.size()), "o_count")
      `SS_CHECK_EQ(in_ready, (mq_data.size() < DEPTH), "o_ready is not-full")
      `SS_CHECK_EQ(out_valid, (mq_data.size() > 0), "o_valid is not-empty")
      if (out_valid && (mq_data.size() > 0)) begin
        `SS_CHECK_EQ(out_data, mq_data[0], "head data")
        `SS_CHECK_EQ(out_last, mq_last[0], "head TLAST")
      end
      // Update the model at the posedge, as the DUT does.
      @(posedge clk);
      if (clr) begin
        mq_data.delete();
        mq_last.delete();
      end else begin
        bit do_pop, do_push;
        do_pop = out_valid && out_ready;
        do_push = in_valid && in_ready;
        if (do_pop) begin
          void'(mq_data.pop_front());
          void'(mq_last.pop_front());
        end
        if (do_push) begin
          mq_data.push_back(in_data);
          mq_last.push_back(in_last);
        end
      end
    end
    tb_done();
  end
endmodule
