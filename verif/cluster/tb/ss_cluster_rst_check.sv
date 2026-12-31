// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_cluster_rst_check: what one engine's banks hold at the clock edge its own reset can disturb (plan 7.D;
// rtl/cluster/README.md, "What a late address can do"). In the one cycle rst_e_n_q is low the engine's address
// registers fall late, so at the edge that ends it a bank's RAM may lose a word. These four make that harmless:
//
//   1  a request waiting or computing in an input bank is already marked with an error, so the engine never reads it
//   2  a request that is half loaded is poisoned: it will be marked too
//   3  a word that arrives in that very cycle, of a request that wasn't loading yet, is its header (word 0), which the
//      engine never reads
//   4  no output bank with a finished answer has its write port selected
//
// It also counts the resets by what they met, because a check says something only if its case came up: n_load for 2,
// n_hdr for 3, n_in for 1, n_out for 4 (one reset can count in several), and prints them when the simulation ends.
//
// Bind one to each SsClusterEng. The soft reset (rst_b_n low) is left out: every bank is then wiped from the start.
// Lives in verif/, never in rtl/.
module ss_cluster_rst_check (
  input  logic        clk,
  input  logic        rst_b_n,
  input  logic        rst_e_n,
  input  logic [1:0]  in_held,    // the input bank holds a request
  input  logic [1:0]  in_ok,      // ... without an error
  input  logic        loading,
  input  logic        poison,
  input  logic        ld_we,
  input  logic [8:0]  ld_addr,
  input  logic [1:0]  out_held,   // the output bank holds an answer
  input  logic [1:0]  out_we,
  output int unsigned o_resets    // resets of this engine alone since time 0
);
  int unsigned n = 0, n_bad = 0;
  int unsigned n_load = 0, n_hdr = 0, n_in = 0, n_out = 0;
  assign o_resets = n;

  function automatic void bad(string what);
    n_bad = n_bad + 1;
    if (n_bad <= 4) begin
      $error("ENGINE RESET: %s", what);
      ss_tb_pkg::tb_add(0, 1);
    end
  endfunction

  always @(posedge clk) if (rst_b_n === 1'b1 && rst_e_n === 1'b0) begin
    n = n + 1;
    if (loading) n_load = n_load + 1;
    if (ld_we && !loading) n_hdr = n_hdr + 1;
    if (in_held != 0) n_in = n_in + 1;
    if (out_held != 0) n_out = n_out + 1;
    if ((in_held & in_ok) != 0) bad($sformatf("input banks %02b hold a request without an error", in_held & in_ok));
    if (loading && !poison) bad("a half-loaded request isn't poisoned");
    if (ld_we && !loading && ld_addr != 0) bad($sformatf("the first word to arrive is word %0d", ld_addr));
    if ((out_held & out_we) != 0) bad($sformatf("output banks %02b hold an answer and are written", out_held & out_we));
  end

  final if (n != 0) $display("ENGINE_RESETS %m total=%0d loading=%0d header=%0d waiting_or_computing=%0d answer=%0d",
                             n, n_load, n_hdr, n_in, n_out);
endmodule
