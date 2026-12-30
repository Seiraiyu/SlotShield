// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_cluster_probe_tb: three engines behind the cluster probe's splitter, against the golden model
// (ss 7.A). It shows that what the probe builds is a working cluster, so its size and speed mean something.
// Eight jobs go in without waiting for answers (two keys: KEYGEN, ENCAPS, DECAPS, tampered DECAPS), then a
// soft reset lands in the middle of two more, and four jobs after it must be right.
// Checked: every answer's header, status, length and output bytes, in order; at least three jobs in the
// card at once, so three engines really ran; no answer after the soft reset until a new job.
//   +flip=1   one expected word is wrong (neg-cluster-probe-flip): the check must see it
// tready is low one cycle in four.
`include "ss_tb_defs.svh"

module ss_cluster_probe_tb;
  import ss_tb_pkg::*;
  import ss_golden_pkg::*;

  localparam int unsigned N_ENG = 3;
  localparam int unsigned EKB = SS_EK_BYTES;
  localparam int unsigned DKB = SS_DK_BYTES;
  localparam int unsigned CTB = SS_CT_BYTES;
  localparam int unsigned MAXB = 3600;

  logic        clk = 1'b0, rst_n = 1'b0, clr = 1'b0;
  logic        tvalid = 1'b0, tready, tlast = 1'b0;
  logic [63:0] tdata = '0;
  logic        rvalid, rready = 1'b0, rlast;
  logic [63:0] rdata;
  bit [63:0]   want[$], mask[$];         // the answers still to come, word by word
  bit          wlast[$];
  int unsigned n_in = 0, n_out = 0, peak = 0, bad = 0, words = 0, flip = 0;
  bit [31:0]   tag = 32'h7A00_0000;

  always #5 clk = ~clk;
  ss_tb_watchdog #(.MAX_CYCLES(1_000_000)) u_wd (.i_clk(clk));

  SsPcieUser #(.N_ENG(N_ENG)) u_dut (
    .i_clk(clk), .i_rst_n(rst_n), .i_clr(clr),
    .i_tvalid(tvalid), .o_tready(tready), .i_tdata_sec(tdata), .i_tlast(tlast),
    .o_tvalid(rvalid), .i_tready(rready), .o_tdata_sec(rdata), .o_tlast(rlast)
  );

  always @(negedge clk) rready = ($urandom_range(3) != 0);

  always @(posedge clk) if (rst_n && !clr) begin
    if (n_in - n_out > peak) peak = n_in - n_out;
    if (rvalid && rready) begin
      if (want.size() == 0) begin
        `SS_CHECK(0, "an answer word that no job asked for");
      end else begin
        words = words + 1;
        if (((rdata ^ want[0]) & mask[0]) != 64'd0 || rlast != wlast[0]) begin
          bad = bad + 1;
          if (bad == 1) $display("first wrong word: %0d, got %h last %0d, expected %h last %0d", words, rdata, rlast, want[0], wlast[0]);
        end
        void'(want.pop_front());
        void'(mask.pop_front());
        void'(wlast.pop_front());
      end
      if (rlast) n_out = n_out + 1;
    end
  end

  // One request in; its answer is queued for the checker, unless a soft reset is going to drop it.
  task automatic job(input bit [7:0] op, input bit [8*MAXB-1:0] req, input int unsigned nreq,
                     input bit [8*MAXB-1:0] exp, input int unsigned nexp, input bit dropped);
    tag = tag + 1;
    if (!dropped) begin
      want.push_back({tag, op, ssMlkemPkg::VERSION, ssMlkemPkg::RSP_MAGIC});
      mask.push_back({64{1'b1}});
      wlast.push_back(1'b0);
      want.push_back({56'd0, ssMlkemPkg::ST_OK});      // word 1: the counters aren't checked here
      mask.push_back(64'hFF);
      wlast.push_back(1'b0);
      for (int unsigned i = 0; i < nexp / 8; i++) begin
        want.push_back(exp[64*i +: 64] ^ 64'((flip != 0 && i == 1) ? 1 : 0));
        mask.push_back({64{1'b1}});
        wlast.push_back(i == nexp / 8 - 1);
      end
    end
    for (int unsigned i = 0; i <= nreq / 8; i++) begin
      tvalid = 1'b1;
      tdata  = (i == 0) ? {tag, op, ssMlkemPkg::VERSION, ssMlkemPkg::REQ_MAGIC} : req[64*(i-1) +: 64];
      tlast  = (i == nreq / 8);
      @(posedge clk);
      while (!tready) @(posedge clk);
      @(negedge clk);
    end
    tvalid = 1'b0;
    tlast  = 1'b0;
    n_in   = n_in + 1;
  endtask

  function automatic bit [255:0] rand32();
    bit [255:0] r;
    for (int i = 0; i < 8; i++) r[32*i +: 32] = $urandom;
    return r;
  endfunction

  task automatic batch(input bit dropped);
    bit [255:0]     d, z, m, k, kbad;
    bit [8*EKB-1:0] ek;
    bit [8*DKB-1:0] dk;
    bit [8*CTB-1:0] ct;
    d = rand32(); z = rand32(); m = rand32();
    ss_golden_mlkem768_keygen(d, z, ek, dk);
    ss_golden_mlkem768_encaps(ek, m, ct, k);
    job(8'd1, (8*MAXB)'({z, d}), 64, (8*MAXB)'({dk, ek}), EKB + DKB, dropped);
    job(8'd2, (8*MAXB)'({m, ek}), EKB + 32, (8*MAXB)'({k, ct}), CTB + 32, dropped);
    if (!dropped) begin
      job(8'd3, (8*MAXB)'({ct, dk}), DKB + CTB, (8*MAXB)'(k), 32, dropped);
      ct[100] = ~ct[100];
      ss_golden_mlkem768_decaps(dk, ct, kbad);
      job(8'd3, (8*MAXB)'({ct, dk}), DKB + CTB, (8*MAXB)'(kbad), 32, dropped);
    end
  endtask

  initial begin
    if (!$value$plusargs("flip=%d", flip)) flip = 0;
    tb_start("ss_cluster_probe_tb", "jobs");
    `SS_CHECK_EQ(ss_golden_selftest(), SS_GOLDEN_MAGIC, "golden model linked");
    repeat (3) @(negedge clk);
    rst_n = 1'b1;
    @(negedge clk);
    batch(1'b0);
    batch(1'b0);
    while (want.size() != 0) @(negedge clk);
    `SS_CHECK_EQ(n_out, 8, "eight answers");
    `SS_CHECK(peak >= N_ENG, $sformatf("three engines ran at once: at most %0d jobs in the card", peak));
    batch(1'b1);
    repeat (2000) @(negedge clk);        // both are computing
    clr = 1'b1;
    @(negedge clk);
    clr   = 1'b0;
    n_in  = 0;
    n_out = 0;
    repeat (20_000) @(negedge clk);      // longer than either job: a dropped one that answers shows here
    `SS_CHECK_EQ(n_out, 0, "no answer after the soft reset");
    batch(1'b0);
    while (want.size() != 0) @(negedge clk);
    `SS_CHECK_EQ(n_out, 4, "four answers after the soft reset");
    `SS_CHECK(bad == 0, $sformatf("%0d of %0d answer words are wrong", bad, words));
    tb_done();
  end
endmodule
