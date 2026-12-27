// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsPcieStatus: the pcie-diag image's UART status line (ss 4.C, plan 1726 Task 9a): SsPcieStatusLine
// straight into SsUartTx. The line's format is documented in SsPcieStatusLine.sv. Ours; no
// Microchip RTL. Since the DRI reader (Task 9a, second image) the top shares the UART between this
// line and the register lines through SsLineMux, and uses SsPcieStatusLine directly; this wrapper
// keeps the original single-source image and its testbench (verif/pcie-diag) as they were.
`default_nettype none
module SsPcieStatus #(
  parameter int unsigned CLKS_PER_BIT    = 868,         // 100 MHz / 115200 baud
  parameter int unsigned TICK            = 1_000_000,   // 10 ms at 100 MHz
  parameter int unsigned HEARTBEAT_TICKS = 100,         // a line at least every second
  parameter bit [31:0]   BUILD_ID        = 32'hDEAD_BEEF
) (
  input  var logic       i_clk,
  input  var logic       i_rst_n,             // active-low asynchronous reset
  input  var logic       i_perst_n,           // asynchronous
  input  var logic       i_txpll_lock,        // asynchronous
  input  var logic       i_pcie_init_done,    // asynchronous
  input  var logic [4:0] i_ltssm,             // synchronous to i_clk
  output var logic       o_uart_tx
);
  logic       valid;
  logic [7:0] data;
  logic       ready;
  SsPcieStatusLine #(.TICK(TICK), .HEARTBEAT_TICKS(HEARTBEAT_TICKS), .BUILD_ID(BUILD_ID)) u_line (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_perst_n(i_perst_n), .i_txpll_lock(i_txpll_lock),
    .i_pcie_init_done(i_pcie_init_done), .i_ltssm(i_ltssm),
    .o_valid(valid), .o_data(data), .o_last(), .i_ready(ready)
  );
  SsUartTx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_tx (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_valid(valid), .i_data(data), .o_ready(ready), .o_tx(o_uart_tx)
  );
endmodule
`default_nettype wire
