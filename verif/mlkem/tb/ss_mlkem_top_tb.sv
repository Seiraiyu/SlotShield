// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_top_tb: whole jobs through SsMlkemTop without UVM, against the golden model. It is quick to
// build, it has a waveform, and it doesn't depend on RyuSim's UVM support. The UVM KAT runs are still the gate.
//   +test=jobs     two rounds, each from a new random key: KEYGEN, ENCAPS, DECAPS, DECAPS with one
//                  ciphertext bit flipped, each sent when the answer before it is in. Checked: every output byte, the
//                  header, the status and the packet's length.
//   +test=overlap  the same eight jobs, sent as fast as the engine takes them (plan 7.B).
// tready is low one cycle in four. The ownership and wipe checks watch (ss_mlkem_checks.svh).
`include "ss_tb_defs.svh"
`include "ss_mlkem_checks.svh"

module ss_mlkem_top_tb;
  import ss_tb_pkg::*;
  import ss_golden_pkg::*;

  localparam int unsigned EKB = SS_EK_BYTES;
  localparam int unsigned DKB = SS_DK_BYTES;
  localparam int unsigned CTB = SS_CT_BYTES;
  localparam int unsigned MAXB = 3600;   // the longest packet payload in bits is 8 * MAXB

  logic        clk = 1'b0, rst_n = 1'b0;
  logic        tvalid = 1'b0, tready, tlast = 1'b0;
  logic [63:0] tdata = '0;
  logic        rvalid, rready = 1'b0, rlast;
  logic [63:0] rdata;
  bit [63:0]   rsp[$];                    // every answer's words, one behind the other
  int unsigned n_rsp = 0;                // answers complete
  bit [31:0]   tag = 32'h7000_0000;
  bit          wait_each = 1'b1;          // +test=jobs

  // What the next answers must be, in order.
  typedef struct {
    string             what;
    bit [31:0]         tag;
    bit [7:0]          op;
    bit [8*MAXB-1:0]   exp;
    int unsigned       nexp;
  } want_t;
  want_t wants[$];

  always #5 clk = ~clk;
  ss_tb_watchdog #(.MAX_CYCLES(1_000_000)) u_wd (.i_clk(clk));

  SsMlkemTop u_top (
    .i_clk(clk), .i_rst_n(rst_n), .i_clr(1'b0),
    .i_tvalid(tvalid), .o_tready(tready), .i_tdata_sec(tdata), .i_tlast(tlast),
    .o_tvalid(rvalid), .i_tready(rready), .o_tdata_sec(rdata), .o_tlast(rlast)
  );
  `SS_MLKEM_CHECKS(a, u_top, 1'b0, 1'b0)

  always @(negedge clk) rready = ($urandom_range(3) != 0);
  always @(posedge clk) if (rst_n && rvalid && rready) begin
    rsp.push_back(rdata);
    if (rlast) n_rsp = n_rsp + 1;
  end

  // One job: the request's nreq payload bytes in, and the answer's nexp bytes to expect.
  task automatic job(input string what, input bit [7:0] op, input bit [8*MAXB-1:0] req, input int unsigned nreq,
                     input bit [8*MAXB-1:0] exp, input int unsigned nexp);
    want_t w;
    tag = tag + 1;
    w.what = what;
    w.tag  = tag;
    w.op   = op;
    w.exp  = exp;
    w.nexp = nexp;
    wants.push_back(w);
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
    if (wait_each) check_answers(1);
  endtask

  // The next n answers.
  int unsigned n_seen = 0;
  task automatic check_answers(input int unsigned n);
    for (int unsigned a = 0; a < n; a++) begin
      want_t       w;
      bit [63:0]   x;
      int unsigned bad = 0, first = 0;
      while (n_rsp == n_seen) @(negedge clk);
      n_seen = n_seen + 1;
      w = wants.pop_front();
      x = rsp.pop_front();
      `SS_CHECK_EQ(x, {w.tag, w.op, ssMlkemPkg::VERSION, ssMlkemPkg::RSP_MAGIC}, {w.what, ": header"});
      x = rsp.pop_front();
      `SS_CHECK_EQ(x[7:0], ssMlkemPkg::ST_OK, {w.what, ": status"});
      $display("TOP_JOB %s job_cycles=%0d sample_cycles=%0d", w.what, x[63:32], x[31:8]);
      for (int unsigned i = 0; i < w.nexp / 8; i++) begin
        x = rsp.pop_front();
        if (x != w.exp[64*i +: 64]) begin
          if (bad == 0) first = i;
          bad = bad + 1;
        end
      end
      `SS_CHECK(bad == 0, $sformatf("%s: %0d of %0d output words differ from the golden model, first at %0d",
                                    w.what, bad, w.nexp / 8, first));
    end
  endtask

  function automatic bit [255:0] rand32();
    bit [255:0] r;
    for (int i = 0; i < 8; i++) r[32*i +: 32] = $urandom;
    return r;
  endfunction

  initial begin
    string            test;
    bit [255:0]       d, z, m, k, kbad;
    bit [8*EKB-1:0]   ek;
    bit [8*DKB-1:0]   dk;
    bit [8*CTB-1:0]   ct;
    if (!$value$plusargs("test=%s", test)) test = "jobs";
    tb_start("ss_mlkem_top_tb", test);
    wait_each = (test != "overlap");
    `SS_CHECK_EQ(ss_golden_selftest(), SS_GOLDEN_MAGIC, "golden model linked");
    repeat (3) @(negedge clk);
    rst_n = 1'b1;
    @(negedge clk);
    for (int unsigned r = 0; r < 2; r++) begin
      d = rand32(); z = rand32(); m = rand32();
      ss_golden_mlkem768_keygen(d, z, ek, dk);
      ss_golden_mlkem768_encaps(ek, m, ct, k);
      job($sformatf("round %0d keygen", r), 8'd1, (8*MAXB)'({z, d}), 64, (8*MAXB)'({dk, ek}), EKB + DKB);
      job($sformatf("round %0d encaps", r), 8'd2, (8*MAXB)'({m, ek}), EKB + 32, (8*MAXB)'({k, ct}), CTB + 32);
      job($sformatf("round %0d decaps", r), 8'd3, (8*MAXB)'({ct, dk}), DKB + CTB, (8*MAXB)'(k), 32);
      ct[100] = ~ct[100];
      ss_golden_mlkem768_decaps(dk, ct, kbad);
      job($sformatf("round %0d tampered decaps", r), 8'd3, (8*MAXB)'({ct, dk}), DKB + CTB, (8*MAXB)'(kbad), 32);
    end
    if (!wait_each) check_answers(8);
    repeat (600) @(negedge clk);          // the last wipes
    `SS_CHECK_EQ(rsp.size(), 0, "no word more than the answers have");
    `SS_CHECK(a_writes > 32'd10000, "the role checker watched the slot writes");
    `SS_CHECK(a_overlap > 32'd5000, "units ran side by side");
    `SS_CHECK_EQ(a_wipes, a_owed, "every owed wipe is done");
    tb_done();
  end
endmodule
