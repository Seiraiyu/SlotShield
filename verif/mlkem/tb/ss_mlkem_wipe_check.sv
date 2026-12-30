// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_wipe_check: one memory's wipes (design 1738, "Wiping"; design 1828; plan 7.B). The engine has
// five memories that wipe on their own: the slots with the seed file, two input banks, two output banks. Each
// bench has one of these for each (ss_mlkem_checks.svh).
//
// Coverage: a wipe starts at address 0, steps by one every cycle, writes zero in every one of them (`zero`)
// and ends only after DEPTH - 1.
// Count: a wipe is owed for every reset release and for every `owe` (the memory's last use by a job). A
// reset cancels what was owed before it, because the wipe after it zeroes everything again. When the memory is
// used again (`used`), every wipe owed before that must have finished, so nothing meets another job's
// words. The last job's wipes run after its answer: the test waits for o_wipes to reach o_owed
// (ss_mlkem_base_test::check_wipes).
//
// Never wait on n_wipes or n_owed from outside: wait on nets tied to o_wipes and o_owed (RyuSimAlt #965).
//
// Reports through $error (RyuSimAlt #888) and counts an error in ss_tb_pkg. Lives in verif/, never
// in rtl/.
module ss_mlkem_wipe_check #(
  parameter int unsigned DEPTH = 512,
  parameter string       WHAT  = "memory"
) (
  input  logic        clk,
  input  logic        rst_n,      // the engine's reset (SsMlkemTop's rst_e_n_q)
  input  logic        en,         // the wipe runs
  input  logic [8:0]  addr,       // its address
  input  logic        zero,       // the memory is written this cycle, with zero
  input  logic        used,       // a job uses the memory for the first time
  input  logic        owe,        // a job has used the memory for the last time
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
    $error("WIPE: %s: %s", WHAT, what);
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
      if (en && !zero) bad($sformatf("address %0d isn't written with zero", addr));
      if (en && !en_q && addr != 9'd0) bad($sformatf("a wipe started at address %0d", addr));
      if (en && en_q && addr != addr_q + 9'd1) bad($sformatf("address %0d followed %0d", addr, addr_q));
      if (!en && en_q) begin
        n_wipes++;
        if (addr_q != 9'(DEPTH - 1)) bad($sformatf("a wipe ended at address %0d", addr_q));
      end
      if (used && n_wipes != n_owed)
        bad($sformatf("a job began with %0d of %0d owed wipes done", n_wipes, n_owed));
      if (owe) n_owed++;
      en_q   <= en;
      addr_q <= addr;
    end
  end
endmodule
