// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsMlkemSynthTop: one SsMlkemTop (the engine and its Keccak core) for Libero's area and timing
// measurement at 5.0 ns (design 1738, "Libero"; plan 5.B Task 16). Measured, never programmed. A
// 32-bit LFSR, with the i_seed pin folded in, drives every input: the request beats (tvalid, tdata,
// tlast), the response tready and the soft reset (rarely), so nothing is constant and nothing is
// trimmed. Every output (tready, tvalid, tlast, tdata) folds into an 8-bit register and on to 8 pins.
// Most packets the LFSR makes are framing errors; that does not matter for area or timing, because
// synthesis can't know it and keeps the whole engine.
`default_nettype none
module SsMlkemSynthTop (
  input  var logic       i_clk,
  input  var logic       i_rst_n,
  input  var logic       i_seed,
  output var logic [7:0] o_fold
);
  logic [31:0] lfsr_q;
  logic [63:0] in_sec;
  logic [63:0] out_sec;
  logic        tready, tvalid, tlast, clr;
  logic [7:0]  fold_sec_q;

  // x^32 + x^22 + x^2 + x + 1, Galois form, the seed pin XORed into bit 0.
  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      lfsr_q <= 32'h0000_0001;
    end else begin
      lfsr_q <= {lfsr_q[30:0], 1'b0} ^ (32'h0040_0007 & {32{lfsr_q[31]}}) ^ {31'b0, i_seed};
    end
  end

  always_comb begin
    in_sec = {lfsr_q, ~lfsr_q};
    clr    = (lfsr_q[31:20] == 12'hA5C);   // about once in 4096 cycles
  end

  SsMlkemTop u_top (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_clr(clr),
    .i_tvalid(lfsr_q[3]), .o_tready(tready), .i_tdata_sec(in_sec), .i_tlast(lfsr_q[7] & lfsr_q[11]),
    .o_tvalid(tvalid), .i_tready(lfsr_q[5]), .o_tdata_sec(out_sec), .o_tlast(tlast)
  );

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      fold_sec_q <= '0;
    end else begin
      fold_sec_q <= {fold_sec_q[6:0], fold_sec_q[7]} ^ out_sec[7:0] ^ out_sec[15:8] ^ out_sec[23:16] ^
                    out_sec[31:24] ^ out_sec[39:32] ^ out_sec[47:40] ^ out_sec[55:48] ^ out_sec[63:56] ^
                    {5'b0, tready, tvalid, tlast};
    end
  end

  assign o_fold = fold_sec_q;
endmodule
`default_nettype wire
