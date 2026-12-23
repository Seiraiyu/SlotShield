// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_poly_sample_ntt_tb: SsPolySampleNtt from a model of the Keccak squeeze stream (design 1629
// "SampleNTT", K1, K2; plan 3.A Task 14). The stream is public (rho-derived), so latency may vary,
// but only as groups consumed + SNTT_CYCLES_C. +test=
//   seed     300 random seeds: SHAKE128(seed) from the golden model, no gaps; result = golden
//            SampleNTT; latency = used/3 + 3 exactly; 0 <= 8*beats - used <= 16
//   stall    100 random seeds with 40% gaps: result = golden; latency >= used/3 + 3
//   reject   synthetic streams: 0..255 in order; boundaries with d1 always rejected and d2 always
//            accepted (the holding register every group); d1 accepted, d2 rejected; 100 streams
//            with 55% of candidates >= q
//   trace   every SampleNTT of +chains=<n> traced ML-KEM chains, on the bytes SHAKE128 gave (plan ss 3.C)
`include "ss_tb_defs.svh"

module ss_poly_sample_ntt_tb;
  import ss_tb_pkg::*;
  import ss_golden_pkg::*;
  import ss_poly_tb_pkg::*;
  import ssPolyPkg::*;

  localparam int unsigned C        = 3;               // ssPolyPkg::SNTT_CYCLES_C, written out
  localparam int unsigned MAXBEATS = SS_XOF_MAX / 8;  // 168

  logic        clk = 1'b0;
  logic        rst_n = 1'b0;
  logic        start = 1'b0;
  logic        busy, done;
  logic        xv = 1'b0;
  logic [63:0] xd = '0;
  logic        xr;
  logic        h_en;
  logic [6:0]  h_addr;
  logic [23:0] h_data;
  logic [6:0]  h_rd_addr = '0;
  logic [23:0] h_rd;
  string       test;
  int unsigned n_ops = 0;

  always #5 clk = ~clk;
  ss_tb_watchdog #(.MAX_CYCLES(600_000)) u_wd (.i_clk(clk));

  SsPolyRam u_h (.i_clk(clk), .i_wr_en(h_en), .i_wr_addr(h_addr), .i_wr_data_sec(h_data),
                 .i_rd_addr(h_rd_addr), .o_rd_data_sec(h_rd));
  SsPolySampleNtt u_dut (.i_clk(clk), .i_rst_n(rst_n), .i_start(start), .o_busy(busy), .o_done(done),
                         .i_xof_valid(xv), .i_xof_data(xd), .o_xof_ready(xr),
                         .o_wr_en(h_en), .o_wr_addr(h_addr), .o_wr_data(h_data));

  a_no_start_busy: assert property (@(posedge clk) disable iff (!rst_n) !(start && busy))
    else $error("i_start raised while the unit is busy");
  // The hold rule binds only while the unit is taking the stream. When the 128th word is written
  // the unit drops ready and finishes; the beat on offer then is abandoned, which K3 allows (the
  // job owner stops the squeeze with i_stop), so the bench withdraws it once o_busy falls.
  a_beat_held: assert property (@(posedge clk) disable iff (!rst_n || !busy) (xv && !xr) |=> (xv && $stable(xd)))
    else $error("XOF beat withdrawn or changed before it was taken");

  task automatic run(input bit [8*SS_XOF_MAX-1:0] s, input int unsigned gap_pct,
                     output int unsigned cycles, output int unsigned beats, output int unsigned writes);
    bit xfer = 1'b0;
    start  = 1'b1;
    xv     = 1'b0;
    cycles = 0;
    beats  = 0;
    writes = 0;
    do begin
      @(negedge clk);
      start = 1'b0;
      cycles++;
      if (xfer) beats++;
      if (h_en) writes++;
      if (!(xv && !xfer)) begin
        xv = (beats < MAXBEATS) && ($urandom_range(99, 0) >= gap_pct);
        if (beats < MAXBEATS) xd = s[64*beats +: 64];
      end
      xfer = xv && xr;
    end while (!done && cycles < 5000);
    xv = 1'b0;
  endtask

  task automatic read_h(output poly_t h);
    h = '0;
    for (int unsigned i = 0; i < 128; i++) begin
      h_rd_addr = i[6:0];
      repeat (RD_LAT) @(negedge clk);
      h[24*i +: 24] = h_rd;
    end
  endtask

  // One run: exact latency when gap_pct is 0, a lower bound otherwise.
  task automatic one(input string what, input bit [8*SS_XOF_MAX-1:0] s, input int unsigned gap_pct);
    poly_t       h, e;
    int          used;
    int unsigned cycles, beats, writes;
    used = ss_golden_sample_ntt_stream(s, SS_XOF_MAX, e);
    `SS_CHECK(used > 0, $sformatf("%s: the golden sampler found 256 coefficients", what))
    run(s, gap_pct, cycles, beats, writes);
    read_h(h);
    n_ops++;
    check_poly(what, h, maybe_corrupt(n_ops, e));
    check_below(what, h, Q_TB);
    `SS_CHECK_EQ(writes, 128, $sformatf("%s: words written", what))
    if (gap_pct == 0) begin
      check_latency(what, cycles, used / 3 + C);
      `SS_CHECK(8 * beats >= used && 8 * beats <= used + 16,
                $sformatf("%s: %0d beats taken for %0d bytes used", what, beats, used))
    end else begin
      `SS_CHECK(cycles >= used / 3 + C, $sformatf("%s: latency %0d below the no-gap %0d", what, cycles, used / 3 + C))
    end
  endtask

  function automatic bit [8*SS_RHO_IN_BYTES-1:0] rand_seed();
    bit [8*SS_RHO_IN_BYTES-1:0] seed;
    for (int unsigned i = 0; i < SS_RHO_IN_BYTES; i++) seed[8*i +: 8] = 8'($urandom);
    return seed;
  endfunction

  task automatic t_seed(input int unsigned n, input int unsigned gap_pct);
    bit [8*SS_XOF_MAX-1:0] s;
    poly_t                 a;
    for (int unsigned k = 0; k < n; k++) begin
      void'(ss_golden_sample_ntt_seed(rand_seed(), s, a));
      one($sformatf("seed %0d, %0d%% gaps", k, gap_pct), s, gap_pct);
    end
  endtask

  // A stream whose candidates are cand[0], cand[1], ...: group k holds cand[2k], cand[2k+1].
  function automatic bit [8*SS_XOF_MAX-1:0] from_cands(int unsigned cand [$]);
    bit [8*SS_XOF_MAX-1:0] s = '0;
    for (int unsigned k = 0; 2 * k + 1 < cand.size() && 3 * k + 3 <= SS_XOF_MAX; k++)
      s[24*k +: 24] = pack_group(cand[2*k], cand[2*k+1]);
    return s;
  endfunction

  task automatic t_reject();
    int unsigned c [$];
    for (int unsigned i = 0; i < 256; i++) c.push_back(i);                 // 0..255 in order
    one("in order", from_cands(c), 0);
    c.delete();
    for (int unsigned k = 0; k < 448; k++) begin                           // d1 rejected, d2 accepted
      c.push_back(k % 2 == 0 ? Q_TB : 4095);
      c.push_back(k % 3 == 0 ? Q_TB - 1 : k % 3 == 1 ? 0 : 1);
    end
    one("d1 always rejected (q, 4095), d2 accepted (q-1, 0, 1)", from_cands(c), 0);
    c.delete();
    for (int unsigned k = 0; k < 448; k++) begin                           // d1 accepted, d2 rejected
      c.push_back(k % 2 == 0 ? Q_TB - 1 : 0);
      c.push_back(k % 2 == 0 ? Q_TB + 1 : Q_TB);
    end
    one("d1 accepted, d2 always rejected", from_cands(c), 0);
    for (int unsigned n = 0; n < 100; n++) begin                           // 55% rejected
      c.delete();
      for (int unsigned k = 0; k < 896; k++)
        c.push_back($urandom_range(99, 0) < 55 ? $urandom_range(4095, Q_TB) : $urandom_range(Q_TB - 1, 0));
      one($sformatf("55%% rejected, stream %0d", n), from_cands(c), 0);
    end
  endtask

  // The stream is the bytes SHAKE128 gave the model; one() re-derives bytes used and checks the
  // exact latency from them. A stream longer than SS_XOF_MAX would need a wider bench.
  task automatic t_trace();
    ptrace_t     ops[$];
    int unsigned chains;
    trace_ops(32'd1 << SS_PT_SAMPLE_NTT, ops, chains);
    `SS_CHECK_EQ(ops.size(), chains * chain_count(SS_PT_SAMPLE_NTT), "traced SampleNTTs replayed")
    foreach (ops[k]) begin
      `SS_CHECK(ops[k].used <= SS_XOF_MAX, $sformatf("%s: %0d bytes used, within %0d", ops[k].origin, ops[k].used,
                                                     SS_XOF_MAX))
      one(ops[k].origin, ops[k].bytes, 0);
    end
  endtask

  initial begin
    if (!$value$plusargs("test=%s", test)) test = "seed";
    tb_start("ss_poly_sample_ntt_tb", test);
    void'($urandom(tb_seed));
    `SS_CHECK_EQ(ss_golden_selftest(), SS_GOLDEN_MAGIC, "golden model linked")
    `SS_CHECK_EQ(C, SNTT_CYCLES_C, "the bench's latency constant is ssPolyPkg::SNTT_CYCLES_C")
    repeat (2) @(negedge clk);
    rst_n = 1'b1;
    @(negedge clk);
    case (test)
      "seed":   t_seed(300, 0);
      "stall":  t_seed(100, 40);
      "reject": t_reject();
      "trace":  t_trace();
      default:  tb_fail($sformatf("unknown +test=%s", test));
    endcase
    tb_done();
  end
endmodule
