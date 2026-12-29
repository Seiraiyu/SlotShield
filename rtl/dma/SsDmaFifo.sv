// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsDmaFifo: a synchronous show-ahead FIFO of 64-bit beats plus a TLAST bit (design 1670,
// "Components"; plan 4.A). Used three times: H2C's read buffer, C2H's write buffer and the loopback
// FIFO. DEPTH is a power of two (2^AW). The memories are inferred as LSRAM with a registered
// read: the word read is the one at the next read pointer, and a word written into the slot being
// read in the same cycle comes through a bypass register (fresh_q). o_count is the number of beats
// held, which H2C uses for read credit and C2H for burst sizing. i_clr empties it (soft reset).
// The data is secret from ss 5 on (_sec); every pointer, count and select is public.
`default_nettype none
module SsDmaFifo #(
  parameter int unsigned DEPTH = 128,
  parameter int unsigned AW    = 7
) (
  input  var logic        i_clk,
  input  var logic        i_rst_n,
  input  var logic        i_clr,
  input  var logic        i_valid,
  output var logic        o_ready,
  input  var logic [63:0] i_data_sec,
  input  var logic        i_last,
  output var logic        o_valid,
  input  var logic        i_ready,
  output var logic [63:0] o_data_sec,
  output var logic        o_last,
  output var logic [AW:0] o_count
);
  // LSRAM at every depth. Left alone, Synplify makes a uSRAM of a small one, which is read combinationally: a
  // word written one cycle before then depends on a write-to-read time Microchip doesn't give. An LSRAM's
  // read starts at the next clock edge (rtl/mlkem/README.md, "Reading a word just written"). The one-bit
  // memory too, because flops would cost the loopback's FIFO 2,048 of them.
  (* syn_ramstyle = "lsram" *) logic [63:0] mem_sec [DEPTH];
  (* syn_ramstyle = "lsram" *) logic        mem_last [DEPTH];
  logic [AW-1:0] wr_ptr;
  logic [AW-1:0] rd_ptr;
  logic [AW-1:0] rd_ptr_d;
  logic [AW:0]   count;
  logic          push;
  logic          pop;
  logic          fresh_q;
  logic [63:0]   rd_sec_q;
  logic [63:0]   byp_sec_q;
  logic          rd_last_q;
  logic          byp_last_q;

  assign o_ready  = (count != (AW + 1)'(DEPTH));
  assign o_valid  = (count != '0);
  assign push     = i_valid && o_ready;
  assign pop      = o_valid && i_ready;
  assign rd_ptr_d = pop ? (rd_ptr + 1'b1) : rd_ptr;
  assign o_count  = count;
  // The bypass select is public; the data path is an AND-OR so no secret sits before a ?: select.
  assign o_data_sec = (byp_sec_q & {64{fresh_q}}) | (rd_sec_q & {64{!fresh_q}});
  assign o_last     = fresh_q ? byp_last_q : rd_last_q;

  always_ff @(posedge i_clk) begin
    // The RAM inference template (coding standard, "Lint waivers").
    /* svlint off explicit_if_else */
    if (push) begin
      mem_sec[wr_ptr]  <= i_data_sec;
      mem_last[wr_ptr] <= i_last;
    end
    /* svlint on explicit_if_else */
    rd_sec_q   <= mem_sec[rd_ptr_d];
    rd_last_q  <= mem_last[rd_ptr_d];
    byp_sec_q  <= i_data_sec;
    byp_last_q <= i_last;
  end

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      wr_ptr  <= '0;
      rd_ptr  <= '0;
      count   <= '0;
      fresh_q <= 1'b0;
    end else if (i_clr) begin
      wr_ptr  <= '0;
      rd_ptr  <= '0;
      count   <= '0;
      fresh_q <= 1'b0;
    end else begin
      wr_ptr  <= push ? (wr_ptr + 1'b1) : wr_ptr;
      rd_ptr  <= rd_ptr_d;
      count   <= count + {{AW{1'b0}}, push} - {{AW{1'b0}}, pop};
      fresh_q <= push && (wr_ptr == rd_ptr_d);
    end
  end
endmodule
`default_nettype wire
