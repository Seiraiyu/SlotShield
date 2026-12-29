// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_sys_tb: SsDmaTop with the engine image's own user block (fpga/mlkem-image/SsPcieUser.sv, the
// file the bitstream is built from) on its streams, as SsPcieTop wires them (design 1738, "System
// UVM"; plan 5.C). PF_PCIE's place is taken by ss 4's BAR0 agent and host memory model. Two passive
// ss_mlkem_axis_ifs watch the seam: req_if is H2C, rsp_if is C2H. Bound here: AXI4 checks on both DMA
// ports, the streams' stability, the soft reset emptying both, and 5.B's wipe
// check and slot port contract (ss_mlkem_role_check), whose counts the test checks at its end.
// Plusargs: +UVM_TESTNAME=, +seed=, +corrupt=1 (host memory flips one request bit:
// neg-mlkem-sys-corrupt), and ss_mlkem_nist_seq's.
`include "uvm_macros.svh"
`include "ss_tb_defs.svh"

module ss_mlkem_sys_tb;
  import uvm_pkg::*;
  import ss_dma_uvm_pkg::*;
  import ss_mlkem_sys_pkg::*;

  logic clk   = 1'b0;
  logic rst_n = 1'b0;
  always #5 clk = ~clk;

  ss_axi_if        bar_if (.clk(clk), .rst_n(rst_n));
  ss_axi_if        dma_if (.clk(clk), .rst_n(rst_n));
  ss_mlkem_axis_if req_if (.clk(clk), .rst_n(rst_n));
  ss_mlkem_axis_if rsp_if (.clk(clk), .rst_n(rst_n));
  logic            clr, irq;
  assign req_if.clr = clr;
  assign rsp_if.clr = clr;

  SsDmaTop u_dut (
    .i_clk(clk), .i_rst_n(rst_n), .i_link(5'h11), .i_irq_hw(8'h00),
    .i_s_awvalid(bar_if.awvalid), .o_s_awready(bar_if.awready), .i_s_awid(bar_if.awid), .i_s_awaddr(bar_if.awaddr),
    .i_s_awlen(bar_if.awlen), .i_s_awsize(bar_if.awsize), .i_s_awburst(bar_if.awburst),
    .i_s_wvalid(bar_if.wvalid), .o_s_wready(bar_if.wready), .i_s_wdata(bar_if.wdata), .i_s_wstrb(bar_if.wstrb), .i_s_wlast(bar_if.wlast),
    .o_s_bvalid(bar_if.bvalid), .i_s_bready(bar_if.bready), .o_s_bid(bar_if.bid), .o_s_bresp(bar_if.bresp),
    .i_s_arvalid(bar_if.arvalid), .o_s_arready(bar_if.arready), .i_s_arid(bar_if.arid), .i_s_araddr(bar_if.araddr),
    .i_s_arlen(bar_if.arlen), .i_s_arsize(bar_if.arsize), .i_s_arburst(bar_if.arburst),
    .o_s_rvalid(bar_if.rvalid), .i_s_rready(bar_if.rready), .o_s_rid(bar_if.rid), .o_s_rdata(bar_if.rdata),
    .o_s_rresp(bar_if.rresp), .o_s_rlast(bar_if.rlast),
    .o_m_arvalid(dma_if.arvalid), .i_m_arready(dma_if.arready), .o_m_arid(dma_if.arid), .o_m_araddr(dma_if.araddr),
    .o_m_arlen(dma_if.arlen), .o_m_arsize(dma_if.arsize), .o_m_arburst(dma_if.arburst),
    .i_m_rvalid(dma_if.rvalid), .o_m_rready(dma_if.rready), .i_m_rid(dma_if.rid), .i_m_rdata_sec(dma_if.rdata),
    .i_m_rresp(dma_if.rresp), .i_m_rlast(dma_if.rlast),
    .o_m_awvalid(dma_if.awvalid), .i_m_awready(dma_if.awready), .o_m_awid(dma_if.awid), .o_m_awaddr(dma_if.awaddr),
    .o_m_awlen(dma_if.awlen), .o_m_awsize(dma_if.awsize), .o_m_awburst(dma_if.awburst),
    .o_m_wvalid(dma_if.wvalid), .i_m_wready(dma_if.wready), .o_m_wdata_sec(dma_if.wdata), .o_m_wstrb(dma_if.wstrb),
    .o_m_wlast(dma_if.wlast),
    .i_m_bvalid(dma_if.bvalid), .o_m_bready(dma_if.bready), .i_m_bid(dma_if.bid), .i_m_bresp(dma_if.bresp),
    .o_h2c_tvalid(req_if.tvalid), .i_h2c_tready(req_if.tready), .o_h2c_tdata_sec(req_if.tdata), .o_h2c_tlast(req_if.tlast),
    .i_c2h_tvalid(rsp_if.tvalid), .o_c2h_tready(rsp_if.tready), .i_c2h_tdata_sec(rsp_if.tdata), .i_c2h_tlast(rsp_if.tlast),
    .o_clr(clr), .o_irq(irq)
  );

  SsPcieUser u_user (
    .i_clk(clk), .i_rst_n(rst_n), .i_clr(clr),
    .i_tvalid(req_if.tvalid), .o_tready(req_if.tready), .i_tdata_sec(req_if.tdata), .i_tlast(req_if.tlast),
    .o_tvalid(rsp_if.tvalid), .i_tready(rsp_if.tready), .o_tdata_sec(rsp_if.tdata), .o_tlast(rsp_if.tlast)
  );

  ss_dma_host_mem u_mem (
    .clk(clk), .rst_n(rst_n),
    .arvalid(dma_if.arvalid), .arready(dma_if.arready), .arid(dma_if.arid), .araddr(dma_if.araddr), .arlen(dma_if.arlen),
    .arsize(dma_if.arsize), .arburst(dma_if.arburst),
    .rvalid(dma_if.rvalid), .rready(dma_if.rready), .rid(dma_if.rid), .rdata(dma_if.rdata), .rresp(dma_if.rresp), .rlast(dma_if.rlast),
    .awvalid(dma_if.awvalid), .awready(dma_if.awready), .awid(dma_if.awid), .awaddr(dma_if.awaddr), .awlen(dma_if.awlen),
    .awsize(dma_if.awsize), .awburst(dma_if.awburst),
    .wvalid(dma_if.wvalid), .wready(dma_if.wready), .wdata(dma_if.wdata), .wstrb(dma_if.wstrb), .wlast(dma_if.wlast),
    .bvalid(dma_if.bvalid), .bready(dma_if.bready), .bid(dma_if.bid), .bresp(dma_if.bresp)
  );

  // The DMA port: 32-beat INCR bursts of 8 bytes, at most 5 reads in flight (H2C's 4 + C2H's fetch).
  ss_axi4_sva #(.MAX_BEATS(32), .MAX_RD_OUT(5), .SIZE8_INCR(1'b1)) u_sva_dma (
    .clk(clk), .rst_n(rst_n),
    .awvalid(dma_if.awvalid), .awready(dma_if.awready), .awid(dma_if.awid), .awaddr(dma_if.awaddr), .awlen(dma_if.awlen),
    .awsize(dma_if.awsize), .awburst(dma_if.awburst),
    .wvalid(dma_if.wvalid), .wready(dma_if.wready), .wdata(dma_if.wdata), .wstrb(dma_if.wstrb), .wlast(dma_if.wlast),
    .bvalid(dma_if.bvalid), .bready(dma_if.bready), .bid(dma_if.bid), .bresp(dma_if.bresp),
    .arvalid(dma_if.arvalid), .arready(dma_if.arready), .arid(dma_if.arid), .araddr(dma_if.araddr), .arlen(dma_if.arlen),
    .arsize(dma_if.arsize), .arburst(dma_if.arburst),
    .rvalid(dma_if.rvalid), .rready(dma_if.rready), .rid(dma_if.rid), .rdata(dma_if.rdata), .rresp(dma_if.rresp), .rlast(dma_if.rlast)
  );

  // BAR0: one burst at a time; the bench uses FIXED bursts too.
  ss_axi4_sva #(.MAX_BEATS(256), .MAX_RD_OUT(1), .SIZE8_INCR(1'b0)) u_sva_bar (
    .clk(clk), .rst_n(rst_n),
    .awvalid(bar_if.awvalid), .awready(bar_if.awready), .awid(bar_if.awid), .awaddr(bar_if.awaddr), .awlen(bar_if.awlen),
    .awsize(bar_if.awsize), .awburst(bar_if.awburst),
    .wvalid(bar_if.wvalid), .wready(bar_if.wready), .wdata(bar_if.wdata), .wstrb(bar_if.wstrb), .wlast(bar_if.wlast),
    .bvalid(bar_if.bvalid), .bready(bar_if.bready), .bid(bar_if.bid), .bresp(bar_if.bresp),
    .arvalid(bar_if.arvalid), .arready(bar_if.arready), .arid(bar_if.arid), .araddr(bar_if.araddr), .arlen(bar_if.arlen),
    .arsize(bar_if.arsize), .arburst(bar_if.arburst),
    .rvalid(bar_if.rvalid), .rready(bar_if.rready), .rid(bar_if.rid), .rdata(bar_if.rdata), .rresp(bar_if.rresp), .rlast(bar_if.rlast)
  );

  a_h2c_stable: assert property (@(posedge clk) disable iff (!rst_n)
    (req_if.tvalid && !req_if.tready && !clr) |=> (req_if.tvalid && $stable({req_if.tdata, req_if.tlast})))
    else begin $error("H2C stream changed while waiting"); `SS_CHECK(0, "H2C stream stability") end
  a_c2h_stable: assert property (@(posedge clk) disable iff (!rst_n)
    (rsp_if.tvalid && !rsp_if.tready && !clr) |=> (rsp_if.tvalid && $stable({rsp_if.tdata, rsp_if.tlast})))
    else begin $error("C2H stream changed while waiting"); `SS_CHECK(0, "C2H stream stability") end
  // A beat of the old job left after the soft reset would become the first word of the next answer.
  a_clr_empties: assert property (@(posedge clk) disable iff (!rst_n)
    clr |=> (!req_if.tvalid && !rsp_if.tvalid))
    else begin $error("a stream still valid after soft reset"); `SS_CHECK(0, "soft reset empties the streams") end

  int unsigned wipes, owed;
  ss_mlkem_wipe_check u_wipe (
    .clk(clk), .rst_n(u_user.u_mlkem.rst_e_n_q),
    .en(u_user.u_mlkem.u_eng.u_seq.o_wipe_en), .addr(u_user.u_mlkem.u_eng.u_seq.o_wipe_addr),
    .job_begin(u_user.u_mlkem.u_eng.u_seq.o_job_begin), .wipe_req(u_user.u_mlkem.u_eng.u_seq.i_wipe_req),
    .o_wipes(wipes), .o_owed(owed)
  );
  always @(wipes or owed) begin
    req_if.wipe_done = wipes;
    req_if.wipe_owed = owed;
  end

  // The polynomial slots' port contract (sim 28866), on the engine as the image has it.
  int unsigned role_writes;
  ss_mlkem_role_check u_role (
    .clk(clk), .rst_n(u_user.u_mlkem.rst_e_n_q), .kind(u_user.u_mlkem.u_eng.uop.kind), .op(u_user.u_mlkem.u_eng.uop.op),
    .sel_f(u_user.u_mlkem.u_eng.u_pf.i_sel_f), .sel_g(u_user.u_mlkem.u_eng.u_pf.i_sel_g), .sel_d(u_user.u_mlkem.u_eng.u_pf.i_sel_d),
    .f_ra_a(u_user.u_mlkem.u_eng.u_pf.i_f_rd_addr_a), .f_ra_b(u_user.u_mlkem.u_eng.u_pf.i_f_rd_addr_b),
    .g_ra_a(u_user.u_mlkem.u_eng.u_pf.i_g_rd_addr_a),
    .d_ra_a(u_user.u_mlkem.u_eng.u_pf.i_d_rd_addr_a), .d_ra_b(u_user.u_mlkem.u_eng.u_pf.i_d_rd_addr_b),
    .f_we(u_user.u_mlkem.u_eng.u_pf.i_f_wr_en), .d_we_a(u_user.u_mlkem.u_eng.u_pf.i_d_wr_en_a), .d_we_b(u_user.u_mlkem.u_eng.u_pf.i_d_wr_en_b),
    .f_wr_a({u_user.u_mlkem.u_eng.u_pf.i_f_wr_addr_a, u_user.u_mlkem.u_eng.u_pf.i_f_wr_data_a_sec}),
    .f_wr_b({u_user.u_mlkem.u_eng.u_pf.i_f_wr_addr_b, u_user.u_mlkem.u_eng.u_pf.i_f_wr_data_b_sec}),
    .d_wr_a({u_user.u_mlkem.u_eng.u_pf.i_d_wr_addr_a, u_user.u_mlkem.u_eng.u_pf.i_d_wr_data_a_sec}),
    .d_wr_b({u_user.u_mlkem.u_eng.u_pf.i_d_wr_addr_b, u_user.u_mlkem.u_eng.u_pf.i_d_wr_data_b_sec}),
    .o_writes(role_writes)
  );
  always @(role_writes) req_if.role_writes = role_writes;

  // A hard stop past the UVM phase timeout (20M cycles).
  ss_tb_watchdog #(.MAX_CYCLES(25_000_000)) u_wd (.i_clk(clk));

  longint unsigned n_irq = 0;
  always @(posedge clk) if (rst_n && irq) n_irq <= n_irq + 1;
  function automatic longint unsigned f_n_irq();
    return n_irq;
  endfunction

  // The env's way into the memory model, as ss_dma_uvm_tb's: one copy, so the twin calls do nothing.
  class ss_sys_mem_impl extends ss_dma_mem_api;
    function new(string name = "ss_sys_mem_impl");
      super.new(name);
    endfunction
    virtual function void wr64(bit b, longint unsigned a, logic [63:0] d);
      if (!b) u_mem.wr64(a, d);
    endfunction
    virtual function logic [63:0] rd64(bit b, longint unsigned a);
      return u_mem.rd64(a);
    endfunction
    virtual function void allow(longint unsigned lo, longint unsigned bytes);
      u_mem.allow(lo, bytes);
    endfunction
    virtual function void set_ring(bit c2h, longint unsigned lo, longint unsigned bytes);
      u_mem.set_ring(c2h, lo, bytes);
    endfunction
    virtual function void set_err(longint unsigned a, bit rd, bit wr);
      u_mem.set_err(a, rd, wr);
    endfunction
    virtual function void clear_err();
      u_mem.clear_err();
    endfunction
    virtual function void set_timing(int unsigned stall_pct, int unsigned lat_max);
      u_mem.set_timing(stall_pct, lat_max);
    endfunction
    virtual function bit twin_on();
      return 1'b0;
    endfunction
    virtual function longint unsigned lockstep_cycles();
      return 0;
    endfunction
    virtual function longint unsigned irq_count();
      return f_n_irq();
    endfunction
  endclass

  initial begin
    repeat (4) @(negedge clk);
    rst_n = 1'b1;
  end

  initial begin
    ss_sys_mem_impl impl;
    string          test;
    int unsigned    v;
    if (!$value$plusargs("UVM_TESTNAME=%s", test)) test = "none";
    ss_tb_pkg::tb_start("ss_mlkem_sys_tb", test);
    u_mem.seed(ss_tb_pkg::tb_seed);
    if ($value$plusargs("corrupt=%d", v)) u_mem.set_corrupt(v != 0);
    impl = new("impl");
    uvm_config_db#(virtual ss_axi_if)::set(null, "uvm_test_top.env.dmae.bar*", "vif", bar_if);
    uvm_config_db#(virtual ss_axi_if)::set(null, "uvm_test_top.env.dmae.dma*", "vif", dma_if);
    uvm_config_db#(ss_dma_mem_api)::set(null, "uvm_test_top.env.dmae", "mem", impl);
    uvm_config_db#(virtual ss_mlkem_axis_if)::set(null, "uvm_test_top*", "req_vif", req_if);
    uvm_config_db#(virtual ss_mlkem_axis_if)::set(null, "uvm_test_top*", "rsp_vif", rsp_if);
    ss_uvm_pkg::ss_run();
  end
endmodule
