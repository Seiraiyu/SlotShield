// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsDmaFetch: reads descriptors ahead of their use, for one DMA channel (ss 7.C; design 1828, "DMA
// and driver path"). Both channels have one. It reads up to BATCH descriptors in one burst, checks
// each, and queues them in ring order, so a channel never waits a round trip for the next one.
//
// A batch is the descriptors posted (up to TAIL), but never past the end of the current group of
// BATCH slots. Groups are aligned, so a batch can't cross the end of the ring (rings are powers of
// two) or a 4 KiB boundary (128 slots). A ring shorter than BATCH is one group. One batch is in
// flight at a time, and it starts only when the queue has room for a whole one.
//
// A queued descriptor carries its error, if any (o_code): a bad length or address, or ERR_FETCH for
// an error response on one of its four beats. The channel deals with it when its turn comes, so
// every descriptor before it finishes normally.
//
// The channel owns the AXI address register. o_req asks for a read and i_gnt says the channel took
// it. o_quiet: no granted read still owes data. Descriptors are public (SsDmaAxiMux's masked copy).
`default_nettype none
module SsDmaFetch #(
  parameter int unsigned ADDR_W = 32,
  parameter int unsigned BATCH  = 8,     // descriptors per read, a power of two, at most 8
  parameter int unsigned DEPTH  = 16,    // descriptors queued, a power of two, at least BATCH
  parameter int unsigned AW     = 4
) (
  input  var logic              i_clk,
  input  var logic              i_rst_n,
  input  var logic              i_clr,         // soft reset: back to power-on state
  input  var logic              i_run,         // may start a read: enabled, not stopping, no error
  input  var logic [63:0]       i_ring_base,
  input  var logic [3:0]        i_ring_log2,
  input  var logic [15:0]       i_tail,
  // The read request, to the channel's address register.
  output var logic              o_req,
  input  var logic              i_gnt,
  output var logic [ADDR_W-1:0] o_req_addr,
  output var logic [7:0]        o_req_len,
  // Descriptor beats.
  input  var logic              i_rvalid,
  input  var logic [63:0]       i_desc_rdata,
  input  var logic [1:0]        i_rresp,
  input  var logic              i_rlast,
  // The queue's head.
  output var logic              o_valid,
  input  var logic              i_ready,
  output var logic [ADDR_W-1:0] o_addr,
  output var logic [13:0]       o_beats,       // 0 when o_code isn't ERR_NONE
  output var logic              o_eop,
  output var logic [2:0]        o_code,
  output var logic              o_quiet
);
  import ssDmaPkg::*;

  localparam int unsigned W = ADDR_W + 14 + 1 + 3;

  logic [15:0]       fetch_q;     // the next descriptor to read (free-running, as TAIL)
  logic              busy_q;      // a read is granted and its last beat hasn't come
  logic [63:0]       d_addr_q;
  logic [31:0]       d_len_q;
  logic              d_eop_q;
  logic [1:0]        beat_q;
  logic              ferr_q;      // an error response on this descriptor's earlier beats
  // Flops, not uSRAM: an entry can be read the cycle after it is written (rtl/mlkem/README.md,
  // "Reading a word just written").
  (* syn_ramstyle = "registers" *) logic [W-1:0] q_mem [DEPTH];
  logic [AW-1:0]     wp;
  logic [AW-1:0]     rp;
  logic [AW:0]       cnt;

  logic [15:0]       ring_mask;
  logic [15:0]       avail;       // posted and not yet read
  logic [3:0]        grp;         // slots in a group
  logic [3:0]        in_grp;      // the next slot's place in its group
  logic [3:0]        left;        // slots left in the group
  logic [3:0]        n;           // descriptors in the next batch
  logic              push;
  logic              pop;
  logic              bad;
  logic [7:0]        chk;
  logic [2:0]        code;

  assign ring_mask  = (16'd1 << i_ring_log2) - 16'd1;
  assign avail      = i_tail - fetch_q;
  assign grp        = (ring_mask >= 16'(BATCH - 1)) ? 4'(BATCH) : (ring_mask[3:0] + 4'd1);
  assign in_grp     = fetch_q[3:0] & (grp - 4'd1);
  assign left       = grp - in_grp;
  assign n          = (avail < {12'd0, left}) ? avail[3:0] : left;
  assign o_req      = i_run && !busy_q && (avail != 16'd0) && (cnt <= (AW + 1)'(DEPTH - BATCH));
  assign o_req_addr = i_ring_base[ADDR_W-1:0] + ADDR_W'({fetch_q & ring_mask, 5'b0_0000});
  assign o_req_len  = {2'b00, n, 2'b00} - 8'd1;
  assign o_quiet    = !busy_q;

  // The fourth beat completes a descriptor; its words are in registers by then.
  assign push = i_rvalid && (beat_q == 2'd3);
  assign bad  = ferr_q || (i_rresp != 2'b00);
  assign chk  = f_check(d_addr_q, d_len_q, ADDR_W);
  assign code = bad ? ERR_FETCH[2:0] : chk[2:0];

  assign pop     = o_valid && i_ready;
  assign o_valid = (cnt != '0);
  assign {o_addr, o_beats, o_eop, o_code} = q_mem[rp];

  always_ff @(posedge i_clk) begin
    /* svlint off explicit_if_else */
    if (push) begin
      q_mem[wp] <= {d_addr_q[ADDR_W-1:0], (code == 3'd0) ? d_len_q[16:3] : 14'd0, d_eop_q, code};
    end
    /* svlint on explicit_if_else */
  end

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      fetch_q  <= '0;
      busy_q   <= 1'b0;
      d_addr_q <= '0;
      d_len_q  <= '0;
      d_eop_q  <= 1'b0;
      beat_q   <= '0;
      ferr_q   <= 1'b0;
      wp       <= '0;
      rp       <= '0;
      cnt      <= '0;
    end else if (i_clr) begin
      fetch_q  <= '0;
      busy_q   <= 1'b0;
      d_addr_q <= '0;
      d_len_q  <= '0;
      d_eop_q  <= 1'b0;
      beat_q   <= '0;
      ferr_q   <= 1'b0;
      wp       <= '0;
      rp       <= '0;
      cnt      <= '0;
    end else begin
      fetch_q <= (o_req && i_gnt) ? (fetch_q + {12'd0, n}) : fetch_q;
      if (o_req && i_gnt) busy_q <= 1'b1;
      else if (i_rvalid && i_rlast) busy_q <= 1'b0;
      else busy_q <= busy_q;
      beat_q   <= i_rvalid ? (beat_q + 2'd1) : beat_q;
      ferr_q   <= i_rvalid ? (bad && (beat_q != 2'd3)) : ferr_q;
      d_addr_q <= (i_rvalid && (beat_q == 2'd0)) ? i_desc_rdata : d_addr_q;
      d_len_q  <= (i_rvalid && (beat_q == 2'd1)) ? i_desc_rdata[31:0] : d_len_q;
      d_eop_q  <= (i_rvalid && (beat_q == 2'd1)) ? i_desc_rdata[32] : d_eop_q;
      wp  <= push ? (wp + 1'b1) : wp;
      rp  <= pop ? (rp + 1'b1) : rp;
      cnt <= cnt + {{AW{1'b0}}, push} - {{AW{1'b0}}, pop};
    end
  end
endmodule
`default_nettype wire
