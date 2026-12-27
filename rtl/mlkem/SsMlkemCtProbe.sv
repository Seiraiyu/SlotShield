// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// A probe that mlkem-ct-greps must catch; reverted in the next commit (ss 5.B Task 15).
module SsMlkemCtProbe (input var logic [7:0] i_a_sec, output var logic o_x);
  always_comb o_x = i_a_sec[0] ? 1'b1 : 1'b0;
endmodule
