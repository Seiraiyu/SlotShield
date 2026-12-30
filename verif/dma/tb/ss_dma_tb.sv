// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_dma_tb: plain-SV bench for the ss 4 scatter-gather DMA (plan 4.A, the part that needs no UVM;
// design 1670, "Testing approach"). Two ss_dma_twin copies (u_a, u_b) share every BAR0 access and
// every descriptor; their payloads differ, and every public control signal must match on every
// cycle (NONINTERFERENCE). u_a's data is scoreboarded: every C2H buffer against the H2C stream,
// every status word, HEAD, BYTES, ERR. Registers are reached through BAR0 only (frontdoor).
// +test= picks the scenario (one ci job each):
//   regs          every register: reset values, access types, strobes, aliasing, bursts, the
//                 write-while-enabled drop, the soft reset
//   smoke         12 fixed packets (ML-KEM sizes, 4 KiB crossings, scatter-gather both ways)
//   sg            300 random packets, 8 B-4 KiB, split over 1-4 H2C buffers, C2H buffers 8 B-4 KiB,
//                 30% stalls, read latency up to 20 cycles
//   wrap          200 small packets through 2-entry rings
//   backpressure  H2C posted with no C2H buffers: H2C stops; then drained under 60% stalls
//   errors        every descriptor error, an error response on fetch, data read, data write and
//                 status write, a buffer running past 2^32; halt (which clears the channel's
//                 enable), ERR, soft reset and a green run after each
//   reset         60 soft resets at random points in random traffic (a_clr_quiet checks the DMA
//                 port is idle at every clear), then a green run
//   rollover      66,000 one-beat packets each way, past the 16-bit index wrap (+twin=0)
// Plusargs: +seed=, +twin=0 (u_b held in reset, no comparison), +leak=1 (SsDmaLeakyLoop leaks:
// neg-dma-plain-leak), +corrupt=1 (u_a's memory flips one read bit: neg-dma-plain-corrupt).
`include "ss_tb_defs.svh"

module ss_dma_tb;
  import ss_tb_pkg::*;
  import ssDmaPkg::*;

  localparam longint unsigned MB    = 64'h1000_0000;      // the memory window (both models)
  localparam longint unsigned HRING = MB;                 // H2C ring: one 4 KiB page
  localparam longint unsigned CRING = MB + 64'h2000;      // C2H ring: one 4 KiB page
  localparam longint unsigned SRC   = MB + 64'h1_0000;    // H2C buffers
  localparam longint unsigned DST   = MB + 64'h5_0000;    // C2H buffers
  localparam longint unsigned ARENA = 64'h4_0000;         // 256 KiB each
  localparam longint unsigned ERRPG = MB + 64'h9_0000;    // the page errors are injected on
  // BAR0 offsets.
  localparam logic [31:0] O_ID = 32'h000, O_SCRATCH = 32'h008, O_LINK = 32'h010, O_CTRL = 32'h020;
  localparam logic [31:0] O_STATUS = 32'h028, O_CYCLES = 32'h030;
  localparam logic [31:0] O_H = 32'h100, O_C = 32'h200;   // + 0x00 BASE ... + 0x30 ERR

  logic clk = 1'b0;
  logic rst_n = 1'b0;
  always #5 clk = ~clk;
  bit   twin = 1'b1;
  bit   leak = 1'b0;
  logic rst_b;
  assign rst_b = rst_n && twin;

  // BAR0 master, driven at negedges.
  logic        awvalid = 0, wvalid = 0, wlast = 0, bready = 0, arvalid = 0, rready = 0;
  logic [3:0]  awid = '0, arid = '0;
  logic [31:0] awaddr = '0, araddr = '0;
  logic [7:0]  awlen = '0, arlen = '0, wstrb = '0;
  logic [2:0]  awsize = 3'd3, arsize = 3'd3;
  logic [1:0]  awburst = 2'b01, arburst = 2'b01;
  logic [63:0] wdata = '0;
  logic [4:0]  link = 5'h11;
  logic [7:0]  irq_hw = 8'h00;   // SsDmaTop's i_irq_hw (ss 6.B): LINK[15:8] reads 0 on this bench
  logic        a_awready, a_wready, a_bvalid, a_arready, a_rvalid, a_rlast;
  logic        b_awready, b_wready, b_bvalid, b_arready, b_rvalid, b_rlast;
  logic [3:0]  a_bid, a_rid, b_bid, b_rid;
  logic [1:0]  a_bresp, a_rresp, b_bresp, b_rresp;
  logic [63:0] a_rdata, b_rdata;
  logic [255:0] a_ctrl, b_ctrl;

  ss_dma_twin u_a (
    .clk(clk), .rst_n(rst_n), .leak(leak), .link(link), .irq_hw(irq_hw),
    .s_awvalid(awvalid), .s_awready(a_awready), .s_awid(awid), .s_awaddr(awaddr), .s_awlen(awlen),
    .s_awsize(awsize), .s_awburst(awburst), .s_wvalid(wvalid), .s_wready(a_wready), .s_wdata(wdata),
    .s_wstrb(wstrb), .s_wlast(wlast), .s_bvalid(a_bvalid), .s_bready(bready), .s_bid(a_bid),
    .s_bresp(a_bresp), .s_arvalid(arvalid), .s_arready(a_arready), .s_arid(arid), .s_araddr(araddr),
    .s_arlen(arlen), .s_arsize(arsize), .s_arburst(arburst), .s_rvalid(a_rvalid), .s_rready(rready),
    .s_rid(a_rid), .s_rdata(a_rdata), .s_rresp(a_rresp), .s_rlast(a_rlast), .o_ctrl(a_ctrl)
  );
  ss_dma_twin u_b (
    .clk(clk), .rst_n(rst_b), .leak(leak), .link(link), .irq_hw(irq_hw),
    .s_awvalid(awvalid), .s_awready(b_awready), .s_awid(awid), .s_awaddr(awaddr), .s_awlen(awlen),
    .s_awsize(awsize), .s_awburst(awburst), .s_wvalid(wvalid), .s_wready(b_wready), .s_wdata(wdata),
    .s_wstrb(wstrb), .s_wlast(wlast), .s_bvalid(b_bvalid), .s_bready(bready), .s_bid(b_bid),
    .s_bresp(b_bresp), .s_arvalid(arvalid), .s_arready(b_arready), .s_arid(arid), .s_araddr(araddr),
    .s_arlen(arlen), .s_arsize(arsize), .s_arburst(arburst), .s_rvalid(b_rvalid), .s_rready(rready),
    .s_rid(b_rid), .s_rdata(b_rdata), .s_rresp(b_rresp), .s_rlast(b_rlast), .o_ctrl(b_ctrl)
  );
  // 2.5M cycles: rollover, the longest scenario, needs about 1.12M (sim 19262). The bench runs at about
  // 640 cycles/s, so this ends a hung run in about 65 min; 20M (about 8.7 h) let errors hang for an hour.
  ss_tb_watchdog #(.MAX_CYCLES(2_500_000)) u_wd (.i_clk(clk));

  // The lockstep comparison.
  always @(posedge clk) begin
    if (rst_b && (a_ctrl !== b_ctrl)) begin
      tb_fail($sformatf("NONINTERFERENCE: control differs at %0t: %h vs %h", $time, a_ctrl, b_ctrl));
    end
  end

  // ── the bench's own generator (deterministic from +seed) ──
  bit [31:0] trng = 32'h1;
  function automatic bit [31:0] trnd();
    trng ^= trng << 13;
    trng ^= trng >> 17;
    trng ^= trng << 5;
    return trng;
  endfunction
  function automatic int unsigned urange(int unsigned lo, int unsigned hi);
    return lo + (trnd() % (hi - lo + 1));
  endfunction

  // ── BAR0 frontdoor ──
  task automatic reg_wr(input logic [31:0] a, input logic [63:0] d, input logic [7:0] s = 8'hFF);
    logic [63:0] q[$];
    logic [7:0]  sq[$];
    q.push_back(d);
    sq.push_back(s);
    reg_wr_burst(a, 2'b01, q, sq);
  endtask

  task automatic reg_wr_burst(input logic [31:0] a, input logic [1:0] burst, input logic [63:0] d[$],
                              input logic [7:0] s[$]);
    logic [3:0] id;
    id = 4'(trnd());
    @(negedge clk);
    awvalid = 1; awaddr = a; awid = id; awlen = 8'(d.size() - 1); awburst = burst;
    do @(posedge clk); while (!a_awready);
    @(negedge clk);
    awvalid = 0;
    foreach (d[i]) begin
      wvalid = 1; wdata = d[i]; wstrb = s[i]; wlast = (i == d.size() - 1);
      do @(posedge clk); while (!a_wready);
      @(negedge clk);
      wvalid = 0; wlast = 0;
    end
    bready = 1;
    do @(posedge clk); while (!a_bvalid);
    `SS_CHECK_EQ(a_bid, id, "BAR0 BID echoes AWID")
    `SS_CHECK_EQ(a_bresp, 2'b00, "BAR0 BRESP is OKAY")
    @(negedge clk);
    bready = 0;
  endtask

  task automatic reg_rd(input logic [31:0] a, output logic [63:0] d);
    logic [63:0] q[$];
    reg_rd_burst(a, 0, 2'b01, q);
    d = q[0];
  endtask

  task automatic reg_rd_burst(input logic [31:0] a, input int unsigned len, input logic [1:0] burst,
                              output logic [63:0] q[$]);
    logic [3:0] id;
    id = 4'(trnd());
    q.delete();
    @(negedge clk);
    arvalid = 1; araddr = a; arid = id; arlen = 8'(len); arburst = burst;
    do @(posedge clk); while (!a_arready);
    @(negedge clk);
    arvalid = 0;
    rready = 1;
    for (int unsigned i = 0; i <= len; i++) begin
      do @(posedge clk); while (!a_rvalid);
      q.push_back(a_rdata);
      `SS_CHECK_EQ(a_rid, id, "BAR0 RID echoes ARID")
      `SS_CHECK_EQ(a_rresp, 2'b00, "BAR0 RRESP is OKAY")
      `SS_CHECK_EQ(a_rlast, (i == len), "BAR0 RLAST on the last beat only")
    end
    @(negedge clk);
    rready = 0;
  endtask

  task automatic expect_reg(input logic [31:0] a, input logic [63:0] exp, input string what);
    logic [63:0] v;
    reg_rd(a, v);
    `SS_CHECK_EQ(v, exp, what)
  endtask

  // ── host memory: both models get the same descriptors; payloads differ ──
  function automatic void mem_wr(longint unsigned a, logic [63:0] d);
    u_a.u_mem.wr64(a, d);
    u_b.u_mem.wr64(a, d);
  endfunction

  function automatic void mem_setup();
    u_a.u_mem.allow(HRING, 4096);
    u_a.u_mem.allow(CRING, 4096);
    u_a.u_mem.allow(SRC, ARENA);
    u_a.u_mem.allow(DST, ARENA);
    u_a.u_mem.allow(ERRPG, 4096);
    u_a.u_mem.set_ring(0, HRING, 4096);
    u_a.u_mem.set_ring(1, CRING, 4096);
    u_b.u_mem.allow(HRING, 4096);
    u_b.u_mem.allow(CRING, 4096);
    u_b.u_mem.allow(SRC, ARENA);
    u_b.u_mem.allow(DST, ARENA);
    u_b.u_mem.allow(ERRPG, 4096);
    u_b.u_mem.set_ring(0, HRING, 4096);
    u_b.u_mem.set_ring(1, CRING, 4096);
  endfunction

  function automatic void set_timing(int unsigned stall, int unsigned lat);
    u_a.u_mem.stall_pct = stall;
    u_a.u_mem.lat_max = lat;
    u_b.u_mem.stall_pct = stall;
    u_b.u_mem.lat_max = lat;
  endfunction

  function automatic void set_err(longint unsigned a, bit rd, bit wr);
    u_a.u_mem.set_err(a, rd, wr);
    u_b.u_mem.set_err(a, rd, wr);
  endfunction

  function automatic void clear_err();
    u_a.u_mem.clear_err();
    u_b.u_mem.clear_err();
  endfunction

  // ── rings and traffic state ──
  int unsigned     h_log2, c_log2;
  int unsigned     h_tail, h_done, c_tail, c_done;   // free-running; the registers take the low 16 bits
  longint unsigned src_ptr, dst_ptr;
  logic [63:0]     exp_w[$];                         // the H2C stream, word by word
  bit              exp_last[$];
  int unsigned     hq_len[$];                        // posted H2C descriptors, oldest first
  bit              hq_eop[$];
  longint unsigned cq_addr[$];                       // posted C2H descriptors
  int unsigned     cq_len[$];
  longint unsigned tot_bytes, c_cons, c_out, h_bytes_done;

  function automatic int unsigned h_size(); return 1 << h_log2; endfunction
  function automatic int unsigned c_size(); return 1 << c_log2; endfunction

  function automatic longint unsigned alloc(bit dst, int unsigned len);
    longint unsigned p;
    longint unsigned gap;
    gap = 8 * (trnd() % 9);                       // random 8-byte offsets: some bursts meet 4 KiB
    p = dst ? dst_ptr : src_ptr;
    if (p + gap + len > ARENA) p = 0;
    else p = p + gap;
    if (dst) dst_ptr = p + len;
    else src_ptr = p + len;
    return (dst ? DST : SRC) + p;
  endfunction

  function automatic void put_desc(bit c2h, int unsigned idx, longint unsigned addr, int unsigned len, bit eop);
    longint unsigned a;
    a = (c2h ? CRING : HRING) + 64'((idx & ((1 << (c2h ? c_log2 : h_log2)) - 1)) * 32);
    mem_wr(a, addr);
    mem_wr(a + 8, {31'd0, eop, len});
    mem_wr(a + 16, 64'd0);
    mem_wr(a + 24, 64'd0);
  endfunction

  function automatic logic [31:0] status_of(bit c2h, int unsigned idx);
    longint unsigned a;
    logic [63:0] va, vb;
    a = (c2h ? CRING : HRING) + 64'((idx & ((1 << (c2h ? c_log2 : h_log2)) - 1)) * 32) + 16;
    va = u_a.u_mem.rd64(a);
    if (twin) begin
      vb = u_b.u_mem.rd64(a);
      if (va !== vb) `SS_CHECK_EQ(vb, va, "both twins wrote the same status word")
    end
    return va[31:0];
  endfunction

  // One packet of len bytes over k H2C descriptors (k <= free slots). Payload into both memories.
  function automatic void post_packet(int unsigned len, int unsigned k);
    int unsigned parts[$];
    int unsigned left;
    left = len / 8;
    if (k > left) k = left;
    for (int unsigned i = 0; i < k - 1; i++) begin
      int unsigned w;
      w = urange(1, left - (k - 1 - i));
      parts.push_back(w);
      left -= w;
    end
    parts.push_back(left);
    foreach (parts[i]) begin
      longint unsigned a;
      a = alloc(1'b0, parts[i] * 8);
      for (int unsigned j = 0; j < parts[i]; j++) begin
        logic [63:0] w, m;
        w = {trnd(), trnd()};
        m = {trnd(), trnd() | 32'h1};            // never zero: the twins' payloads always differ
        u_a.u_mem.wr64(a + 8 * j, w);
        u_b.u_mem.wr64(a + 8 * j, w ^ m);
        exp_w.push_back(w);
        exp_last.push_back((i == parts.size() - 1) && (j == parts[i] - 1));
      end
      put_desc(1'b0, h_tail, a, parts[i] * 8, i == parts.size() - 1);
      hq_len.push_back(parts[i] * 8);
      hq_eop.push_back(i == parts.size() - 1);
      h_tail++;
    end
    tot_bytes += len;
  endfunction

  // Check every finished H2C descriptor, in order.
  function automatic void reap_h2c();
    while (h_done != h_tail) begin
      logic [31:0] st, exp;
      st = status_of(1'b0, h_done);
      if (!st[31]) break;
      exp = ST_DONE | (hq_eop[0] ? ST_EOP : 32'd0) | hq_len[0];
      `SS_CHECK_EQ(st, exp, $sformatf("H2C status of descriptor %0d", h_done))
      h_bytes_done += hq_len[0];
      void'(hq_len.pop_front());
      void'(hq_eop.pop_front());
      h_done++;
    end
  endfunction

  // Check every finished C2H buffer, in order, against the stream.
  function automatic void reap_c2h();
    while (c_done != c_tail) begin
      logic [31:0] st;
      int unsigned n;
      bit          last;
      st = status_of(1'b1, c_done);
      if (!st[31]) break;
      n = st[16:0];
      `SS_CHECK(!st[30], $sformatf("C2H descriptor %0d has no ERR", c_done))
      `SS_CHECK((n > 0) && (n <= cq_len[0]) && (n % 8 == 0), $sformatf("C2H descriptor %0d: %0d bytes", c_done, n))
      last = 1'b0;
      for (int unsigned i = 0; i < n / 8; i++) begin
        logic [63:0] got;
        if (exp_w.size() == 0) begin
          `SS_CHECK(0, "C2H wrote more than H2C sent")
          break;
        end
        got = u_a.u_mem.rd64(cq_addr[0] + 8 * i);
        `SS_CHECK_EQ(got, exp_w[0], $sformatf("C2H descriptor %0d word %0d", c_done, i))
        `SS_CHECK(!last, "a packet ended before the end of its C2H buffer")
        last = exp_last[0];
        void'(exp_w.pop_front());
        void'(exp_last.pop_front());
      end
      `SS_CHECK_EQ(st[29], last, $sformatf("C2H descriptor %0d EOP", c_done))
      if (!last) `SS_CHECK_EQ(n, cq_len[0], "a C2H buffer without EOP is full")
      c_cons += n;
      c_out -= cq_len[0];
      void'(cq_addr.pop_front());
      void'(cq_len.pop_front());
      c_done++;
    end
  endfunction

  // One step of the host: top up C2H buffers, reap both rings, ring the doorbells, wait a little.
  task automatic step(input int unsigned cmin, input int unsigned cmax, input bit h_posted);
    bit c_posted;
    c_posted = 1'b0;
    while (((c_tail - c_done) < c_size()) && (c_cons + c_out < tot_bytes)) begin
      int unsigned len;
      longint unsigned a;
      len = 8 * urange(cmin / 8, cmax / 8);
      a = alloc(1'b1, len);
      put_desc(1'b1, c_tail, a, len, 1'b0);
      cq_addr.push_back(a);
      cq_len.push_back(len);
      c_out += len;
      c_tail++;
      c_posted = 1'b1;
    end
    if (h_posted) reg_wr(O_H + 32'h10, 64'(h_tail & 16'hFFFF));
    if (c_posted) reg_wr(O_C + 32'h10, 64'(c_tail & 16'hFFFF));
    reap_h2c();
    reap_c2h();
    repeat (8) @(negedge clk);
  endtask

  // A soft reset, then rings, registers and bench state back to empty; both channels enabled.
  task automatic init(input int unsigned hl2, input int unsigned cl2);
    soft_reset();
    h_log2 = hl2; c_log2 = cl2;
    h_tail = 0; h_done = 0; c_tail = 0; c_done = 0;
    src_ptr = 0; dst_ptr = 0; tot_bytes = 0; c_cons = 0; c_out = 0; h_bytes_done = 0;
    exp_w.delete(); exp_last.delete(); hq_len.delete(); hq_eop.delete(); cq_addr.delete(); cq_len.delete();
    for (int unsigned i = 0; i < 512; i++) begin
      mem_wr(HRING + 8 * i, 64'd0);
      mem_wr(CRING + 8 * i, 64'd0);
    end
    reg_wr(O_H + 32'h00, HRING);
    reg_wr(O_H + 32'h08, 64'(h_log2));
    reg_wr(O_C + 32'h00, CRING);
    reg_wr(O_C + 32'h08, 64'(c_log2));
    reg_wr(O_CTRL, 64'h3);
  endtask

  // No test here takes a burst's data away, so no burst may end by C2H's STARVE limit (dma-starve
  // does that on purpose). One that did would be a DMA fault that a patient test could miss.
  a_no_starve: assert property (@(posedge clk) disable iff (!rst_n)
    !u_a.u_dut.u_c2h.starved_q && !u_b.u_dut.u_c2h.starved_q)
    else begin $error("a C2H burst starved"); `SS_CHECK(0, "no C2H burst starves") end

  // Everything posted is through; HEADs, counters and STATUS agree.
  task automatic finish(input int unsigned cmin, input int unsigned cmax);
    logic [63:0] v;
    while ((h_done != h_tail) || (c_cons < tot_bytes)) step(cmin, cmax, 1'b0);
    repeat (20) @(negedge clk);
    `SS_CHECK_EQ(c_done, c_tail, "every C2H buffer posted was used")
    `SS_CHECK_EQ(exp_w.size(), 0, "C2H received the whole H2C stream")
    expect_reg(O_H + 32'h18, 64'(h_tail & 16'hFFFF), "H2C HEAD = TAIL");
    expect_reg(O_C + 32'h18, 64'(c_tail & 16'hFFFF), "C2H HEAD = TAIL");
    expect_reg(O_H + 32'h20, h_bytes_done, "H2C BYTES");
    expect_reg(O_C + 32'h20, c_cons, "C2H BYTES");
    expect_reg(O_H + 32'h30, 64'd0, "H2C ERR");
    expect_reg(O_C + 32'h30, 64'd0, "C2H ERR");
    expect_reg(O_STATUS, 64'd0, "STATUS: both idle, neither halted");
    reg_rd(O_H + 32'h28, v);
    `SS_CHECK(v > 0, "H2C BUSY_CYCLES counted")
  endtask

  // npk random packets of minl..maxl bytes, each over 1..maxk descriptors; C2H buffers cmin..cmax.
  task automatic traffic(input int unsigned npk, input int unsigned minl, input int unsigned maxl,
                         input int unsigned maxk, input int unsigned cmin, input int unsigned cmax);
    int unsigned p;
    p = 0;
    while ((p < npk) || (h_done != h_tail) || (c_cons < tot_bytes)) begin
      bit posted;
      posted = 1'b0;
      while (p < npk) begin
        int unsigned k;
        k = urange(1, maxk);
        if (h_size() - (h_tail - h_done) < k) break;
        post_packet(8 * urange(minl / 8, maxl / 8), k);
        p++;
        posted = 1'b1;
      end
      step(cmin, cmax, posted);
    end
    finish(cmin, cmax);
  endtask

  // Soft reset: request it, wait for it, and check what it clears.
  // How long it may take: the DMA first waits for every burst it has asked for. In t_reset (stall 30 %,
  // up to 10 cycles of latency a burst) that is at worst about 360 cycles:
  //   reads   4 of 32 beats and 2 of 8, one after another, a beat every 1.4 cycles:  272
  //   writes  33 beats, then 24 responses one after another, 11.4 cycles each:       325
  //   and 35 more for the spread of the random stalls (5 sigma) and the clear itself.
  // A poll takes 3 cycles, so 150 polls are 450. That stays well under C2H's STARVE limit (1,024),
  // so a reset that only ended because a burst starved still fails here; a_no_starve says so too.
  localparam int RESET_POLLS = 150;
  task automatic soft_reset();
    logic [63:0] v;
    reg_wr(O_CTRL, 64'h100);
    v = 64'h100;
    for (int i = 0; (i < RESET_POLLS) && v[8]; i++) reg_rd(O_CTRL, v);
    `SS_CHECK_EQ(v, 64'd0, "soft reset finished: CTRL enables and request clear")
    expect_reg(O_STATUS, 64'd0, "soft reset: STATUS clear");
    expect_reg(O_H + 32'h10, 64'd0, "soft reset: H2C TAIL 0");
    expect_reg(O_H + 32'h18, 64'd0, "soft reset: H2C HEAD 0");
    expect_reg(O_H + 32'h20, 64'd0, "soft reset: H2C BYTES 0");
    expect_reg(O_H + 32'h30, 64'd0, "soft reset: H2C ERR 0");
    expect_reg(O_C + 32'h10, 64'd0, "soft reset: C2H TAIL 0");
    expect_reg(O_C + 32'h18, 64'd0, "soft reset: C2H HEAD 0");
    expect_reg(O_C + 32'h20, 64'd0, "soft reset: C2H BYTES 0");
    expect_reg(O_C + 32'h30, 64'd0, "soft reset: C2H ERR 0");
  endtask

  // Wait until STATUS shows the given halted bit, then check ERR.
  task automatic expect_halt(input bit c2h, input logic [7:0] code, input int unsigned idx, input string what);
    logic [63:0] v;
    v = 64'd0;
    for (int i = 0; (i < 400) && !v[c2h ? 9 : 8]; i++) reg_rd(O_STATUS, v);
    `SS_CHECK(v[c2h ? 9 : 8], {what, ": channel halted"})
    expect_reg((c2h ? O_C : O_H) + 32'h30, {32'd0, 16'(idx), 8'd0, code}, {what, ": ERR code and index"});
    reg_rd(O_CTRL, v);
    `SS_CHECK_EQ(v[c2h ? 1 : 0], 1'b0, {what, ": the halt cleared the channel's enable (design 1670 error table)"})
  endtask

  // ── scenarios ──
  task automatic t_regs();
    logic [63:0] v, v2;
    logic [63:0] q[$];
    logic [7:0]  sq[$];
    expect_reg(O_ID, ID_VALUE, "ID");
    expect_reg(O_SCRATCH, 64'd0, "SCRATCH resets to 0");
    expect_reg(O_LINK, 64'h11, "LINK shows i_link");
    expect_reg(O_CTRL, 64'd0, "CTRL resets to 0");
    expect_reg(O_STATUS, 64'd0, "STATUS resets to 0");
    expect_reg(O_H + 32'h08, 64'd1, "H2C RING_LOG2 resets to 1");
    expect_reg(O_C + 32'h08, 64'd1, "C2H RING_LOG2 resets to 1");
    reg_wr(O_SCRATCH, 64'h0123_4567_89AB_CDEF);
    expect_reg(O_SCRATCH, 64'h0123_4567_89AB_CDEF, "SCRATCH full write");
    reg_wr(O_SCRATCH, 64'hFFFF_FFFF_FFFF_FFFF, 8'h0F);
    expect_reg(O_SCRATCH, 64'h0123_4567_FFFF_FFFF, "SCRATCH honours byte strobes");
    expect_reg(32'h0000_1008, 64'h0123_4567_FFFF_FFFF, "the 4 KiB window aliases (0x1008 is SCRATCH)");
    expect_reg(32'hFFFF_F008, 64'h0123_4567_FFFF_FFFF, "the 4 KiB window aliases (0xFFFFF008)");
    reg_wr(O_ID, 64'd0);
    expect_reg(O_ID, ID_VALUE, "ID is read-only");
    reg_wr(O_H + 32'h18, 64'd5);
    expect_reg(O_H + 32'h18, 64'd0, "HEAD is read-only");
    reg_wr(32'h0F8, 64'hDEAD);
    expect_reg(32'h0F8, 64'd0, "an unmapped offset reads 0 and drops writes");
    reg_wr(O_H + 32'h00, 64'h0000_0012_3456_7ABC);
    expect_reg(O_H + 32'h00, 64'd0, "RING_BASE with bits above the DMA address width is dropped");
    reg_wr(O_H + 32'h00, 64'h1000_0ABC);
    expect_reg(O_H + 32'h00, 64'h1000_0000, "RING_BASE's low 12 bits read 0");
    reg_wr(O_H + 32'h08, 64'd0);
    expect_reg(O_H + 32'h08, 64'd1, "RING_LOG2 = 0 is dropped");
    reg_wr(O_H + 32'h08, 64'd13);
    expect_reg(O_H + 32'h08, 64'd1, "RING_LOG2 = 13 is dropped");
    reg_wr(O_H + 32'h08, 64'd12);
    expect_reg(O_H + 32'h08, 64'd12, "RING_LOG2 = 12 is taken");
    reg_wr(O_H + 32'h08, 64'd3);
    reg_wr(O_CTRL, 64'h1);
    expect_reg(O_CTRL, 64'h1, "CTRL H2C enable");
    reg_wr(O_H + 32'h00, 64'h1000_2000);
    expect_reg(O_H + 32'h00, 64'h1000_0000, "RING_BASE write while enabled is dropped");
    reg_wr(O_H + 32'h08, 64'd5);
    expect_reg(O_H + 32'h08, 64'd3, "RING_LOG2 write while enabled is dropped");
    // TAIL is the doorbell: taken while enabled. Slot 0 is all zero, so H2C halts on ERR_LEN.
    for (int unsigned i = 0; i < 4; i++) mem_wr(HRING + 8 * i, 64'd0);
    h_log2 = 3;
    reg_wr(O_H + 32'h10, 64'd1);
    expect_reg(O_H + 32'h10, 64'd1, "TAIL write while enabled is taken");
    expect_halt(1'b0, ERR_LEN, 0, "zeroed descriptor");
    soft_reset();
    expect_reg(O_H + 32'h00, 64'h1000_0000, "soft reset keeps RING_BASE");
    expect_reg(O_H + 32'h08, 64'd3, "soft reset keeps RING_LOG2");
    // Bursts: INCR read of 4 words, FIXED read of SCRATCH, INCR write over SCRATCH and LINK.
    reg_rd_burst(O_ID, 3, 2'b01, q);
    `SS_CHECK_EQ(q[0], ID_VALUE, "INCR read beat 0: ID")
    `SS_CHECK_EQ(q[1], 64'h0123_4567_FFFF_FFFF, "INCR read beat 1: SCRATCH")
    `SS_CHECK_EQ(q[2], 64'h11, "INCR read beat 2: LINK")
    `SS_CHECK_EQ(q[3], 64'd0, "INCR read beat 3: unmapped")
    reg_rd_burst(O_SCRATCH, 2, 2'b00, q);
    `SS_CHECK((q[0] == q[1]) && (q[1] == q[2]) && (q[0] == 64'h0123_4567_FFFF_FFFF), "FIXED read repeats SCRATCH")
    q.delete(); sq.delete();
    q.push_back(64'hAAAA_5555_AAAA_5555); sq.push_back(8'hFF);
    q.push_back(64'h1F); sq.push_back(8'hFF);
    reg_wr_burst(O_SCRATCH, 2'b01, q, sq);
    expect_reg(O_SCRATCH, 64'hAAAA_5555_AAAA_5555, "INCR write beat 0 to SCRATCH");
    expect_reg(O_LINK, 64'h11, "INCR write beat 1 to LINK is dropped");
    reg_rd(O_CYCLES, v);
    reg_rd(O_CYCLES, v2);
    `SS_CHECK(v2 > v, "CYCLES counts")
  endtask

  task automatic t_smoke();
    int unsigned lens[12] = '{8, 64, 1184, 2400, 1088, 32, 4096, 4104, 16, 64, 2048, 512};
    int unsigned ks[12]   = '{1, 1, 1, 3, 1, 1, 1, 2, 1, 2, 1, 1};
    set_timing(0, 2);
    init(4, 3);
    foreach (lens[i]) post_packet(lens[i], ks[i]);
    step(64, 2048, 1'b1);
    finish(64, 2048);
  endtask

  task automatic t_backpressure();
    set_timing(60, 10);
    init(3, 3);
    // 8 x 2 KiB = 16 KiB posted; the bench's loop, H2C's read buffer and C2H's input hold ~2 KiB.
    for (int i = 0; i < 8; i++) post_packet(2048, 1);
    reg_wr(O_H + 32'h10, 64'(h_tail));
    repeat (4000) @(negedge clk);
    reap_h2c();
    `SS_CHECK(h_done < 8, $sformatf("H2C stalled with no C2H buffers (%0d of 8 done)", h_done))
    expect_reg(O_C + 32'h18, 64'd0, "C2H did nothing with no descriptors");
    expect_reg(O_STATUS, 64'h1, "STATUS: H2C busy, C2H idle");
    finish(256, 2048);
  endtask

  task automatic t_errors();
    logic [31:0] st;
    // Descriptor errors on H2C: length 0, length 12, length 65544, unaligned and high addresses, and a
    // buffer that starts below 2^32 but runs past it.
    int unsigned bad_len[6] = '{0, 12, 65544, 64, 64, 128};
    longint unsigned bad_addr[6] = '{SRC, SRC, SRC, SRC + 4, 64'h1_0000_0000, 64'hFFFF_FFC0};
    logic [7:0] bad_code[6] = '{ERR_LEN, ERR_LEN, ERR_LEN, ERR_ADDR, ERR_ADDR, ERR_ADDR};
    set_timing(20, 5);
    for (int i = 0; i < 6; i++) begin
      init(3, 3);
      if (i == 1) begin
        post_packet(64, 1);              // one good descriptor first, so the bad one's index is 1
        step(64, 64, 1'b1);
        while (h_done != h_tail) step(64, 64, 1'b0);
      end
      put_desc(1'b0, h_tail, bad_addr[i], bad_len[i], 1'b1);
      h_tail++;
      reg_wr(O_H + 32'h10, 64'(h_tail));
      expect_halt(1'b0, bad_code[i], h_tail - 1, $sformatf("H2C bad descriptor %0d", i));
      st = status_of(1'b0, h_tail - 1);
      `SS_CHECK_EQ(st, ST_DONE | ST_ERR | ST_EOP, "a bad H2C descriptor's status: DONE, ERR, EOP echoed, 0 bytes")
      init(3, 3);
      traffic(4, 8, 512, 2, 64, 512);
    end
    // A bad C2H descriptor (length 0).
    init(3, 3);
    put_desc(1'b1, 0, DST, 0, 1'b0);
    c_tail = 1;
    reg_wr(O_C + 32'h10, 64'd1);
    expect_halt(1'b1, ERR_LEN, 0, "C2H bad descriptor");
    // A C2H buffer that runs past 2^32.
    init(3, 3);
    put_desc(1'b1, 0, 64'hFFFF_FFC0, 128, 1'b0);
    c_tail = 1;
    reg_wr(O_C + 32'h10, 64'd1);
    expect_halt(1'b1, ERR_ADDR, 0, "C2H buffer past 2^32");
    // An error response on an H2C data read: ERR status with EOP, then halt.
    init(3, 3);
    set_err(ERRPG, 1'b1, 1'b0);
    put_desc(1'b0, 0, ERRPG, 64, 1'b1);
    h_tail = 1;
    reg_wr(O_H + 32'h10, 64'd1);
    expect_halt(1'b0, ERR_DATA, 0, "H2C data read error");
    st = status_of(1'b0, 0);
    `SS_CHECK_EQ(st, ST_DONE | ST_ERR | ST_EOP | 32'd64, "H2C data read error status")
    clear_err();
    // An error response on a C2H data write: H2C completes; C2H halts with an ERR status.
    init(3, 3);
    set_err(ERRPG, 1'b0, 1'b1);
    post_packet(64, 1);
    reg_wr(O_H + 32'h10, 64'(h_tail));
    put_desc(1'b1, 0, ERRPG, 64, 1'b0);
    c_tail = 1;
    reg_wr(O_C + 32'h10, 64'd1);
    expect_halt(1'b1, ERR_DATA, 0, "C2H data write error");
    st = status_of(1'b1, 0);
    `SS_CHECK_EQ(st, ST_DONE | ST_ERR | ST_EOP | 32'd64, "C2H data write error status")
    reap_h2c();
    `SS_CHECK_EQ(h_done, 1, "H2C finished its packet")
    clear_err();
    // An error response on the H2C descriptor fetch: halt, no status write.
    init(3, 3);
    put_desc(1'b0, 0, SRC, 64, 1'b1);
    set_err(HRING, 1'b1, 1'b0);
    h_tail = 1;
    reg_wr(O_H + 32'h10, 64'd1);
    expect_halt(1'b0, ERR_FETCH, 0, "H2C fetch error");
    clear_err();
    `SS_CHECK_EQ(status_of(1'b0, 0), 32'd0, "no status write after a fetch error")
    // An error response on the H2C status write.
    init(3, 3);
    put_desc(1'b0, 0, SRC, 64, 1'b1);
    set_err(HRING, 1'b0, 1'b1);
    h_tail = 1;
    reg_wr(O_H + 32'h10, 64'd1);
    expect_halt(1'b0, ERR_STATUS, 0, "H2C status write error");
    clear_err();
    // And a clean run after all of it.
    init(3, 3);
    traffic(16, 8, 2048, 3, 64, 1024);
  endtask

  // Soft reset under traffic (PR #48 review): each round posts random packets, rings the doorbells
  // and waits a random time; the next round's init() then soft-resets with that traffic in flight.
  // a_clr_quiet (ss_dma_twin) checks the DMA port is idle at every clear, and soft_reset() checks
  // what the clear empties. A green run follows the last reset.
  task automatic t_reset();
    set_timing(30, 10);
    for (int r = 0; r < 60; r++) begin
      int unsigned p, n;
      init(4, 4);
      n = urange(1, 8);
      p = 0;
      while (p < n) begin
        int unsigned k;
        k = urange(1, 3);
        if (h_size() - (h_tail - h_done) < k) break;
        post_packet(8 * urange(1, 512), k);
        p++;
      end
      step(8, 4096, 1'b1);
      repeat (urange(0, 400)) @(negedge clk);
    end
    init(5, 5);
    traffic(50, 8, 4096, 4, 8, 4096);
  endtask

  // How long a 1,600-byte job takes behind PF_PCIE's port (ss 7.C, design 1828). Four reads run at
  // once, each +port_lat cycles from its address to its first beat. The default, 229, is fitted: with it
  // 7.B's DMA takes the 836 cycles a job that the kit measured (119,582 jobs/s, bench run 328). 64 jobs,
  // all posted first; the middle 48 are timed at C2H's statuses. Prints DMA_RATE; +max_cycles= is the bar.
  task automatic t_rate();
    int unsigned     lat, maxc, per;
    longint unsigned t8, t56;
    if (!$value$plusargs("port_lat=%d", lat)) lat = 229;
    if (!$value$plusargs("max_cycles=%d", maxc)) maxc = 0;
    set_timing(0, 0);
    u_a.u_mem.set_port(lat, 4);
    u_b.u_mem.set_port(lat, 4);
    init(6, 6);
    for (int i = 0; i < 64; i++) begin
      longint unsigned a;
      post_packet(1600, 1);
      a = DST + 64'(i) * 2048;
      put_desc(1'b1, c_tail, a, 2048, 1'b0);
      cq_addr.push_back(a);
      cq_len.push_back(2048);
      c_out += 2048;
      c_tail++;
    end
    reg_wr(O_C + 32'h10, 64'(c_tail));
    reg_wr(O_H + 32'h10, 64'(h_tail));
    t8  = 0;
    t56 = 0;
    while (c_done < 64) begin
      @(negedge clk);
      reap_h2c();
      reap_c2h();
      if ((c_done >= 8) && (t8 == 0)) t8 = $time / 10;
      if ((c_done >= 56) && (t56 == 0)) t56 = $time / 10;
    end
    per = int'((t56 - t8) / 48);
    $display("DMA_RATE port_lat=%0d reads=4 cycles_per_job=%0d jobs_per_s=%0d", lat, per, 100_000_000 / per);
    if (maxc != 0) `SS_CHECK(per <= maxc, $sformatf("a job takes at most %0d cycles (%0d)", maxc, per))
    finish(2048, 2048);
  endtask

  initial begin
    string test;
    int unsigned v;
    if (!$value$plusargs("test=%s", test)) test = "smoke";
    tb_start("ss_dma_tb", test);
    trng = (tb_seed == 0) ? 32'h1 : (tb_seed ^ 32'h9E37_79B9);
    if ($value$plusargs("twin=%d", v)) twin = (v != 0);
    if ($value$plusargs("leak=%d", v)) leak = (v != 0);
    u_a.u_mem.seed(tb_seed);
    u_b.u_mem.seed(tb_seed);
    if ($value$plusargs("corrupt=%d", v)) u_a.u_mem.corrupt = (v != 0);
    mem_setup();
    repeat (4) @(negedge clk);
    rst_n = 1'b1;
    repeat (4) @(negedge clk);
    case (test)
      "regs":         t_regs();
      "smoke":        t_smoke();
      "sg":           begin set_timing(30, 20); init(5, 5); traffic(300, 8, 4096, 4, 8, 4096); end
      "wrap":         begin set_timing(20, 5); init(1, 1); traffic(200, 8, 256, 2, 8, 128); end
      "backpressure": t_backpressure();
      "errors":       t_errors();
      "reset":        t_reset();
      "rate":         t_rate();
      "rollover":     begin set_timing(0, 0); init(6, 6); traffic(66000, 8, 8, 1, 8, 8); end
      default:        tb_fail($sformatf("unknown +test=%s", test));
    endcase
    tb_done();
  end
endmodule
