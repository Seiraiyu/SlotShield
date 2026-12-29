// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_wipe_check: every wipe covers every address, and no wipe is missed (design 1738,
// "Wiping": "an assertion (simulation only) checks that every WIPE covers every address of every
// memory"; plan 5.B decision 13, bound from both bench tops). Watches SsMlkemSeq.
//
// Coverage: a wipe starts at address 0, steps by one every cycle and ends only after BUF_WORDS - 1
// (511), the largest memory; every other memory is wiped on the same counter (SsMlkemWords,
// SsMlkemPolyFile below N_WORD, the seed file below SEED_WORDS).
//
// Count: a wipe is owed for every reset release (the engine wipes before its first job), every job
// (its program's WIPE micro-op) and every o_wipe_req pulse (an error response went out). A reset
// cancels what was owed before it, because the wipe after it zeroes everything again. When a job
// begins, every wipe owed before it must have finished, so a job whose program ended without a wipe
// fails at the next job. The last job's wipe runs after its response: the test waits for o_wipes to
// reach o_owed and checks they are equal (ss_mlkem_base_test::check_wipes).
//
// Never wait on n_wipes or n_owed from outside: wait on nets tied to o_wipes and o_owed (RyuSimAlt #965).
//
// Reports through $error (RyuSimAlt #888) and counts an error in ss_tb_pkg. Lives in verif/, never
// in rtl/.
module ss_mlkem_wipe_check (
  input  logic        clk,
  input  logic        rst_n,      // the engine's reset (SsMlkemTop's rst_e_n_q)
  input  logic        en,         // SsMlkemSeq o_wipe_en
  input  logic [8:0]  addr,       // SsMlkemSeq o_wipe_addr
  input  logic        job_begin,  // SsMlkemSeq o_job_begin
  input  logic        wipe_req,   // SsMlkemSeq i_wipe_req
  output int unsigned o_wipes,    // complete wipes since time 0
  output int unsigned o_owed      // wipes owed since time 0
);
  logic        en_q;
  logic [8:0]  addr_q;
  logic        rst_pend;
  int unsigned n_wipes = 0;
  int unsigned n_owed  = 0;

  assign o_wipes = n_wipes;
  assign o_owed  = n_owed;

  function automatic void bad(string what);
    $error("WIPE: %s", what);
    ss_tb_pkg::tb_add(0, 1);
  endfunction

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      en_q     <= 1'b0;
      addr_q   <= '0;
      rst_pend <= 1'b1;
      n_owed   = n_wipes;   // a wipe cut short by the reset is not counted; the next one covers it
    end else begin
      if (rst_pend) n_owed++;
      rst_pend <= 1'b0;
      if (en && !en_q && addr != 9'd0) bad($sformatf("a wipe started at address %0d", addr));
      if (en && en_q && addr != addr_q + 9'd1) bad($sformatf("address %0d followed %0d", addr, addr_q));
      if (!en && en_q) begin
        n_wipes++;
        if (addr_q != 9'(ssMlkemPkg::BUF_WORDS - 1)) bad($sformatf("a wipe ended at address %0d", addr_q));
      end
      if (job_begin) begin
        if (n_wipes != n_owed)
          bad($sformatf("a job began with %0d of %0d owed wipes done", n_wipes, n_owed));
        n_owed++;
      end
      if (wipe_req) n_owed++;
      en_q   <= en;
      addr_q <= addr;
    end
  end
endmodule
