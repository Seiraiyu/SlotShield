// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_keccak_leak_tb: ss_keccak_core_tb with SsKeccakLeakyWrap as its DUT (design 1630 "Both layers are
// shown to fail on purpose"; plan ss 2.B Task 8). Job neg-keccak-leak runs it and must go red on the
// latency check. A separate top, because a sim job sets plusargs, not parameters.
module ss_keccak_leak_tb;
  ss_keccak_core_tb #(.LEAK(1'b1)) u_tb ();
endmodule
