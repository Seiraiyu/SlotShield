// SsBringupCore: STUB for Task 1's red run; Task 3 replaces it (design 1537).
module SsBringupCore #(
  parameter int unsigned CLKS_PER_BIT   = 434,
  parameter int unsigned BANNER_PERIOD  = 50_000_000,
  parameter int unsigned HEARTBEAT_HALF = 25_000_000
) (
  input  logic       i_clk,
  input  logic       i_init_done,
  input  logic       i_uart_rx,
  output logic       o_uart_tx,
  output logic [7:0] o_led
);
  assign o_uart_tx = 1'b1;
  assign o_led     = 8'h00;
endmodule
