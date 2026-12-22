// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsPolyCbd: SamplePolyCBD_2 (FIPS 203 Algorithm 8, eta = 2) from 128 bytes of SHAKE256 output on
// the Keccak stream (design 1629, "SamplePolyCBD_2"; K1: byte i of a beat at [8i+7:8i]). Byte i gives
// coefficients 2i (low nibble) and 2i+1 (high nibble), so byte i becomes word i. The bytes are secret
// (PRF of sigma): they only ever pass through f_cbd2's mask arithmetic, and the controller, which
// decides every cycle, never sees them.
`default_nettype none
module SsPolyCbd (
  input  var logic        i_clk,
  input  var logic        i_rst_n,
  input  var logic        i_start,
  output var logic        o_busy,
  output var logic        o_done,
  input  var logic        i_xof_valid,
  input  var logic [63:0] i_xof_data_sec,
  output var logic        o_xof_ready,
  output var logic        o_wr_en,
  output var logic [6:0]  o_wr_addr,
  output var logic [23:0] o_wr_data_sec
);
  import ssPolyPkg::*;

  logic        load;
  logic        shift;
  logic [63:0] buf_sec_q;    // the current beat; byte 0 is the next to consume
  logic [23:0] word_sec_q;

  SsPolyCbdCtrl u_ctrl (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_start(i_start), .o_busy(o_busy), .o_done(o_done),
    .i_xof_valid(i_xof_valid), .o_xof_ready(o_xof_ready), .o_load(load), .o_shift(shift),
    .o_wr_en(o_wr_en), .o_wr_addr(o_wr_addr)
  );

  always_ff @(posedge i_clk) begin
    if (load) begin
      buf_sec_q <= i_xof_data_sec;
    end else if (shift) begin
      buf_sec_q <= {8'b0, buf_sec_q[63:8]};
    end else begin
      buf_sec_q <= buf_sec_q;
    end
    word_sec_q <= {f_cbd2(buf_sec_q[7:4]), f_cbd2(buf_sec_q[3:0])};
  end

  assign o_wr_data_sec = word_sec_q;
endmodule
`default_nettype wire
