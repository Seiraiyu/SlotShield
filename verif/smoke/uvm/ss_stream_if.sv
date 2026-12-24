// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_stream_if: one valid/ready byte stream (env 1.B). Drivers and monitors work
// at negedges; `fire`/`fire_data` say whether a transfer happened at the posedge
// just before, and what it carried.
interface ss_stream_if (input logic clk, input logic rst_n);
  logic       valid;
  logic       ready;
  logic [7:0] data;
  logic       fire;
  logic [7:0] fire_data;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      fire      <= 1'b0;
      fire_data <= '0;
    end else begin
      fire      <= valid && ready;
      fire_data <= data;
    end
  end
endinterface
