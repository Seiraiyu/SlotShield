// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsUartRx: 8N1 UART receiver (env 2 bring-up, design 1537). Ours; no Microchip RTL.
// Synchronises i_rx, finds a start bit's falling edge, checks the start bit at its
// middle, samples 8 data bits LSB first at their middles, and pulses o_valid for one
// clock if the stop bit is high. A frame with a low stop bit is dropped.
`default_nettype none
module SsUartRx #(
  parameter int unsigned CLKS_PER_BIT = 434   // 50 MHz / 115200 baud
) (
  input  var logic       i_clk,
  input  var logic       i_rst_n,   // active-low asynchronous reset
  input  var logic       i_rx,      // asynchronous: from the FT4232H
  output var logic       o_valid,
  output var logic [7:0] o_data
);
  localparam int unsigned CW = $clog2(CLKS_PER_BIT);

  typedef enum logic [1:0] {IDLE, START, DATA, STOP} state_t;

  state_t        state;
  logic [CW-1:0] cnt;
  logic [2:0]    idx;
  logic          rx_meta, rx;

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      rx_meta <= 1'b1;
      rx      <= 1'b1;
    end else begin
      rx_meta <= i_rx;
      rx      <= rx_meta;
    end
  end

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      state   <= IDLE;
      cnt     <= '0;
      idx     <= '0;
      o_valid <= 1'b0;
      o_data  <= '0;
    end else begin
      o_valid <= 1'b0;
      case (state)
        IDLE: if (!rx) begin
          state <= START;
          cnt   <= '0;
        end else begin
          state <= IDLE;
        end
        START: if (cnt == CLKS_PER_BIT / 2 - 1) begin
          cnt <= '0;
          if (!rx) begin
            state <= DATA;
            idx   <= '0;
          end else begin
            state <= IDLE;            // a glitch, not a start bit
          end
        end else begin
          cnt <= cnt + 1'b1;
        end
        DATA: if (cnt == CLKS_PER_BIT - 1) begin
          cnt    <= '0;
          o_data <= {rx, o_data[7:1]};
          if (idx == 3'd7) state <= STOP;
          else idx <= idx + 1'b1;
        end else begin
          cnt <= cnt + 1'b1;
        end
        STOP: if (cnt == CLKS_PER_BIT - 1) begin
          cnt     <= '0;
          state   <= IDLE;
          o_valid <= rx;              // framing error: drop the byte
        end else begin
          cnt <= cnt + 1'b1;
        end
        default: state <= IDLE;
      endcase
    end
  end
endmodule
`default_nettype wire
