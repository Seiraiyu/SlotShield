// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsBringupCore: everything in the env 2 bring-up image except the Microchip
// init monitor (design 1537). Ours; no Microchip RTL. SsBringupTop wires it to pins.
//   - reset: held while i_init_done is low, released two clocks after it rises
//   - LED1 (o_led[0]): heartbeat, toggles every HEARTBEAT_HALF clocks (1 Hz at 50 MHz)
//   - UART 8N1: "SLOTSHIELD BRINGUP v1\r\n" straight after reset, then every
//     BANNER_PERIOD clocks a status line "count XXXXXXXX build YYYYYYYY\r\n": an
//     incrementing 32-bit count (from 0) and BUILD_ID, 8 upper-case hex digits each.
//     A listen-only capture can tell a live fabric (the count moves) and a fresh
//     bitstream (the build id) from a stale or wedged one (design 1537 amendment).
//     Both stop for good at the first byte received; from then on, every byte
//     received is sent back. A line in progress always finishes; bytes that arrive
//     meanwhile wait in a 32-byte FIFO.
//   - LED2-LED8 (o_led[7:1]): the low 7 bits of the last byte received
// Simulation shrinks the three timing parameters; the defaults are the hardware's.
`default_nettype none
module SsBringupCore #(
  parameter int unsigned CLKS_PER_BIT   = 434,          // 50 MHz / 115200 baud
  parameter int unsigned BANNER_PERIOD  = 50_000_000,   // 1 s
  parameter int unsigned HEARTBEAT_HALF = 25_000_000,   // 0.5 s: LED1 blinks at 1 Hz
  // Set at build time to the short commit the image is built from (SsBringupTop);
  // the default, DEADBEEF, is a sentinel meaning "no build id", never a real commit.
  parameter bit [31:0]   BUILD_ID       = 32'hDEAD_BEEF
) (
  input  var logic       i_clk,
  input  var logic       i_init_done,   // PF_INIT_MONITOR DEVICE_INIT_DONE: asynchronous
  input  var logic       i_uart_rx,
  output var logic       o_uart_tx,
  output var logic [7:0] o_led
);
  localparam int unsigned BANNER_LEN = 23;
  localparam int unsigned STATUS_LEN = 31;   // "count " 8 hex " build " 8 hex CR LF
  localparam int unsigned BW = $clog2(BANNER_PERIOD);
  localparam int unsigned HW = $clog2(HEARTBEAT_HALF);

  function automatic logic [7:0] f_banner(input logic [4:0] i);
    case (i)
      5'd0:  f_banner = "S";  5'd1:  f_banner = "L";  5'd2:  f_banner = "O";
      5'd3:  f_banner = "T";  5'd4:  f_banner = "S";  5'd5:  f_banner = "H";
      5'd6:  f_banner = "I";  5'd7:  f_banner = "E";  5'd8:  f_banner = "L";
      5'd9:  f_banner = "D";  5'd10: f_banner = " ";  5'd11: f_banner = "B";
      5'd12: f_banner = "R";  5'd13: f_banner = "I";  5'd14: f_banner = "N";
      5'd15: f_banner = "G";  5'd16: f_banner = "U";  5'd17: f_banner = "P";
      5'd18: f_banner = " ";  5'd19: f_banner = "v";  5'd20: f_banner = "1";
      5'd21: f_banner = 8'h0d; // \r
      default: f_banner = 8'h0a; // 5'd22: \n
    endcase
  endfunction

  function automatic logic [7:0] f_hex(input logic [3:0] d);
    f_hex = (d < 4'd10) ? (8'h30 + 8'(d)) : (8'h37 + 8'(d));   // 0-9, A-F
  endfunction

  // Nibble k (0 = most significant) of v.
  function automatic logic [3:0] nibble(input logic [31:0] v, input logic [2:0] k);
    nibble = v[31 - 4 * k -: 4];
  endfunction

  function automatic logic [7:0] f_status(input logic [4:0] i, input logic [31:0] count);
    case (i)
      5'd0: f_status = "c";  5'd1: f_status = "o";  5'd2: f_status = "u";
      5'd3: f_status = "n";  5'd4: f_status = "t";  5'd5: f_status = " ";
      5'd14: f_status = " "; 5'd15: f_status = "b"; 5'd16: f_status = "u";
      5'd17: f_status = "i"; 5'd18: f_status = "l"; 5'd19: f_status = "d";
      5'd20: f_status = " ";
      5'd29: f_status = 8'h0d; // \r
      5'd30: f_status = 8'h0a; // \n
      default:
        if (i >= 5'd6 && i <= 5'd13) f_status = f_hex(nibble(count, 3'(i - 5'd6)));
        else f_status = f_hex(nibble(BUILD_ID, 3'(i - 5'd21)));
    endcase
  endfunction

  // ── reset: asynchronous assert, synchronous release ────────────────────────
  logic [1:0] rst_sync;
  logic       rst_n;
  always_ff @(posedge i_clk, negedge i_init_done) begin
    if (!i_init_done) rst_sync <= 2'b00;
    else rst_sync <= {rst_sync[0], 1'b1};
  end
  assign rst_n = rst_sync[1];

  // ── heartbeat ───────────────────────────────────────────────────────────────
  logic [HW-1:0] hb_cnt;
  logic          hb;
  always_ff @(posedge i_clk, negedge rst_n) begin
    if (!rst_n) begin
      hb_cnt <= '0;
      hb     <= 1'b0;
    end else if (hb_cnt == HEARTBEAT_HALF - 1) begin
      hb_cnt <= '0;
      hb     <= ~hb;
    end else begin
      hb_cnt <= hb_cnt + 1'b1;
    end
  end

  // ── UART ────────────────────────────────────────────────────────────────────
  logic       rx_valid;
  logic [7:0] rx_data;
  logic       tx_valid, tx_ready;
  logic [7:0] tx_data;
  logic       fifo_pop, fifo_empty, fifo_full;
  logic [7:0] fifo_data;

  SsUartRx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_rx (
    .i_clk(i_clk), .i_rst_n(rst_n), .i_rx(i_uart_rx), .o_valid(rx_valid), .o_data(rx_data)
  );
  SsByteFifo #(.DEPTH_LOG2(5)) u_fifo (
    .i_clk(i_clk), .i_rst_n(rst_n), .i_push(rx_valid), .i_data(rx_data),
    .i_pop(fifo_pop), .o_data(fifo_data), .o_empty(fifo_empty), .o_full(fifo_full)
  );
  SsUartTx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_tx (
    .i_clk(i_clk), .i_rst_n(rst_n), .i_valid(tx_valid), .i_data(tx_data),
    .o_ready(tx_ready), .o_tx(o_uart_tx)
  );

  // ── line timer and the TX source: banner, then status lines, then echo ──────
  logic [BW-1:0] ban_cnt;
  logic          seen_rx, banner_due, in_banner;
  logic          banner_sent;   // the next line is a status line
  logic          is_status;     // the line in progress is a status line
  logic [4:0]    ban_idx;
  logic [31:0]   status_cnt;    // status lines finished so far
  logic [31:0]   count_snap;    // status_cnt when this line started: steady while it prints
  logic [7:0]    last_rx;

  always_comb begin
    tx_valid = 1'b0;
    tx_data  = 8'h00;
    fifo_pop = 1'b0;
    if (in_banner) begin
      tx_valid = 1'b1;
      tx_data  = is_status ? f_status(ban_idx, count_snap) : f_banner(ban_idx);
    end else if (!fifo_empty) begin
      tx_valid = 1'b1;
      tx_data  = fifo_data;
      fifo_pop = tx_ready;
    end else begin
      tx_valid = 1'b0;   // idle: nothing to send
    end
  end

  always_ff @(posedge i_clk, negedge rst_n) begin
    if (!rst_n) begin
      ban_cnt    <= '0;
      seen_rx    <= 1'b0;
      banner_due <= 1'b0;
      in_banner   <= 1'b0;
      banner_sent <= 1'b0;
      is_status   <= 1'b0;
      ban_idx     <= '0;
      status_cnt  <= '0;
      count_snap  <= '0;
      last_rx     <= '0;
    end else begin
      ban_cnt <= (ban_cnt == BANNER_PERIOD - 1) ? '0 : ban_cnt + 1'b1;
      if (rx_valid) begin
        seen_rx <= 1'b1;
        last_rx <= rx_data;
      end else begin
        seen_rx <= seen_rx;
        last_rx <= last_rx;
      end
      if (rx_valid || seen_rx) banner_due <= 1'b0;
      else if (ban_cnt == '0) banner_due <= 1'b1;   // straight after reset, then every period
      else banner_due <= banner_due;

      if (in_banner) begin
        if (tx_ready) begin
          if (ban_idx == (is_status ? STATUS_LEN - 1 : BANNER_LEN - 1)) begin
            in_banner   <= 1'b0;
            banner_sent <= 1'b1;
            if (is_status) status_cnt <= status_cnt + 1'b1;
            else status_cnt <= status_cnt;
          end else begin
            ban_idx <= ban_idx + 1'b1;
          end
        end else begin
          ban_idx <= ban_idx;
        end
      end else if (banner_due && fifo_empty && !seen_rx && !rx_valid) begin
        in_banner  <= 1'b1;
        is_status  <= banner_sent;
        count_snap <= status_cnt;
        ban_idx    <= '0;
        banner_due <= 1'b0;
      end else begin
        in_banner <= in_banner;
      end
    end
  end

  assign o_led = {last_rx[6:0], hb};
endmodule
`default_nettype wire
