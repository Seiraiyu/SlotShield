// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsPolyRam, verification copy: rtl/poly/SsPolyRam.sv, except that a read of the address written at the
// same edge returns the complement of the new word. Synplify infers the RAM without a read-during-write
// check (FX107), so the block may return anything there, while RTL simulation returns the old word.
// mlkem-ram-collide compiles this one in its place: if every answer is still right, no result depends
// on such a read. Keep it in step with the original.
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

  // Same address, same edge: neither the old word nor the new one, so any use of it shows.
  int unsigned n_hit = 0;
  logic        hit;
  assign hit = i_wr_en && (i_wr_addr == i_rd_addr);
  final $display("RAM_HIT %m same-address read and write edges=%0d", n_hit);

  always @(posedge i_clk) begin
    if (i_wr_en) begin
      mem_sec[i_wr_addr] <= i_wr_data_sec;
    end
    rd_sec_q <= hit ? ~i_wr_data_sec : mem_sec[i_rd_addr];
    if (hit) n_hit <= n_hit + 1;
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
