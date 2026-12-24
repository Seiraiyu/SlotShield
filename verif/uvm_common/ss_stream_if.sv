// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_stream_if: one valid/ready byte stream (env 1.B; shared from ss 1.B on).
// Drivers and monitors work at negedges. The registered signals say what happened
// at the posedge just before:
//   fire, fire_data  a byte was transferred (valid && ready), and which
//   stall            a byte was offered but not taken (valid && !ready); ss 1.B's
//                    latency check subtracts these cycles, which the bench caused
interface ss_stream_if (input logic clk, input logic rst_n);
  logic       valid;
  logic       ready;
  logic [7:0] data;
  logic       fire;
  logic [7:0] fire_data;
  logic       stall;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      fire      <= 1'b0;
      fire_data <= '0;
      stall     <= 1'b0;
    end else begin
      fire      <= valid && ready;
      fire_data <= data;
      stall     <= valid && !ready;
    end
  end
endinterface
