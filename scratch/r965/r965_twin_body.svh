// The body of the two-instance tops, shaped like ss_mlkem_ni_tb.sv (ss-5b 3ff202a): both engines, both wipe
// checkers, one block waiting on all four nets at the checkers' output ports, and the lockstep comparison.
// The includer defines R965_TOP and R965_NAME. Without R965_SKEWED it is the bench's shape (both twins get req_if.clr);
// with it twin B gets the same clr 7 cycles later, so the two checkers' counts change at different times.
module `R965_TOP;
  // ---- bench
  logic        clk   = 1'b0;
  logic        rst_n = 1'b0;
  logic        b_tready, b_tvalid, b_tlast;
  logic [63:0] b_tdata;
  logic        clr_b = 1'b0;   // added: used by the skewed top only
  always #5 clk = ~clk;

  ss_mlkem_axis_if req_if (.clk(clk), .rst_n(rst_n));
  ss_mlkem_axis_if rsp_if (.clk(clk), .rst_n(rst_n));

  SsMlkemLeakyWrap u_a (
    .i_clk(clk), .i_rst_n(rst_n), .i_clr(req_if.clr),
    .i_tvalid(req_if.tvalid), .o_tready(req_if.tready), .i_tdata_sec(req_if.tdata), .i_tlast(req_if.tlast),
    .o_tvalid(rsp_if.tvalid), .i_tready(rsp_if.tready), .o_tdata_sec(rsp_if.tdata), .o_tlast(rsp_if.tlast)
  );
  SsMlkemLeakyWrap u_b (
`ifdef R965_SKEWED
    .i_clk(clk), .i_rst_n(rst_n), .i_clr(clr_b),
`else
    .i_clk(clk), .i_rst_n(rst_n), .i_clr(req_if.clr),
`endif
    .i_tvalid(req_if.tvalid), .o_tready(b_tready), .i_tdata_sec(req_if.tdata_b), .i_tlast(req_if.tlast),
    .o_tvalid(b_tvalid), .i_tready(rsp_if.tready), .o_tdata_sec(b_tdata), .o_tlast(b_tlast)
  );

  int unsigned wipes_a, owed_a, wipes_b, owed_b;
  ss_mlkem_wipe_check u_wipe_a (
    .clk(clk), .rst_n(u_a.u_top.rst_e_n_q),
    .en(u_a.u_top.u_eng.u_seq.o_wipe_en), .addr(u_a.u_top.u_eng.u_seq.o_wipe_addr),
    .job_begin(u_a.u_top.u_eng.u_seq.o_job_begin), .wipe_req(u_a.u_top.u_eng.u_seq.i_wipe_req),
    .o_wipes(wipes_a), .o_owed(owed_a)
  );
  ss_mlkem_wipe_check u_wipe_b (
    .clk(clk), .rst_n(u_b.u_top.rst_e_n_q),
    .en(u_b.u_top.u_eng.u_seq.o_wipe_en), .addr(u_b.u_top.u_eng.u_seq.o_wipe_addr),
    .job_begin(u_b.u_top.u_eng.u_seq.o_job_begin), .wipe_req(u_b.u_top.u_eng.u_seq.i_wipe_req),
    .o_wipes(wipes_b), .o_owed(owed_b)
  );
  bit          hist_on = 1'b1;
  string       hist_a = "", hist_b = "";   // every value of owed_a and owed_b that this block saw
  int unsigned last_a = 0, last_b = 0;
  always @(wipes_a or owed_a or wipes_b or owed_b) begin
    req_if.wipe_done = wipes_a;
    req_if.wipe_owed = owed_a;
    rsp_if.wipe_done = wipes_b;
    rsp_if.wipe_owed = owed_b;
    if (owed_a != last_a) begin last_a = owed_a; if (hist_on) hist_a = {hist_a, $sformatf(" %0d", last_a)}; end  // added
    if (owed_b != last_b) begin last_b = owed_b; if (hist_on) hist_b = {hist_b, $sformatf(" %0d", last_b)}; end  // added
  end

  initial begin
    req_if.ni_cycles = 0;
    req_if.ni_errors = 0;
  end
  always @(posedge clk) begin
    if (rst_n) begin
      req_if.ni_cycles++;
      if (b_tready !== req_if.tready || b_tvalid !== rsp_if.tvalid || b_tlast !== rsp_if.tlast) begin
        req_if.ni_errors++;
      end
    end
  end
  // ---- end bench (its $error on a lockstep mismatch is a check at the end here)
  logic [6:0] clr_sh = '0;
  always @(negedge clk) begin #1 clr_b = clr_sh[6]; clr_sh = {clr_sh[5:0], req_if.clr}; end

  // One cycle model per twin, as in r965_body.svh: samples 1 before each posedge, waits on no design register.
  int unsigned n_mis_a = 0, n_mis_b = 0;
`define R965_MODEL(X, CLR, IF_) \
  initial begin \
    int unsigned m_wipes, m_owed; bit m_enq, m_pend, s_rst, s_clr, s_en, s_job, s_req, s_por; \
    m_wipes = 0; m_owed = 0; m_enq = 0; m_pend = 0; \
    forever begin \
      @(negedge clk); \
      #3; \
      if (rst_n && (u_wipe_``X.n_wipes != m_wipes || u_wipe_``X.n_owed != m_owed || wipes_``X != m_wipes \
          || owed_``X != m_owed || IF_.wipe_done != m_wipes || IF_.wipe_owed != m_owed)) begin \
        n_mis_``X++; \
        if (n_mis_``X <= 8) $display("MISMATCH %s t=%0t model %0d/%0d reg %0d/%0d net %0d/%0d copy %0d/%0d (wipes/owed)", \
          `"X`", $time, m_wipes, m_owed, u_wipe_``X.n_wipes, u_wipe_``X.n_owed, wipes_``X, owed_``X, IF_.wipe_done, IF_.wipe_owed); \
      end \
      #1; \
      s_por = rst_n; s_rst = u_``X.u_top.rst_e_n_q === 1'b1; s_clr = CLR; \
      s_en = u_``X.u_top.u_eng.u_seq.o_wipe_en; s_job = u_``X.u_top.u_eng.u_seq.o_job_begin; \
      s_req = u_``X.u_top.u_eng.u_seq.i_wipe_req; \
      if (!s_por || !s_rst) begin m_enq = 0; m_pend = 1; m_owed = m_wipes; end \
      else begin \
        if (m_pend) m_owed++; \
        m_pend = 0; \
        if (!s_en && m_enq) m_wipes++; \
        if (s_job) m_owed++; \
        if (s_req) m_owed++; \
        m_enq = s_en; \
        if (s_clr) begin m_enq = 0; m_pend = 1; m_owed = m_wipes; end \
      end \
    end \
  end
  `R965_MODEL(a, req_if.clr, req_if)
`ifdef R965_SKEWED
  `R965_MODEL(b, clr_b, rsp_if)
`else
  `R965_MODEL(b, req_if.clr, rsp_if)
`endif

  // cycles where the twins' counts differ: 0 in lockstep, more than 0 when skewed
  int unsigned n_diff = 0;
  initial forever begin @(negedge clk); #3; if (wipes_a != wipes_b || owed_a != owed_b) n_diff++; end

  task automatic clr_pulse(); req_if.clr = 1'b1; @(negedge clk); req_if.clr = 1'b0; endtask
  task automatic pair(int unsigned gap);
    clr_pulse(); repeat (gap - 1) @(negedge clk); clr_pulse(); repeat (600) @(negedge clk);
  endtask
  task automatic counts(string what, int unsigned e, bit print);
    if (print) $display("R965 %-10s A %0d/%0d B %0d/%0d (expected %0d/%0d both)", what, req_if.wipe_done, req_if.wipe_owed,
      rsp_if.wipe_done, rsp_if.wipe_owed, e, e);
    ss_tb_pkg::check(req_if.wipe_done == e && req_if.wipe_owed == e, {"A counts after ", what}, `__FILE__, `__LINE__);
    ss_tb_pkg::check(rsp_if.wipe_done == e && rsp_if.wipe_owed == e, {"B counts after ", what}, `__FILE__, `__LINE__);
  endtask

  localparam string EXP_HIST = " 1 2 1 2 3 2 3 4 3 4 5 6 7 8 9 10";
  initial begin
    int unsigned w;
    ss_tb_pkg::tb_start(`R965_NAME, "wipe");
    req_if.clr = 0; req_if.tvalid = 0; req_if.tdata = 0; req_if.tdata_b = 0; req_if.tlast = 0; rsp_if.tready = 1;
    repeat (3) @(negedge clk);
    rst_n = 1'b1;
    repeat (600) @(negedge clk);  counts("reset", 1, 1);
    pair(2);                      counts("gap2", 2, 1);
    pair(3);                      counts("gap3", 3, 1);
    pair(513);                    counts("gap513", 4, 1);
    pair(514);                    counts("gap514", 6, 1);
    pair(515);                    counts("gap515", 8, 1);
    clr_pulse(); repeat (600) @(negedge clk);  counts("single", 9, 1);
    req_if.tvalid = 1; req_if.tlast = 1;       // the same bad one-beat packet to both twins
    do @(posedge clk); while (!req_if.fire && !(req_if.tvalid && req_if.tready));
    @(negedge clk); req_if.tvalid = 0; req_if.tlast = 0;
    repeat (1500) @(negedge clk); counts("badpacket", 10, 1);
    $display("R965 history A %s", hist_a); $display("R965 history B %s", hist_b); $display("R965 expected  %s", EXP_HIST);
    ss_tb_pkg::check(hist_a == EXP_HIST, "history of owed_a", `__FILE__, `__LINE__);
    ss_tb_pkg::check(hist_b == EXP_HIST, "history of owed_b", `__FILE__, `__LINE__);
    hist_on = 1'b0;
    w = 10;
    for (int unsigned g = 1; g <= 530; g += (g == 6) ? 499 : 1) begin
      pair(g); w += (g >= 514) ? 2 : 1;
      counts($sformatf("sweep gap %0d", g), w, 0);
    end
    counts("sweep", 59, 1);
    $display("R965 model     mismatching cycles A %0d B %0d (expected 0 0)", n_mis_a, n_mis_b);
    ss_tb_pkg::check(n_mis_a == 0 && n_mis_b == 0, "cycle model", `__FILE__, `__LINE__);
`ifdef R965_SKEWED
    $display("R965 skew      cycles where the twins' counts differ=%0d (expected > 0)", n_diff);
    ss_tb_pkg::check(n_diff > 0, "the skew reached the checkers", `__FILE__, `__LINE__);
`else
    $display("R965 lockstep  counts differ=%0d ni_errors=%0d (expected 0 0)", n_diff, req_if.ni_errors);
    ss_tb_pkg::check(n_diff == 0 && req_if.ni_errors == 0 && req_if.ni_cycles > 0, "lockstep", `__FILE__, `__LINE__);
`endif
    ss_tb_pkg::tb_done();
  end
endmodule
