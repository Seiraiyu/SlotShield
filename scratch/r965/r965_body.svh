// The body of the three wipe-shape tops; the includer defines R965_TOP, R965_W and R965_O (what the
// bench-style block waits on). Everything between "bench" marks is ss_mlkem_uvm_tb.sv's text.
module `R965_TOP;
  // ---- bench
  logic clk   = 1'b0;
  logic rst_n = 1'b0;
  always #5 clk = ~clk;

  ss_mlkem_axis_if req_if (.clk(clk), .rst_n(rst_n));
  ss_mlkem_axis_if rsp_if (.clk(clk), .rst_n(rst_n));

  SsMlkemLeakyWrap u_dut (
    .i_clk(clk), .i_rst_n(rst_n), .i_clr(req_if.clr),
    .i_tvalid(req_if.tvalid), .o_tready(req_if.tready), .i_tdata_sec(req_if.tdata), .i_tlast(req_if.tlast),
    .o_tvalid(rsp_if.tvalid), .i_tready(rsp_if.tready), .o_tdata_sec(rsp_if.tdata), .o_tlast(rsp_if.tlast)
  );

  bit drop_wipe = 1'b0;
  initial drop_wipe = $test$plusargs("drop_wipe");
  int unsigned wipes, owed;
  ss_mlkem_wipe_check u_wipe (
    .clk(clk), .rst_n(u_dut.u_top.rst_e_n_q),
    .en(u_dut.u_top.u_eng.u_seq.o_wipe_en && !drop_wipe), .addr(u_dut.u_top.u_eng.u_seq.o_wipe_addr),
    .job_begin(u_dut.u_top.u_eng.u_seq.o_job_begin), .wipe_req(u_dut.u_top.u_eng.u_seq.i_wipe_req),
    .o_wipes(wipes), .o_owed(owed)
  );
  string       hist = "";       // every value of the watched "owed" that this block saw
  int unsigned last = 0;
  always @(`R965_W or `R965_O) begin
    req_if.wipe_done = `R965_W;
    req_if.wipe_owed = `R965_O;
    if (`R965_O != last) begin   // added to the bench's block: the history
      last = `R965_O;
      if (hist_on) hist = {hist, $sformatf(" %0d", last)};
    end
  end
  // ---- end bench
  bit hist_on = 1'b1;

  // A model of the check in one ordinary process: values sampled 1 before each posedge, state in plain
  // variables, no wait on any design register and no edge of the made reset.
  int unsigned m_wipes = 0, m_owed = 0, n_mis = 0;
  bit m_enq = 0, m_pend = 0;
  initial forever begin
    bit s_rst, s_clr, s_en, s_job, s_req, s_por;
    @(negedge clk);
    #3;   // stimulus changes at the negedge; compare the settled counts of the posedge before
    if (rst_n && (u_wipe.n_wipes != m_wipes || u_wipe.n_owed != m_owed || wipes != m_wipes || owed != m_owed
        || req_if.wipe_done != m_wipes || req_if.wipe_owed != m_owed)) begin
      n_mis++;
      if (n_mis <= 8) $display("MISMATCH t=%0t model %0d/%0d reg %0d/%0d net %0d/%0d copy %0d/%0d (wipes/owed)", $time,
        m_wipes, m_owed, u_wipe.n_wipes, u_wipe.n_owed, wipes, owed, req_if.wipe_done, req_if.wipe_owed);
    end
    #1;
    s_por = rst_n; s_rst = u_dut.u_top.rst_e_n_q === 1'b1; s_clr = req_if.clr;
    s_en = u_dut.u_top.u_eng.u_seq.o_wipe_en; s_job = u_dut.u_top.u_eng.u_seq.o_job_begin;
    s_req = u_dut.u_top.u_eng.u_seq.i_wipe_req;
    if (!s_por || !s_rst) begin m_enq = 0; m_pend = 1; m_owed = m_wipes; end
    else begin
      if (m_pend) m_owed++;
      m_pend = 0;
      if (!s_en && m_enq) m_wipes++;
      if (s_job) m_owed++;
      if (s_req) m_owed++;
      m_enq = s_en;
      if (s_clr) begin m_enq = 0; m_pend = 1; m_owed = m_wipes; end  // the made reset falls in this slot
    end
  end

  task automatic clr_pulse(); req_if.clr = 1'b1; @(negedge clk); req_if.clr = 1'b0; endtask
  // two soft resets whose sampling posedges are <gap> cycles apart, then time for the last wipe
  task automatic pair(int unsigned gap);
    clr_pulse(); repeat (gap - 1) @(negedge clk); clr_pulse(); repeat (600) @(negedge clk);
  endtask
  task automatic show(string what, int unsigned ew, int unsigned eo);
    $display("R965 %-10s wipes=%0d owed=%0d (expected %0d %0d)", what, req_if.wipe_done, req_if.wipe_owed, ew, eo);
    ss_tb_pkg::check(req_if.wipe_done == ew && req_if.wipe_owed == eo, {"counts after ", what}, `__FILE__, `__LINE__);
  endtask

  localparam string EXP_HIST = " 1 2 1 2 3 2 3 4 3 4 5 6 7 8 9 10";
  initial begin
    int unsigned w;
    ss_tb_pkg::tb_start(`"`R965_TOP`", "wipe");
    req_if.clr = 0; req_if.tvalid = 0; req_if.tdata = 0; req_if.tlast = 0; rsp_if.tready = 1;
    repeat (3) @(negedge clk);
    rst_n = 1'b1;
    repeat (600) @(negedge clk);  show("reset", 1, 1);
    pair(2);                      show("gap2", 2, 2);
    pair(3);                      show("gap3", 3, 3);
    pair(513);                    show("gap513", 4, 4);
    pair(514);                    show("gap514", 6, 6);
    pair(515);                    show("gap515", 8, 8);
    clr_pulse(); repeat (600) @(negedge clk);  show("single", 9, 9);
    // a one-beat packet that is no valid job: an error response, and one wipe
    req_if.tvalid = 1; req_if.tlast = 1; req_if.tdata = '0;
    do @(posedge clk); while (!req_if.fire && !(req_if.tvalid && req_if.tready));
    @(negedge clk); req_if.tvalid = 0; req_if.tlast = 0;
    repeat (1500) @(negedge clk); show("badpacket", 10, 10);
    $display("R965 history  %s", hist); $display("R965 expected %s", EXP_HIST);
    ss_tb_pkg::check(hist == EXP_HIST, "history of owed", `__FILE__, `__LINE__);
    hist_on = 1'b0;
    w = 10;
    for (int unsigned g = 1; g <= 530; g += (g == 6) ? 499 : 1) begin
      pair(g); w += (g >= 514) ? 2 : 1;
      ss_tb_pkg::check(req_if.wipe_done == w && req_if.wipe_owed == w, $sformatf("sweep gap %0d: %0d/%0d, expected %0d", g,
        req_if.wipe_done, req_if.wipe_owed, w), `__FILE__, `__LINE__);
    end
    $display("R965 sweep     wipes=%0d owed=%0d (expected 59 59)", req_if.wipe_done, req_if.wipe_owed);
    $display("R965 model     mismatching cycles=%0d (expected 0)", n_mis);
    ss_tb_pkg::check(n_mis == 0, "cycle model", `__FILE__, `__LINE__);
    ss_tb_pkg::tb_done();
  end
endmodule
