// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_poly_tb_pkg: helpers shared by the ss 3 plain-SV benches (design 1629, plan 3.A).
// A polynomial is ss_golden_pkg's packed form: coefficient i at bits [12i+11:12i], which is
// also word i/2 of a bank (word i = {c[2i+1], c[2i]}). Q_TB is the bench's own q, written out,
// so no expectation is ever computed from ssPolyPkg, the code under test.
`include "ss_tb_defs.svh"

package ss_poly_tb_pkg;
  import ss_golden_pkg::*;

  localparam int unsigned Q_TB = 3329;
  typedef bit [SS_POLY_BITS-1:0] poly_t;

  function automatic int unsigned coef(poly_t p, int unsigned i);
    return int'(p[12*i +: 12]);
  endfunction

  function automatic poly_t set_coef(poly_t p, int unsigned i, int unsigned v);
    p[12*i +: 12] = v[11:0];
    return p;
  endfunction

  function automatic poly_t const_poly(int unsigned v);
    poly_t p = '0;
    for (int unsigned i = 0; i < 256; i++) p = set_coef(p, i, v);
    return p;
  endfunction

  function automatic poly_t rand_poly();
    poly_t p = '0;
    for (int unsigned i = 0; i < 256; i++) p = set_coef(p, i, $urandom_range(Q_TB - 1, 0));
    return p;
  endfunction

  // The three stream bytes FIPS 203 Algorithm 7 reads as the candidates d1, d2 (each below 4096).
  function automatic bit [23:0] pack_group(int unsigned d1, int unsigned d2);
    return {d2[11:0], d1[11:0]};
  endfunction

  // One check per polynomial; a failure names the first differing coefficient.
  function automatic void check_poly(string what, poly_t got, poly_t exp);
    int unsigned at = 0;
    bit          same = 1'b1;
    for (int unsigned i = 0; i < 256 && same; i++)
      if (got[12*i +: 12] != exp[12*i +: 12]) begin
        same = 1'b0;
        at   = i;
      end
    `SS_CHECK(same, $sformatf("%s: coefficient %0d is %0d, expected %0d", what, at, coef(got, at), coef(exp, at)))
  endfunction

  // One check: every coefficient is below bound (q, or 2^d after Compress_d).
  function automatic void check_below(string what, poly_t p, int unsigned bound);
    int unsigned at = 0;
    bit          ok = 1'b1;
    for (int unsigned i = 0; i < 256 && ok; i++)
      if (coef(p, i) >= bound) begin
        ok = 1'b0;
        at = i;
      end
    `SS_CHECK(ok, $sformatf("%s: coefficient %0d is %0d, not below %0d", what, at, coef(p, at), bound))
  endfunction

  // One check against a documented latency. +lat_skew=<n> adds n to the expectation, only so
  // that neg-poly-latency can show this check failing.
  function automatic void check_latency(string what, int unsigned got, int unsigned exp);
    int unsigned skew;
    if (!$value$plusargs("lat_skew=%d", skew)) skew = 0;
    `SS_CHECK_EQ(got, exp + skew, $sformatf("%s: latency in cycles, i_start to o_done", what))
  endfunction

  // Flips bit 0 of coefficient 0 of operation n's expected value when +corrupt=<n> (neg-poly-corrupt).
  function automatic poly_t maybe_corrupt(int unsigned n, poly_t p);
    int unsigned c;
    if ($value$plusargs("corrupt=%d", c) && c == n) p[0] = ~p[0];
    return p;
  endfunction
endpackage
