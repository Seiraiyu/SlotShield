// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsPolyCbdCtrl: SsPolyCbd's controller (design 1629, CT1). Its inputs are i_start and the XOF
// stream's valid; it never sees a data bit. It takes 16 beats (128 bytes), consumes one byte a
// cycle, and writes one word per byte, a cycle later. o_done is high CBD_CYCLES (131) cycles after
// the cycle in which i_start was high, plus one cycle for every cycle in which o_xof_ready was high
// and i_xof_valid low. The stream's timing is Keccak's fixed schedule (contract K4), not data.
`default_nettype none
module SsPolyCbdCtrl (
  input  var logic       i_clk,
  input  var logic       i_rst_n,
  input  var logic       i_start,
  output var logic       o_busy,
  output var logic       o_done,
  input  var logic       i_xof_valid,
  output var logic       o_xof_ready,
  output var logic       o_load,        // to the datapath: take the offered beat at this edge
  output var logic       o_shift,       // to the datapath: the low byte is consumed this cycle
  output var logic       o_wr_en,
  output var logic [6:0] o_wr_addr
);
  logic [7:0] nbyte_q;   // bytes consumed, 0..128
  logic [4:0] nbeat_q;   // beats taken, 0..16
  logic       have_q;    // the datapath holds a beat
  logic       last_in_beat;

  always_comb begin
    o_shift      = o_busy && have_q;
    last_in_beat = o_shift && (nbyte_q[2:0] == 3'd7);
    o_xof_ready  = o_busy && (nbeat_q != 5'd16) && (!have_q || last_in_beat);
    o_load       = o_xof_ready && i_xof_valid;
  end

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      o_busy    <= 1'b0;
      o_done    <= 1'b0;
      nbyte_q   <= '0;
      nbeat_q   <= '0;
      have_q    <= 1'b0;
      o_wr_en   <= 1'b0;
      o_wr_addr <= '0;
    end else if (!o_busy) begin
      o_busy    <= i_start;
      o_done    <= 1'b0;
      nbyte_q   <= '0;
      nbeat_q   <= '0;
      have_q    <= 1'b0;
      o_wr_en   <= 1'b0;
      o_wr_addr <= o_wr_addr;
    end else if (o_wr_en && (o_wr_addr == 7'd127)) begin
      // The last word is on the write port this cycle: finish.
      o_busy    <= 1'b0;
      o_done    <= 1'b1;
      nbyte_q   <= nbyte_q;
      nbeat_q   <= nbeat_q;
      have_q    <= 1'b0;
      o_wr_en   <= 1'b0;
      o_wr_addr <= o_wr_addr;
    end else begin
      o_done    <= 1'b0;
      o_busy    <= 1'b1;
      nbyte_q   <= nbyte_q + {7'b0, o_shift};
      nbeat_q   <= nbeat_q + {4'b0, o_load};
      o_wr_en   <= o_shift;
      o_wr_addr <= nbyte_q[6:0];
      if (o_load) begin
        have_q <= 1'b1;
      end else if (last_in_beat) begin
        have_q <= 1'b0;
      end else begin
        have_q <= have_q;
      end
    end
  end
endmodule
`default_nettype wire
