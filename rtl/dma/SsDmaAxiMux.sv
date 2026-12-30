// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsDmaAxiMux: shares PF_PCIE's one AXI slave port between the two DMA channels (design 1670,
// "Data flow", "Read and write arbitration").
//   AR: round-robin per address handshake; a waiting request keeps its grant (lock) so ARVALID and
//       its payload stay stable until ARREADY (AXI4 A3.2.1). R beats go back by ID: ID_C2H_DESC
//       to C2H, ID_H2C_DESC to H2C's fetcher and the rest to H2C's read buffer: both kinds can be
//       in flight at once (ss 7.C).
//   AW/W: round-robin per burst; the grant is taken with AWVALID and held until the burst's
//       WLAST is accepted, so W beats are never interleaved. B goes back by ID.
// THE DECLASSIFICATION POINT (design 1670, "Secrets and constant time"; the one waiver of the
// _sec rule, docs/coding-standard.md): R data carries both descriptor words (public) and H2C
// payload (secret). o_desc_rdata is the public copy, masked to zero except on a valid beat whose ID
// (public) is a descriptor fetch, so payload never reaches it. The channels read it only in their
// descriptor states; payload beats are read from o_h2c_rdata_sec. Nothing else in rtl/dma assigns a
// secret to a public name.
`default_nettype none
module SsDmaAxiMux #(
  parameter int unsigned ADDR_W = 32,
  parameter int unsigned ID_W   = 4
) (
  input  var logic              i_clk,
  input  var logic              i_rst_n,
  // H2C.
  input  var logic              i_h_arvalid,
  output var logic              o_h_arready,
  input  var logic [1:0]        i_h_arid,
  input  var logic [ADDR_W-1:0] i_h_araddr,
  input  var logic [7:0]        i_h_arlen,
  output var logic              o_h_rvalid,       // an H2C data beat
  output var logic              o_h_desc_rvalid,  // an H2C descriptor beat
  input  var logic              i_h_rready,
  input  var logic              i_h_awvalid,
  output var logic              o_h_awready,
  input  var logic [ADDR_W-1:0] i_h_awaddr,
  input  var logic              i_h_wvalid,
  output var logic              o_h_wready,
  input  var logic [63:0]       i_h_wdata,
  input  var logic [7:0]        i_h_wstrb,
  output var logic              o_h_bvalid,
  // C2H.
  input  var logic              i_c_arvalid,
  output var logic              o_c_arready,
  input  var logic [ADDR_W-1:0] i_c_araddr,
  input  var logic [7:0]        i_c_arlen,
  output var logic              o_c_rvalid,
  input  var logic              i_c_rready,
  input  var logic              i_c_awvalid,
  output var logic              o_c_awready,
  input  var logic [ADDR_W-1:0] i_c_awaddr,
  input  var logic [7:0]        i_c_awlen,
  input  var logic              i_c_wvalid,
  output var logic              o_c_wready,
  input  var logic [63:0]       i_c_wdata_sec,
  input  var logic [7:0]        i_c_wstrb,
  input  var logic              i_c_wlast,
  output var logic              o_c_bvalid,
  // Shared R and B payload, to both channels.
  output var logic [63:0]       o_h2c_rdata_sec,
  output var logic [63:0]       o_desc_rdata,
  output var logic [1:0]        o_rresp,
  output var logic              o_rlast,
  output var logic [1:0]        o_bresp,
  // To PF_PCIE's AXI slave port.
  output var logic              o_arvalid,
  input  var logic              i_arready,
  output var logic [ID_W-1:0]   o_arid,
  output var logic [ADDR_W-1:0] o_araddr,
  output var logic [7:0]        o_arlen,
  output var logic [2:0]        o_arsize,
  output var logic [1:0]        o_arburst,
  input  var logic              i_rvalid,
  output var logic              o_rready,
  input  var logic [ID_W-1:0]   i_rid,
  input  var logic [63:0]       i_rdata_sec,
  input  var logic [1:0]        i_rresp,
  input  var logic              i_rlast,
  output var logic              o_awvalid,
  input  var logic              i_awready,
  output var logic [ID_W-1:0]   o_awid,
  output var logic [ADDR_W-1:0] o_awaddr,
  output var logic [7:0]        o_awlen,
  output var logic [2:0]        o_awsize,
  output var logic [1:0]        o_awburst,
  output var logic              o_wvalid,
  input  var logic              i_wready,
  output var logic [63:0]       o_wdata_sec,
  output var logic [7:0]        o_wstrb,
  output var logic              o_wlast,
  input  var logic              i_bvalid,
  output var logic              o_bready,
  input  var logic [ID_W-1:0]   i_bid,
  input  var logic [1:0]        i_bresp
);
  import ssDmaPkg::*;

  // ── AR ──────────────────────────────────────────────────────────────────────
  logic ar_sel;        // 0: H2C, 1: C2H
  logic ar_sel_q;
  logic ar_lock_q;     // the selected request is waiting for ARREADY
  logic ar_last_q;     // the last grant, for round-robin

  assign ar_sel = ar_lock_q ? ar_sel_q
                : (i_h_arvalid && i_c_arvalid) ? !ar_last_q
                : i_c_arvalid;
  assign o_arvalid   = ar_sel ? i_c_arvalid : i_h_arvalid;
  assign o_arid      = ID_W'(ar_sel ? ID_C2H_DESC : i_h_arid);
  assign o_araddr    = ar_sel ? i_c_araddr : i_h_araddr;
  assign o_arlen     = ar_sel ? i_c_arlen : i_h_arlen;
  assign o_arsize    = 3'd3;     // 8 bytes per beat
  assign o_arburst   = 2'b01;    // INCR
  assign o_h_arready = !ar_sel && i_arready;
  assign o_c_arready = ar_sel && i_arready;

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      ar_sel_q  <= 1'b0;
      ar_lock_q <= 1'b0;
      ar_last_q <= 1'b1;
    end else begin
      ar_sel_q  <= ar_sel;
      ar_lock_q <= o_arvalid && !i_arready;
      ar_last_q <= (o_arvalid && i_arready) ? ar_sel : ar_last_q;
    end
  end

  // R: routed by ID.
  logic r_to_c;
  logic r_to_f;
  assign r_to_c          = (i_rid[1:0] == ID_C2H_DESC);
  assign r_to_f          = (i_rid[1:0] == ID_H2C_DESC);
  assign o_h_rvalid      = i_rvalid && !r_to_c && !r_to_f;
  assign o_h_desc_rvalid = i_rvalid && r_to_f;
  assign o_c_rvalid      = i_rvalid && r_to_c;
  assign o_rready        = r_to_c ? i_c_rready : i_h_rready;
  assign o_h2c_rdata_sec = i_rdata_sec;
  // The declassification point (header): only a descriptor beat's data, selected by its public
  // valid and ID, reaches the public net; on every other cycle it is zero, so payload never does.
  logic desc_beat;
  assign desc_beat       = i_rvalid && ((i_rid[1:0] == ID_H2C_DESC) || (i_rid[1:0] == ID_C2H_DESC));
  assign o_desc_rdata    = i_rdata_sec & {64{desc_beat}};
  assign o_rresp         = i_rresp;
  assign o_rlast         = i_rlast;

  // ── AW / W ─────────────────────────────────────────────────────────────────
  logic w_sel;          // 0: H2C, 1: C2H
  logic w_sel_q;
  logic w_lock_q;       // a burst is granted: from its AWVALID to its accepted WLAST
  logic w_last_q;
  logic w_end;

  assign w_sel = w_lock_q ? w_sel_q
              : (i_h_awvalid && i_c_awvalid) ? !w_last_q
              : i_c_awvalid;
  assign o_awvalid   = w_sel ? i_c_awvalid : i_h_awvalid;
  assign o_awid      = ID_W'(w_sel ? WID_C2H : WID_H2C);
  assign o_awaddr    = w_sel ? i_c_awaddr : i_h_awaddr;
  assign o_awlen     = w_sel ? i_c_awlen : 8'd0;
  assign o_awsize    = 3'd3;
  assign o_awburst   = 2'b01;
  assign o_h_awready = !w_sel && i_awready;
  assign o_c_awready = w_sel && i_awready;
  assign o_wvalid    = w_lock_q && (w_sel ? i_c_wvalid : i_h_wvalid);
  // The H2C side writes only its (public) status word; the select is public, the mux AND-OR.
  assign o_wdata_sec = (i_c_wdata_sec & {64{w_sel}}) | (i_h_wdata & {64{!w_sel}});
  assign o_wstrb     = w_sel ? i_c_wstrb : i_h_wstrb;
  assign o_wlast     = w_sel ? i_c_wlast : 1'b1;
  assign o_h_wready  = !w_sel && w_lock_q && i_wready;
  assign o_c_wready  = w_sel && w_lock_q && i_wready;
  assign w_end       = o_wvalid && i_wready && o_wlast;

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      w_sel_q  <= 1'b0;
      w_lock_q <= 1'b0;
      w_last_q <= 1'b1;
    end else begin
      w_sel_q  <= w_sel;
      w_lock_q <= w_end ? 1'b0 : (w_lock_q || o_awvalid);
      w_last_q <= (o_awvalid && !w_lock_q) ? w_sel : w_last_q;
    end
  end

  // B: routed by ID; both channels always accept B.
  logic b_to_c;
  assign b_to_c     = (i_bid[1:0] == WID_C2H);
  assign o_h_bvalid = i_bvalid && !b_to_c;
  assign o_c_bvalid = i_bvalid && b_to_c;
  assign o_bready   = 1'b1;
  assign o_bresp    = i_bresp;
endmodule
`default_nettype wire
