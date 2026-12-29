// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_cmp_tb: SsMlkemCmp against a bench model (design 1738, "Unit benches"; plan 5.B Task 6).
// Three SsMlkemBufs stand for the roles: A (CMP's a, SELECT's a, COPY's source, MASK's d read), B
// (CMP's and SELECT's b) and D (every write). The bench fills A and B and reads D back while the unit
// is idle. Every run: the exact latency n + LAT_MOVE_C, the spaces as given, the words written.
// +test=all, in order:
//   cmp      n = 4, 136, 140: equal regions leave the flag clear; one flipped bit sets it, for a bit in
//            the first word, the last word and a middle word, at every bit position 0..63 in turn
//   select   d = flag ? b : a with the reject flag set and clear
//   mask     d = flag ? 0 : d with the ek flag set and clear, and the dk flag
//   copy     d = a
//   status   o_status_sec: ek alone, dk alone, both (ek wins), cleared by i_clr_flags; DECODE's flag
//            (i_dec_done with i_dec_bad_sec) sets ek or dk and nothing when it is FL_NONE
`include "ss_tb_defs.svh"

module ss_mlkem_cmp_tb;
  import ss_tb_pkg::*;
  import ssMlkemPkg::*;

  logic        clk = 1'b0;
  logic        rst_n = 1'b0;
  logic        start = 1'b0, clr_flags = 1'b0, dec_done = 1'b0, dec_bad = 1'b0;
  uop_kind_e   kind = U_CMP;
  flag_e       flag = FL_NONE, dec_flag = FL_NONE;
  logic [8:0]  n = '0;
  space_e      a_sp = SP_IBUF, b_sp = SP_OBUF, d_sp = SP_OBUF;
  logic [8:0]  a_addr = '0, b_addr = '0, d_addr = '0;
  logic        busy, done, d_en;
  space_e      o_a_sp, o_b_sp, o_d_sp;
  logic [8:0]  o_a_addr, o_b_addr, o_d_addr;
  logic [63:0] a_rd, b_rd, d_wd, d_rd;
  logic [7:0]  status;
  logic        bench = 1'b1;
  logic        b_awe = 1'b0, b_bwe = 1'b0;
  logic [8:0]  b_addr_q = '0;
  logic [63:0] b_data = '0;
  string       test;
  bit          spaces_ok;

  always #5 clk = ~clk;
  ss_tb_watchdog #(.MAX_CYCLES(2_000_000)) u_wd (.i_clk(clk));

  SsMlkemBuf u_a (.i_clk(clk), .i_wr_en(bench && b_awe), .i_wr_addr(b_addr_q), .i_wr_data_sec(b_data),
                  .i_rd_addr(o_a_addr), .o_rd_data_sec(a_rd));
  SsMlkemBuf u_b (.i_clk(clk), .i_wr_en(bench && b_bwe), .i_wr_addr(b_addr_q), .i_wr_data_sec(b_data),
                  .i_rd_addr(o_b_addr), .o_rd_data_sec(b_rd));
  SsMlkemBuf u_d (.i_clk(clk), .i_wr_en(!bench && d_en), .i_wr_addr(o_d_addr), .i_wr_data_sec(d_wd),
                  .i_rd_addr(b_addr_q), .o_rd_data_sec(d_rd));
  SsMlkemCmp u_dut (
    .i_clk(clk), .i_rst_n(rst_n), .i_clr_flags(clr_flags), .i_start(start), .i_kind(kind), .i_n(n),
    .i_a_sp(a_sp), .i_a_addr(a_addr), .i_b_sp(b_sp), .i_b_addr(b_addr), .i_d_sp(d_sp), .i_d_addr(d_addr),
    .i_flag(flag), .i_dec_done(dec_done), .i_dec_flag(dec_flag), .i_dec_bad_sec(dec_bad),
    .o_busy(busy), .o_done(done),
    .o_a_sp(o_a_sp), .o_a_addr(o_a_addr), .i_a_data_sec(a_rd),
    .o_b_sp(o_b_sp), .o_b_addr(o_b_addr), .i_b_data_sec(b_rd),
    .o_d_en(d_en), .o_d_sp(o_d_sp), .o_d_addr(o_d_addr), .o_d_data_sec(d_wd),
    .o_status_sec(status)
  );

  always @(posedge clk) if (!bench && rst_n && busy) begin
    if (d_en && o_d_sp != d_sp) spaces_ok = 1'b0;
    if (kind != U_MASK && o_a_sp != a_sp) spaces_ok = 1'b0;
    if (kind == U_MASK && o_a_sp != d_sp) spaces_ok = 1'b0;
    if ((kind == U_CMP || kind == U_SELECT) && o_b_sp != b_sp) spaces_ok = 1'b0;
  end

  task automatic fill(input bit to_b, input int unsigned at, const ref bit [63:0] w[$]);
    bench = 1'b1;
    foreach (w[i]) begin
      b_awe = !to_b; b_bwe = to_b; b_addr_q = 9'(at + i); b_data = w[i];
      @(negedge clk);
    end
    b_awe = 1'b0;
    b_bwe = 1'b0;
  endtask

  task automatic read_d(input int unsigned at, input int unsigned cnt, ref bit [63:0] w[$]);
    bench = 1'b1;
    w.delete();
    for (int unsigned i = 0; i < cnt; i++) begin
      b_addr_q = 9'(at + i);
      repeat (2) @(negedge clk);
      w.push_back(d_rd);
    end
  endtask

  function automatic bit same(const ref bit [63:0] x[$], const ref bit [63:0] y[$]);
    if (x.size() != y.size()) return 1'b0;
    foreach (x[i]) if (x[i] != y[i]) return 1'b0;
    return 1'b1;
  endfunction

  function automatic void rand_words(int unsigned cnt, ref bit [63:0] w[$]);
    w.delete();
    for (int unsigned i = 0; i < cnt; i++) w.push_back({$urandom, $urandom});
  endfunction

  // One micro-op on regions placed at random; returns the words written to D.
  task automatic run(input uop_kind_e k, input flag_e f, input int unsigned cnt, const ref bit [63:0] wa[$],
                     const ref bit [63:0] wb[$], ref bit [63:0] wd[$], input string what);
    int unsigned cycles = 0;
    a_sp   = space_e'($urandom_range(2, 0));
    b_sp   = space_e'($urandom_range(2, 0));
    d_sp   = space_e'($urandom_range(2, 0));
    a_addr = 9'($urandom_range(512 - cnt));
    b_addr = 9'($urandom_range(512 - cnt));
    d_addr = (k == U_MASK) ? a_addr : 9'($urandom_range(512 - cnt));
    fill(1'b0, a_addr, wa);
    fill(1'b1, b_addr, wb);
    if (k == U_MASK) d_sp = a_sp;
    kind      = k;
    flag      = f;
    n         = 9'(cnt);
    bench     = 1'b0;
    spaces_ok = 1'b1;
    start     = 1'b1;
    do begin
      @(negedge clk);
      start = 1'b0;
      cycles++;
    end while (!done && cycles < 1000);
    `SS_CHECK_EQ(cycles, cnt + LAT_MOVE_C, $sformatf("%s: cycles", what))
    `SS_CHECK(spaces_ok, $sformatf("%s: the spaces as given", what))
    if (k != U_CMP) read_d(d_addr, cnt, wd);
    bench = 1'b1;
  endtask

  task automatic new_job();
    @(negedge clk);
    clr_flags = 1'b1;
    @(negedge clk);
    clr_flags = 1'b0;
  endtask

  // Sets flag f by a CMP of two words that differ in one bit.
  task automatic set_flag(input flag_e f);
    bit [63:0] x[$], y[$], z[$];
    rand_words(1, x);
    y = x;
    y[0][0] = ~y[0][0];
    run(U_CMP, f, 1, x, y, z, "set a flag");
  endtask

  task automatic t_cmp();
    int unsigned ns[3] = '{4, 136, 140};
    bit [63:0]   x[$], y[$], z[$];
    foreach (ns[k]) begin
      new_job();
      rand_words(ns[k], x);
      run(U_CMP, FL_EK, ns[k], x, x, z, $sformatf("cmp n=%0d equal", ns[k]));
      `SS_CHECK_EQ(status, ST_OK, $sformatf("cmp n=%0d equal: no flag", ns[k]))
      for (int unsigned b = 0; b < 64; b++) begin
        int unsigned wsel[3] = '{0, ns[k] - 1, ns[k] / 2};
        foreach (wsel[j]) begin
          new_job();
          rand_words(ns[k], x);
          y = x;
          y[wsel[j]][b] = ~y[wsel[j]][b];
          run(U_CMP, FL_DK, ns[k], x, y, z, $sformatf("cmp n=%0d word %0d bit %0d", ns[k], wsel[j], b));
          `SS_CHECK_EQ(status, ST_DK_INVALID, $sformatf("cmp n=%0d word %0d bit %0d: the flag", ns[k], wsel[j], b))
        end
      end
    end
  endtask

  task automatic t_select();
    bit [63:0] x[$], y[$], z[$];
    for (int unsigned r = 0; r < 2; r++) begin
      new_job();
      if (r == 1) set_flag(FL_REJECT);
      `SS_CHECK_EQ(status, ST_OK, "the reject flag never shows in the status")
      rand_words(4, x);
      rand_words(4, y);
      run(U_SELECT, FL_REJECT, 4, x, y, z, $sformatf("select, reject %0d", r));
      if (r == 1) `SS_CHECK(same(z, y), "select, reject set: d = b")
      else        `SS_CHECK(same(z, x), "select, reject clear: d = a")
    end
  endtask

  task automatic t_mask();
    bit [63:0] x[$], y[$], z[$], zero[$];
    flag_e     fs[3] = '{FL_EK, FL_EK, FL_DK};
    for (int unsigned i = 0; i < 4; i++) zero.push_back('0);
    foreach (fs[r]) begin
      new_job();
      if (r != 0) set_flag(fs[r]);
      rand_words(4, x);
      run(U_MASK, fs[r], 4, x, x, z, $sformatf("mask %0d", r));
      if (r != 0) `SS_CHECK(same(z, zero), $sformatf("mask %0d, flag set: d = 0", r))
      else        `SS_CHECK(same(z, x), "mask, flag clear: d unchanged")
    end
  endtask

  task automatic t_copy();
    bit [63:0] x[$], z[$];
    for (int unsigned cnt = 1; cnt <= 148; cnt += 49) begin
      new_job();
      rand_words(cnt, x);
      run(U_COPY, FL_NONE, cnt, x, x, z, $sformatf("copy n=%0d", cnt));
      `SS_CHECK(same(z, x), $sformatf("copy n=%0d: d = a", cnt))
    end
  endtask

  task automatic dec(input flag_e f, input bit b);
    @(negedge clk);
    dec_done = 1'b1; dec_flag = f; dec_bad = b;
    @(negedge clk);
    dec_done = 1'b0; dec_flag = FL_NONE; dec_bad = 1'b0;
    @(negedge clk);
  endtask

  task automatic t_status();
    new_job(); set_flag(FL_EK);
    `SS_CHECK_EQ(status, ST_EK_INVALID, "ek alone")
    new_job(); set_flag(FL_DK);
    `SS_CHECK_EQ(status, ST_DK_INVALID, "dk alone")
    set_flag(FL_EK);
    `SS_CHECK_EQ(status, ST_EK_INVALID, "ek and dk: ek is reported")
    new_job();
    `SS_CHECK_EQ(status, ST_OK, "cleared when a job begins")
    dec(FL_EK, 1'b0);
    `SS_CHECK_EQ(status, ST_OK, "a DECODE with no bad value sets nothing")
    dec(FL_NONE, 1'b1);
    `SS_CHECK_EQ(status, ST_OK, "a DECODE with FL_NONE sets nothing")
    dec(FL_EK, 1'b1);
    `SS_CHECK_EQ(status, ST_EK_INVALID, "a DECODE's bad value sets ek")
    new_job();
    dec(FL_DK, 1'b1);
    `SS_CHECK_EQ(status, ST_DK_INVALID, "a DECODE's bad value sets dk")
  endtask

  initial begin
    if (!$value$plusargs("test=%s", test)) test = "all";
    tb_start("ss_mlkem_cmp_tb", test);
    void'($urandom(tb_seed));
    repeat (2) @(negedge clk);
    rst_n = 1'b1;
    @(negedge clk);
    case (test)
      "all": begin t_cmp(); t_select(); t_mask(); t_copy(); t_status(); end
      default: tb_fail($sformatf("unknown +test=%s", test));
    endcase
    tb_done();
  end
endmodule
