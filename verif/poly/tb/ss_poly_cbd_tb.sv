// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_poly_cbd_tb: SsPolyCbd from a model of the Keccak squeeze stream (design 1629 "Interface with
// the Keccak farm" K1, K2), writing an SsPolyRam bank the bench reads back (plan 3.A Task 12). +test=
//   bytes   256 streams, every byte equal to v, for v = 0..255 (every byte value at every position);
//           no gaps; latency exactly CBD_CYCLES
//   rand    300 random 128-byte streams with 30% gaps; latency CBD_CYCLES + (cycles ready with no beat)
// Every run: the golden SamplePolyCBD_2, coefficients < q, 16 beats taken, 128 words written.
//   trace   every CBD of +chains=<n> traced ML-KEM chains, no stalls (plan ss 3.C)
`include "ss_tb_defs.svh"

module ss_poly_cbd_tb;
  import ss_tb_pkg::*;
  import ss_golden_pkg::*;
  import ss_poly_tb_pkg::*;
  import ssPolyPkg::*;

  localparam int unsigned CYCLES = 131;   // ssPolyPkg::CBD_CYCLES, written out

  logic        clk = 1'b0;
  logic        rst_n = 1'b0;
  logic        start = 1'b0;
  logic        busy, done;
  logic        xv = 1'b0;          // the stream model: valid, data, and the DUT's ready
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
  ss_tb_watchdog #(.MAX_CYCLES(400_000)) u_wd (.i_clk(clk));

  SsPolyRam u_h (.i_clk(clk), .i_wr_en(h_en), .i_wr_addr(h_addr), .i_wr_data_sec(h_data),
                 .i_rd_addr(h_rd_addr), .o_rd_data_sec(h_rd));
  SsPolyCbd u_dut (.i_clk(clk), .i_rst_n(rst_n), .i_start(start), .o_busy(busy), .o_done(done),
                   .i_xof_valid(xv), .i_xof_data_sec(xd), .o_xof_ready(xr),
                   .o_wr_en(h_en), .o_wr_addr(h_addr), .o_wr_data_sec(h_data));

  a_no_start_busy: assert property (@(posedge clk) disable iff (!rst_n) !(start && busy))
    else $error("i_start raised while the unit is busy");
  // K2, checked on the bench's own model: an offered beat stays, unchanged, until it is taken.
  a_beat_held: assert property (@(posedge clk) disable iff (!rst_n) (xv && !xr) |=> (xv && $stable(xd)))
    else $error("XOF beat withdrawn or changed before it was taken");

  // Runs the unit on stream b (byte i at b[8i+7:8i]), offering no beat on a free cycle with
  // probability gap_pct. waits counts cycles the unit was ready and no beat was offered.
  task automatic run(input bit [8*SS_CBD_BYTES-1:0] b, input int unsigned gap_pct,
                     output int unsigned cycles, output int unsigned waits,
                     output int unsigned beats, output int unsigned writes);
    bit xfer = 1'b0;
    start  = 1'b1;
    xv     = 1'b0;
    cycles = 0;
    waits  = 0;
    beats  = 0;
    writes = 0;
    do begin
      @(negedge clk);
      start = 1'b0;
      cycles++;
      if (xfer) beats++;
      if (h_en) writes++;
      if (!(xv && !xfer)) begin           // nothing pending: offer the next beat, or a gap
        xv = (beats < 16) && ($urandom_range(99, 0) >= gap_pct);
        if (beats < 16) xd = b[64*beats +: 64];
      end
      if (xr && !xv) waits++;
      xfer = xv && xr;
    end while (!done && cycles < 2000);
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

  task automatic one(input string what, input bit [8*SS_CBD_BYTES-1:0] b, input int unsigned gap_pct);
    poly_t       h, e;
    int unsigned cycles, waits, beats, writes;
    ss_golden_cbd2(b, e);
    run(b, gap_pct, cycles, waits, beats, writes);
    read_h(h);
    n_ops++;
    check_poly(what, h, maybe_corrupt(n_ops, e));
    check_below(what, h, Q_TB);
    check_latency(what, cycles, CYCLES + waits);
    `SS_CHECK_EQ(beats, 16, $sformatf("%s: beats taken", what))
    `SS_CHECK_EQ(writes, 128, $sformatf("%s: words written", what))
  endtask

  task automatic t_bytes();
    bit [8*SS_CBD_BYTES-1:0] b;
    for (int unsigned v = 0; v < 256; v++) begin
      for (int unsigned i = 0; i < SS_CBD_BYTES; i++) b[8*i +: 8] = v[7:0];
      one($sformatf("every byte 'h%02h", v), b, 0);
    end
  endtask

  task automatic t_rand();
    bit [8*SS_CBD_BYTES-1:0] b;
    for (int unsigned n = 0; n < 300; n++) begin
      for (int unsigned i = 0; i < SS_CBD_BYTES; i++) b[8*i +: 8] = 8'($urandom);
      one($sformatf("random stream %0d", n), b, 30);
    end
  endtask

  task automatic t_trace();
    ptrace_t     ops[$];
    int unsigned chains;
    trace_ops(32'd1 << SS_PT_CBD, ops, chains);
    `SS_CHECK_EQ(ops.size(), chains * chain_count(SS_PT_CBD), "traced CBD samples replayed")
    foreach (ops[k]) one(ops[k].origin, ops[k].bytes[8*SS_CBD_BYTES-1:0], 0);
  endtask

  initial begin
    if (!$value$plusargs("test=%s", test)) test = "bytes";
    tb_start("ss_poly_cbd_tb", test);
    void'($urandom(tb_seed));
    `SS_CHECK_EQ(ss_golden_selftest(), SS_GOLDEN_MAGIC, "golden model linked")
    `SS_CHECK_EQ(CYCLES, CBD_CYCLES, "the bench's latency is ssPolyPkg::CBD_CYCLES")
    repeat (2) @(negedge clk);
    rst_n = 1'b1;
    @(negedge clk);
    case (test)
      "bytes":  t_bytes();
      "rand":   t_rand();
      "trace":  t_trace();
      default:  tb_fail($sformatf("unknown +test=%s", test));
    endcase
    tb_done();
  end
endmodule
