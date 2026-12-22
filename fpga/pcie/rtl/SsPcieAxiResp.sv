// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsPcieAxiResp: STUB (env 2.B Task 6). Accepts nothing; Task 7 replaces it.
`default_nettype none
module SsPcieAxiResp #(
  parameter int unsigned ADDR_W = 32,
  parameter int unsigned DATA_W = 64,
  parameter int unsigned ID_W   = 4
) (
  input  var logic                i_clk,
  input  var logic                i_rst_n,
  input  var logic                i_awvalid,
  output var logic                o_awready,
  input  var logic [ID_W-1:0]     i_awid,
  input  var logic [ADDR_W-1:0]   i_awaddr,
  input  var logic [7:0]          i_awlen,
  input  var logic [2:0]          i_awsize,
  input  var logic [1:0]          i_awburst,
  input  var logic                i_wvalid,
  output var logic                o_wready,
  input  var logic [DATA_W-1:0]   i_wdata,
  input  var logic [DATA_W/8-1:0] i_wstrb,
  input  var logic                i_wlast,
  output var logic                o_bvalid,
  input  var logic                i_bready,
  output var logic [ID_W-1:0]     o_bid,
  output var logic [1:0]          o_bresp,
  input  var logic                i_arvalid,
  output var logic                o_arready,
  input  var logic [ID_W-1:0]     i_arid,
  input  var logic [ADDR_W-1:0]   i_araddr,
  input  var logic [7:0]          i_arlen,
  input  var logic [2:0]          i_arsize,
  input  var logic [1:0]          i_arburst,
  output var logic                o_rvalid,
  input  var logic                i_rready,
  output var logic [ID_W-1:0]     o_rid,
  output var logic [DATA_W-1:0]   o_rdata,
  output var logic [1:0]          o_rresp,
  output var logic                o_rlast
);
  assign {o_awready, o_wready, o_bvalid, o_arready, o_rvalid, o_rlast} = '0;
  assign {o_bid, o_bresp, o_rid, o_rdata, o_rresp} = '0;
endmodule
`default_nettype wire
