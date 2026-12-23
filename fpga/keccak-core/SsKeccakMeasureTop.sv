// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsKeccakMeasureTop: one SsKeccakCore for Libero's area and timing measurement at 5.0 ns (design 1630
// "Measuring area and Fmax on Libero"; plan ss 2.B Task 9). Measured, never programmed. A 64-bit LFSR
// drives every input: the command and its mode, the words, last and bytes, the handshakes and i_stop
// (about one cycle in 64), so all four modes and every path stay live. Every output is XOR-folded into a
// register and on into the one output pin, so synthesis trims nothing it shouldn't. Three pins: clock,
// reset, o_fold. Not product RTL: harness code, like env 2's bring-up top.
`default_nettype none
module SsKeccakMeasureTop (
  input  var logic i_clk,
  input  var logic i_rst_n,
  output var logic o_fold
);
  import ssKeccakPkg::*;

  logic [63:0] lfsr_q;
  logic [63:0] fold_sec_q;
  logic        cmd_ready, in_ready, out_valid;
  logic [63:0] out_sec;

  // x^64 + x^63 + x^61 + x^60 + 1, Galois form.
  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      lfsr_q <= 64'h0000_0000_0000_0001;
    end else begin
      lfsr_q <= {lfsr_q[62:0], 1'b0} ^ (64'hB000_0000_0000_0001 & {64{lfsr_q[63]}});
    end
  end

  SsKeccakCore u_core (
    .i_clk(i_clk), .i_rst_n(i_rst_n),
    .i_cmd_valid(lfsr_q[0]), .o_cmd_ready(cmd_ready), .i_cmd_mode(mode_e'(lfsr_q[2:1])),
    .i_in_valid(lfsr_q[3]), .o_in_ready(in_ready), .i_in_data_sec(lfsr_q ^ {lfsr_q[31:0], lfsr_q[63:32]}),
    .i_in_last(&lfsr_q[6:4]), .i_in_bytes(lfsr_q[10:7]),
    .o_out_valid(out_valid), .i_out_ready(lfsr_q[11]), .o_out_data_sec(out_sec),
    .i_stop(&lfsr_q[17:12])
  );

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      fold_sec_q <= '0;
      o_fold     <= 1'b0;
    end else begin
      fold_sec_q <= fold_sec_q ^ out_sec ^ {61'd0, cmd_ready, in_ready, out_valid};
      o_fold     <= ^fold_sec_q;
    end
  end
endmodule
`default_nettype wire
