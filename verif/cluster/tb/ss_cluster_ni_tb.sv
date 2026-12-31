// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_cluster_ni_tb: lockstep non-interference of the cluster (design 1828, "Verification"; plan 7.D). Two
// clusters, A and B, from the same reset, with the same handshakes, tready, operations and public inputs, and different
// secrets. On every cycle every handshake and every engine status must match, so no secret changes when a job
// starts, which engine takes it, or when any answer leaves: not its own, nor another user's. The six kinds
// of pair are ss_mlkem_ni_seq's. Halfway, engine 0 of both is reset while it works.
// The answers' bytes are ss_cluster_tb's to check. neg-cluster-ni-leak compiles a leaking SsClusterReg in.
`include "ss_tb_defs.svh"

module ss_cluster_ni_tb #(
  parameter int unsigned N_ENG = 4
);
  import ss_tb_pkg::*;
  import ss_golden_pkg::*;
  import ssMlkemPkg::*;

  localparam int unsigned EKB  = SS_EK_BYTES;
  localparam int unsigned DKB  = SS_DK_BYTES;
  localparam int unsigned CTB  = SS_CT_BYTES;
  localparam int unsigned MAXB = 3600;

  logic           clk = 1'b0, rst_n = 1'b0;
  logic           tvalid = 1'b0, tlast = 1'b0, rready = 1'b0;
  logic [63:0]    da = '0, db = '0, qa, qb;
  logic           ra, rb, va, vb, la, lb;
  logic [7:0]     erst = '0;
  ssDmaPkg::eng_t ea, eb;
  int unsigned    cycles = 0, bad = 0, differ = 0, n_in = 0, n_out = 0, n_fault = 0, k = 0;
  bit [31:0]      tag = 32'h4E49_0000;

  always #5 clk = ~clk;
  ss_tb_watchdog #(.MAX_CYCLES(4_000_000)) u_wd (.i_clk(clk));

  SsCluster #(.N_ENG(N_ENG)) u_a (
    .i_clk(clk), .i_rst_n(rst_n), .i_clr(1'b0),
    .i_tvalid(tvalid), .o_tready(ra), .i_tdata_sec(da), .i_tlast(tlast),
    .o_tvalid(va), .i_tready(rready), .o_tdata_sec(qa), .o_tlast(la),
    .i_eng_en(8'hFF), .i_eng_rst(erst), .o_eng(ea)
  );
  SsCluster #(.N_ENG(N_ENG)) u_b (
    .i_clk(clk), .i_rst_n(rst_n), .i_clr(1'b0),
    .i_tvalid(tvalid), .o_tready(rb), .i_tdata_sec(db), .i_tlast(tlast),
    .o_tvalid(vb), .i_tready(rready), .o_tdata_sec(qb), .o_tlast(lb),
    .i_eng_en(8'hFF), .i_eng_rst(erst), .o_eng(eb)
  );

  always @(negedge clk) rready = ($urandom_range(3) != 0);
  always @(posedge clk) if (rst_n) begin
    cycles = cycles + 1;
    if ({ra, va, la && va, ea} !== {rb, vb, lb && vb, eb}) begin
      bad = bad + 1;
      if (bad == 1) $error("NONINTERFERENCE: cycle %0d: A tready %b tvalid %b tlast %b, B %b %b %b, engines %h %h",
                           cycles, ra, va, la, rb, vb, lb, ea, eb);
    end
    if (va && rready) begin
      if (qa != qb) differ = differ + 1;
      if (k == 1 && qa[7:0] == ST_ENGINE_FAULT) n_fault = n_fault + 1;
      k = la ? 0 : k + 1;
      if (la) n_out = n_out + 1;
    end
  end

  function automatic bit [255:0] rand32();
    bit [255:0] r;
    for (int i = 0; i < 8; i++) r[32*i +: 32] = $urandom;
    return r;
  endfunction

  task automatic pair(input bit [7:0] op, input bit [8*MAXB-1:0] a, input bit [8*MAXB-1:0] b, input int unsigned nreq);
    tag = tag + 1;
    for (int unsigned i = 0; i <= nreq / 8; i++) begin
      tvalid = 1'b1;
      da     = (i == 0) ? {tag, op, VERSION, REQ_MAGIC} : a[64*(i-1) +: 64];
      db     = (i == 0) ? {tag, op, VERSION, REQ_MAGIC} : b[64*(i-1) +: 64];
      tlast  = (i == nreq / 8);
      @(posedge clk);
      while (!ra) @(posedge clk);
      @(negedge clk);
    end
    tvalid = 1'b0;
    tlast  = 1'b0;
    n_in   = n_in + 1;
  endtask

  initial begin
    bit [255:0]     d, z, z2, m1, m2, kk;
    bit [8*EKB-1:0] ek;
    bit [8*DKB-1:0] dk, dk2;
    bit [8*CTB-1:0] c1, c2;
    int unsigned    keys;
    if (!$value$plusargs("ni_keys=%d", keys)) keys = 4;
    tb_start("ss_cluster_ni_tb", "ni");
    `SS_CHECK_EQ(ss_golden_selftest(), SS_GOLDEN_MAGIC, "golden model linked");
    repeat (3) @(negedge clk);
    rst_n = 1'b1;
    @(negedge clk);
    for (int unsigned q = 0; q < keys; q++) begin
      d = rand32(); z = rand32(); z2 = rand32(); m1 = rand32(); m2 = rand32();
      ss_golden_mlkem768_keygen(d, z, ek, dk);
      ss_golden_mlkem768_encaps(ek, m1, c1, kk);
      ss_golden_mlkem768_encaps(ek, m2, c2, kk);
      pair(OP_KEYGEN, (8*MAXB)'({z, d}), (8*MAXB)'({z2, d}), 64);                              // z
      pair(OP_ENCAPS, (8*MAXB)'({m1, ek}), (8*MAXB)'({m2, ek}), EKB + 32);                     // m
      pair(OP_DECAPS, (8*MAXB)'({c1, dk}), (8*MAXB)'({c2, dk}), DKB + CTB);                    // another m's c
      c2 = c1;
      c2[$urandom_range(8*CTB - 1)] ^= 1'b1;
      pair(OP_DECAPS, (8*MAXB)'({c1, dk}), (8*MAXB)'({c2, dk}), DKB + CTB);                    // a tampered c
      dk2 = dk;
      for (int i = 0; i < 768; i++) dk2[12*i +: 12] = 12'($urandom_range(3328));
      dk2[8*(DKB - 32) +: 256] = z2;
      pair(OP_DECAPS, (8*MAXB)'({c1, dk}), (8*MAXB)'({c1, dk2}), DKB + CTB);                   // s-hat and z
      dk2 = dk;
      dk2[8*(DKB - 64)] ^= 1'b1;
      pair(OP_DECAPS, (8*MAXB)'({c1, dk}), (8*MAXB)'({c1, dk2}), DKB + CTB);                   // a dk that fails its hash check
      if (q == keys / 2) begin
        `SS_CHECK(ea.busy[0] && eb.busy[0], "engine 0 has a job when it is reset");
        erst = 8'd1;
        @(negedge clk);
        erst = '0;
      end
    end
    while (n_out != n_in) @(negedge clk);
    repeat (700) @(negedge clk);
    $display("CLUSTER_NI engines=%0d jobs=%0d cycles=%0d differ_cycles=%0d words_that_differ=%0d faults=%0d", N_ENG, n_in, cycles, bad, differ,
             n_fault);
    `SS_CHECK_EQ(bad, 0, "the two clusters' handshakes and engine status match on every cycle");
    `SS_CHECK(differ > 100 * keys, "the two clusters' answers differ: the secrets did");
    `SS_CHECK(cycles > 10_000, "the comparison ran");
    `SS_CHECK(n_fault >= 1 && n_fault <= 2, $sformatf("the reset engine's one or two jobs were answered with ST_ENGINE_FAULT: %0d", n_fault));
    tb_done();
  end
endmodule
