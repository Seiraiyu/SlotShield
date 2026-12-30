// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_dma_host: the host side of every DMA test, ported from ss_dma_tb (decision 20): the rings and
// buffers in host memory, packets posted over 1..k H2C descriptors, C2H buffers topped up, doorbells
// rung, soft reset and halts. Registers are reached only through the register model (frontdoor,
// BAR0). Memory goes through ss_dma_mem_api; both twins get the same descriptors and different
// payloads (payload_mode). It tells the scoreboard everything it posts, and the scoreboard's reap()
// says what has finished. Its own checks (register values) are counted in n_checks.
class ss_dma_host extends uvm_object;
  `uvm_object_utils(ss_dma_host)

  // Host memory layout, as ss_dma_tb's.
  localparam longint unsigned MB    = 64'h1000_0000;
  localparam longint unsigned HRING = MB;
  localparam longint unsigned CRING = MB + 64'h2000;
  localparam longint unsigned SRC   = MB + 64'h1_0000;
  localparam longint unsigned DST   = MB + 64'h5_0000;
  localparam longint unsigned ARENA = 64'h4_0000;
  localparam longint unsigned ERRPG = MB + 64'h9_0000;

  ss_dma_reg_block  rm;
  ss_dma_mem_api    mem;
  ss_dma_scoreboard sb;
  virtual ss_axi_if vif;               // BAR0's, for the clock
  int unsigned      n_checks;
  int unsigned      payload_mode;      // 0: B = A ^ random non-zero; 1: A all zeros, B all ones;
                                       // 2: B = ~A (decision 21)

  int unsigned      h_log2, c_log2;
  int unsigned      h_tail, c_tail;    // free-running; the registers take the low 16 bits
  longint unsigned  src_ptr, dst_ptr, tot_bytes;
  bit [31:0]        trng = 32'h1;

  function new(string name = "ss_dma_host");
    super.new(name);
  endfunction

  function void check(bit ok, string what);
    n_checks++;
    if (!ok) `uvm_error("DMA_HOST", what)
  endfunction

  function void seed(int unsigned s);
    trng = (s == 0) ? 32'h1 : (s ^ 32'h9E37_79B9);
  endfunction

  function bit [31:0] trnd();
    trng ^= trng << 13;
    trng ^= trng >> 17;
    trng ^= trng << 5;
    return trng;
  endfunction

  function int unsigned urange(int unsigned lo, int unsigned hi);
    return lo + (trnd() % (hi - lo + 1));
  endfunction

  function int unsigned h_size(); return 1 << h_log2; endfunction
  function int unsigned c_size(); return 1 << c_log2; endfunction

  // ── registers (frontdoor) ──
  task wr(uvm_reg r, uvm_reg_data_t v);
    uvm_status_e st;
    r.write(st, v);
    check(st == UVM_IS_OK, $sformatf("BAR0 write of %s answered OKAY with its ID", r.get_name()));
  endtask

  task rd(uvm_reg r, output uvm_reg_data_t v);
    uvm_status_e st;
    r.read(st, v);
    check(st == UVM_IS_OK, $sformatf("BAR0 read of %s answered OKAY with its ID and RLAST", r.get_name()));
  endtask

  task expect_reg(uvm_reg r, uvm_reg_data_t exp, string what);
    uvm_reg_data_t v;
    rd(r, v);
    check(v == exp, $sformatf("%s: %s = %h, expected %h", what, r.get_name(), v, exp));
  endtask

  task cycles(int unsigned n);
    repeat (n) @(negedge vif.clk);
  endtask

  // ── memory ──
  function void mem_wr(longint unsigned a, logic [63:0] d);
    mem.wr64(1'b0, a, d);
    mem.wr64(1'b1, a, d);
  endfunction

  function void setup();
    mem.allow(HRING, 4096);
    mem.allow(CRING, 4096);
    mem.allow(SRC, ARENA);
    mem.allow(DST, ARENA);
    mem.allow(ERRPG, 4096);
    mem.set_ring(1'b0, HRING, 4096);
    mem.set_ring(1'b1, CRING, 4096);
  endfunction

  function longint unsigned alloc(bit dst, int unsigned len);
    longint unsigned p;
    longint unsigned gap = 8 * (trnd() % 9);   // random 8-byte offsets: some bursts meet 4 KiB
    p = dst ? dst_ptr : src_ptr;
    if (p + gap + len > ARENA) p = 0;
    else p = p + gap;
    if (dst) dst_ptr = p + len;
    else src_ptr = p + len;
    return (dst ? DST : SRC) + p;
  endfunction

  function void put_desc(bit c2h, int unsigned idx, longint unsigned addr, int unsigned len, bit eop);
    longint unsigned a = (c2h ? CRING : HRING) + 64'((idx & ((1 << (c2h ? c_log2 : h_log2)) - 1)) * 32);
    mem_wr(a, addr);
    mem_wr(a + 8, {31'd0, eop, len});
    mem_wr(a + 16, 64'd0);
    mem_wr(a + 24, 64'd0);
  endfunction

  // One packet of len bytes over k H2C descriptors (k <= free slots).
  function void post_packet(int unsigned len, int unsigned k);
    int unsigned parts[$];
    int unsigned left = len / 8;
    if (k > left) k = left;
    for (int unsigned i = 0; i < k - 1; i++) begin
      int unsigned w = urange(1, left - (k - 1 - i));
      parts.push_back(w);
      left -= w;
    end
    parts.push_back(left);
    foreach (parts[i]) begin
      longint unsigned a = alloc(1'b0, parts[i] * 8);
      bit [63:0]       words[$];
      bit              lasts[$];
      for (int unsigned j = 0; j < parts[i]; j++) begin
        logic [63:0] wa, wb, m;
        wa = {trnd(), trnd()};
        m  = {trnd(), trnd() | 32'h1};          // never zero: the twins' payloads always differ
        case (payload_mode)
          1:       begin wa = '0; wb = '1; end
          2:       wb = ~wa;
          default: wb = wa ^ m;
        endcase
        mem.wr64(1'b0, a + 8 * j, wa);
        mem.wr64(1'b1, a + 8 * j, wb);
        words.push_back(wa);
        lasts.push_back((i == parts.size() - 1) && (j == parts[i] - 1));
      end
      put_desc(1'b0, h_tail, a, parts[i] * 8, i == parts.size() - 1);
      sb.post_h2c(a, parts[i] * 8, i == parts.size() - 1, words, lasts);
      h_tail++;
    end
    tot_bytes += len;
  endfunction

  // One step: top up C2H buffers, ring the doorbells, reap, wait a little.
  task step(int unsigned cmin, int unsigned cmax, bit h_posted);
    bit c_posted = 1'b0;
    while (((c_tail - sb.c_done) < c_size()) && (sb.c_cons + sb.c_out < tot_bytes)) begin
      int unsigned     len = 8 * urange(cmin / 8, cmax / 8);
      longint unsigned a = alloc(1'b1, len);
      put_desc(1'b1, c_tail, a, len, 1'b0);
      sb.post_c2h(a, len);
      c_tail++;
      c_posted = 1'b1;
    end
    if (h_posted) wr(rm.h2c.tail, h_tail & 16'hFFFF);
    if (c_posted) wr(rm.c2h.tail, c_tail & 16'hFFFF);
    sb.reap();
    cycles(8);
  endtask

  // A status word in twin A's memory; both twins must have written the same one.
  function bit [31:0] status(bit c2h, int unsigned idx);
    longint unsigned a = (c2h ? CRING : HRING) + 64'((idx & ((1 << (c2h ? c_log2 : h_log2)) - 1)) * 32) + 16;
    logic [63:0]     va = mem.rd64(1'b0, a);
    if (mem.twin_on()) check(mem.rd64(1'b1, a) === va, $sformatf("both twins wrote the same status word at %08h", a));
    return va[31:0];
  endfunction

  // Soft reset: request it, wait for it, and check what it clears.
  task soft_reset();
    uvm_reg_data_t v = 64'h100;
    wr(rm.ctrl, 64'h100);
    for (int i = 0; (i < 100) && v[8]; i++) rd(rm.ctrl, v);
    check(v == 64'd0, "soft reset finished: CTRL enables and request clear");
    expect_reg(rm.status, 0, "soft reset: STATUS clear");
    expect_reg(rm.h2c.tail, 0, "soft reset: H2C TAIL 0");
    expect_reg(rm.h2c.head, 0, "soft reset: H2C HEAD 0");
    expect_reg(rm.h2c.bytes, 0, "soft reset: H2C BYTES 0");
    expect_reg(rm.h2c.err, 0, "soft reset: H2C ERR 0");
    expect_reg(rm.c2h.tail, 0, "soft reset: C2H TAIL 0");
    expect_reg(rm.c2h.head, 0, "soft reset: C2H HEAD 0");
    expect_reg(rm.c2h.bytes, 0, "soft reset: C2H BYTES 0");
    expect_reg(rm.c2h.err, 0, "soft reset: C2H ERR 0");
  endtask

  // A soft reset, then rings, registers, host and scoreboard back to empty; both channels enabled.
  task init(int unsigned hl2, int unsigned cl2, bit wire_chk = 1'b1);
    soft_reset();
    h_log2 = hl2;
    c_log2 = cl2;
    h_tail = 0; c_tail = 0;
    src_ptr = 0; dst_ptr = 0; tot_bytes = 0;
    sb.restart(HRING, hl2, CRING, cl2);
    sb.wire_on = wire_chk;
    for (int unsigned i = 0; i < 512; i++) begin
      mem_wr(HRING + 8 * i, 64'd0);
      mem_wr(CRING + 8 * i, 64'd0);
    end
    wr(rm.h2c.base, HRING);
    wr(rm.h2c.log2, hl2);
    wr(rm.c2h.base, CRING);
    wr(rm.c2h.log2, cl2);
    wr(rm.ctrl, 64'h3);
  endtask

  // Everything posted is through; HEADs, counters and STATUS agree.
  task finish(int unsigned cmin, int unsigned cmax);
    uvm_reg_data_t v;
    while ((sb.h_done != h_tail) || (sb.c_cons < tot_bytes)) step(cmin, cmax, 1'b0);
    cycles(20);
    check(sb.c_done == c_tail, "every C2H buffer posted was used");
    check(sb.exp_w.size() == 0, "C2H received the whole H2C stream");
    expect_reg(rm.h2c.head, h_tail & 16'hFFFF, "H2C HEAD = TAIL");
    expect_reg(rm.c2h.head, c_tail & 16'hFFFF, "C2H HEAD = TAIL");
    expect_reg(rm.h2c.bytes, sb.h_bytes_done, "H2C BYTES");
    expect_reg(rm.c2h.bytes, sb.c_cons, "C2H BYTES");
    expect_reg(rm.h2c.err, 0, "H2C ERR");
    expect_reg(rm.c2h.err, 0, "C2H ERR");
    expect_reg(rm.status, 0, "STATUS: both idle, neither halted");
    rd(rm.h2c.busy, v);
    check(v > 0, "H2C BUSY_CYCLES counted");
  endtask

  // npk random packets of minl..maxl bytes over 1..maxk descriptors; C2H buffers cmin..cmax.
  task traffic(int unsigned npk, int unsigned minl, int unsigned maxl, int unsigned maxk,
               int unsigned cmin, int unsigned cmax);
    int unsigned p = 0;
    while ((p < npk) || (sb.h_done != h_tail) || (sb.c_cons < tot_bytes)) begin
      bit posted = 1'b0;
      while (p < npk) begin
        int unsigned k = urange(1, maxk);
        if (h_size() - (h_tail - sb.h_done) < k) break;
        post_packet(8 * urange(minl / 8, maxl / 8), k);
        p++;
        posted = 1'b1;
      end
      step(cmin, cmax, posted);
    end
    finish(cmin, cmax);
  endtask

  // Wait until STATUS shows the channel halted, then check ERR and that the halt cleared its enable.
  task expect_halt(bit c2h, bit [7:0] code, int unsigned idx, string what);
    uvm_reg_data_t v = 0;
    for (int i = 0; (i < 4000) && !v[c2h ? 9 : 8]; i++) rd(rm.status, v);
    check(v[c2h ? 9 : 8], {what, ": channel halted"});
    expect_reg(c2h ? rm.c2h.err : rm.h2c.err, {32'd0, 16'(idx), 8'd0, code}, {what, ": ERR code and index"});
    rd(rm.ctrl, v);
    check(v[c2h ? 1 : 0] == 1'b0, {what, ": the halt cleared the channel's enable (design 1670 error table)"});
  endtask
endclass
