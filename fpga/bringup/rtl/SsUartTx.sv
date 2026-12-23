// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsUartTx: 8N1 UART transmitter (env 2 bring-up, design 1537). Ours; no Microchip RTL.
// Accepts a byte when i_valid && o_ready, then sends start (0), 8 data bits
// LSB first, stop (1), each CLKS_PER_BIT clocks. The line idles high.
`default_nettype none
module SsUartTx #(
  parameter int unsigned CLKS_PER_BIT = 434   // 50 MHz / 115200 baud
) (
  input  var logic       i_clk,
  input  var logic       i_rst_n,   // active-low asynchronous reset
  input  var logic       i_valid,
  input  var logic [7:0] i_data,
  output var logic       o_ready,
  output var logic       o_tx
);
  localparam int unsigned CW = $clog2(CLKS_PER_BIT);

  logic [CW-1:0] clk_cnt;
  logic [3:0]    bit_idx;   // 0: start bit on the line; 1-8: data bits; 9: stop bit
  logic [8:0]    shreg;     // the bits still to send: data then stop
  logic          busy;

  assign o_ready = !busy;

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      busy    <= 1'b0;
      o_tx    <= 1'b1;
      clk_cnt <= '0;
      bit_idx <= '0;
      shreg   <= '1;
    end else if (!busy) begin
      if (i_valid) begin
        busy    <= 1'b1;
        o_tx    <= 1'b0;              // start bit
        shreg   <= {1'b1, i_data};
        clk_cnt <= '0;
        bit_idx <= '0;
      end else begin
        busy <= busy;
      end
    end else if (clk_cnt == CLKS_PER_BIT - 1) begin
      clk_cnt <= '0;
      if (bit_idx == 4'd9) begin
        busy <= 1'b0;                 // stop bit sent
        o_tx <= 1'b1;
      end else begin
        o_tx    <= shreg[0];
        shreg   <= {1'b1, shreg[8:1]};
        bit_idx <= bit_idx + 1'b1;
      end
    end else begin
      clk_cnt <= clk_cnt + 1'b1;
    end
  end
endmodule
`default_nettype wire
