// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_wipe_check: every wipe covers every address (design 1738, "Wiping": "an assertion (simulation
// only) checks that every WIPE covers every address of every memory"; plan 5.B). Watches
// SsMlkemSeq's o_wipe_en and o_wipe_addr: a wipe starts at address 0, steps by one every cycle and
// ends only after BUF_WORDS - 1 (511), the largest memory; every other memory is wiped on the same
// counter (SsMlkemWords, SsMlkemPolyFile below N_WORD, the seed file below SEED_WORDS). Reports
// through $error (RyuSimAlt #888) and counts an error in ss_tb_pkg. Lives in verif/, never in rtl/.
module ss_mlkem_wipe_check (
  input logic       clk,
  input logic       rst_n,
  input logic       en,
  input logic [8:0] addr
);
  logic       en_q;
  logic [8:0] addr_q;
  int unsigned n_wipes;

  function automatic void bad(string what);
    $error("WIPE: %s", what);
    ss_tb_pkg::tb_add(0, 1);
  endfunction

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      en_q   <= 1'b0;
      addr_q <= '0;
    end else begin
      if (en && !en_q && addr != 9'd0) bad($sformatf("a wipe started at address %0d", addr));
      if (en && en_q && addr != addr_q + 9'd1) bad($sformatf("address %0d followed %0d", addr, addr_q));
      if (!en && en_q) begin
        n_wipes++;
        if (addr_q != 9'(ssMlkemPkg::BUF_WORDS - 1)) bad($sformatf("a wipe ended at address %0d", addr_q));
      end
      en_q   <= en;
      addr_q <= addr;
    end
  end
endmodule
