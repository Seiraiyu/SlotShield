// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsPolyRam: one polynomial bank, DEPTH words of 24 bits (word i = {c[2i+1], c[2i]}), one write
// port and one read port, read data RD_LAT edges after the address (design 1629 "Memory ports,
// not memories"; plan 3.A decision 1). Simple dual-port because two write ports would need two
// processes writing one array, which IEEE 1800-2017 9.2.2.4 forbids for always_ff. 3.B builds
// two-read, two-write banks from two of these, split by address parity. Inferred: Libero maps
// it to LSRAM or uSRAM. Addresses are public; the contents are secret.
// RD_LAT defaults to ssPolyPkg::RD_LAT = 2 (plan 3.B decision 11): the second register is the RAM
// block's output pipeline register. libero-poly-synth build 821 missed 5.0 ns on the unregistered read.
`default_nettype none
module SsPolyRam #(
  parameter int unsigned DEPTH  = 128,
  parameter int unsigned AW     = 7,
  parameter int unsigned RD_LAT = ssPolyPkg::RD_LAT
) (
  input  var logic          i_clk,
  input  var logic          i_wr_en,
  input  var logic [AW-1:0] i_wr_addr,
  input  var logic [23:0]   i_wr_data_sec,
  input  var logic [AW-1:0] i_rd_addr,
  output var logic [23:0]   o_rd_data_sec
);
  logic [23:0] mem_sec [DEPTH];
  logic [23:0] rd_sec_q;

  always_ff @(posedge i_clk) begin
    // The RAM inference template: a write enable with no else. An else that rewrote the old
    // value would need a second read port and stop the RAM inferring. The only waiver in rtl/.
    /* svlint off explicit_if_else */
    if (i_wr_en) begin
      mem_sec[i_wr_addr] <= i_wr_data_sec;
    end
    /* svlint on explicit_if_else */
    rd_sec_q <= mem_sec[i_rd_addr];
  end

  generate
    if (RD_LAT == 1) begin: l_lat1
      assign o_rd_data_sec = rd_sec_q;
    end else begin: l_lat2
      logic [23:0] rd2_sec_q;
      always_ff @(posedge i_clk) begin
        rd2_sec_q <= rd_sec_q;
      end
      assign o_rd_data_sec = rd2_sec_q;
    end
  endgenerate
endmodule
`default_nettype wire
