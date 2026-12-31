// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsPcieTop: the PF_PCIE top level for the MPF300-SPLASH-KIT: env 2.B's endpoint and its clocking
// (design 1537) with ss 4's loopback DMA behind it (design 1670, plan 4.B). Ours; the Microchip parts
// are the *_C0 components Libero generates at build time from components/*.tcl (core facts and every
// port name below: CORES.md, core-probe builds 807 and 859). Clocking follows the scheme DG0756
// §1.3.2.1 describes (read, not copied):
//   PCIe REFCLK 100 MHz -> PF_XCVR_REF_CLK -> PF_TX_PLL -> PF_PCIE lanes; the TX PLL's
//   125 MHz is the TL clock once PCIE_INIT_DONE, PF_OSC 160 MHz / 2 = 80 MHz before
//   (PF_NGMUX). The AXI clock is PF_CCC's 100 MHz from the board's 50 MHz, so the
//   DMA and its reset run with or without a host.
// The x4 link is PF_PCIE's controller PCIE_1 (x4 does not generate on PCIE_0 in 2.0.121, builds
// 802-806), so its ports are PCIE_1_*, PCIESS_AXI_1_M_* (BAR0) and PCIESS_AXI_1_S_* (DMA).
// Data path: BAR0's AXI master -> SsDmaTop's register slave; SsDmaTop's DMA master -> PF_PCIE's AXI
// slave, whose one address-translation window passes AXI addresses through as host bus addresses;
// SsDmaTop's H2C stream -> SsPcieUser -> its C2H stream; each image's App supplies its SsPcieUser (plan 5.C).
// Everything new runs on the AXI clock, except SsPcieIrq's pulse into PCIE_1_INTERRUPT[0], which
// is made on the TL clock (ss 6.B). Crossings: the LTSSM debug bus, and SsPcieIrq's handshake.
// Pins and their sources: constraints/pcie.pdc.
`default_nettype none
module SsPcieTop (
  input var logic i_clk_50mhz, // H7: on-board 50 MHz oscillator Y2
  input var logic i_refclk_p, // R19: XCVR_0A_REFCLK_P (fcg484.ddf), PCIe edge REFCLK (100 MHz)
  input var logic i_refclk_n, // R20: XCVR_0A_REFCLK_N
  input var logic i_perst_n, // T3: PCIE0_PERSTn from the edge connector
  input var logic [3:0] i_rxd_p, // XCVR_0 lanes 0-3 receive (placed by the PDC)
  input var logic [3:0] i_rxd_n,
  output var logic [3:0] o_txd_p, // XCVR_0 lanes 0-3 transmit
  output var logic [3:0] o_txd_n
);
  // Device init and the PCIe init flag (PF_INIT_MONITOR, defaults as fpga/bringup).
  // Its other status outputs are unused and left open.
  logic init_done;
  logic pcie_init_done;
  PF_INIT_MONITOR_C0 u_init (
    .DEVICE_INIT_DONE(init_done),
    .PCIE_INIT_DONE(pcie_init_done)
  );

  // The 50 MHz enters the PLL through a global buffer. Libero's device data
  // (placement_rules.ddf, core-probe build 841) gives the south-west PLLs direct pad routes
  // only from IOA_W_0_P<0>/P<3> and two south pads. Reading those as CLKIN_W_0/W_1, and H7
  // (CLKIN_W_2) as IOA_W_0_P<4>, is an inference from the package order (fpga/pcie/CORES.md,
  // "The 50 MHz reference into PF_CCC"); it explains why builds 808 and 837 failed PDCPF-13.
  // CLKINT (A -> Y; Libero 2026.1 Synplify_Pro/lib/generic/acg5.v:489, as build 828's
  // synthesis log cites it for PF_NGMUX's I_CLKINT) takes the fabric entry
  // CRNINT_SW_4/5, which reaches both PLL_SW reference pins. The cost is reference jitter
  // on the AXI clock only; the PCIe lanes and TL clock come from the TX PLL.
  logic clk_50m_g;
  CLKINT u_clk50_buf (
    .A(i_clk_50mhz),
    .Y(clk_50m_g)
  );

  // AXI clock: 100 MHz from the board's 50 MHz. The PLL is never powered down.
  logic axi_clk;
  logic ccc_lock;
  PF_CCC_C0 u_ccc (
    .REF_CLK_0(clk_50m_g),
    .PLL_POWERDOWN_N_0(1'b1),
    .OUT0_FABCLK_0(axi_clk),
    .PLL_LOCK_0(ccc_lock)
  );

  // AXI reset: asserted until device init and the CCC lock, released synchronously.
  logic [1:0] rst_sync;
  logic axi_rst_n;
  always_ff @(posedge axi_clk, negedge init_done) begin
    if (!init_done) rst_sync <= 2'b00;
    else if (ccc_lock) rst_sync <= {rst_sync[0], 1'b1};
    else rst_sync <= 2'b00;
  end
  assign axi_rst_n = rst_sync[1];

  // Transceiver reference and TX PLL: 100 MHz in; the 5.0 Gbps bit clock, the lane
  // reference, the lock and 125 MHz out. PLL_LOCK (the fabric copy) is unused.
  logic refclk;
  logic txpll_bit_clk;
  logic txpll_ref_to_lane;
  logic txpll_lock;
  logic tl_clk_125;
  PF_XCVR_REF_CLK_C0 u_refclk (
    .REF_CLK_PAD_P(i_refclk_p),
    .REF_CLK_PAD_N(i_refclk_n),
    .REF_CLK(refclk)
  );
  PF_TX_PLL_C0 u_txpll (
    .REF_CLK(refclk),
    .BIT_CLK(txpll_bit_clk),
    .REF_CLK_TO_LANE(txpll_ref_to_lane),
    .LOCK(txpll_lock),
    .PLL_LOCK(),
    .CLK_125(tl_clk_125)
  );

  // TL clock: 80 MHz (160 MHz / 2) until PCIE_INIT_DONE, then the TX PLL's 125 MHz.
  logic osc_160;
  logic clk_80;
  logic tl_clk;
  PF_OSC_C0 u_osc (
    .RCOSC_160MHZ_CLK_DIV(osc_160)
  );
  PF_CLK_DIV_C0 u_div (
    .CLK_IN(osc_160),
    .CLK_OUT(clk_80)
  );
  PF_NGMUX_C0 u_tlmux (
    .CLK0(clk_80),
    .CLK1(tl_clk_125),
    .SEL(pcie_init_done),
    .CLK_OUT(tl_clk)
  );

  // BAR0: PF_PCIE's AXI master into SsDmaTop's register slave. Its A*SIZE is 2 bits wide
  // (CORES.md), so the slave's 3-bit size is zero-extended.
  logic m_awvalid;
  logic m_awready;
  logic m_wvalid;
  logic m_wready;
  logic m_wlast;
  logic m_bvalid;
  logic m_bready;
  logic m_arvalid;
  logic m_arready;
  logic m_rvalid;
  logic m_rready;
  logic m_rlast;
  logic [3:0] m_awid;
  logic [3:0] m_bid;
  logic [3:0] m_arid;
  logic [3:0] m_rid;
  logic [31:0] m_awaddr;
  logic [31:0] m_araddr;
  logic [7:0] m_awlen;
  logic [7:0] m_arlen;
  logic [1:0] m_awsize;
  logic [1:0] m_arsize;
  logic [1:0] m_awburst;
  logic [1:0] m_arburst;
  logic [1:0] m_bresp;
  logic [1:0] m_rresp;
  logic [63:0] m_wdata;
  logic [63:0] m_rdata;
  logic [7:0] m_wstrb;

  // DMA: SsDmaTop's AXI master into PF_PCIE's AXI slave (32-bit address, 64-bit data, 4-bit ID;
  // CORES.md "The AXI slave", build 859). The slave's A*SIZE is 2 bits; the DMA issues only 8-byte
  // beats (size 3, 3'b011), which fit, so bit 2 is dropped. The data is _sec: from ss 5 it carries
  // seeds, keys and shared secrets (design 1670, "Secrets and constant time").
  logic s_awvalid;
  logic s_awready;
  logic s_wvalid;
  logic s_wready;
  logic s_wlast;
  logic s_bvalid;
  logic s_bready;
  logic s_arvalid;
  logic s_arready;
  logic s_rvalid;
  logic s_rready;
  logic s_rlast;
  logic [3:0] s_awid;
  logic [3:0] s_bid;
  logic [3:0] s_arid;
  logic [3:0] s_rid;
  logic [31:0] s_awaddr;
  logic [31:0] s_araddr;
  logic [7:0] s_awlen;
  logic [7:0] s_arlen;
  logic [2:0] s_awsize;
  logic [2:0] s_arsize;
  logic [1:0] s_awburst;
  logic [1:0] s_arburst;
  logic [1:0] s_bresp;
  logic [1:0] s_rresp;
  logic [63:0] s_wdata_sec;
  logic [63:0] s_rdata_sec;
  logic [7:0] s_wstrb;

  // SsPcieUser sits between SsDmaTop's H2C and C2H streams. dma_clr is the soft reset, which empties
  // it with the channels.
  ssDmaPkg::eng_t eng;       // ss 7.D: the engine registers; 0 from the loopback
  logic [7:0]     eng_en;
  logic [7:0]     eng_rst;
  logic h2c_tvalid;
  logic h2c_tready;
  logic h2c_tlast;
  logic [63:0] h2c_tdata_sec;
  logic c2h_tvalid;
  logic c2h_tready;
  logic c2h_tlast;
  logic [63:0] c2h_tdata_sec;
  logic dma_clr;
  // ss 6.B: the completion interrupt. SsDmaTop's o_irq -> SsPcieIrq -> the bridge's IMASK_HOST and
  // ISTATUS_HOST over PF_PCIE's APB link, then one TL-clock pulse on PCIE_1_INTERRUPT[0] (CORES.md,
  // "Interrupts"). SsPcieIrq's status goes back to the host in BAR0 LINK[15:8].
  logic        dma_irq;
  logic        pcie_int;
  logic [7:0]  irq_status;
  logic [25:0] apb_paddr;
  logic        apb_psel;
  logic        apb_penable;
  logic        apb_pwrite;
  logic [31:0] apb_pwdata;
  logic [31:0] apb_prdata;
  logic        apb_pready;
  logic        apb_pslverr;

  // LTSSM state for BAR0's LINK register. PF_PCIE drives it on its TL side, so it crosses into the
  // AXI clock through two flops per bit. Bits caught mid-change can read a mix of states for one
  // cycle: LINK is a debug view and never decides anything (design 1670, "Clock domains"). pcie.sdc
  // declares the TL and AXI clocks asynchronous.
  logic [4:0] ltssm;
  logic [4:0] ltssm_meta;
  logic [4:0] ltssm_sync;
  always_ff @(posedge axi_clk, negedge axi_rst_n) begin
    if (!axi_rst_n) begin
      ltssm_meta <= '0;
      ltssm_sync <= '0;
    end else begin
      ltssm_meta <= ltssm;
      ltssm_sync <= ltssm_meta;
    end
  end

  // The endpoint.
  PF_PCIE_C0 u_pcie (
    // Clocks and reset.
    .AXI_CLK(axi_clk),
    .AXI_CLK_STABLE(ccc_lock),
    .PCIE_1_TL_CLK_125MHz(tl_clk),
    .PCIE_1_TX_BIT_CLK(txpll_bit_clk),
    .PCIE_1_TX_PLL_REF_CLK(txpll_ref_to_lane),
    .PCIE_1_TX_PLL_LOCK(txpll_lock),
    .PCIESS_LANE0_CDR_REF_CLK_0(refclk),
    .PCIESS_LANE1_CDR_REF_CLK_0(refclk),
    .PCIESS_LANE2_CDR_REF_CLK_0(refclk),
    .PCIESS_LANE3_CDR_REF_CLK_0(refclk),
    .PCIE_1_PERST_N(i_perst_n),
    // Lane pads.
    .PCIESS_LANE_RXD0_P(i_rxd_p[0]),
    .PCIESS_LANE_RXD0_N(i_rxd_n[0]),
    .PCIESS_LANE_RXD1_P(i_rxd_p[1]),
    .PCIESS_LANE_RXD1_N(i_rxd_n[1]),
    .PCIESS_LANE_RXD2_P(i_rxd_p[2]),
    .PCIESS_LANE_RXD2_N(i_rxd_n[2]),
    .PCIESS_LANE_RXD3_P(i_rxd_p[3]),
    .PCIESS_LANE_RXD3_N(i_rxd_n[3]),
    .PCIESS_LANE_TXD0_P(o_txd_p[0]),
    .PCIESS_LANE_TXD0_N(o_txd_n[0]),
    .PCIESS_LANE_TXD1_P(o_txd_p[1]),
    .PCIESS_LANE_TXD1_N(o_txd_n[1]),
    .PCIESS_LANE_TXD2_P(o_txd_p[2]),
    .PCIESS_LANE_TXD2_N(o_txd_n[2]),
    .PCIESS_LANE_TXD3_P(o_txd_p[3]),
    .PCIESS_LANE_TXD3_N(o_txd_n[3]),
    // ss 6.B: interrupt source 0 is SsPcieIrq's pulse; no error injection from the fabric.
    .PCIE_1_INTERRUPT({7'd0, pcie_int}),
    .PCIE_1_M_RDERR(1'b0),
    .PCIE_1_S_WDERR(1'b0),
    // Status: the LTSSM for LINK; the rest unused.
    .PCIE_1_LTSSM(ltssm),
    .PCIE_1_DLUP_EXIT(),
    .PCIE_1_HOT_RST_EXIT(),
    .PCIE_1_INTERRUPT_OUT(),
    .PCIE_1_M_WDERR(),
    .PCIE_1_S_RDERR(),
    // ss 6.B: the APB link to the bridge registers, on the AXI clock (50-125 MHz, DS50003188K).
    .APB_S_PCLK(axi_clk),
    .APB_S_PRESET_N(axi_rst_n),
    .APB_S_PADDR(apb_paddr),
    .APB_S_PSEL(apb_psel),
    .APB_S_PENABLE(apb_penable),
    .APB_S_PWRITE(apb_pwrite),
    .APB_S_PWDATA(apb_pwdata),
    .APB_S_PRDATA(apb_prdata),
    .APB_S_PREADY(apb_pready),
    .APB_S_PSLVERR(apb_pslverr),
    // BAR0 AXI master.
    .PCIESS_AXI_1_M_AWVALID(m_awvalid),
    .PCIESS_AXI_1_M_AWREADY(m_awready),
    .PCIESS_AXI_1_M_AWID(m_awid),
    .PCIESS_AXI_1_M_AWADDR(m_awaddr),
    .PCIESS_AXI_1_M_AWLEN(m_awlen),
    .PCIESS_AXI_1_M_AWSIZE(m_awsize),
    .PCIESS_AXI_1_M_AWBURST(m_awburst),
    .PCIESS_AXI_1_M_WVALID(m_wvalid),
    .PCIESS_AXI_1_M_WREADY(m_wready),
    .PCIESS_AXI_1_M_WDATA(m_wdata),
    .PCIESS_AXI_1_M_WSTRB(m_wstrb),
    .PCIESS_AXI_1_M_WLAST(m_wlast),
    .PCIESS_AXI_1_M_BVALID(m_bvalid),
    .PCIESS_AXI_1_M_BREADY(m_bready),
    .PCIESS_AXI_1_M_BID(m_bid),
    .PCIESS_AXI_1_M_BRESP(m_bresp),
    .PCIESS_AXI_1_M_ARVALID(m_arvalid),
    .PCIESS_AXI_1_M_ARREADY(m_arready),
    .PCIESS_AXI_1_M_ARID(m_arid),
    .PCIESS_AXI_1_M_ARADDR(m_araddr),
    .PCIESS_AXI_1_M_ARLEN(m_arlen),
    .PCIESS_AXI_1_M_ARSIZE(m_arsize),
    .PCIESS_AXI_1_M_ARBURST(m_arburst),
    .PCIESS_AXI_1_M_RVALID(m_rvalid),
    .PCIESS_AXI_1_M_RREADY(m_rready),
    .PCIESS_AXI_1_M_RID(m_rid),
    .PCIESS_AXI_1_M_RDATA(m_rdata),
    .PCIESS_AXI_1_M_RRESP(m_rresp),
    .PCIESS_AXI_1_M_RLAST(m_rlast),
    // DMA AXI slave.
    .PCIESS_AXI_1_S_AWVALID(s_awvalid),
    .PCIESS_AXI_1_S_AWREADY(s_awready),
    .PCIESS_AXI_1_S_AWID(s_awid),
    .PCIESS_AXI_1_S_AWADDR(s_awaddr),
    .PCIESS_AXI_1_S_AWLEN(s_awlen),
    .PCIESS_AXI_1_S_AWSIZE(s_awsize[1:0]),
    .PCIESS_AXI_1_S_AWBURST(s_awburst),
    .PCIESS_AXI_1_S_WVALID(s_wvalid),
    .PCIESS_AXI_1_S_WREADY(s_wready),
    .PCIESS_AXI_1_S_WDATA(s_wdata_sec),
    .PCIESS_AXI_1_S_WSTRB(s_wstrb),
    .PCIESS_AXI_1_S_WLAST(s_wlast),
    .PCIESS_AXI_1_S_BVALID(s_bvalid),
    .PCIESS_AXI_1_S_BREADY(s_bready),
    .PCIESS_AXI_1_S_BID(s_bid),
    .PCIESS_AXI_1_S_BRESP(s_bresp),
    .PCIESS_AXI_1_S_ARVALID(s_arvalid),
    .PCIESS_AXI_1_S_ARREADY(s_arready),
    .PCIESS_AXI_1_S_ARID(s_arid),
    .PCIESS_AXI_1_S_ARADDR(s_araddr),
    .PCIESS_AXI_1_S_ARLEN(s_arlen),
    .PCIESS_AXI_1_S_ARSIZE(s_arsize[1:0]),
    .PCIESS_AXI_1_S_ARBURST(s_arburst),
    .PCIESS_AXI_1_S_RVALID(s_rvalid),
    .PCIESS_AXI_1_S_RREADY(s_rready),
    .PCIESS_AXI_1_S_RID(s_rid),
    .PCIESS_AXI_1_S_RDATA(s_rdata_sec),
    .PCIESS_AXI_1_S_RRESP(s_rresp),
    .PCIESS_AXI_1_S_RLAST(s_rlast)
  );

  // The DMA: BAR0 registers, both channels and the AXI mux (rtl/dma, plan 4.A).
  SsDmaTop #(
    .BAR_ADDR_W(32),
    .BAR_ID_W(4),
    .DMA_ADDR_W(32),
    .DMA_ID_W(4)
  ) u_dma (
    .i_clk(axi_clk),
    .i_rst_n(axi_rst_n),
    .i_link(ltssm_sync),
    .i_irq_hw(irq_status),
    .i_s_awvalid(m_awvalid),
    .o_s_awready(m_awready),
    .i_s_awid(m_awid),
    .i_s_awaddr(m_awaddr),
    .i_s_awlen(m_awlen),
    .i_s_awsize({1'b0, m_awsize}),
    .i_s_awburst(m_awburst),
    .i_s_wvalid(m_wvalid),
    .o_s_wready(m_wready),
    .i_s_wdata(m_wdata),
    .i_s_wstrb(m_wstrb),
    .i_s_wlast(m_wlast),
    .o_s_bvalid(m_bvalid),
    .i_s_bready(m_bready),
    .o_s_bid(m_bid),
    .o_s_bresp(m_bresp),
    .i_s_arvalid(m_arvalid),
    .o_s_arready(m_arready),
    .i_s_arid(m_arid),
    .i_s_araddr(m_araddr),
    .i_s_arlen(m_arlen),
    .i_s_arsize({1'b0, m_arsize}),
    .i_s_arburst(m_arburst),
    .o_s_rvalid(m_rvalid),
    .i_s_rready(m_rready),
    .o_s_rid(m_rid),
    .o_s_rdata(m_rdata),
    .o_s_rresp(m_rresp),
    .o_s_rlast(m_rlast),
    .o_m_arvalid(s_arvalid),
    .i_m_arready(s_arready),
    .o_m_arid(s_arid),
    .o_m_araddr(s_araddr),
    .o_m_arlen(s_arlen),
    .o_m_arsize(s_arsize),
    .o_m_arburst(s_arburst),
    .i_m_rvalid(s_rvalid),
    .o_m_rready(s_rready),
    .i_m_rid(s_rid),
    .i_m_rdata_sec(s_rdata_sec),
    .i_m_rresp(s_rresp),
    .i_m_rlast(s_rlast),
    .o_m_awvalid(s_awvalid),
    .i_m_awready(s_awready),
    .o_m_awid(s_awid),
    .o_m_awaddr(s_awaddr),
    .o_m_awlen(s_awlen),
    .o_m_awsize(s_awsize),
    .o_m_awburst(s_awburst),
    .o_m_wvalid(s_wvalid),
    .i_m_wready(s_wready),
    .o_m_wdata_sec(s_wdata_sec),
    .o_m_wstrb(s_wstrb),
    .o_m_wlast(s_wlast),
    .i_m_bvalid(s_bvalid),
    .o_m_bready(s_bready),
    .i_m_bid(s_bid),
    .i_m_bresp(s_bresp),
    .o_h2c_tvalid(h2c_tvalid),
    .i_h2c_tready(h2c_tready),
    .o_h2c_tdata_sec(h2c_tdata_sec),
    .o_h2c_tlast(h2c_tlast),
    .i_c2h_tvalid(c2h_tvalid),
    .o_c2h_tready(c2h_tready),
    .i_c2h_tdata_sec(c2h_tdata_sec),
    .i_c2h_tlast(c2h_tlast),
    .o_clr(dma_clr),
    .i_eng(eng),
    .o_eng_en(eng_en),
    .o_eng_rst(eng_rst),
    .o_irq(dma_irq)
  );

  // What the card does with the streams: this App's SsPcieUser (SsPcieUser.sv here is the loopback;
  // fpga/mlkem-image has the ML-KEM engine's). dma_clr is the soft reset.
  SsPcieUser u_user (
    .i_clk(axi_clk),
    .i_rst_n(axi_rst_n),
    .i_clr(dma_clr),
    .i_tvalid(h2c_tvalid),
    .o_tready(h2c_tready),
    .i_tdata_sec(h2c_tdata_sec),
    .i_tlast(h2c_tlast),
    .o_tvalid(c2h_tvalid),
    .i_tready(c2h_tready),
    .o_tdata_sec(c2h_tdata_sec),
    .o_tlast(c2h_tlast),
    .i_eng_en(eng_en),
    .i_eng_rst(eng_rst),
    .o_eng(eng)
  );

  // ss 6.B: o_irq to an MSI (SsPcieIrq.sv).
  SsPcieIrq u_irq (
    .i_clk(axi_clk),
    .i_rst_n(axi_rst_n),
    .i_init_done(pcie_init_done),
    .i_irq(dma_irq),
    .o_paddr(apb_paddr),
    .o_psel(apb_psel),
    .o_penable(apb_penable),
    .o_pwrite(apb_pwrite),
    .o_pwdata(apb_pwdata),
    .i_prdata(apb_prdata),
    .i_pready(apb_pready),
    .i_pslverr(apb_pslverr),
    .i_tl_clk(tl_clk),
    .o_interrupt(pcie_int),
    .o_status(irq_status)
  );
endmodule
`default_nettype wire
