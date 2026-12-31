// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsDmaTop: the ss 4 scatter-gather DMA (design 1670, "Architecture", "Components"). One AXI4 slave
// port for BAR0 (from PF_PCIE's AXI master), one AXI4 master port for DMA (to PF_PCIE's AXI slave,
// whose address translation maps AXI addresses straight to host bus addresses), and one stream pair
// to the user logic: H2C out, C2H in. o_clr is the soft reset, for the user logic's own state.
// o_irq (ss 6.B) is the completion interrupt; the shell turns it into an MSI (fpga/pcie/SsPcieIrq.sv).
// Everything runs on one clock (the 100 MHz AXI clock in SsPcieTop); CLK_MHZ says how fast it is, for
// IRQ_HOLD's microseconds (ss 7.C).
`default_nettype none
module SsDmaTop #(
  parameter int unsigned BAR_ADDR_W = 32,   // PF_PCIE's AXI master address width (CORES.md)
  parameter int unsigned BAR_ID_W   = 4,
  parameter int unsigned DMA_ADDR_W = 32,   // PF_PCIE's AXI slave address width (plan 4.A Task 1)
  parameter int unsigned DMA_ID_W   = 4,
  parameter int unsigned CLK_MHZ    = 100
) (
  input  var logic                  i_clk,
  input  var logic                  i_rst_n,
  input  var logic [4:0]            i_link,
  input  var logic [7:0]            i_irq_hw,   // ss 6.B: the shell's interrupt-path status (LINK[15:8]); 0 if none
  // BAR0: AXI4 slave.
  input  var logic                  i_s_awvalid,
  output var logic                  o_s_awready,
  input  var logic [BAR_ID_W-1:0]   i_s_awid,
  input  var logic [BAR_ADDR_W-1:0] i_s_awaddr,
  input  var logic [7:0]            i_s_awlen,
  input  var logic [2:0]            i_s_awsize,
  input  var logic [1:0]            i_s_awburst,
  input  var logic                  i_s_wvalid,
  output var logic                  o_s_wready,
  input  var logic [63:0]           i_s_wdata,
  input  var logic [7:0]            i_s_wstrb,
  input  var logic                  i_s_wlast,
  output var logic                  o_s_bvalid,
  input  var logic                  i_s_bready,
  output var logic [BAR_ID_W-1:0]   o_s_bid,
  output var logic [1:0]            o_s_bresp,
  input  var logic                  i_s_arvalid,
  output var logic                  o_s_arready,
  input  var logic [BAR_ID_W-1:0]   i_s_arid,
  input  var logic [BAR_ADDR_W-1:0] i_s_araddr,
  input  var logic [7:0]            i_s_arlen,
  input  var logic [2:0]            i_s_arsize,
  input  var logic [1:0]            i_s_arburst,
  output var logic                  o_s_rvalid,
  input  var logic                  i_s_rready,
  output var logic [BAR_ID_W-1:0]   o_s_rid,
  output var logic [63:0]           o_s_rdata,
  output var logic [1:0]            o_s_rresp,
  output var logic                  o_s_rlast,
  // DMA: AXI4 master.
  output var logic                  o_m_arvalid,
  input  var logic                  i_m_arready,
  output var logic [DMA_ID_W-1:0]   o_m_arid,
  output var logic [DMA_ADDR_W-1:0] o_m_araddr,
  output var logic [7:0]            o_m_arlen,
  output var logic [2:0]            o_m_arsize,
  output var logic [1:0]            o_m_arburst,
  input  var logic                  i_m_rvalid,
  output var logic                  o_m_rready,
  input  var logic [DMA_ID_W-1:0]   i_m_rid,
  input  var logic [63:0]           i_m_rdata_sec,
  input  var logic [1:0]            i_m_rresp,
  input  var logic                  i_m_rlast,
  output var logic                  o_m_awvalid,
  input  var logic                  i_m_awready,
  output var logic [DMA_ID_W-1:0]   o_m_awid,
  output var logic [DMA_ADDR_W-1:0] o_m_awaddr,
  output var logic [7:0]            o_m_awlen,
  output var logic [2:0]            o_m_awsize,
  output var logic [1:0]            o_m_awburst,
  output var logic                  o_m_wvalid,
  input  var logic                  i_m_wready,
  output var logic [63:0]           o_m_wdata_sec,
  output var logic [7:0]            o_m_wstrb,
  output var logic                  o_m_wlast,
  input  var logic                  i_m_bvalid,
  output var logic                  o_m_bready,
  input  var logic [DMA_ID_W-1:0]   i_m_bid,
  input  var logic [1:0]            i_m_bresp,
  // The stream pair.
  output var logic                  o_h2c_tvalid,
  input  var logic                  i_h2c_tready,
  output var logic [63:0]           o_h2c_tdata_sec,
  output var logic                  o_h2c_tlast,
  input  var logic                  i_c2h_tvalid,
  output var logic                  o_c2h_tready,
  input  var logic [63:0]           i_c2h_tdata_sec,
  input  var logic                  i_c2h_tlast,
  output var logic                  o_clr,
  input  var ssDmaPkg::eng_t        i_eng,       // ss 7.D: SsCluster's status, or 0
  output var logic [7:0]            o_eng_en,
  output var logic [7:0]            o_eng_rst,
  output var logic                  o_irq       // ss 6.B: one cycle per interrupt (SsDmaRegs)
);
  // Registers to channels.
  logic        h_enable;
  logic [63:0] h_ring_base;
  logic [3:0]  h_ring_log2;
  logic [15:0] h_tail;
  logic        c_enable;
  logic [63:0] c_ring_base;
  logic [3:0]  c_ring_log2;
  logic [15:0] c_tail;
  logic        stop;
  logic        clr;
  // Channels to registers.
  logic [15:0] h_head;
  logic [63:0] h_bytes;
  logic [63:0] h_busy_cycles;
  logic [7:0]  h_err;
  logic [15:0] h_err_idx;
  logic        h_busy;
  logic        h_halted;
  logic        h_quiet;
  logic [15:0] c_head;
  logic [63:0] c_bytes;
  logic [63:0] c_busy_cycles;
  logic [7:0]  c_err;
  logic [15:0] c_err_idx;
  logic        c_busy;
  logic        c_halted;
  logic        c_quiet;
  logic        c_eop_done;
  // Channels to the mux.
  logic                  h_arvalid;
  logic                  h_arready;
  logic [1:0]            h_arid;
  logic [DMA_ADDR_W-1:0] h_araddr;
  logic [7:0]            h_arlen;
  logic                  h_rvalid;
  logic                  h_desc_rvalid;
  logic                  h_rready;
  logic                  h_awvalid;
  logic                  h_awready;
  logic [DMA_ADDR_W-1:0] h_awaddr;
  logic                  h_wvalid;
  logic                  h_wready;
  logic [63:0]           h_wdata;
  logic [7:0]            h_wstrb;
  logic                  h_bvalid;
  logic                  h_bready;
  logic                  c_arvalid;
  logic                  c_arready;
  logic [DMA_ADDR_W-1:0] c_araddr;
  logic [7:0]            c_arlen;
  logic                  c_rvalid;
  logic                  c_rready;
  logic                  c_awvalid;
  logic                  c_awready;
  logic [DMA_ADDR_W-1:0] c_awaddr;
  logic [7:0]            c_awlen;
  logic                  c_wvalid;
  logic                  c_wready;
  logic [63:0]           c_wdata_sec;
  logic [7:0]            c_wstrb;
  logic                  c_wlast;
  logic                  c_bvalid;
  logic                  c_bready;
  logic [63:0]           h2c_rdata_sec;
  logic [63:0]           desc_rdata;
  logic [1:0]            rresp;
  logic                  rlast;
  logic [1:0]            bresp;

  assign o_clr = clr;

  SsDmaRegs #(.ADDR_W(BAR_ADDR_W), .ID_W(BAR_ID_W), .DMA_ADDR_W(DMA_ADDR_W), .CLK_MHZ(CLK_MHZ)) u_regs (
    .i_clk(i_clk), .i_rst_n(i_rst_n),
    .i_awvalid(i_s_awvalid), .o_awready(o_s_awready), .i_awid(i_s_awid), .i_awaddr(i_s_awaddr),
    .i_awlen(i_s_awlen), .i_awsize(i_s_awsize), .i_awburst(i_s_awburst),
    .i_wvalid(i_s_wvalid), .o_wready(o_s_wready), .i_wdata(i_s_wdata), .i_wstrb(i_s_wstrb),
    .i_wlast(i_s_wlast),
    .o_bvalid(o_s_bvalid), .i_bready(i_s_bready), .o_bid(o_s_bid), .o_bresp(o_s_bresp),
    .i_arvalid(i_s_arvalid), .o_arready(o_s_arready), .i_arid(i_s_arid), .i_araddr(i_s_araddr),
    .i_arlen(i_s_arlen), .i_arsize(i_s_arsize), .i_arburst(i_s_arburst),
    .o_rvalid(o_s_rvalid), .i_rready(i_s_rready), .o_rid(o_s_rid), .o_rdata(o_s_rdata),
    .o_rresp(o_s_rresp), .o_rlast(o_s_rlast),
    .i_link(i_link),
    .i_h_head(h_head), .i_h_bytes(h_bytes), .i_h_busy_cycles(h_busy_cycles), .i_h_err(h_err),
    .i_h_err_idx(h_err_idx), .i_h_busy(h_busy), .i_h_halted(h_halted), .i_h_quiet(h_quiet),
    .i_c_head(c_head), .i_c_bytes(c_bytes), .i_c_busy_cycles(c_busy_cycles), .i_c_err(c_err),
    .i_c_err_idx(c_err_idx), .i_c_busy(c_busy), .i_c_halted(c_halted), .i_c_quiet(c_quiet),
    .i_c_eop_done(c_eop_done), .i_irq_hw(i_irq_hw),
    .o_h_enable(h_enable), .o_h_ring_base(h_ring_base), .o_h_ring_log2(h_ring_log2), .o_h_tail(h_tail),
    .o_c_enable(c_enable), .o_c_ring_base(c_ring_base), .o_c_ring_log2(c_ring_log2), .o_c_tail(c_tail),
    .o_stop(stop), .o_clr(clr), .i_eng(i_eng), .o_eng_en(o_eng_en), .o_eng_rst(o_eng_rst), .o_irq(o_irq)
  );

  SsDmaH2c #(.ADDR_W(DMA_ADDR_W)) u_h2c (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_clr(clr), .i_stop(stop),
    .i_enable(h_enable), .i_ring_base(h_ring_base), .i_ring_log2(h_ring_log2), .i_tail(h_tail),
    .o_head(h_head), .o_bytes(h_bytes), .o_busy_cycles(h_busy_cycles), .o_err(h_err),
    .o_err_idx(h_err_idx), .o_busy(h_busy), .o_halted(h_halted), .o_quiet(h_quiet),
    .o_arvalid(h_arvalid), .i_arready(h_arready), .o_arid(h_arid), .o_araddr(h_araddr),
    .o_arlen(h_arlen),
    .i_rvalid(h_rvalid), .i_desc_rvalid(h_desc_rvalid), .o_rready(h_rready),
    .i_rdata_sec(h2c_rdata_sec), .i_desc_rdata(desc_rdata), .i_rresp(rresp), .i_rlast(rlast),
    .o_awvalid(h_awvalid), .i_awready(h_awready), .o_awaddr(h_awaddr),
    .o_wvalid(h_wvalid), .i_wready(h_wready), .o_wdata(h_wdata), .o_wstrb(h_wstrb),
    .i_bvalid(h_bvalid), .o_bready(h_bready), .i_bresp(bresp),
    .o_tvalid(o_h2c_tvalid), .i_tready(i_h2c_tready), .o_tdata_sec(o_h2c_tdata_sec), .o_tlast(o_h2c_tlast)
  );

  SsDmaC2h #(.ADDR_W(DMA_ADDR_W)) u_c2h (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_clr(clr), .i_stop(stop),
    .i_enable(c_enable), .i_ring_base(c_ring_base), .i_ring_log2(c_ring_log2), .i_tail(c_tail),
    .o_head(c_head), .o_bytes(c_bytes), .o_busy_cycles(c_busy_cycles), .o_err(c_err),
    .o_err_idx(c_err_idx), .o_busy(c_busy), .o_halted(c_halted), .o_quiet(c_quiet),
    .o_eop_done(c_eop_done),
    .o_arvalid(c_arvalid), .i_arready(c_arready), .o_araddr(c_araddr), .o_arlen(c_arlen),
    .i_rvalid(c_rvalid), .o_rready(c_rready), .i_desc_rdata(desc_rdata), .i_rresp(rresp),
    .i_rlast(rlast),
    .o_awvalid(c_awvalid), .i_awready(c_awready), .o_awaddr(c_awaddr), .o_awlen(c_awlen),
    .o_wvalid(c_wvalid), .i_wready(c_wready), .o_wdata_sec(c_wdata_sec), .o_wstrb(c_wstrb),
    .o_wlast(c_wlast),
    .i_bvalid(c_bvalid), .o_bready(c_bready), .i_bresp(bresp),
    .i_tvalid(i_c2h_tvalid), .o_tready(o_c2h_tready), .i_tdata_sec(i_c2h_tdata_sec), .i_tlast(i_c2h_tlast)
  );

  SsDmaAxiMux #(.ADDR_W(DMA_ADDR_W), .ID_W(DMA_ID_W)) u_mux (
    .i_clk(i_clk), .i_rst_n(i_rst_n),
    .i_h_arvalid(h_arvalid), .o_h_arready(h_arready), .i_h_arid(h_arid), .i_h_araddr(h_araddr),
    .i_h_arlen(h_arlen), .o_h_rvalid(h_rvalid), .o_h_desc_rvalid(h_desc_rvalid), .i_h_rready(h_rready),
    .i_h_awvalid(h_awvalid), .o_h_awready(h_awready), .i_h_awaddr(h_awaddr),
    .i_h_wvalid(h_wvalid), .o_h_wready(h_wready), .i_h_wdata(h_wdata), .i_h_wstrb(h_wstrb),
    .o_h_bvalid(h_bvalid),
    .i_c_arvalid(c_arvalid), .o_c_arready(c_arready), .i_c_araddr(c_araddr), .i_c_arlen(c_arlen),
    .o_c_rvalid(c_rvalid), .i_c_rready(c_rready),
    .i_c_awvalid(c_awvalid), .o_c_awready(c_awready), .i_c_awaddr(c_awaddr), .i_c_awlen(c_awlen),
    .i_c_wvalid(c_wvalid), .o_c_wready(c_wready), .i_c_wdata_sec(c_wdata_sec), .i_c_wstrb(c_wstrb),
    .i_c_wlast(c_wlast), .o_c_bvalid(c_bvalid),
    .o_h2c_rdata_sec(h2c_rdata_sec), .o_desc_rdata(desc_rdata), .o_rresp(rresp), .o_rlast(rlast),
    .o_bresp(bresp),
    .o_arvalid(o_m_arvalid), .i_arready(i_m_arready), .o_arid(o_m_arid), .o_araddr(o_m_araddr),
    .o_arlen(o_m_arlen), .o_arsize(o_m_arsize), .o_arburst(o_m_arburst),
    .i_rvalid(i_m_rvalid), .o_rready(o_m_rready), .i_rid(i_m_rid), .i_rdata_sec(i_m_rdata_sec),
    .i_rresp(i_m_rresp), .i_rlast(i_m_rlast),
    .o_awvalid(o_m_awvalid), .i_awready(i_m_awready), .o_awid(o_m_awid), .o_awaddr(o_m_awaddr),
    .o_awlen(o_m_awlen), .o_awsize(o_m_awsize), .o_awburst(o_m_awburst),
    .o_wvalid(o_m_wvalid), .i_wready(i_m_wready), .o_wdata_sec(o_m_wdata_sec), .o_wstrb(o_m_wstrb),
    .o_wlast(o_m_wlast),
    .i_bvalid(i_m_bvalid), .o_bready(o_m_bready), .i_bid(i_m_bid), .i_bresp(i_m_bresp)
  );
endmodule
`default_nettype wire
