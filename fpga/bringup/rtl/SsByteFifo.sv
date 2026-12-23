// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsByteFifo: a small synchronous byte FIFO (env 2 bring-up, design 1537). Ours.
// A push when full and a pop when empty are ignored. o_data is the head byte.
`default_nettype none
module SsByteFifo #(
  parameter int unsigned DEPTH_LOG2 = 5          // 32 bytes
) (
  input  var logic       i_clk,
  input  var logic       i_rst_n,
  input  var logic       i_push,
  input  var logic [7:0] i_data,
  input  var logic       i_pop,
  output var logic [7:0] o_data,
  output var logic       o_empty,
  output var logic       o_full
);
  localparam int unsigned DEPTH = 1 << DEPTH_LOG2;

  logic [7:0]          mem [0:DEPTH-1];
  logic [DEPTH_LOG2:0] wr_ptr, rd_ptr;           // one extra bit tells full from empty

  assign o_empty = (wr_ptr == rd_ptr);
  assign o_full  = (wr_ptr[DEPTH_LOG2] != rd_ptr[DEPTH_LOG2])
    && (wr_ptr[DEPTH_LOG2-1:0] == rd_ptr[DEPTH_LOG2-1:0]);
  assign o_data  = mem[rd_ptr[DEPTH_LOG2-1:0]];

  always_ff @(posedge i_clk) begin
    if (i_push && !o_full) mem[wr_ptr[DEPTH_LOG2-1:0]] <= i_data;
    else mem[wr_ptr[DEPTH_LOG2-1:0]] <= mem[wr_ptr[DEPTH_LOG2-1:0]];
  end

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      wr_ptr <= '0;
      rd_ptr <= '0;
    end else begin
      if (i_push && !o_full) wr_ptr <= wr_ptr + 1'b1;
      else wr_ptr <= wr_ptr;
      if (i_pop && !o_empty) rd_ptr <= rd_ptr + 1'b1;
      else rd_ptr <= rd_ptr;
    end
  end
endmodule
`default_nettype wire
