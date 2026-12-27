// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsPolyElemCtrl: SsPolyElem's controller (design 1629, constant-time rule CT1). It has no data
// ports: its only inputs are i_start and the public op, so no transition, address or count can
// depend on a coefficient. One pass reads words 0..127 and writes them D = RD_LAT + ELEM_LAT cycles
// later; o_done is high N_WORD + RD_LAT + ELEM_LAT + 1 cycles (ELEM_CYCLES, 135, at the default
// RD_LAT) after the cycle in which i_start was high.
`default_nettype none
module SsPolyElemCtrl #(
  parameter int unsigned RD_LAT = ssPolyPkg::RD_LAT   // address to data at the unit: 2 in ss 3, 3 in the engine
) (
  input  var logic                i_clk,
  input  var logic                i_rst_n,
  input  var logic                i_start,
  input  var ssPolyPkg::elem_op_e i_op,
  output var logic                o_busy,
  output var logic                o_done,
  output var ssPolyPkg::elem_op_e o_op,        // latched for the pass, to the datapath
  output var logic [6:0]          o_rd_addr,
  output var logic                o_wr_en,
  output var logic [6:0]          o_wr_addr
);
  import ssPolyPkg::*;

  localparam bit [7:0] D    = 8'(RD_LAT + ELEM_LAT);           // read address to write data: 6
  localparam bit [7:0] LAST = 8'(N_WORD + RD_LAT + ELEM_LAT - 1);  // the pass's final count: 133

  logic [7:0] cnt_q;

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      o_busy <= 1'b0;
      o_done <= 1'b0;
      o_op   <= ELEM_ADD;
      cnt_q  <= '0;
    end else if (!o_busy) begin
      o_busy <= i_start;
      o_done <= 1'b0;
      cnt_q  <= '0;
      if (i_start) begin
        o_op <= i_op;
      end else begin
        o_op <= o_op;
      end
    end else begin
      o_busy <= (cnt_q != LAST);
      o_done <= (cnt_q == LAST);
      o_op   <= o_op;
      cnt_q  <= cnt_q + 8'd1;
    end
  end

  always_comb begin
    o_rd_addr = cnt_q[6:0];
    o_wr_en   = o_busy && (cnt_q >= D);
    o_wr_addr = cnt_q[6:0] - D[6:0];
  end
endmodule
`default_nettype wire
