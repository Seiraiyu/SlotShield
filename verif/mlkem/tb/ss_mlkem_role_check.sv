// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_role_check: SsMlkemPolyFile's contract with the engine, for every role and every port.
//
// Why: each polynomial slot ORs the address and data of every role that selects it, and a role selects
// a slot by the low four bits of its operand's address whatever memory that operand is in. DECODE's
// source is a buffer address, so role F can select DECODE's destination slot by accident. That is
// harmless only while an idle role drives zero. The engine once left the NTT's last write address and
// data on role F, and five micro-ops of the program wrote to wrong words (sim 28866).
//
// Rules, checked every cycle out of reset. A role is used by these micro-ops, and idle in all others:
//   F  reads: POLY (all), ENCODE       writes: NTT, INTT
//   G  reads: BM, BMACC, ADD, SUB      never writes
//   D  reads: NTT, INTT, BM, BMACC     writes: port a POLY, CBD, SAMPLE, DECODE; port b NTT, INTT
//   0  an idle role's read address is zero (COMP and DECOMP may drive G with F's own address, which
//      an OR leaves unchanged)
//   1  an idle role's write enable, address and data are zero
//   2  two roles that the micro-op uses name different slots, and each slot exists
//   3  no write goes to a slot while another role that selects it drives an address or data (the
//      fault itself: implied by 1 and 2, checked on its own to name the slot that was corrupted)
//
// Bind one to each engine's u_pf. Reports through $error (RyuSimAlt #888) and counts errors in
// ss_tb_pkg, at most MAX_REPORTS for each check (a rule on one port) and micro-op kind. With one limit
// for a whole rule, the first loose mask to report hides the others (sim 29096: ENCODE's reports used
// up rule 1's four, so HASH's mask was never reported).
// Lives in verif/, never in rtl/.
module ss_mlkem_role_check #(
  parameter int unsigned MAX_REPORTS = 4
) (
  input  logic                   clk,
  input  logic                   rst_n,
  input  ssMlkemPkg::uop_kind_e  kind,
  input  logic [3:0]             op,
  input  logic [3:0]             sel_f,
  input  logic [3:0]             sel_g,
  input  logic [3:0]             sel_d,
  input  logic [6:0]             f_ra_a,
  input  logic [6:0]             f_ra_b,
  input  logic [6:0]             g_ra_a,
  input  logic [6:0]             d_ra_a,
  input  logic [6:0]             d_ra_b,
  input  logic                   f_we,
  input  logic                   d_we_a,
  input  logic                   d_we_b,
  input  logic [30:0]            f_wr_a,     // {address, data}
  input  logic [30:0]            f_wr_b,
  input  logic [30:0]            d_wr_a,
  input  logic [30:0]            d_wr_b,
  output int unsigned            o_writes    // cycles with a write that rule 3 looked at
);
  import ssMlkemPkg::*;

  localparam int unsigned N_CHK = 11;    // the calls of bad() below, numbered in order

  logic        ntt, bm, el, el2, use_f, use_g, use_d;
  int unsigned n_bad [N_CHK][16];      // reports so far, by check and kind; 2-state, so it starts at 0
  int unsigned n_writes = 0;

  assign o_writes = n_writes;

  always_comb begin
    ntt   = (kind == U_POLY) && (op == 4'(P_NTT) || op == 4'(P_INTT));
    bm    = (kind == U_POLY) && (op == 4'(P_BM) || op == 4'(P_BMACC));
    el    = (kind == U_POLY) && !ntt && !bm;
    el2   = (kind == U_POLY) && (op == 4'(P_ADD) || op == 4'(P_SUB));
    use_f = (kind == U_POLY) || (kind == U_ENCODE);
    use_g = bm || el2;
    use_d = (kind == U_POLY) || (kind == U_CBD) || (kind == U_SAMPLE) || (kind == U_DECODE);
  end

  function automatic void bad(int unsigned chk, int unsigned rule, string what);
    n_bad[chk][kind] = n_bad[chk][kind] + 1;
    if (n_bad[chk][kind] <= MAX_REPORTS) begin
      $error("ROLE rule %0d: %s (kind %0d op %0d, slots f %0d g %0d d %0d)", rule, what, kind, op, sel_f, sel_g, sel_d);
      ss_tb_pkg::tb_add(0, 1);
    end
  endfunction

  always @(posedge clk) begin
    if (rst_n) begin
      // rule 0: reads
      if (!use_f && f_ra_a != 0) bad(0, 0, $sformatf("idle role F reads address %0d on port a", f_ra_a));
      if (!ntt && f_ra_b != 0) bad(1, 0, $sformatf("idle role F reads address %0d on port b", f_ra_b));
      if (!use_g && g_ra_a != 0 && !(el && g_ra_a == f_ra_a))
        bad(2, 0, $sformatf("idle role G reads address %0d", g_ra_a));
      if (!ntt && !bm && d_ra_a != 0) bad(3, 0, $sformatf("idle role D reads address %0d on port a", d_ra_a));
      if (!ntt && d_ra_b != 0) bad(4, 0, $sformatf("idle role D reads address %0d on port b", d_ra_b));
      // rule 1: writes
      if (!ntt && (f_we || f_wr_a != 0 || f_wr_b != 0))
        bad(5, 1, $sformatf("idle role F drives its write ports: enable %0d, addresses %0d and %0d",
                            f_we, f_wr_a[30:24], f_wr_b[30:24]));
      if (!use_d && (d_we_a || d_wr_a != 0))
        bad(6, 1, $sformatf("idle role D drives write port a: enable %0d, address %0d", d_we_a, d_wr_a[30:24]));
      if (!ntt && (d_we_b || d_wr_b != 0))
        bad(7, 1, $sformatf("idle role D drives write port b: enable %0d, address %0d", d_we_b, d_wr_b[30:24]));
      // rule 2: slots
      if ((use_f && use_g && sel_f == sel_g) || (use_f && use_d && sel_f == sel_d)
          || (use_g && use_d && sel_g == sel_d))
        bad(8, 2, "two used roles name one slot");
      if ((use_f && sel_f >= 4'(N_SLOTS)) || (use_g && sel_g >= 4'(N_SLOTS)) || (use_d && sel_d >= 4'(N_SLOTS)))
        bad(9, 2, "a used role names a slot that doesn't exist");
      // rule 3: the fault itself
      if (f_we || d_we_a || d_we_b) n_writes = n_writes + 1;
      if (sel_f == sel_d
          && ((d_we_a && f_wr_a != 0) || (d_we_b && f_wr_b != 0) || (f_we && (d_wr_a != 0 || d_wr_b != 0))))
        bad(10, 3, $sformatf("slot %0d written while roles F and D both drive it: addresses F %0d, D %0d",
                             sel_d, f_wr_a[30:24], d_wr_a[30:24]));
    end
  end
endmodule
