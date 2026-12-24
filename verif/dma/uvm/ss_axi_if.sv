// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_axi_if: one AXI4 port (4-bit ID, 32-bit address, 64-bit data) as the ss 4 DMA's UVM env sees
// it (design 1670, "Testing approach"; plan 4.A Task 14). ss_dma_uvm_tb has two: BAR0, driven by
// ss_axi_mst_agent's driver, and the DMA port, only watched (its signals are assigned from twin A).
// Drivers and monitors work at negedges (env 1.B's rule). The registered *_fire signals and their
// *_q copies say what happened at the posedge just before, as ss_stream_if's fire does.
interface ss_axi_if (input logic clk, input logic rst_n);
  logic        awvalid, awready;
  logic [3:0]  awid;
  logic [31:0] awaddr;
  logic [7:0]  awlen;
  logic [2:0]  awsize;
  logic [1:0]  awburst;
  logic        wvalid, wready;
  logic [63:0] wdata;
  logic [7:0]  wstrb;
  logic        wlast;
  logic        bvalid, bready;
  logic [3:0]  bid;
  logic [1:0]  bresp;
  logic        arvalid, arready;
  logic [3:0]  arid;
  logic [31:0] araddr;
  logic [7:0]  arlen;
  logic [2:0]  arsize;
  logic [1:0]  arburst;
  logic        rvalid, rready;
  logic [3:0]  rid;
  logic [63:0] rdata;
  logic [1:0]  rresp;
  logic        rlast;

  // What happened at the last posedge.
  logic        aw_fire, w_fire, b_fire, ar_fire, r_fire;
  logic [3:0]  aw_id_q, b_id_q, ar_id_q, r_id_q;
  logic [31:0] aw_addr_q, ar_addr_q;
  logic [7:0]  aw_len_q, ar_len_q, w_strb_q;
  logic [1:0]  aw_burst_q, ar_burst_q, b_resp_q, r_resp_q;
  logic [63:0] w_data_q, r_data_q;
  logic        w_last_q, r_last_q;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      aw_fire <= 1'b0;
      w_fire  <= 1'b0;
      b_fire  <= 1'b0;
      ar_fire <= 1'b0;
      r_fire  <= 1'b0;
    end else begin
      aw_fire    <= awvalid && awready;
      aw_id_q    <= awid;
      aw_addr_q  <= awaddr;
      aw_len_q   <= awlen;
      aw_burst_q <= awburst;
      w_fire     <= wvalid && wready;
      w_data_q   <= wdata;
      w_strb_q   <= wstrb;
      w_last_q   <= wlast;
      b_fire     <= bvalid && bready;
      b_id_q     <= bid;
      b_resp_q   <= bresp;
      ar_fire    <= arvalid && arready;
      ar_id_q    <= arid;
      ar_addr_q  <= araddr;
      ar_len_q   <= arlen;
      ar_burst_q <= arburst;
      r_fire     <= rvalid && rready;
      r_id_q     <= rid;
      r_data_q   <= rdata;
      r_resp_q   <= rresp;
      r_last_q   <= rlast;
    end
  end
endinterface
