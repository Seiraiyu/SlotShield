// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_tb_watchdog: every testbench instantiates one (design 1536). A hang ends
// with TB_RESULT and $fatal("WATCHDOG ...") long before the job timeout or
// runner-home1's ~13 min limit.
module ss_tb_watchdog #(
  parameter longint unsigned MAX_CYCLES = 1_000_000
) (
  input logic i_clk
);
  longint unsigned cycles = 0;
  always @(posedge i_clk) begin
    cycles <= cycles + 1;
    if (cycles >= MAX_CYCLES)
      ss_tb_pkg::tb_fail($sformatf("WATCHDOG: no tb_done() within %0d cycles", MAX_CYCLES));
  end
endmodule
