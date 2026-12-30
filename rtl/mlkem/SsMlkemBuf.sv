// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsMlkemBuf: one 64-bit word memory, DEPTH words, one write port and one read port, read data
// RD_LAT (2) edges after the address (design 1738, "Components"; plan 5.B). IBUF and OBUF are
// 512 deep (LSRAM); the seed file is three 32-deep copies (SsMlkemSeeds). The same template as ss 3's
// SsPolyRam, so Libero infers a RAM with its output pipeline register. Addresses are public; the
// contents are secret.
`default_nettype none
module SsMlkemBuf #(
  parameter int unsigned DEPTH = 512,
  parameter int unsigned AW    = 9
) (
  input  var logic          i_clk,
  input  var logic          i_wr_en,
  input  var logic [AW-1:0] i_wr_addr,
  input  var logic [63:0]   i_wr_data_sec,
  input  var logic [AW-1:0] i_rd_addr,
  output var logic [63:0]   o_rd_data_sec
);
  logic [63:0] mem_sec [DEPTH];
  logic [63:0] rd_sec_q;
  logic [63:0] rd2_sec_q;

  always_ff @(posedge i_clk) begin
    // The RAM inference template (coding standard, "Lint waivers"): a write enable with no else.
    /* svlint off explicit_if_else */
    if (i_wr_en) begin
      mem_sec[i_wr_addr] <= i_wr_data_sec;
    end
    /* svlint on explicit_if_else */
    rd_sec_q  <= mem_sec[i_rd_addr];
    rd2_sec_q <= rd_sec_q;
  end

  assign o_rd_data_sec = rd2_sec_q;
endmodule
`default_nettype wire
