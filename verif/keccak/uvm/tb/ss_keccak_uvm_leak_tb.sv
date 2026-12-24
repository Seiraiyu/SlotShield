// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_keccak_uvm_leak_tb: ss_keccak_uvm_tb with SsKeccakLeakyWrap as its DUT (plan ss 2.C Task 9).
// Job neg-keccak-uvm-leak runs it and must go red on the latency check. A separate top, because a
// sim job sets plusargs, not parameters.
module ss_keccak_uvm_leak_tb;
  ss_keccak_uvm_tb #(.LEAK(1'b1)) u_tb ();
endmodule
