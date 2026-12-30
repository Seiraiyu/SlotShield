// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_role_check: who owns what in the overlapped engine (design 1828; plan 7.B). Several units run at
// once; this checks, on every cycle out of reset, that no two of them hold one thing. The generator proves it
// from the program; this sees what the RTL really does, whatever program is in the ROM.
//
//   0  a polynomial slot has at most one owner (SsMlkemPolyFile's own_q, one-hot by client)
//   1  a unit that writes a polynomial owns a slot to write it to, and only a busy unit writes
//   2  each shared memory port has at most one user: IBUF read, OBUF read, the seed file's port a, OBUF write,
//      seed write (SsMlkemWords)
//   3  a unit isn't started while it is busy, and at most one unit starts in a cycle
//   4  the slots and the seed file are wiped only when no unit is busy
//
// Bind one to each engine. Reports through $error (RyuSimAlt #888) and counts errors in ss_tb_pkg, at most
// MAX_REPORTS for each rule and thing, so one fault can't hide another.
// The name is older than the overlap: before it, slots had roles that one unit used at a time.
// Lives in verif/, never in rtl/.
module ss_mlkem_role_check #(
  parameter int unsigned MAX_REPORTS = 4
) (
  input  logic                              clk,
  input  logic                              rst_n,
  input  logic [5:0]                        start,     // SsMlkemSeq, by ssMlkemPkg::unit_e
  input  logic [5:0]                        busy,
  input  logic [ssMlkemPkg::N_SLOTS-1:0]    own [11],  // SsMlkemPolyFile's own_q
  input  logic [5:0]                        pwe,       // a polynomial write, by unit (UN_MOV: never)
  input  logic [3:0]                        r_ib,      // SsMlkemWords: which of hi, cd, ma, mb reads
  input  logic [3:0]                        r_ob,
  input  logic [3:0]                        r_sd,
  input  logic [2:0]                        w_ob,      // ... and which of hi, cd, md writes
  input  logic [2:0]                        w_sd,
  input  logic                              wipe,
  output int unsigned                       o_writes,  // cycles with a polynomial write
  output int unsigned                       o_overlap  // cycles with two or more units busy
);
  import ssMlkemPkg::*;

  int unsigned n_bad [32];          // reports so far, by check; 2-state, so it starts at 0
  int unsigned n_writes  = 0;
  int unsigned n_overlap = 0;
  logic [5:0]  owns_dst;            // this unit owns a slot it writes to

  assign o_writes  = n_writes;
  assign o_overlap = n_overlap;

  always_comb begin
    owns_dst         = '0;
    owns_dst[UN_NTT] = (own[0] != 0) && (own[1] != 0);
    owns_dst[UN_BM]  = (own[4] != 0);
    owns_dst[UN_EL]  = (own[7] != 0);
    owns_dst[UN_HIO] = (own[8] != 0);
    owns_dst[UN_COD] = (own[10] != 0);
  end

  function automatic void bad(int unsigned chk, int unsigned rule, string what);
    n_bad[chk] = n_bad[chk] + 1;
    if (n_bad[chk] <= MAX_REPORTS) begin
      $error("OWNER rule %0d: %s (busy %06b)", rule, what, busy);
      ss_tb_pkg::tb_add(0, 1);
    end
  endfunction

  always @(posedge clk) begin
    if (rst_n) begin
      for (int unsigned s = 0; s < N_SLOTS; s++) begin
        int unsigned n;
        n = 0;
        for (int unsigned c = 0; c < 11; c++) n = n + 32'(own[c][s]);
        if (n > 1) bad(s, 0, $sformatf("slot %0d has %0d owners", s, n));
      end
      if ((pwe & ~owns_dst) != 0)
        bad(16, 1, $sformatf("units %06b write a polynomial and own no slot for it", pwe & ~owns_dst));
      if ((pwe & ~busy) != 0) bad(17, 1, $sformatf("units %06b write a polynomial and aren't busy", pwe & ~busy));
      if ($countones(r_ib) > 1) bad(18, 2, $sformatf("IBUF is read by ports %04b", r_ib));
      if ($countones(r_ob) > 1) bad(19, 2, $sformatf("OBUF is read by ports %04b", r_ob));
      if (r_sd[1] && r_sd[2]) bad(20, 2, "the codec and SsMlkemCmp read the seed file's port a");
      if ($countones(w_ob) > 1) bad(21, 2, $sformatf("OBUF is written by ports %03b", w_ob));
      if ($countones(w_sd) > 1) bad(22, 2, $sformatf("the seed file is written by ports %03b", w_sd));
      if ($countones(start) > 1) bad(23, 3, $sformatf("units %06b start together", start));
      if (wipe && busy != 0) bad(24, 4, "a wipe with a unit busy");
      if (pwe != 0) n_writes = n_writes + 1;
      if ($countones(busy) > 1) n_overlap = n_overlap + 1;
    end
  end

  // Rule 3's other half: o_busy covers the start cycle itself, so look one cycle back.
  logic [5:0] busy_q = '0;
  always @(posedge clk) begin
    busy_q <= rst_n ? busy : 6'd0;
    if (rst_n && (start & busy_q) != 0) bad(25, 3, $sformatf("units %06b start while busy", start & busy_q));
  end
endmodule
