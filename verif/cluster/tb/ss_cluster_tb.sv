// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_cluster_tb: SsCluster without UVM, against the golden model (design 1828; plan 7.D). Every answer is matched
// by its tag, because answers come out of order; every request must get exactly one.
//   +test=mix     +jobs=N of seven kinds in turn, as fast as the card takes them: KEYGEN, ENCAPS, DECAPS (one in four of
//                 them tampered), and EKCHECK and DKCHECK, each with a good key and with a bad one. The scenarios
//                 below use the same seven, but for rate
//   +test=ops     mix, and every engine must have given a right answer to each of the seven kinds. The dispatcher and
//                 chance decide who gets what, so after +jobs more of the missing kinds follow, up to 4 * +jobs
//   +test=rate    KEYGEN, ENCAPS and DECAPS in equal parts (the claim's mix) with tready always high, and the
//                 cluster rate gate: mean cycles between answers, from the first answer after 2 * N_ENG to the last,
//                 at most +limit. Every engine must have given a right answer to each of the three
//   +test=resets  mix, while engines are reset one by one: a job may be answered with ST_ENGINE_FAULT, two words, and
//                 every other answer must be right. One reset in four comes at a random moment. The others are aimed at
//                 what chance seldom meets: a half-loaded request, a header arriving in that very cycle, a finished answer
//   +test=enable  mix, while engines are switched off and on; and with all off, every job gets ST_ENGINE_FAULT
//   +test=errors  bad magic, version, op and length between good jobs
//   +test=soft    soft resets at random moments: nothing old comes out, and the jobs after them are right
//   +test=slow    DEADLINE too short for DECAPS: those are answered with ST_ENGINE_FAULT and the engines go off
// Bound to every engine: ss_cluster_rst_check, what its banks hold when it is reset alone.
`include "ss_tb_defs.svh"
`include "ss_mlkem_checks.svh"

module ss_cluster_tb #(
  parameter int unsigned N_ENG    = 8,
  parameter int unsigned DEADLINE = 32768
);
  import ss_tb_pkg::*;
  import ss_golden_pkg::*;
  import ssMlkemPkg::*;

  localparam int unsigned EKB  = SS_EK_BYTES;
  localparam int unsigned DKB  = SS_DK_BYTES;
  localparam int unsigned CTB  = SS_CT_BYTES;
  localparam int unsigned MAXB = 3600;
  localparam int unsigned N_KEY = 4;
  localparam int unsigned KINDS = 7;                 // one()'s kinds of job; the first three are the claim's mix

  logic            clk = 1'b0, rst_n = 1'b0, clr = 1'b0;
  logic            tvalid = 1'b0, tready, tlast = 1'b0;
  logic [63:0]     tdata = '0;
  logic            rvalid, rready = 1'b0, rlast;
  logic [63:0]     rdata;
  logic [7:0]      en = '1, erst = '0;
  ssDmaPkg::eng_t  eng;

  // What each request, by tag, must be answered with. st is the one status word 1 must hold; may_fault allows
  // ST_ENGINE_FAULT instead.
  typedef struct {
    bit [7:0]         op;
    bit [7:0]         st;
    int unsigned      kind;
    bit               may_fault;
    bit [8*MAXB-1:0]  exp;
    int unsigned      nexp;     // words after the two header words
  } want_t;
  want_t           want[bit [31:0]];
  bit [31:0]       tag = 32'h7D00_0000;
  int unsigned     n_in = 0, n_out = 0, n_fault = 0, n_ok = 0, cyc = 0;
  int unsigned     t_first = 0, t_last = 0, n_skip;
  bit              fast = 1'b0, may_fault = 1'b0;

  always #5 clk = ~clk;
  always @(posedge clk) cyc = cyc + 1;
  ss_tb_watchdog #(.MAX_CYCLES(4_000_000)) u_wd (.i_clk(clk));

  SsCluster #(.N_ENG(N_ENG), .DEADLINE(DEADLINE)) u_dut (
    .i_clk(clk), .i_rst_n(rst_n), .i_clr(clr),
    .i_tvalid(tvalid), .o_tready(tready), .i_tdata_sec(tdata), .i_tlast(tlast),
    .o_tvalid(rvalid), .i_tready(rready), .o_tdata_sec(rdata), .o_tlast(rlast),
    .i_eng_en(en), .i_eng_rst(erst), .o_eng(eng)
  );

  always @(negedge clk) rready = fast || ($urandom_range(3) != 0);

  // ---- the answers ----
  int unsigned     k = 0;        // the word within the answer
  bit [31:0]       r_tag = 0;
  bit              r_flt = 0;
  int unsigned     r_kind = 0;
  int unsigned     eng_of[bit [31:0]];   // which engine took a tag's job; none for one refused because no engine is on
  int unsigned     n_op [8][KINDS];      // right answers by engine and kind
  int unsigned     n_flt_of [8];         // ST_ENGINE_FAULT answers by engine
  int unsigned     n_bad = 0;            // wrong words in the answer now arriving
  always @(posedge clk) if (rst_n && u_dut.b_done_q)
    for (int unsigned e = 0; e < N_ENG; e++) if (u_dut.b_sel_q[e] && u_dut.b_err_q != ST_ENGINE_FAULT) eng_of[u_dut.b_tag_q] = e;

  // The data registers between the banks and the DMA hold zero when no word is there.
  logic [63:0]     left [N_ENG+1];
  assign left[N_ENG] = u_dut.b_sec_q | u_dut.u_out.spare_sec_q | u_dut.u_out.o_data_sec;
  generate
    for (genvar gi = 0; gi < N_ENG; gi++) begin: l_left
      assign left[gi] = u_dut.l_eng[gi].l_on.u_eng.ld_sec_q | u_dut.l_eng[gi].l_on.u_eng.u_out.spare_sec_q |
                        u_dut.l_eng[gi].l_on.u_eng.u_out.o_data_sec;
    end
  endgenerate
  int unsigned     c_rst [N_ENG+1];     // engine resets, a running sum
  int unsigned     c_load [N_ENG+1];    // of these, by what they met (ss_cluster_rst_check)
  int unsigned     c_hdr [N_ENG+1];
  int unsigned     c_in [N_ENG+1];
  int unsigned     c_out [N_ENG+1];
  logic [N_ENG-1:0] is_loading, has_answer;           // now: what a reset can be aimed at
  assign c_rst[0]  = 0;
  assign c_load[0] = 0;
  assign c_hdr[0]  = 0;
  assign c_in[0]   = 0;
  assign c_out[0]  = 0;
  generate
    for (genvar gi = 0; gi < N_ENG; gi++) begin: l_rst
      `SS_CLUSTER_RST_CHECK(a, u_dut.l_eng[gi].l_on.u_eng)
      assign c_rst[gi+1]    = c_rst[gi] + a_resets;
      assign c_load[gi+1]   = c_load[gi] + a_rst.n_load;
      assign c_hdr[gi+1]    = c_hdr[gi] + a_rst.n_hdr;
      assign c_in[gi+1]     = c_in[gi] + a_rst.n_in;
      assign c_out[gi+1]    = c_out[gi] + a_rst.n_out;
      assign is_loading[gi] = a_rst.loading;
      assign has_answer[gi] = (a_rst.out_held != 0);
    end
  endgenerate

  // Which engines should be off: those that passed three deadlines with no answer between them, until their reset.
  // Worked out from the counters of deadlines and answers, and compared in every cycle of +test=slow.
  bit              watch_off = 1'b0;
  bit [7:0]        m_off = '0, erst_d = '0, erst_dd = '0, off_diff = '0;
  int unsigned     m_row [8], m_jobs [8], m_faults [8];
  always @(posedge clk) begin                // an engine is on again two clock edges after erst (SsCluster's erst_q, o_off)
    erst_d  <= erst;
    erst_dd <= erst_d;
  end
  always @(negedge clk) begin
    for (int unsigned e = 0; e < N_ENG; e++) begin
      if (watch_off) begin
        if (eng.faults[e] != 8'(m_faults[e])) begin
          m_row[e] = m_row[e] + 1;
          $display("CLUSTER deadline: engine=%0d in_a_row=%0d answers=%0d", e, m_row[e], eng.jobs[e]);
        end
        if (eng.jobs[e] != m_jobs[e]) m_row[e] = 0;
        if (m_row[e] == 3) m_off[e] = 1'b1;
        if (erst_dd[e]) begin
          m_row[e] = 0;
          m_off[e] = 1'b0;
        end
      end
      m_jobs[e]   = eng.jobs[e];
      m_faults[e] = 32'(eng.faults[e]);
    end
    if (watch_off && (eng.off ^ m_off) != off_diff) begin      // once for each difference, not in every cycle of it
      off_diff = eng.off ^ m_off;
      `SS_CHECK(off_diff == '0, $sformatf("engines off: %b, and by their deadlines %b", eng.off, m_off));
    end
  end

  task automatic check_left(input string at);
    for (int unsigned e = 0; e <= N_ENG; e++) begin
      `SS_CHECK(left[e] == '0, $sformatf("%s: %h stayed in the data registers of %s", at, left[e],
                                         (e == N_ENG) ? "the cluster" : $sformatf("engine %0d", e)));
    end
  endtask

  always @(posedge clk) if (rst_n && !clr && rvalid && rready) begin
    if (k == 0) begin
      r_tag = rdata[63:32];
      if (!want.exists(r_tag)) begin
        `SS_CHECK(0, $sformatf("an answer with tag %h that no job is waiting for", r_tag));
      end else if (rdata[31:0] != {want[r_tag].op, VERSION, RSP_MAGIC}) begin
        `SS_CHECK(0, $sformatf("tag %h: header %h", r_tag, rdata));
      end
    end else if (want.exists(r_tag)) begin
      if (k == 1) begin
        r_flt = (rdata[7:0] == ST_ENGINE_FAULT);
        if (!(rdata[7:0] == want[r_tag].st || (r_flt && want[r_tag].may_fault))) begin
          `SS_CHECK(0, $sformatf("tag %h op %0d: status %h, expected %h", r_tag, want[r_tag].op, rdata[7:0], want[r_tag].st));
        end
        if (r_flt && rdata != 64'(ST_ENGINE_FAULT)) `SS_CHECK(0, "a fault answer's word 1 carries more than its status");
      end else if (k - 2 >= want[r_tag].nexp || rdata != want[r_tag].exp[64*(k-2) +: 64]) begin
        `SS_CHECK(0, $sformatf("tag %h op %0d: answer word %0d is %h", r_tag, want[r_tag].op, k, rdata));
        n_bad = n_bad + 1;
      end
      if (rlast) begin
        `SS_CHECK(k == ((r_flt || want[r_tag].st != ST_OK) ? 1 : want[r_tag].nexp + 1),
                  $sformatf("tag %h op %0d: %0d words", r_tag, want[r_tag].op, k + 1));
        r_kind = want[r_tag].kind;
        want.delete(r_tag);
        n_out = n_out + 1;
        if (r_flt) n_fault = n_fault + 1; else n_ok = n_ok + 1;
        if (r_flt && eng_of.exists(r_tag)) n_flt_of[eng_of[r_tag]]++;
        if (!r_flt && n_bad == 0) n_op[eng_of[r_tag]][r_kind]++;
        n_bad = 0;
        if (n_out == n_skip) t_first = cyc;
        t_last = cyc;
      end
    end
    k = rlast ? 0 : k + 1;
  end

  // ---- the requests ----
  bit [8*EKB-1:0]  ek [N_KEY];
  bit [8*DKB-1:0]  dk [N_KEY];
  bit [255:0]      seed_d [N_KEY], seed_z [N_KEY];

  function automatic bit [255:0] rand32();
    bit [255:0] r;
    for (int i = 0; i < 8; i++) r[32*i +: 32] = $urandom;
    return r;
  endfunction

  // An aimed reset: this one goes out so that the engine is reset in the very cycle in which the next request's
  // header reaches it. erst takes three clock edges to get there and a header two, so it starts one cycle ahead.
  bit              aim_hdr = 1'b0;
  int unsigned     n_erst = 0;

  // Sends nreq bytes. bad: 0 good, 1 magic, 2 version, 3 op, 4 one word short, 5 one word long.
  task automatic send(input int unsigned kind, input bit [7:0] st, input bit [7:0] op, input bit [8*MAXB-1:0] req, input int unsigned nreq,
                      input bit [8*MAXB-1:0] exp, input int unsigned nexp, input int unsigned bad);
    want_t       w;
    bit [63:0]   hdr;
    int unsigned nw;
    tag = tag + 1;
    nw  = nreq / 8;
    hdr = {tag, op, VERSION, REQ_MAGIC};
    w   = '{op: op, st: st, kind: kind, may_fault: may_fault, exp: exp, nexp: nexp / 8};
    case (bad)
      1: begin hdr[15:0]  = 16'hDEAD; w.st = ST_BAD_HEADER; end
      2: begin hdr[23:16] = 8'd9;     w.st = ST_BAD_HEADER; end
      3: begin hdr[31:24] = 8'd77;    w.st = ST_BAD_OP; w.op = 8'd77; end
      4: begin nw = nw - 1;           w.st = ST_BAD_LENGTH; end
      5: begin nw = nw + 1;           w.st = ST_BAD_LENGTH; end
      default: ;
    endcase
    want[tag] = w;
    if (aim_hdr) begin
      while (!tready) @(negedge clk);    // not u_dut.go: it is still high, for the last request, in the cycle after it
      erst    = 8'(u_dut.pick_q);
      n_erst  = n_erst + 1;
      @(negedge clk);
      erst    = '0;
      aim_hdr = 1'b0;
    end
    for (int unsigned i = 0; i <= nw; i++) begin
      tvalid = 1'b1;
      tdata  = (i == 0) ? hdr : req[64*(i-1) +: 64];
      tlast  = (i == nw);
      @(posedge clk);
      while (!tready) @(posedge clk);
      @(negedge clk);
      if (clr) begin                       // soft reset: the host drops what it was sending
        tvalid = 1'b0;
        tlast  = 1'b0;
        return;
      end
    end
    tvalid = 1'b0;
    tlast  = 1'b0;
    n_in   = n_in + 1;
  endtask

  // One job of a kind. The checks' answer is two words, and the verdict is word 1's status: ST_OK for a good key,
  // ST_EK_INVALID or ST_DK_INVALID for a bad one. The golden model gives the verdict; the bench only checks that the key
  // it damaged is one the model refuses. A bad ek has one coefficient of q or more; a bad dk has one bit flipped in
  // its copy of ek or in H(ek), so that the two don't fit.
  task automatic one(input int unsigned kind, input int unsigned bad);
    int unsigned     q, x;
    bit [255:0]      m, kk;
    bit [8*CTB-1:0]  ct;
    bit [8*EKB-1:0]  e;
    bit [8*DKB-1:0]  d;
    bit              good;
    q = $urandom_range(N_KEY - 1);
    m = rand32();
    case (kind)
      0: send(kind, ST_OK, OP_KEYGEN, (8*MAXB)'({seed_z[q], seed_d[q]}), 64, (8*MAXB)'({dk[q], ek[q]}), EKB + DKB, bad);
      1: begin
        ss_golden_mlkem768_encaps(ek[q], m, ct, kk);
        send(kind, ST_OK, OP_ENCAPS, (8*MAXB)'({m, ek[q]}), EKB + 32, (8*MAXB)'({kk, ct}), CTB + 32, bad);
      end
      2: begin
        ss_golden_mlkem768_encaps(ek[q], m, ct, kk);
        if ($urandom_range(3) == 0) begin
          x = $urandom_range(8*CTB-1);
          ct[x] ^= 1'b1;
          ss_golden_mlkem768_decaps(dk[q], ct, kk);
        end
        send(kind, ST_OK, OP_DECAPS, (8*MAXB)'({ct, dk[q]}), DKB + CTB, (8*MAXB)'(kk), 32, bad);
      end
      3, 5: begin
        e = ek[q];
        if (kind == 5) begin
          x = $urandom_range(767);
          e[12*x +: 12] = 12'($urandom_range(4095, 3329));
        end
        good = (ss_golden_mlkem768_ek_check(e) != 0);
        `SS_CHECK(good == (kind == 3), $sformatf("the golden model's verdict on ek is %0d", good));
        send(kind, good ? ST_OK : ST_EK_INVALID, OP_EKCHECK, (8*MAXB)'(e), EKB, '0, 0, bad);
      end
      default: begin
        d = dk[q];
        if (kind == 4) begin
          x = $urandom_range(8*2368-1, 8*1152);
          d[x] ^= 1'b1;
        end
        good = (ss_golden_mlkem768_dk_check(d) != 0);
        `SS_CHECK(good == (kind == 6), $sformatf("the golden model's verdict on dk is %0d", good));
        send(kind, good ? ST_OK : ST_DK_INVALID, OP_DKCHECK, (8*MAXB)'(d), DKB, '0, 0, bad);
      end
    endcase
  endtask

  // Has some engine given no right answer of this kind yet?
  function automatic bit missing(input int unsigned kind);
    for (int unsigned e = 0; e < N_ENG; e++) if (n_op[e][kind] == 0) return 1'b1;
    return 1'b0;
  endfunction

  task automatic drain();
    while (want.size() != 0) @(negedge clk);
  endtask

  bit stirring = 1'b0;           // resets, enable: the second process runs
  // A random wait is drawn into this variable first: RyuSim 2.4.3 draws the count of `repeat ($urandom_range(...))`
  // again in every round, so the wait ends far too early (RyuSimAlt #1014; IEEE 1800-2017 12.7.2).
  int unsigned gap;
  bit [7:0]    aim;

  initial begin
    string       test;
    int unsigned n, limit, was, n_rst = 0, n_hit = 0, kinds, right;
    longint unsigned sum;
    if (!$value$plusargs("test=%s", test)) test = "mix";
    if (!$value$plusargs("jobs=%d", n)) n = 48;
    if (!$value$plusargs("limit=%d", limit)) limit = 0;
    n_skip = 2 * N_ENG;
    tb_start("ss_cluster_tb", test);
    `SS_CHECK_EQ(ss_golden_selftest(), SS_GOLDEN_MAGIC, "golden model linked");
    for (int unsigned q = 0; q < N_KEY; q++) begin
      seed_d[q] = rand32();
      seed_z[q] = rand32();
      ss_golden_mlkem768_keygen(seed_d[q], seed_z[q], ek[q], dk[q]);
    end
    fast  = (test == "rate");
    kinds = (test == "rate") ? 3 : KINDS;
    repeat (3) @(negedge clk);
    rst_n = 1'b1;
    @(negedge clk);
    `SS_CHECK_EQ(eng.count, N_ENG, "engine count");
    may_fault = (test == "resets") || (test == "slow");
    stirring  = (test == "resets") || (test == "enable");
    watch_off = (test == "slow");
    fork
      begin
        case (test)
          "ops": begin
            for (int unsigned i = 0; i < n; i++) one(i % KINDS, 0);
            drain();
            for (int unsigned i = 0; i < 4 * n; i++) if (missing(i % KINDS)) one(i % KINDS, 0);
          end
          "errors": for (int unsigned i = 0; i < n; i++) one(i % kinds, ($urandom_range(1) == 0) ? 0 : $urandom_range(5, 1));
          "soft": begin
            for (int unsigned r = 0; r < 6; r++) begin
              // The pulse belongs to this process and not to one that `disable fork` ends: send() returns as soon as
              // it sees clr, and killing the pulse then would leave clr high for good (sim 36339).
              fork
                for (int unsigned i = 0; i < 40 && !clr; i++) one(i % kinds, 0);
              join_none
              gap = $urandom_range(16000, 500);
              repeat (gap) @(negedge clk);
              n_rst = n_rst + 1;
              if (want.size() != 0) n_hit = n_hit + 1;
              clr = 1'b1;
              @(negedge clk);
              clr = 1'b0;
              disable fork;
              tvalid = 1'b0;
              tlast  = 1'b0;
              want.delete();
              k = 0;
              n_bad = 0;
              repeat (600) @(negedge clk);
              check_left("after a soft reset");
              for (int unsigned i = 0; i < 6; i++) one(i % kinds, 0);
              drain();
            end
          end
          "slow": begin
            // Four times one deadline and then one answer on every engine: four deadlines, never two in a row, so none
            // may go off. Two jobs at a time go to two idle engines. Then traffic in which chance may put three in a row.
            for (int unsigned i = 0; i < 4; i++) begin
              for (int unsigned e = 0; e < N_ENG; e++) one(2, 0);
              drain();
              repeat (8) @(negedge clk);
              for (int unsigned e = 0; e < N_ENG; e++) one(0, 0);
              drain();
              repeat (8) @(negedge clk);
            end
            for (int unsigned e = 0; e < N_ENG; e++) begin
              `SS_CHECK_EQ(eng.faults[e], 4, $sformatf("engine %0d passed a deadline in each round", e));
              `SS_CHECK_EQ(eng.jobs[e], 4, $sformatf("engine %0d answered in between", e));
            end
            `SS_CHECK_EQ(eng.off, 0, "four deadlines with answers in between: no engine is off");
            for (int unsigned i = 0; i < n; i++) one(i % kinds, 0);
          end
          default: for (int unsigned i = 0; i < n; i++) one(i % kinds, 0);
        endcase
        drain();
        stirring = 1'b0;
      end
      while (stirring) begin
        if (test == "resets") begin
          gap = $urandom_range(8000, 500);
          repeat (gap) @(negedge clk);
          case (n_rst % 4)
            0: erst = 8'(1) << $urandom_range(N_ENG - 1);
            1: begin                                     // a request that is loading now, a few words further on
              while (stirring && is_loading == '0) @(negedge clk);
              gap = $urandom_range(20);
              aim = 8'(is_loading);
              repeat (gap) @(negedge clk);
              erst = aim;
            end
            2: begin                                     // send() does it, with the next header
              aim_hdr = 1'b1;
              while (stirring && aim_hdr) @(negedge clk);
            end
            default: begin                               // finished answers that still wait or are being sent
              while (stirring && has_answer == '0) @(negedge clk);
              erst = 8'(has_answer & (~has_answer + N_ENG'(1)));
            end
          endcase
          n_rst = n_rst + 1;
          if (erst != '0) begin
            n_erst = n_erst + 1;
            @(negedge clk);
            erst = '0;
          end
        end else begin
          gap = $urandom_range(3000, 200);
          repeat (gap) @(negedge clk);
          en = 8'($urandom_range(255)) | (8'(1) << $urandom_range(N_ENG - 1));
        end
      end
    join
    en = '1;
    `SS_CHECK_EQ(want.size(), 0, "every request was answered once");
    sum = 0;
    for (int unsigned e = 0; e < N_ENG; e++) sum += eng.jobs[e];
    $display("CLUSTER test=%s engines=%0d in=%0d ok=%0d fault=%0d off=%b jobs=%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d faults=%h",
             test, N_ENG, n_in, n_ok, n_fault, eng.off, eng.jobs[0], eng.jobs[1], eng.jobs[2], eng.jobs[3], eng.jobs[4], eng.jobs[5], eng.jobs[6], eng.jobs[7], eng.faults);
    if (test == "mix" || test == "ops" || test == "rate" || test == "enable") begin
      `SS_CHECK_EQ(n_fault, 0, "no job got ST_ENGINE_FAULT");
      `SS_CHECK_EQ(sum, n_ok, "the engines' job counters add up");
      for (int unsigned e = 0; e < N_ENG; e++) `SS_CHECK(eng.jobs[e] != 0, $sformatf("engine %0d did no job", e));
    end
    if (test == "soft") begin
      $display("CLUSTER soft: resets=%0d with jobs in the card=%0d", n_rst, n_hit);
      `SS_CHECK(n_rst == 6 && n_hit >= 4, "six soft resets, most of them with jobs in the card");
    end
    if (test == "resets") begin            // both must happen often, or the run shows little
      `SS_CHECK(n_fault >= n_in / 16, $sformatf("resets hit only %0d of %0d jobs", n_fault, n_in));
      `SS_CHECK(n_ok >= n_in / 2, $sformatf("only %0d of %0d jobs were computed", n_ok, n_in));
      `SS_CHECK_EQ(sum, n_ok, "the engines' job counters add up");
    end
    if (test == "rate") begin
      $display("CLUSTER_RATE engines=%0d answers=%0d cycles=%0d mean=%0d limit=%0d", N_ENG, n_out - n_skip, t_last - t_first,
               (t_last - t_first) / (n_out - n_skip), limit);
      `SS_CHECK((t_last - t_first) <= limit * (n_out - n_skip), "the cluster rate gate");
    end
    if (test == "rate" || test == "ops") begin
      for (int unsigned e = 0; e < N_ENG; e++) begin
        right = 0;
        for (int unsigned j = 0; j < KINDS; j++) right += n_op[e][j];
        $display("CLUSTER_OPS engine=%0d right answers: keygen=%0d encaps=%0d decaps=%0d ekcheck good=%0d bad=%0d dkcheck good=%0d bad=%0d",
                 e, n_op[e][0], n_op[e][1], n_op[e][2], n_op[e][3], n_op[e][5], n_op[e][6], n_op[e][4]);
        for (int unsigned j = 0; j < kinds; j++)
          `SS_CHECK(n_op[e][j] != 0, $sformatf("engine %0d gave no right answer of kind %0d", e, j));
        `SS_CHECK_EQ(right, eng.jobs[e], "the bench's count and the engine's own");
      end
    end
    if (test == "mix") begin
      for (int unsigned j = 0; j < KINDS; j++) begin
        right = 0;
        for (int unsigned e = 0; e < N_ENG; e++) right += n_op[e][j];
        `SS_CHECK(right != 0, $sformatf("no right answer of kind %0d", j));
      end
    end
    if (test == "enable") begin            // every engine off: an answer at once, and it says so
      en = '0;
      repeat (4) @(negedge clk);
      may_fault = 1'b1;
      was = n_fault;
      for (int unsigned i = 0; i < 6; i++) one(i % kinds, 0);
      drain();
      `SS_CHECK_EQ(n_fault - was, 6, "with no engine on, six jobs got ST_ENGINE_FAULT");
      en = '1;
      repeat (4) @(negedge clk);
      may_fault = 1'b0;
      for (int unsigned i = 0; i < 6; i++) one(i % kinds, 0);
      drain();
    end
    if (test == "slow") begin              // one deadline answers up to two jobs, so 8 an engine is enough for three
      for (int unsigned i = 0; i < 8 * N_ENG; i++) one(2, 0);
      drain();
      $display("CLUSTER slow: off=%b faults=%h", eng.off, eng.faults);
      for (int unsigned e = 0; e < N_ENG; e++) begin
        right = 0;
        for (int unsigned j = 0; j < KINDS; j++) right += n_op[e][j];
        `SS_CHECK_EQ(right, eng.jobs[e], "the bench's count of answers and the engine's own");
        `SS_CHECK(n_flt_of[e] >= eng.faults[e] && n_flt_of[e] <= 2 * eng.faults[e],
                  $sformatf("engine %0d: %0d deadlines answered %0d jobs, and each answers one or two", e, eng.faults[e], n_flt_of[e]));
      end
      `SS_CHECK_EQ(eng.off, 8'((1 << N_ENG) - 1), "DECAPS only: every engine is off after three deadlines in a row");
      erst = '1;
      @(negedge clk);
      erst = '0;
      repeat (4) @(negedge clk);
      `SS_CHECK_EQ(eng.off, 0, "an engine reset switches it on again");
    end
    repeat (700) @(negedge clk);
    `SS_CHECK_EQ(eng.busy, 0, "no engine is busy at the end");
    $display("CLUSTER engine resets checked: %0d", c_rst[N_ENG]);
    if (test == "resets") begin            // a case that never came up was not tested
      $display("CLUSTER resets: loading=%0d header=%0d waiting_or_computing=%0d answer=%0d",
               c_load[N_ENG], c_hdr[N_ENG], c_in[N_ENG], c_out[N_ENG]);
      `SS_CHECK_EQ(c_rst[N_ENG], n_erst, "ss_cluster_rst_check saw every reset");
      `SS_CHECK(c_load[N_ENG] != 0, "no engine was reset while a request was loading");
      `SS_CHECK(c_hdr[N_ENG] != 0, "no engine was reset as a header arrived");
      `SS_CHECK(c_in[N_ENG] != 0, "no engine was reset while a request waited or was computed");
      `SS_CHECK(c_out[N_ENG] != 0, "no engine was reset while it held a finished answer");
    end
    if (test == "slow") `SS_CHECK(c_rst[N_ENG] >= 3 * N_ENG, "ss_cluster_rst_check saw every deadline's reset");
    check_left("at the end");
    tb_done();
  end
endmodule
