// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_pcie_resp_tb: plain-SV self-check of SsPcieAxiResp, the AXI4 slave behind
// PF_PCIE's BAR in env 2.B (design 1537). +test= picks the scenario (one ci job each):
//   regs    ID reads back, is read-only; SCRATCH full and byte-strobe writes; unmapped
//           offsets read 0; the 4 KiB window aliases; BID/RID echo AWID/ARID
//   bursts  INCR reads and writes cross ID→SCRATCH→unmapped with RLAST only on the
//           last beat; a FIXED read repeats one word; random VALID/READY stalls
`include "ss_tb_defs.svh"

module ss_pcie_resp_tb;
  import ss_tb_pkg::*;

  localparam int unsigned AW = 32, DW = 64, IW = 4;
  localparam logic [63:0] ID_VALUE = 64'h5353_5043_0000_0001;

  logic clk = 1'b0, rst_n = 1'b0;
  always #5 clk = ~clk;

  logic          awvalid = 0, awready; logic [IW-1:0] awid = '0; logic [AW-1:0] awaddr = '0;
  logic [7:0]    awlen = '0; logic [2:0] awsize = 3'd3; logic [1:0] awburst = 2'b01;
  logic          wvalid = 0, wready, wlast = 0; logic [DW-1:0] wdata = '0; logic [DW/8-1:0] wstrb = '0;
  logic          bvalid, bready = 0; logic [IW-1:0] bid; logic [1:0] bresp;
  logic          arvalid = 0, arready; logic [IW-1:0] arid = '0; logic [AW-1:0] araddr = '0;
  logic [7:0]    arlen = '0; logic [2:0] arsize = 3'd3; logic [1:0] arburst = 2'b01;
  logic          rvalid, rready = 0, rlast; logic [IW-1:0] rid; logic [DW-1:0] rdata; logic [1:0] rresp;
  string         test;
  bit            stalls = 1'b0;   // random VALID/READY gaps

  SsPcieAxiResp #(.ADDR_W(AW), .DATA_W(DW), .ID_W(IW)) u_dut (
    .i_clk(clk), .i_rst_n(rst_n),
    .i_awvalid(awvalid), .o_awready(awready), .i_awid(awid), .i_awaddr(awaddr), .i_awlen(awlen),
    .i_awsize(awsize), .i_awburst(awburst),
    .i_wvalid(wvalid), .o_wready(wready), .i_wdata(wdata), .i_wstrb(wstrb), .i_wlast(wlast),
    .o_bvalid(bvalid), .i_bready(bready), .o_bid(bid), .o_bresp(bresp),
    .i_arvalid(arvalid), .o_arready(arready), .i_arid(arid), .i_araddr(araddr), .i_arlen(arlen),
    .i_arsize(arsize), .i_arburst(arburst),
    .o_rvalid(rvalid), .i_rready(rready), .o_rid(rid), .o_rdata(rdata), .o_rresp(rresp), .o_rlast(rlast)
  );
  ss_tb_watchdog #(.MAX_CYCLES(200_000)) u_wd (.i_clk(clk));

  task automatic gap();
    if (stalls) repeat ($urandom_range(3, 0)) @(negedge clk);
  endtask

  // One write burst: W beats may be offered before AW is accepted (legal AXI4).
  task automatic axi_write(input logic [AW-1:0] a, input logic [IW-1:0] id,
                           input logic [1:0] burst, input logic [DW-1:0] d[$], input logic [DW/8-1:0] s[$]);
    gap();
    @(negedge clk); awvalid = 1; awaddr = a; awid = id; awlen = 8'(d.size() - 1); awburst = burst;
    do @(posedge clk); while (!awready);
    @(negedge clk); awvalid = 0;
    foreach (d[i]) begin
      gap();
      @(negedge clk); wvalid = 1; wdata = d[i]; wstrb = s[i]; wlast = (i == d.size() - 1);
      do @(posedge clk); while (!wready);
      @(negedge clk); wvalid = 0; wlast = 0;
    end
    gap();
    @(negedge clk); bready = 1;
    do @(posedge clk); while (!bvalid);
    `SS_CHECK_EQ(bid, id, "BID echoes AWID")
    `SS_CHECK_EQ(bresp, 2'b00, "BRESP OKAY")
    @(negedge clk); bready = 0;
  endtask

  task automatic axi_read(input logic [AW-1:0] a, input logic [IW-1:0] id, input int unsigned beats,
                          input logic [1:0] burst, output logic [DW-1:0] q[$]);
    q.delete();
    gap();
    @(negedge clk); arvalid = 1; araddr = a; arid = id; arlen = 8'(beats - 1); arburst = burst;
    do @(posedge clk); while (!arready);
    @(negedge clk); arvalid = 0;
    for (int i = 0; i < beats; i++) begin
      gap();
      @(negedge clk); rready = 1;
      do @(posedge clk); while (!rvalid);
      q.push_back(rdata);
      `SS_CHECK_EQ(rid, id, $sformatf("RID echoes ARID, beat %0d", i))
      `SS_CHECK_EQ(rresp, 2'b00, $sformatf("RRESP OKAY, beat %0d", i))
      `SS_CHECK_EQ(rlast, (i == beats - 1), $sformatf("RLAST only on the last beat, beat %0d", i))
      @(negedge clk); rready = 0;
    end
  endtask

  function automatic logic [DW-1:0] one(input logic [DW-1:0] v[$], input int unsigned i);
    return v[i];
  endfunction

  initial begin
    logic [DW-1:0] q[$];
    if (!$value$plusargs("test=%s", test)) test = "regs";
    tb_start("ss_pcie_resp_tb", test);
    void'($urandom(tb_seed));
    repeat (3) @(negedge clk);
    rst_n = 1;
    case (test)
      "regs": begin
        axi_read(32'h0000_0000, 4'h3, 1, 2'b01, q);
        `SS_CHECK_EQ(one(q, 0), ID_VALUE, "ID reads SSPC v1")
        axi_write(32'h0000_0000, 4'h1, 2'b01, '{64'hFFFF_FFFF_FFFF_FFFF}, '{8'hFF});
        axi_read(32'h0000_0000, 4'h2, 1, 2'b01, q);
        `SS_CHECK_EQ(one(q, 0), ID_VALUE, "ID is read-only")
        axi_write(32'h0000_0008, 4'h5, 2'b01, '{64'h0123_4567_89AB_CDEF}, '{8'hFF});
        axi_read(32'h0000_0008, 4'h6, 1, 2'b01, q);
        `SS_CHECK_EQ(one(q, 0), 64'h0123_4567_89AB_CDEF, "SCRATCH full write")
        axi_write(32'h0000_0008, 4'h7, 2'b01, '{64'hAAAA_BBBB_CCCC_DDDD}, '{8'b0000_0110});
        axi_read(32'h0000_0008, 4'h8, 1, 2'b01, q);
        `SS_CHECK_EQ(one(q, 0), 64'h0123_4567_89CC_DDEF, "SCRATCH byte strobes 1 and 2 only")
        axi_read(32'h0000_0010, 4'h9, 1, 2'b01, q);
        `SS_CHECK_EQ(one(q, 0), 64'h0, "unmapped offset reads 0")
        axi_write(32'h0000_0FF8, 4'hA, 2'b01, '{64'hDEAD}, '{8'hFF});
        axi_read(32'h0000_0FF8, 4'hB, 1, 2'b01, q);
        `SS_CHECK_EQ(one(q, 0), 64'h0, "unmapped write dropped")
        axi_read(32'h0000_1008, 4'hC, 1, 2'b01, q);
        `SS_CHECK_EQ(one(q, 0), 64'h0123_4567_89CC_DDEF, "the 4 KiB window aliases (0x1008 is SCRATCH)")
      end
      "bursts": begin
        stalls = 1'b1;
        axi_write(32'h0000_0000, 4'h1, 2'b01, '{64'h1111, 64'h2222, 64'h3333}, '{8'hFF, 8'hFF, 8'hFF});
        axi_read(32'h0000_0000, 4'h2, 4, 2'b01, q);
        `SS_CHECK_EQ(one(q, 0), ID_VALUE, "INCR beat 0: ID")
        `SS_CHECK_EQ(one(q, 1), 64'h2222, "INCR beat 1: SCRATCH took the write burst's beat 1")
        `SS_CHECK_EQ(one(q, 2), 64'h0, "INCR beat 2: unmapped")
        `SS_CHECK_EQ(one(q, 3), 64'h0, "INCR beat 3: unmapped")
        axi_read(32'h0000_0008, 4'h4, 3, 2'b00, q);
        foreach (q[i]) `SS_CHECK_EQ(q[i], 64'h2222, $sformatf("FIXED beat %0d repeats SCRATCH", i))
        for (int k = 0; k < 20; k++) begin
          logic [DW-1:0] v = {$urandom, $urandom};
          axi_write(32'h0000_0008, IW'(k), 2'b01, '{v}, '{8'hFF});
          axi_read(32'h0000_0008, IW'(k + 1), 1, 2'b01, q);
          `SS_CHECK_EQ(one(q, 0), v, $sformatf("random SCRATCH round trip %0d", k))
        end
      end
      default: $fatal(1, "unknown +test=%s", test);
    endcase
    tb_done();
  end
endmodule
