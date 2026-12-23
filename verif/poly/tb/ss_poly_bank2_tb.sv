// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_poly_bank2_tb: SsPolyBank2, two 64-word halves split by address parity, through its ports
// only (plan 3.B decision 1, Task 3). +test=all:
//   pairs    for k = 0..6, both ports swapped and not: write all 128 words as 64 pairs (w, w + 2^k),
//            then read them back as pairs, both ports at once
//   single   each port writing alone, the other idle at an address of the same parity; then every
//            word read back on each port, the other at the other parity
// Every pass checks all 128 words against the bench's own model of the bank, each read exactly
// RD_LAT edges after its address: until then the ports still show the previous read of the pass.
`include "ss_tb_defs.svh"

module ss_poly_bank2_tb;
  import ss_tb_pkg::*;

  logic        clk = 1'b0;
  logic [6:0]  ra = '0, rb = '0, wa = '0, wb = '0;
  logic        ea = 1'b0, eb = 1'b0;
  logic [23:0] da = '0, db = '0;
  logic [23:0] qa, qb;
  logic [23:0] model [128];
  string       test;

  localparam int unsigned LAT = 2;   // ssPolyPkg::RD_LAT, written out: the documented latency

  always #5 clk = ~clk;
  ss_tb_watchdog #(.MAX_CYCLES(100_000)) u_wd (.i_clk(clk));

  SsPolyBank2 u_dut (.i_clk(clk), .i_rd_addr_a(ra), .i_rd_addr_b(rb), .o_rd_data_a_sec(qa),
                     .o_rd_data_b_sec(qb), .i_wr_en_a(ea), .i_wr_addr_a(wa), .i_wr_data_a_sec(da),
                     .i_wr_en_b(eb), .i_wr_addr_b(wb), .i_wr_data_b_sec(db));

  // The c-th pair at half-distance 2^k: c with a 0 inserted at bit k, and that word plus 2^k.
  function automatic int unsigned lo(int unsigned c, int unsigned k);
    return ((c >> k) << (k + 1)) | (c & ((1 << k) - 1));
  endfunction

  // An idle write port's address: the same parity as w (flip two bits), so routing must follow
  // the enables. An idle read port's address: the other parity (flip one bit), because a read
  // has no enable and the contract is that two reads address different halves.
  function automatic logic [6:0] twin(int unsigned w);
    return 7'(w ^ 3);
  endfunction

  function automatic logic [6:0] other(int unsigned w);
    return 7'(w ^ 1);
  endfunction

  task automatic write_pairs(input int unsigned k, input bit swap);
    for (int unsigned c = 0; c < 64; c++) begin
      int unsigned w  = lo(c, k);
      int unsigned w2 = w + (1 << k);
      model[w]  = 24'($urandom);
      model[w2] = 24'($urandom);
      ea = 1'b1;
      eb = 1'b1;
      wa = 7'(swap ? w2 : w);
      wb = 7'(swap ? w : w2);
      da = model[wa];
      db = model[wb];
      @(negedge clk);
    end
    ea = 1'b0;
    eb = 1'b0;
  endtask

  task automatic read_pairs(input string what, input int unsigned k, input bit swap);
    int unsigned bad = 0, at = 0, early = 0;
    logic [6:0]  pra, prb;   // the previous read of this pass
    for (int unsigned c = 0; c < 64; c++) begin
      int unsigned w  = lo(c, k);
      int unsigned w2 = w + (1 << k);
      pra = ra;
      prb = rb;
      ra = 7'(swap ? w2 : w);
      rb = 7'(swap ? w : w2);
      for (int unsigned e = 1; e < ssPolyPkg::RD_LAT; e++) begin
        @(negedge clk);
        if (c > 0 && (qa != model[pra] || qb != model[prb])) early++;
      end
      @(negedge clk);
      if (qa != model[ra] || qb != model[rb]) begin
        if (bad == 0) at = ra;
        bad++;
      end
    end
    `SS_CHECK_EQ(bad, 0, $sformatf("%s: pairs read back (first bad word %0d)", what, at))
    `SS_CHECK_EQ(early, 0, $sformatf("%s: no pair arrives before RD_LAT edges", what))
  endtask

  // Port a alone (use_b = 0) or port b alone; the idle port sits on a same-parity address.
  task automatic write_single(input bit use_b);
    for (int unsigned w = 0; w < 128; w++) begin
      model[w] = 24'($urandom);
      ea = !use_b;
      eb = use_b;
      wa = use_b ? twin(w) : 7'(w);
      wb = use_b ? 7'(w) : twin(w);
      da = use_b ? 24'($urandom) : model[w];
      db = use_b ? model[w] : 24'($urandom);
      @(negedge clk);
    end
    ea = 1'b0;
    eb = 1'b0;
  endtask

  task automatic read_single(input string what, input bit use_b);
    int unsigned bad = 0, at = 0, early = 0;
    for (int unsigned w = 0; w < 128; w++) begin
      ra = use_b ? other(w) : 7'(w);
      rb = use_b ? 7'(w) : other(w);
      for (int unsigned e = 1; e < ssPolyPkg::RD_LAT; e++) begin
        @(negedge clk);
        if (w > 0 && (use_b ? qb : qa) != model[w - 1]) early++;
      end
      @(negedge clk);
      if ((use_b ? qb : qa) != model[w]) begin
        if (bad == 0) at = w;
        bad++;
      end
    end
    `SS_CHECK_EQ(bad, 0, $sformatf("%s: words read back (first bad word %0d)", what, at))
    `SS_CHECK_EQ(early, 0, $sformatf("%s: no word arrives before RD_LAT edges", what))
  endtask

  task automatic t_all();
    for (int unsigned k = 0; k < 7; k++)
      for (int unsigned s = 0; s < 2; s++) begin
        write_pairs(k, s[0]);
        read_pairs($sformatf("pairs k=%0d swap=%0d", k, s), k, s[0]);
        read_pairs($sformatf("pairs k=%0d swap=%0d, read at k=%0d", k, s, 6 - k), 6 - k, !s[0]);
      end
    for (int unsigned u = 0; u < 2; u++) begin
      write_single(u[0]);
      read_single($sformatf("port %s alone", u ? "b" : "a"), u[0]);
      read_single($sformatf("port %s alone, read on port %s", u ? "b" : "a", u ? "a" : "b"), !u[0]);
    end
  endtask

  initial begin
    if (!$value$plusargs("test=%s", test)) test = "all";
    tb_start("ss_poly_bank2_tb", test);
    void'($urandom(tb_seed));
    `SS_CHECK_EQ(LAT, ssPolyPkg::RD_LAT, "the bench's read latency is ssPolyPkg::RD_LAT")
    @(negedge clk);
    if (test == "all") t_all();
    else tb_fail($sformatf("unknown +test=%s", test));
    tb_done();
  end
endmodule
