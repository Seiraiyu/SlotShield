// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// Libero lane smoke test: an 8-bit counter, nothing else.
// Built by Subaya's generated Libero flow on cox-fpga-1 (ci job libero-smoke).
module counter (input wire clk, input wire rst_n, output reg [7:0] q);
  always @(posedge clk or negedge rst_n)
    if (!rst_n) q <= 8'd0; else q <= q + 8'd1;
endmodule
