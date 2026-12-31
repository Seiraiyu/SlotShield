// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_dma_twin: one complete copy of the ss 4 DMA under test (plan 4.A): SsDmaTop, the loopback
// (SsDmaLeakyLoop, which is SsDmaLoop while leak is low), a host memory model, and the AXI4 checks
// on both ports plus the DMA's own invariants. ss_dma_tb builds two of them, drives both BAR0 ports
// identically, gives their memories identical descriptors and different payloads, and compares
// o_ctrl, every public control signal, on every cycle (design 1670, "Secrets and constant time").
`include "ss_tb_defs.svh"
module ss_dma_twin #(
  parameter int unsigned LOOP_DEPTH = 64,
  parameter int unsigned LOOP_AW    = 6
) (
  input  logic         clk,
  input  logic         rst_n,
  input  logic         leak,
  input  logic [4:0]   link,
  input  logic [7:0]   irq_hw,    // SsDmaTop's i_irq_hw (ss 6.B): the shell's status, LINK[15:8]
  input  logic         s_awvalid,
  output logic         s_awready,
  input  logic [3:0]   s_awid,
  input  logic [31:0]  s_awaddr,
  input  logic [7:0]   s_awlen,
  input  logic [2:0]   s_awsize,
  input  logic [1:0]   s_awburst,
  input  logic         s_wvalid,
  output logic         s_wready,
  input  logic [63:0]  s_wdata,
  input  logic [7:0]   s_wstrb,
  input  logic         s_wlast,
  output logic         s_bvalid,
  input  logic         s_bready,
  output logic [3:0]   s_bid,
  output logic [1:0]   s_bresp,
  input  logic         s_arvalid,
  output logic         s_arready,
  input  logic [3:0]   s_arid,
  input  logic [31:0]  s_araddr,
  input  logic [7:0]   s_arlen,
  input  logic [2:0]   s_arsize,
  input  logic [1:0]   s_arburst,
  output logic         s_rvalid,
  input  logic         s_rready,
  output logic [3:0]   s_rid,
  output logic [63:0]  s_rdata,
  output logic [1:0]   s_rresp,
  output logic         s_rlast,
  output logic [255:0] o_ctrl
);
  logic        m_arvalid, m_arready, m_rvalid, m_rready, m_rlast;
  logic        m_awvalid, m_awready, m_wvalid, m_wready, m_wlast, m_bvalid, m_bready;
  logic [3:0]  m_arid, m_rid, m_awid, m_bid;
  logic [31:0] m_araddr, m_awaddr;
  logic [7:0]  m_arlen, m_awlen, m_wstrb;
  logic [2:0]  m_arsize, m_awsize;
  logic [1:0]  m_arburst, m_awburst, m_rresp, m_bresp;
  logic [63:0] m_rdata, m_wdata;
  logic        h_tvalid, h_tready, h_tlast, c_tvalid, c_tready, c_tlast, clr;
  logic [63:0] h_tdata, c_tdata;
  logic        irq;               // SsDmaTop's o_irq (ss 6.B)

  // ss 7.D: what a cluster of six engines might report, each field with its own value, for dma-regs. The
  // cycles in which each bit of o_eng_rst was high are counted.
  localparam ssDmaPkg::eng_t ENG = '{count: 4'd6, busy: 8'h2A, off: 8'h11, faults: 64'h0000_0605_0403_0201,
      jobs: {32'h0, 32'h0, 32'h5000_0005, 32'h4000_0004, 32'h3000_0003, 32'h2000_0002, 32'h1000_0001, 32'h0000_00AA}};
  logic [7:0]  eng_en, eng_rst;
  int unsigned n_eng_rst [8];
  always @(posedge clk) begin
    for (int i = 0; i < 8; i++) begin
      if (!rst_n) n_eng_rst[i] <= 0;
      else if (eng_rst[i]) n_eng_rst[i] <= n_eng_rst[i] + 1;
    end
  end

  SsDmaTop u_dut (
    .i_clk(clk), .i_rst_n(rst_n), .i_link(link), .i_irq_hw(irq_hw),
    .i_s_awvalid(s_awvalid), .o_s_awready(s_awready), .i_s_awid(s_awid), .i_s_awaddr(s_awaddr),
    .i_s_awlen(s_awlen), .i_s_awsize(s_awsize), .i_s_awburst(s_awburst),
    .i_s_wvalid(s_wvalid), .o_s_wready(s_wready), .i_s_wdata(s_wdata), .i_s_wstrb(s_wstrb), .i_s_wlast(s_wlast),
    .o_s_bvalid(s_bvalid), .i_s_bready(s_bready), .o_s_bid(s_bid), .o_s_bresp(s_bresp),
    .i_s_arvalid(s_arvalid), .o_s_arready(s_arready), .i_s_arid(s_arid), .i_s_araddr(s_araddr),
    .i_s_arlen(s_arlen), .i_s_arsize(s_arsize), .i_s_arburst(s_arburst),
    .o_s_rvalid(s_rvalid), .i_s_rready(s_rready), .o_s_rid(s_rid), .o_s_rdata(s_rdata),
    .o_s_rresp(s_rresp), .o_s_rlast(s_rlast),
    .o_m_arvalid(m_arvalid), .i_m_arready(m_arready), .o_m_arid(m_arid), .o_m_araddr(m_araddr),
    .o_m_arlen(m_arlen), .o_m_arsize(m_arsize), .o_m_arburst(m_arburst),
    .i_m_rvalid(m_rvalid), .o_m_rready(m_rready), .i_m_rid(m_rid), .i_m_rdata_sec(m_rdata),
    .i_m_rresp(m_rresp), .i_m_rlast(m_rlast),
    .o_m_awvalid(m_awvalid), .i_m_awready(m_awready), .o_m_awid(m_awid), .o_m_awaddr(m_awaddr),
    .o_m_awlen(m_awlen), .o_m_awsize(m_awsize), .o_m_awburst(m_awburst),
    .o_m_wvalid(m_wvalid), .i_m_wready(m_wready), .o_m_wdata_sec(m_wdata), .o_m_wstrb(m_wstrb),
    .o_m_wlast(m_wlast),
    .i_m_bvalid(m_bvalid), .o_m_bready(m_bready), .i_m_bid(m_bid), .i_m_bresp(m_bresp),
    .o_h2c_tvalid(h_tvalid), .i_h2c_tready(h_tready), .o_h2c_tdata_sec(h_tdata), .o_h2c_tlast(h_tlast),
    .i_c2h_tvalid(c_tvalid), .o_c2h_tready(c_tready), .i_c2h_tdata_sec(c_tdata), .i_c2h_tlast(c_tlast),
    .o_clr(clr), .i_eng(ENG), .o_eng_en(eng_en), .o_eng_rst(eng_rst), .o_irq(irq)
  );

  SsDmaLeakyLoop #(.DEPTH(LOOP_DEPTH), .AW(LOOP_AW)) u_loop (
    .i_clk(clk), .i_rst_n(rst_n), .i_clr(clr), .i_leak(leak),
    .i_tvalid(h_tvalid), .o_tready(h_tready), .i_tdata_sec(h_tdata), .i_tlast(h_tlast),
    .o_tvalid(c_tvalid), .i_tready(c_tready), .o_tdata_sec(c_tdata), .o_tlast(c_tlast)
  );

  ss_dma_host_mem u_mem (
    .clk(clk), .rst_n(rst_n),
    .arvalid(m_arvalid), .arready(m_arready), .arid(m_arid), .araddr(m_araddr), .arlen(m_arlen),
    .arsize(m_arsize), .arburst(m_arburst),
    .rvalid(m_rvalid), .rready(m_rready), .rid(m_rid), .rdata(m_rdata), .rresp(m_rresp), .rlast(m_rlast),
    .awvalid(m_awvalid), .awready(m_awready), .awid(m_awid), .awaddr(m_awaddr), .awlen(m_awlen),
    .awsize(m_awsize), .awburst(m_awburst),
    .wvalid(m_wvalid), .wready(m_wready), .wdata(m_wdata), .wstrb(m_wstrb), .wlast(m_wlast),
    .bvalid(m_bvalid), .bready(m_bready), .bid(m_bid), .bresp(m_bresp)
  );

  // The DMA port: 32-beat INCR bursts of 8 bytes, at most 6 reads in flight (H2C's 4 and one
  // descriptor batch per channel).
  ss_axi4_sva #(.MAX_BEATS(32), .MAX_RD_OUT(6), .SIZE8_INCR(1'b1)) u_sva_dma (
    .clk(clk), .rst_n(rst_n),
    .awvalid(m_awvalid), .awready(m_awready), .awid(m_awid), .awaddr(m_awaddr), .awlen(m_awlen),
    .awsize(m_awsize), .awburst(m_awburst),
    .wvalid(m_wvalid), .wready(m_wready), .wdata(m_wdata), .wstrb(m_wstrb), .wlast(m_wlast),
    .bvalid(m_bvalid), .bready(m_bready), .bid(m_bid), .bresp(m_bresp),
    .arvalid(m_arvalid), .arready(m_arready), .arid(m_arid), .araddr(m_araddr), .arlen(m_arlen),
    .arsize(m_arsize), .arburst(m_arburst),
    .rvalid(m_rvalid), .rready(m_rready), .rid(m_rid), .rdata(m_rdata), .rresp(m_rresp), .rlast(m_rlast)
  );

  // BAR0: one burst at a time; the bench uses FIXED bursts too.
  ss_axi4_sva #(.MAX_BEATS(256), .MAX_RD_OUT(1), .SIZE8_INCR(1'b0)) u_sva_bar (
    .clk(clk), .rst_n(rst_n),
    .awvalid(s_awvalid), .awready(s_awready), .awid(s_awid), .awaddr(s_awaddr), .awlen(s_awlen),
    .awsize(s_awsize), .awburst(s_awburst),
    .wvalid(s_wvalid), .wready(s_wready), .wdata(s_wdata), .wstrb(s_wstrb), .wlast(s_wlast),
    .bvalid(s_bvalid), .bready(s_bready), .bid(s_bid), .bresp(s_bresp),
    .arvalid(s_arvalid), .arready(s_arready), .arid(s_arid), .araddr(s_araddr), .arlen(s_arlen),
    .arsize(s_arsize), .arburst(s_arburst),
    .rvalid(s_rvalid), .rready(s_rready), .rid(s_rid), .rdata(s_rdata), .rresp(s_rresp), .rlast(s_rlast)
  );

  // The streams hold their beat until taken, except across a soft reset: o_clr clears both ends of
  // each stream (the channels' FIFOs, the loopback, and from ss 5 the engine, which gets o_clr too),
  // so a beat waiting when clr is high is dropped by design.
  a_h2c_stable: assert property (@(posedge clk) disable iff (!rst_n)
    (h_tvalid && !h_tready && !clr) |=> (h_tvalid && $stable({h_tdata, h_tlast})))
    else begin $error("H2C stream changed while waiting"); `SS_CHECK(0, "H2C stream stability") end
  a_c2h_stable: assert property (@(posedge clk) disable iff (!rst_n)
    (c_tvalid && !c_tready && !clr) |=> (c_tvalid && $stable({c_tdata, c_tlast})))
    else begin $error("C2H stream changed while waiting"); `SS_CHECK(0, "C2H stream stability") end
  // The other half of that exemption: a clear really does empty both streams, so nothing waiting at
  // the clear survives it.
  a_clr_empties: assert property (@(posedge clk) disable iff (!rst_n)
    clr |=> (!h_tvalid && !c_tvalid))
    else begin $error("a stream still valid after soft reset"); `SS_CHECK(0, "soft reset empties the streams") end
  // The DMA's own invariants (design 1670, "Testing approach"): no read data without credit, and
  // HEAD never passes TAIL. The host recycles a slot when it sees DONE (design 1670, "Completion is in
  // place"), and DONE lands in memory before its B response, which is when HEAD advances. So the host may
  // be further than the ring ahead of HEAD, by at most one slot per status write that still waits for
  // its B. h_st_out and c_st_out count those at the port, by write ID; when there are none,
  // TAIL - HEAD <= size. HEAD past TAIL wraps to ~2^16 and always fails.
  // Two named counters are a workaround: an assertion that reads an element of a fixed-size array
  // doesn't build on RyuSim (https://github.com/Seiraiyu/RyuSimAlt/issues/1079). David decided on
  // 2026-12-30 to allow it; the check is the same as with one array of two.
  int unsigned h_st_out;           // status writes accepted, B not yet taken
  int unsigned c_st_out;
  bit          h_st_kind [$];      // per write ID, oldest first: is it a status write?
  bit          c_st_kind [$];
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      h_st_out = 0;
      c_st_out = 0;
      h_st_kind.delete();
      c_st_kind.delete();
    end else begin
      if (m_awvalid && m_awready) begin
        bit st;
        st = u_mem.is_ring(m_awaddr);
        if (m_awid[0]) begin
          c_st_kind.push_back(st);
          if (st) c_st_out++;
        end else begin
          h_st_kind.push_back(st);
          if (st) h_st_out++;
        end
      end
      if (m_bvalid && m_bready) begin
        if (m_bid[0]) begin
          if (c_st_kind.pop_front()) c_st_out--;
        end else begin
          if (h_st_kind.pop_front()) h_st_out--;
        end
      end
    end
  end
  a_credit: assert property (@(posedge clk) disable iff (!rst_n)
    u_dut.u_h2c.beat |-> u_dut.u_h2c.buf_ready)
    else begin $error("H2C read beat with no buffer room"); `SS_CHECK(0, "H2C read credit") end
  a_h_head: assert property (@(posedge clk) disable iff (!rst_n)
    16'(u_dut.h_tail - u_dut.h_head)
      <= (16'd1 << u_dut.h_ring_log2) + 16'(h_st_out))
    else begin $error("H2C HEAD passed TAIL"); `SS_CHECK(0, "H2C head/tail") end
  a_c_head: assert property (@(posedge clk) disable iff (!rst_n)
    16'(u_dut.c_tail - u_dut.c_head)
      <= (16'd1 << u_dut.c_ring_log2) + 16'(c_st_out))
    else begin $error("C2H HEAD passed TAIL"); `SS_CHECK(0, "C2H head/tail") end

  // Soft reset (design 1670; plan 4.A decision 6: "no AXI response can arrive for a request the reset
  // forgot"): o_clr may pulse only when the DMA port is idle. Nothing valid on AR, AW or W; no read
  // burst, write response or W beat owed; neither of the mux's grant locks held. Counted at the port.
  int unsigned rd_out, wr_out, w_owed;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rd_out <= 0;
      wr_out <= 0;
      w_owed <= 0;
    end else begin
      rd_out <= rd_out + ((m_arvalid && m_arready) ? 1 : 0) - ((m_rvalid && m_rready && m_rlast) ? 1 : 0);
      wr_out <= wr_out + ((m_awvalid && m_awready) ? 1 : 0) - ((m_bvalid && m_bready) ? 1 : 0);
      w_owed <= w_owed + ((m_awvalid && m_awready) ? 1 : 0) - ((m_wvalid && m_wready && m_wlast) ? 1 : 0);
    end
  end
  a_clr_quiet: assert property (@(posedge clk) disable iff (!rst_n)
    clr |-> (!m_arvalid && !m_awvalid && !m_wvalid && (rd_out == 0) && (wr_out == 0) && (w_owed == 0)
             && !u_dut.u_mux.ar_lock_q && !u_dut.u_mux.w_lock_q))
    else begin
      $error("soft reset with the DMA port busy");
      `SS_CHECK(0, "soft reset only when the DMA port is idle")
      // Fail now: after a clear with the port busy, the next soft reset can hang, and the run would
      // otherwise sit until the watchdog (2.5M cycles, about an hour).
      ss_tb_pkg::tb_fail("soft reset with the DMA port busy");
    end

  // ss 6.B (design 1765, "When the card fires"): with IRQ_HOLD 0, o_irq is high for one cycle exactly
  // on each rising edge of |(IRQ_PEND & IRQ_EN), and never two cycles running. With IRQ_HOLD set (v4,
  // ss 7.C) an edge inside the hold-off is owed: irq_m below is the rule written a second way, from
  // cycle numbers instead of the RTL's counters. The registers are named through the
  // hierarchy because they are the property's definition; dma-irq checks them from BAR0.
  logic irq_lvl;
  logic irq_lvl_q;
  logic irq_m;                     // what o_irq must be
  bit   irq_owed = 1'b0;
  longint unsigned irq_t = 0;      // now
  longint unsigned irq_next = 0;   // the first cycle the next interrupt may go
  assign irq_lvl = |(u_dut.u_regs.irq_pend_q & u_dut.u_regs.irq_en_q);
  assign irq_m   = irq_lvl && (!irq_lvl_q || irq_owed) && (irq_t >= irq_next);
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      irq_lvl_q <= 1'b0;
      irq_owed  <= 1'b0;
      irq_next  <= 0;
      irq_t     <= 0;
    end else begin
      irq_t     <= irq_t + 1;
      irq_lvl_q <= irq_lvl;
      irq_owed  <= irq_lvl && (!irq_lvl_q || irq_owed) && !irq_m;
      if (clr) irq_next <= 0;
      else if (irq_m) irq_next <= irq_t + 1 + 64'(u_dut.u_regs.irq_hold_q) * 100;
    end
  end
  a_irq_edge: assert property (@(posedge clk) disable iff (!rst_n) irq == irq_m)
    else begin $error("o_irq is not on the rising edge of IRQ_PEND & IRQ_EN, or not held off"); `SS_CHECK(0, "o_irq on the edge only") end
  a_irq_pulse: assert property (@(posedge clk) disable iff (!rst_n) irq |=> !irq)
    else begin $error("o_irq high two cycles running"); `SS_CHECK(0, "o_irq is one cycle") end

  // Every public control signal, for the lockstep comparison. Payload (RDATA on the DMA port, WDATA,
  // TDATA) is left out; everything else is in.
  assign o_ctrl = 256'({
    m_arvalid, m_arready, m_arid, m_araddr, m_arlen, m_rvalid, m_rready, m_rid, m_rresp, m_rlast,
    m_awvalid, m_awready, m_awid, m_awaddr, m_awlen, m_wvalid, m_wready, m_wlast, m_wstrb,
    m_bvalid, m_bready, m_bid, m_bresp,
    s_awready, s_wready, s_bvalid, s_arready, s_rvalid, s_rlast, s_rdata,
    h_tvalid, h_tready, h_tlast, c_tvalid, c_tready, c_tlast, clr, irq
  });
endmodule
