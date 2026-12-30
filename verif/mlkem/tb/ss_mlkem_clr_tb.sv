// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_clr_tb: a soft reset while an answer is on its way out, with the engine's asynchronous clear
// arriving late (PR #84, finding 1). The real SsMlkemLoad, SsMlkemSend, SsMlkemClrGate and SsDmaC2h, wired as
// SsMlkemTop and SsDmaTop wire them; the bench is the banks, the sequencer and the AXI slave.
// Why a bench of its own: RTL simulation has no delays, so the sender's counter clears the instant its
// reset falls and the fault can't show. Here the engine's reset comes through an ordinary delayed
// assignment of `late` time units (a clock is 10):
//   0    as in every other bench
//   9    late, but inside the cycle
//   11   after the clock edge that ends the cycle: the DMA has already sampled
// It models a clear that is late. It doesn't measure whether the real one is (that's timing analysis),
// and every flop sees the same lateness, so it can't show two DMA flops disagreeing about one beat.
// Resets are placed on: an answer stuck behind a full C2H FIFO at its beats 64, 200, 448 and 449 (the
// last); each of the cycles around an answer's first beats; each of the cycles around a whole two-beat
// answer. After each one the next job's answer must be right in memory and C2H must go quiet again.
// +nogate=1 leaves the gate out, the structure before the fix: neg-mlkem-clr-nogate must fail.
`include "ss_tb_defs.svh"

module ss_mlkem_clr_tb;
  import ss_tb_pkg::*;
  import ssMlkemPkg::*;
  import ssDmaPkg::*;

  localparam logic [63:0] BASE = 64'h1000_0000;   // the ring; buffers from BASE + BUFS
  localparam int unsigned BUFS = 32'h4000;
  localparam int unsigned NRSP = RSP_WORDS_KEYGEN;
  localparam int unsigned LIMIT = 5000;           // cycles any wait may take

  logic        clk = 1'b0, rst_n = 1'b0, clr = 1'b0, stop = 1'b0, nogate = 1'b0;
  int unsigned late = 0;
  always #5 clk = ~clk;
  ss_tb_watchdog #(.MAX_CYCLES(2_000_000)) u_wd (.i_clk(clk));

  // SsMlkemTop's reset register, then the lateness.
  logic rst_e_n_q = 1'b0, rst_eng_n = 1'b0;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) rst_e_n_q <= 1'b0;
    else rst_e_n_q <= !clr;
  end
  always @(rst_e_n_q) rst_eng_n <= #(late) rst_e_n_q;

  logic        qv = 1'b0, qr, qr_eng, ql = 1'b0;            // the request
  logic [63:0] qd = '0;
  logic        rv, rv_eng, rv_gated, rr, rl;                // the response
  logic [63:0] rd;
  logic        kept = 1'b0, full = 1'b0, start = 1'b0, ld_done, sd_done, ib_we;
  logic [7:0]  ld_op, ld_err;
  logic [31:0] ld_tag;
  logic [8:0]  ib_wa, ob_ra;
  logic [63:0] ib_wd, ob1_q = '0, ob2_q = '0;
  logic [31:0] salt = 32'h1;

  SsMlkemLoad u_load (
    .i_clk(clk), .i_rst_n(rst_eng_n),
    .i_tvalid(qv), .o_tready(qr_eng), .i_tdata_sec(qd), .i_tlast(ql), .i_free(!kept),
    .o_we(ib_we), .o_addr(ib_wa), .o_data_sec(ib_wd),
    .o_done(ld_done), .o_op(ld_op), .o_tag(ld_tag), .o_err(ld_err)
  );
  SsMlkemSend u_send (
    .i_clk(clk), .i_rst_n(rst_eng_n),
    .i_full(full), .i_op(ld_op), .i_tag(ld_tag), .i_err(ld_err), .i_word1_sec({32'd6903, 24'd77, ST_OK}),
    .o_rd_addr(ob_ra), .i_rd_data_sec(ob2_q), .o_done(sd_done),
    .o_tvalid(rv_eng), .i_tready(rr), .o_tdata_sec(rd), .o_tlast(rl)
  );
  SsMlkemClrGate u_gate (
    .i_run(rst_e_n_q), .i_eng_tready(qr_eng), .o_tready(qr), .i_eng_tvalid(rv_eng), .o_tvalid(rv_gated)
  );
  assign rv = nogate ? rv_eng : rv_gated;

  function automatic logic [63:0] f_word(input logic [31:0] s, input logic [8:0] a);
    return {s, 23'd0, a};
  endfunction

  // The banks, one job deep: kept from the packet's end to its answer's last beat; full from RESPOND
  // (a bad packet's own end) to that beat. And an output bank: two cycles from address to data.
  always @(posedge clk or negedge rst_eng_n) begin
    if (!rst_eng_n) begin
      kept <= 1'b0;
      full <= 1'b0;
    end else begin
      kept <= (kept || ld_done) && !sd_done;
      full <= (full || start || (ld_done && (ld_err != ST_OK))) && !sd_done;
    end
  end
  always @(posedge clk) begin
    ob1_q <= f_word(salt, ob_ra);
    ob2_q <= ob1_q;
  end

  // The C2H channel and host memory: ring at 0, buffers at BUFS, 32 KiB in all.
  logic [15:0] tail = '0, head;
  logic        quiet, halted, busy, eop_done, arv, rvalid = 1'b0, rready, rlast = 1'b0;
  logic        awv, wv, wrdy = 1'b1, wl, bv = 1'b0, brdy;
  logic [31:0] ara, awa, wa_q = '0, ra_q = '0;
  logic [7:0]  arl, awl, wstrb, err;
  logic [15:0] err_idx;
  logic [63:0] rdata = '0, wdata, bytes, busy_cycles;
  logic [5:0]  rleft_q = '0;     // up to 32 beats: eight descriptors (ss 7.C)
  logic [63:0] mem [4096];

  SsDmaC2h u_c2h (
    .i_clk(clk), .i_rst_n(rst_n), .i_clr(clr), .i_stop(stop), .i_enable(1'b1),
    .i_ring_base(BASE), .i_ring_log2(4'd4), .i_tail(tail), .o_head(head), .o_bytes(bytes),
    .o_busy_cycles(busy_cycles), .o_err(err), .o_err_idx(err_idx), .o_busy(busy), .o_halted(halted),
    .o_quiet(quiet), .o_eop_done(eop_done),
    .o_arvalid(arv), .i_arready(1'b1), .o_araddr(ara), .o_arlen(arl),
    .i_rvalid(rvalid), .o_rready(rready), .i_desc_rdata(rdata), .i_rresp(2'b00), .i_rlast(rlast),
    .o_awvalid(awv), .i_awready(1'b1), .o_awaddr(awa), .o_awlen(awl),
    .o_wvalid(wv), .i_wready(wrdy), .o_wdata_sec(wdata), .o_wstrb(wstrb), .o_wlast(wl),
    .i_bvalid(bv), .o_bready(brdy), .i_bresp(2'b00),
    .i_tvalid(rv), .o_tready(rr), .i_tdata_sec(rd), .i_tlast(rl)
  );

  always @(posedge clk) begin
    if (arv) begin
      ra_q    <= ara;
      rleft_q <= 6'(arl) + 6'd1;
    end else if (rleft_q != 6'd0 && !(rvalid && !rready)) begin
      rvalid  <= 1'b1;
      rdata   <= mem[ra_q[14:3]];
      rlast   <= (rleft_q == 6'd1);
      ra_q    <= ra_q + 32'd8;
      rleft_q <= rleft_q - 6'd1;
    end else if (rready) begin
      rvalid <= 1'b0;
      rlast  <= 1'b0;
    end
    bv <= wv && wrdy && wl;
    if (awv) wa_q <= awa;
    else if (wv && wrdy) wa_q <= wa_q + 32'd8;
    if (wv && wrdy) begin
      if (wstrb[7]) mem[wa_q[14:3]][63:32] <= wdata[63:32];
      if (wstrb[0]) mem[wa_q[14:3]][31:0] <= wdata[31:0];
    end
  end
  always @(negedge clk) wrdy = ($urandom_range(3) != 0);

  // What the clear landed on, and the rule itself: no valid beat in the cycle after the clear.
  int unsigned beat = 0, n_first = 0, n_last = 0, n_held = 0, n_clr = 0;
  logic        clr_q = 1'b0;
  always @(posedge clk) begin
    clr_q <= clr;
    if (clr) begin
      n_clr <= n_clr + 1;
      if (rv && beat == 0) n_first <= n_first + 1;
      if (rv && rl) n_last <= n_last + 1;
      if (rv && !rr) n_held <= n_held + 1;
      beat <= 0;
    end else if (rv && rr) begin
      beat <= rl ? 0 : beat + 1;
    end
    if (clr_q) `SS_CHECK(!rv, $sformatf("late %0d: no beat is offered in the cycle after the clear", late))
  end

  task automatic cycles(input int unsigned n);
    repeat (n) @(negedge clk);
  endtask

  // A wait that a fault can turn into a hang ends the run with a verdict.
  task automatic stuck(input string what);
    `SS_CHECK(0, $sformatf("late %0d: %s", late, what))
    tb_fail("the channel hung after a soft reset");
  endtask

  task automatic send(input bit bad);
    int unsigned n = bad ? 1 : REQ_WORDS_KEYGEN;
    int unsigned t = 0;
    for (int unsigned i = 0; i < n; i++) begin
      qv = 1'b1;
      ql = (i == n - 1);
      if (i == 0) qd = {salt, OP_KEYGEN, VERSION, bad ? ~REQ_MAGIC : REQ_MAGIC};
      else qd = {salt, 32'(i)};
      #1;
      while (!qr) begin
        @(negedge clk);
        #1;
        if (++t > LIMIT) stuck("the engine took no request");
      end
      @(negedge clk);
    end
    qv = 1'b0;
    ql = 1'b0;
    if (!bad) begin
      cycles(4);
      start = 1'b1;      // RESPOND
      cycles(1);
      start = 1'b0;
    end
  endtask

  task automatic post(input int unsigned len);
    int unsigned s = 32'(tail) * 4;
    mem[s]     = BASE + 64'(BUFS) + 64'(tail) * 64'd4096;
    mem[s + 1] = 64'(len);
    mem[s + 2] = '0;
    mem[s + 3] = '0;
    tail = tail + 16'd1;
  endtask

  // SsDmaRegs' soft reset: nothing new, both quiet, one cycle of clr; the ring restarts at 0.
  task automatic soft_reset();
    int unsigned t = 0;
    stop = 1'b1;
    cycles(1);
    while (!quiet) begin
      cycles(1);
      if (++t > LIMIT) stuck("C2H never went quiet, so a soft reset can't finish");
    end
    pulse();
  endtask

  task automatic pulse();
    clr  = 1'b1;
    tail = '0;
    cycles(1);
    clr  = 1'b0;
    stop = 1'b0;
    cycles(8);
    salt = salt + 32'h0101_0101;
  endtask

  // The next job, checked in host memory: a stale beat would shift every word of it.
  task automatic good(input string after);
    int unsigned bad = 0, t = 0;
    string       who = $sformatf("late %0d, after %s", late, after);
    logic [63:0] e;
    post(4096);
    send(1'b0);
    while (head != tail) begin
      cycles(1);
      if (++t > LIMIT) stuck({"the next answer never arrived, ", after});
    end
    `SS_CHECK_EQ(mem[2][31:0], ST_DONE | ST_EOP | 32'(8 * NRSP), {who, ": the status word"})
    for (int unsigned i = 0; i < NRSP; i++) begin
      if (i == 0) e = {salt, OP_KEYGEN, VERSION, RSP_MAGIC};
      else if (i == 1) e = {32'd6903, 24'd77, ST_OK};
      else e = f_word(salt, 9'(i));
      if (mem[BUFS / 8 + i] !== e) bad++;
    end
    `SS_CHECK_EQ(bad, 0, {who, ": wrong words in the next answer"})
    soft_reset();
  endtask

  // An answer stuck with its beat `at` offered: C2H buffers for at - 64 beats, then a full FIFO.
  task automatic held(input int unsigned at);
    int unsigned t = 0, still = 0;
    if (at > 64) post(8 * (at - 64));
    send(1'b0);
    while (still < 20) begin
      cycles(1);
      still = (rv && !rr) ? still + 1 : 0;
      if (++t > LIMIT) stuck("the answer never filled the FIFO");
    end
    `SS_CHECK_EQ(beat, at, "the answer is stuck at the intended beat")
    `SS_CHECK_EQ(rl, at == NRSP - 1, "and it is the last beat only when intended")
    soft_reset();
    good($sformatf("a reset with beat %0d held", at));
  endtask

  initial begin
    int unsigned lates [3] = '{0, 9, 11};
    string       test;
    if (!$value$plusargs("test=%s", test)) test = "all";
    nogate = $test$plusargs("nogate");
    tb_start("ss_mlkem_clr_tb", test);
    foreach (mem[i]) mem[i] = '0;
    cycles(4);
    rst_n = 1'b1;
    cycles(4);
    foreach (lates[l]) begin
      late = lates[l];
      cycles(4);
      good("nothing");
      held(64);
      held(200);
      held(NRSP - 2);
      held(NRSP - 1);
      for (int unsigned k = 0; k < 12; k++) begin   // around the first beats of a long answer
        stop = 1'b1;
        send(1'b0);
        cycles(k);
        pulse();
        good($sformatf("a reset %0d cycles into an answer", k));
      end
      for (int unsigned k = 0; k < 12; k++) begin   // around the whole of a two-beat answer
        stop = 1'b1;
        send(1'b1);
        cycles(k);
        pulse();
        good($sformatf("a reset %0d cycles into an error answer", k));
      end
    end
    // The resets landed where the test says they do.
    $display("CLR_HITS resets=%0d on_first=%0d on_last=%0d held=%0d", n_clr, n_first, n_last, n_held);
    `SS_CHECK(n_first >= 6, "at least one reset per lateness on each kind of answer's first beat")
    `SS_CHECK(n_last >= 6, "at least one reset per lateness on a held and a moving last beat")
    `SS_CHECK_EQ(n_held, 12, "four held answers per lateness")
    tb_done();
  end
endmodule
