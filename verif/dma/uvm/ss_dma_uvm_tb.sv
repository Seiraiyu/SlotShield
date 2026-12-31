// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_dma_uvm_tb: the UVM bench top for the ss 4 DMA (design 1670, "Testing approach"; plan 4.A Tasks
// 14-16). Like ss_dma_tb it builds two ss_dma_twin copies (each: SsDmaTop, the loopback, an
// ss_dma_host_mem and ss_axi4_sva on both ports) and compares every public control signal on every
// cycle (NONINTERFERENCE). BAR0 is one ss_axi_if, driven by the env's master agent into both twins
// and answered by twin A; twin B's answers are in the comparison. A second ss_axi_if carries twin
// A's DMA port to the env's passive agent. The memory class below is the env's only way into the
// twins' memory models. Pick the test with +UVM_TESTNAME= (ss_dma_uvm_pkg).
// Plusargs: +seed=, +twin=0 (twin B held in reset, no comparison), +leak=1 (SsDmaLeakyLoop leaks:
// neg-dma-uvm-leak), +corrupt=1 (twin A's memory flips one read bit: neg-dma-uvm-corrupt),
// +irq_hw=<hex> (i_irq_hw, dma-irq).
`include "uvm_macros.svh"

module ss_dma_uvm_tb;
  import uvm_pkg::*;
  import ss_dma_uvm_pkg::*;

  logic clk   = 1'b0;
  logic rst_n = 1'b0;
  always #5 clk = ~clk;
  bit   twin  = 1'b1;
  bit   leak  = 1'b0;
  logic rst_b;
  assign rst_b = rst_n && twin;

  ss_axi_if bar_if (.clk(clk), .rst_n(rst_n));
  ss_axi_if dma_if (.clk(clk), .rst_n(rst_n));

  logic [4:0]   link = 5'h11;
  logic [7:0]   irq_hw = 8'h00;  // SsDmaTop's i_irq_hw (ss 6.B); +irq_hw=<hex> sets it (dma-irq)
  logic         b_awready, b_wready, b_bvalid, b_arready, b_rvalid, b_rlast;
  logic [3:0]   b_bid, b_rid;
  logic [1:0]   b_bresp, b_rresp;
  logic [63:0]  b_rdata;
  logic [255:0] a_ctrl, b_ctrl;

  ss_dma_twin u_a (
    .clk(clk), .rst_n(rst_n), .leak(leak), .link(link), .irq_hw(irq_hw),
    .s_awvalid(bar_if.awvalid), .s_awready(bar_if.awready), .s_awid(bar_if.awid), .s_awaddr(bar_if.awaddr),
    .s_awlen(bar_if.awlen), .s_awsize(bar_if.awsize), .s_awburst(bar_if.awburst),
    .s_wvalid(bar_if.wvalid), .s_wready(bar_if.wready), .s_wdata(bar_if.wdata), .s_wstrb(bar_if.wstrb),
    .s_wlast(bar_if.wlast), .s_bvalid(bar_if.bvalid), .s_bready(bar_if.bready), .s_bid(bar_if.bid),
    .s_bresp(bar_if.bresp), .s_arvalid(bar_if.arvalid), .s_arready(bar_if.arready), .s_arid(bar_if.arid),
    .s_araddr(bar_if.araddr), .s_arlen(bar_if.arlen), .s_arsize(bar_if.arsize), .s_arburst(bar_if.arburst),
    .s_rvalid(bar_if.rvalid), .s_rready(bar_if.rready), .s_rid(bar_if.rid), .s_rdata(bar_if.rdata),
    .s_rresp(bar_if.rresp), .s_rlast(bar_if.rlast), .o_ctrl(a_ctrl)
  );
  ss_dma_twin u_b (
    .clk(clk), .rst_n(rst_b), .leak(leak), .link(link), .irq_hw(irq_hw),
    .s_awvalid(bar_if.awvalid), .s_awready(b_awready), .s_awid(bar_if.awid), .s_awaddr(bar_if.awaddr),
    .s_awlen(bar_if.awlen), .s_awsize(bar_if.awsize), .s_awburst(bar_if.awburst),
    .s_wvalid(bar_if.wvalid), .s_wready(b_wready), .s_wdata(bar_if.wdata), .s_wstrb(bar_if.wstrb),
    .s_wlast(bar_if.wlast), .s_bvalid(b_bvalid), .s_bready(bar_if.bready), .s_bid(b_bid),
    .s_bresp(b_bresp), .s_arvalid(bar_if.arvalid), .s_arready(b_arready), .s_arid(bar_if.arid),
    .s_araddr(bar_if.araddr), .s_arlen(bar_if.arlen), .s_arsize(bar_if.arsize), .s_arburst(bar_if.arburst),
    .s_rvalid(b_rvalid), .s_rready(bar_if.rready), .s_rid(b_rid), .s_rdata(b_rdata),
    .s_rresp(b_rresp), .s_rlast(b_rlast), .o_ctrl(b_ctrl)
  );

  // Twin A's DMA port, for the env's passive agent.
  assign dma_if.arvalid = u_a.m_arvalid;
  assign dma_if.arready = u_a.m_arready;
  assign dma_if.arid    = u_a.m_arid;
  assign dma_if.araddr  = u_a.m_araddr;
  assign dma_if.arlen   = u_a.m_arlen;
  assign dma_if.arsize  = u_a.m_arsize;
  assign dma_if.arburst = u_a.m_arburst;
  assign dma_if.rvalid  = u_a.m_rvalid;
  assign dma_if.rready  = u_a.m_rready;
  assign dma_if.rid     = u_a.m_rid;
  assign dma_if.rdata   = u_a.m_rdata;
  assign dma_if.rresp   = u_a.m_rresp;
  assign dma_if.rlast   = u_a.m_rlast;
  assign dma_if.awvalid = u_a.m_awvalid;
  assign dma_if.awready = u_a.m_awready;
  assign dma_if.awid    = u_a.m_awid;
  assign dma_if.awaddr  = u_a.m_awaddr;
  assign dma_if.awlen   = u_a.m_awlen;
  assign dma_if.awsize  = u_a.m_awsize;
  assign dma_if.awburst = u_a.m_awburst;
  assign dma_if.wvalid  = u_a.m_wvalid;
  assign dma_if.wready  = u_a.m_wready;
  assign dma_if.wdata   = u_a.m_wdata;
  assign dma_if.wstrb   = u_a.m_wstrb;
  assign dma_if.wlast   = u_a.m_wlast;
  assign dma_if.bvalid  = u_a.m_bvalid;
  assign dma_if.bready  = u_a.m_bready;
  assign dma_if.bid     = u_a.m_bid;
  assign dma_if.bresp   = u_a.m_bresp;

  // A hard stop past the UVM phase timeout (2.5M cycles).
  ss_tb_watchdog #(.MAX_CYCLES(3_000_000)) u_wd (.i_clk(clk));

  // The lockstep comparison, as ss_dma_tb's, counting the cycles it compared.
  longint unsigned n_cmp = 0;
  always @(posedge clk) begin
    if (rst_b) begin
      n_cmp <= n_cmp + 1;
      if (a_ctrl !== b_ctrl)
        ss_tb_pkg::tb_fail($sformatf("NONINTERFERENCE: control differs at %0t: %h vs %h", $time, a_ctrl, b_ctrl));
    end
  end

  function automatic bit f_twin();
    return twin;
  endfunction

  function automatic longint unsigned f_n_cmp();
    return n_cmp;
  endfunction

  // ss 6.B: twin A's o_irq pulses, for dma-irq through ss_dma_mem_api.irq_count().
  longint unsigned n_irq = 0;
  always @(posedge clk) begin
    if (rst_n && u_a.irq) n_irq <= n_irq + 1;
  end

  // ss 7.C: a C2H burst whose data stops half way, which nothing in the DMA can cause: C2H starts a
  // burst only with its beats in hand. It stands for the fault nobody thought of, so the bench has to
  // make it: from beat 16 of a 32-beat burst on, C2H sees its FIFO empty. In both twins alike.
  bit starve_on = 1'b0;
  bit dry       = 1'b0;
  bit late      = 1'b0;      // the data comes back in the cycle C2H gives up
  bit back      = 1'b0;      // it has
  int unsigned n_back = 0;
  int unsigned n_late = 0;   // that cycle met with WVALID high and WREADY low
  function automatic void f_hold_w(bit on);
    u_a.u_mem.set_hold_w(on);
    u_b.u_mem.set_hold_w(on);
  endfunction
  always @(negedge clk) begin
    if (starve_on && !dry && (u_a.u_dut.u_c2h.state == u_a.u_dut.u_c2h.S_DW) && (u_a.u_dut.u_c2h.wleft_q == 6'd16)) begin
      dry = 1'b1;
      force u_a.u_dut.u_c2h.fifo_valid = 1'b0;
      force u_b.u_dut.u_c2h.fifo_valid = 1'b0;
    end else if (!starve_on && dry) begin
      dry    = 1'b0;
      back   = 1'b0;
      f_hold_w(1'b0);
      release u_a.u_dut.u_c2h.fifo_valid;
      release u_b.u_dut.u_c2h.fifo_valid;
    end else if (late && dry && !back) begin
      // WREADY is low from the cycle before C2H gives up until 4 cycles after, and the data is back in
      // that cycle. So C2H raises WVALID on a real beat that isn't taken, and must hold it (AXI4 A3.2.1).
      if (u_a.u_dut.u_c2h.dry_q == 11'(u_a.u_dut.u_c2h.STARVE - 2)) f_hold_w(1'b1);
      if (u_a.u_dut.u_c2h.dry_q == 11'(u_a.u_dut.u_c2h.STARVE)) begin
        back   = 1'b1;
        n_back = 0;
        release u_a.u_dut.u_c2h.fifo_valid;
        release u_b.u_dut.u_c2h.fifo_valid;
      end
    end else if (back && (n_back < 4)) begin
      n_back++;
      if (n_back == 4) f_hold_w(1'b0);
    end
  end
  always @(posedge clk) begin
    if (rst_n && (u_a.u_dut.u_c2h.dry_q == 11'(u_a.u_dut.u_c2h.STARVE)) && u_a.m_wvalid && !u_a.m_wready) n_late++;
  end

  function automatic void f_starve(bit on, bit is_late);
    starve_on = on;
    late      = is_late;
  endfunction

  function automatic int unsigned f_n_late();
    return n_late;
  endfunction

  function automatic longint unsigned f_n_irq();
    return n_irq;
  endfunction

  // The env's way into the twins' memory models (decision 18): declared here so it may name them.
  class ss_dma_mem_impl extends ss_dma_mem_api;
    function new(string name = "ss_dma_mem_impl");
      super.new(name);
    endfunction
    virtual function void wr64(bit b, longint unsigned a, logic [63:0] d);
      if (b) u_b.u_mem.wr64(a, d);
      else u_a.u_mem.wr64(a, d);
    endfunction
    virtual function logic [63:0] rd64(bit b, longint unsigned a);
      if (b) return u_b.u_mem.rd64(a);
      return u_a.u_mem.rd64(a);
    endfunction
    virtual function void allow(longint unsigned lo, longint unsigned bytes);
      u_a.u_mem.allow(lo, bytes);
      u_b.u_mem.allow(lo, bytes);
    endfunction
    virtual function void set_ring(bit c2h, longint unsigned lo, longint unsigned bytes);
      u_a.u_mem.set_ring(c2h, lo, bytes);
      u_b.u_mem.set_ring(c2h, lo, bytes);
    endfunction
    virtual function void set_err(longint unsigned a, bit rd, bit wr);
      u_a.u_mem.set_err(a, rd, wr);
      u_b.u_mem.set_err(a, rd, wr);
    endfunction
    virtual function void clear_err();
      u_a.u_mem.clear_err();
      u_b.u_mem.clear_err();
    endfunction
    virtual function void set_timing(int unsigned stall_pct, int unsigned lat_max);
      u_a.u_mem.set_timing(stall_pct, lat_max);
      u_b.u_mem.set_timing(stall_pct, lat_max);
    endfunction
    virtual function void set_port(int unsigned lat, int unsigned reads);
      u_a.u_mem.set_port(lat, reads);
      u_b.u_mem.set_port(lat, reads);
    endfunction
    virtual function void starve(bit on);
      f_starve(on, 1'b0);
    endfunction
    virtual function void starve_late();
      f_starve(1'b1, 1'b1);
    endfunction
    virtual function int unsigned starve_late_hits();
      return f_n_late();
    endfunction
    virtual function bit twin_on();
      return f_twin();
    endfunction
    virtual function longint unsigned lockstep_cycles();
      return f_n_cmp();
    endfunction

    virtual function longint unsigned irq_count();
      return f_n_irq();
    endfunction
    virtual function int unsigned eng_rst_count(int unsigned k);
      return u_a.n_eng_rst[k];
    endfunction
  endclass

  initial begin
    repeat (4) @(negedge clk);
    rst_n = 1'b1;
  end

  initial begin
    ss_dma_mem_impl impl;
    string          test;
    int unsigned    v;
    if (!$value$plusargs("UVM_TESTNAME=%s", test)) test = "none";
    ss_tb_pkg::tb_start("ss_dma_uvm_tb", test);
    if ($value$plusargs("twin=%d", v)) twin = (v != 0);
    if ($value$plusargs("leak=%d", v)) leak = (v != 0);
    if ($value$plusargs("irq_hw=%h", v)) irq_hw = 8'(v);
    u_a.u_mem.seed(ss_tb_pkg::tb_seed);
    u_b.u_mem.seed(ss_tb_pkg::tb_seed);
    if ($value$plusargs("corrupt=%d", v)) u_a.u_mem.set_corrupt(v != 0);
    impl = new("impl");
    uvm_config_db#(virtual ss_axi_if)::set(null, "uvm_test_top.env.bar*", "vif", bar_if);
    uvm_config_db#(virtual ss_axi_if)::set(null, "uvm_test_top.env.dma*", "vif", dma_if);
    uvm_config_db#(ss_dma_mem_api)::set(null, "uvm_test_top.env", "mem", impl);
    ss_uvm_pkg::ss_run();
  end
endmodule
