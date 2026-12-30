// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_dma_scoreboard: what the DMA must have done, checked two ways (design 1670, "Testing approach";
// decision 20). The host model (ss_dma_host) tells it every descriptor it posts.
//  - On the wire, from ss_axi_slv_agent's monitor (twin A's DMA port), as each burst finishes:
//    descriptor fetches read the next 1 to 8 posted ring slots (4 beats each) and never run past the
//    end of the ring or an aligned group of 8 (ss 7.C); H2C data reads walk each posted buffer in
//    order and return the posted words; C2H data writes fill each posted buffer from its start with
//    the H2C stream, full strobes; each status write is one beat at slot + 0x10 with strobe 0x0F and
//    the word the descriptor earned, in ring order. The next C2H buffer's data may be written before
//    this one's status (ss 7.C), so a closed buffer waits in wcs_* for it. Every response is OKAY.
//  - In memory, as ss_dma_tb's reap_* do, when the host reaps: each status word, both twins equal;
//    every C2H buffer against the H2C stream; EOP where a packet ends; a buffer without EOP is full.
// wire_on = 0 stops the wire checks (the errors test's injected faults); restart() forgets everything
// (a soft reset). Every check is counted in n_checks.
class ss_dma_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(ss_dma_scoreboard)
  uvm_analysis_imp #(ss_axi_item, ss_dma_scoreboard) dma_imp;
  ss_dma_mem_api   mem;
  int unsigned     n_checks;
  bit              wire_on = 1'b1;
  int unsigned     n_wire;            // bursts checked on the wire

  // The rings (set by the host at init).
  longint unsigned h_ring, c_ring;
  int unsigned     h_log2, c_log2;

  // Memory reap state (ss_dma_tb's).
  bit [63:0]       exp_w[$];          // the H2C stream, word by word
  bit              exp_last[$];
  int unsigned     hq_len[$];         // posted H2C descriptors not yet reaped
  bit              hq_eop[$];
  longint unsigned cq_addr[$];        // posted C2H buffers not yet reaped
  int unsigned     cq_len[$];
  int unsigned     h_posted, c_posted, h_done, c_done;
  longint unsigned c_cons, h_bytes_done;
  longint unsigned c_out;             // bytes of C2H buffers posted and not yet reaped

  // Wire state.
  int unsigned     h_fetch, c_fetch;  // descriptors fetched
  int unsigned     h_reads, c_reads;  // and the reads that took
  longint unsigned wh_addr[$];        // H2C buffers whose data reads are still due
  int unsigned     wh_len[$];
  bit              wh_eop[$];
  int unsigned     wh_off;
  int unsigned     ws_len[$];         // H2C descriptors read, status write still due
  bit              ws_eop[$];
  int unsigned     h_status;          // H2C status writes seen
  bit [63:0]       wr_w[$];           // the stream as H2C data reads must return it
  bit [63:0]       wc_w[$];           // the stream as C2H data writes must carry it
  bit              wc_last[$];
  longint unsigned wc_addr[$];        // C2H buffers, in ring order
  int unsigned     wc_len[$];
  int unsigned     wc_off;
  int unsigned     wcs_len[$];        // C2H buffers closed (full, or a packet ended), status write due
  bit              wcs_eop[$];
  int unsigned     c_status;          // C2H status writes seen

  function new(string name, uvm_component parent);
    super.new(name, parent);
    dma_imp = new("dma_imp", this);
  endfunction

  protected function void chk(bit ok, string id, string what);
    n_checks++;
    if (!ok) `uvm_error(id, what)
  endfunction

  // ── from the host ──
  function void restart(longint unsigned hr, int unsigned hl2, longint unsigned cr, int unsigned cl2);
    h_ring = hr; h_log2 = hl2; c_ring = cr; c_log2 = cl2;
    exp_w.delete(); exp_last.delete(); hq_len.delete(); hq_eop.delete(); cq_addr.delete(); cq_len.delete();
    h_posted = 0; c_posted = 0; h_done = 0; c_done = 0; c_cons = 0; h_bytes_done = 0; c_out = 0;
    h_fetch = 0; c_fetch = 0; h_status = 0;
    h_reads = 0; c_reads = 0;
    wh_addr.delete(); wh_len.delete(); wh_eop.delete(); wh_off = 0;
    ws_len.delete(); ws_eop.delete();
    wr_w.delete(); wc_w.delete(); wc_last.delete();
    wc_addr.delete(); wc_len.delete(); wc_off = 0;
    wcs_len.delete(); wcs_eop.delete(); c_status = 0;
  endfunction

  // One H2C descriptor: its buffer, and the words it holds in twin A's memory.
  function void post_h2c(longint unsigned addr, int unsigned len, bit eop, const ref bit [63:0] w[$],
                         const ref bit l[$]);
    hq_len.push_back(len);
    hq_eop.push_back(eop);
    wh_addr.push_back(addr);
    wh_len.push_back(len);
    wh_eop.push_back(eop);
    foreach (w[i]) begin
      exp_w.push_back(w[i]);
      exp_last.push_back(l[i]);
      wr_w.push_back(w[i]);
      wc_w.push_back(w[i]);
      wc_last.push_back(l[i]);
    end
    h_posted++;
  endfunction

  function void post_c2h(longint unsigned addr, int unsigned len);
    cq_addr.push_back(addr);
    cq_len.push_back(len);
    wc_addr.push_back(addr);
    wc_len.push_back(len);
    c_out += len;
    c_posted++;
  endfunction

  protected function longint unsigned slot(bit c2h, int unsigned idx);
    return (c2h ? c_ring : h_ring) + 64'((idx & ((1 << (c2h ? c_log2 : h_log2)) - 1)) * 32);
  endfunction

  // One descriptor batch: from the next slot, whole descriptors, only posted ones, inside one aligned
  // group of 8 slots (or the ring, if it is smaller).
  protected function void fetch(ss_axi_item it, bit c2h, ref int unsigned idx, input int unsigned posted);
    int unsigned n   = (int'(it.len) + 1) / 4;
    int unsigned sz  = 1 << (c2h ? c_log2 : h_log2);
    int unsigned grp = (sz < 8) ? sz : 8;
    chk((it.addr == 32'(slot(c2h, idx))) && (it.len[1:0] == 2'd3) && ((idx % grp) + n <= grp) && (idx + n <= posted),
        "DMA_WIRE", $sformatf("%s descriptor fetch %0d: %s, expected slot %08h, %0d posted", c2h ? "C2H" : "H2C", idx,
                              it.convert2string(), slot(c2h, idx), posted));
    idx += n;
    if (c2h) c_reads++;
    else h_reads++;
  endfunction

  // ── the wire ──
  virtual function void write(ss_axi_item it);
    if (!wire_on) return;
    n_wire++;
    chk(it.resp == 2'b00, "DMA_WIRE", {"a response that isn't OKAY: ", it.convert2string()});
    chk(it.rlast_ok, "DMA_WIRE", {"RLAST misplaced: ", it.convert2string()});
    if (!it.write) begin
      case (it.id)
        4'(ssDmaPkg::ID_H2C_DESC): fetch(it, 1'b0, h_fetch, h_posted);
        4'(ssDmaPkg::ID_C2H_DESC): fetch(it, 1'b1, c_fetch, c_posted);
        4'(ssDmaPkg::ID_H2C_DATA): h2c_data(it);
        default: chk(1'b0, "DMA_WIRE", {"read with an unknown ID: ", it.convert2string()});
      endcase
    end else begin
      case (it.id)
        4'(ssDmaPkg::WID_H2C): h2c_status(it);
        4'(ssDmaPkg::WID_C2H): c2h_write(it);
        default: chk(1'b0, "DMA_WIRE", {"write with an unknown ID: ", it.convert2string()});
      endcase
    end
  endfunction

  protected function void h2c_data(ss_axi_item it);
    if (wh_addr.size() == 0) begin
      chk(1'b0, "DMA_WIRE", {"H2C data read with no buffer due: ", it.convert2string()});
      return;
    end
    chk(it.addr == 32'(wh_addr[0] + wh_off), "DMA_WIRE",
        $sformatf("H2C data read at %08h, expected %08h (buffer %08h + %0d)", it.addr, wh_addr[0] + wh_off, wh_addr[0], wh_off));
    foreach (it.data[i]) begin
      if (wr_w.size() == 0) begin
        chk(1'b0, "DMA_DATA", "H2C read more words than were posted");
        break;
      end
      chk(it.data[i] == wr_w[0], "DMA_DATA",
          $sformatf("H2C data read %08h beat %0d: got %016h, posted %016h", it.addr, i, it.data[i], wr_w[0]));
      void'(wr_w.pop_front());
    end
    wh_off += 8 * it.data.size();
    if (wh_off >= wh_len[0]) begin
      chk(wh_off == wh_len[0], "DMA_WIRE", $sformatf("H2C read %0d bytes of a %0d-byte buffer", wh_off, wh_len[0]));
      ws_len.push_back(wh_len[0]);
      ws_eop.push_back(wh_eop[0]);
      void'(wh_addr.pop_front());
      void'(wh_len.pop_front());
      void'(wh_eop.pop_front());
      wh_off = 0;
    end
  endfunction

  protected function void h2c_status(ss_axi_item it);
    bit [31:0] exp;
    if (ws_len.size() == 0) begin
      chk(1'b0, "DMA_WIRE", {"H2C status write before its data was read: ", it.convert2string()});
      return;
    end
    exp = ssDmaPkg::ST_DONE | (ws_eop[0] ? ssDmaPkg::ST_EOP : 32'd0) | ws_len[0];
    chk((it.addr == 32'(slot(1'b0, h_status) + 16)) && (it.len == 8'd0) && (it.strb[0] == 8'h0F)
        && (it.data[0][31:0] == exp), "DMA_WIRE",
        $sformatf("H2C status write %0d: %s data %08h strb %02h, expected at %08h data %08h",
                  h_status, it.convert2string(), it.data[0][31:0], it.strb[0], slot(1'b0, h_status) + 16, exp));
    void'(ws_len.pop_front());
    void'(ws_eop.pop_front());
    h_status++;
  endfunction

  // The status write of the oldest closed C2H buffer.
  protected function void c2h_status(ss_axi_item it);
    bit [31:0] exp;
    if (wcs_len.size() == 0) begin
      chk(1'b0, "DMA_WIRE", {"C2H status write with no buffer closed: ", it.convert2string()});
      return;
    end
    exp = ssDmaPkg::ST_DONE | (wcs_eop[0] ? ssDmaPkg::ST_EOP : 32'd0) | wcs_len[0];
    chk((it.addr == 32'(slot(1'b1, c_status) + 16)) && (it.len == 8'd0) && (it.strb[0] == 8'h0F)
        && (it.data[0][31:0] == exp), "DMA_WIRE",
        $sformatf("C2H status write %0d: %s data %08h strb %02h, expected at %08h data %08h", c_status,
                  it.convert2string(), it.data[0][31:0], it.strb[0], slot(1'b1, c_status) + 16, exp));
    void'(wcs_len.pop_front());
    void'(wcs_eop.pop_front());
    c_status++;
  endfunction

  protected function void c2h_write(ss_axi_item it);
    bit eop = 1'b0;
    if ((it.addr >= 32'(c_ring)) && (it.addr < 32'(c_ring + 64'(32 << c_log2)))) begin
      c2h_status(it);
      return;
    end
    if (wc_addr.size() == 0) begin
      chk(1'b0, "DMA_WIRE", {"C2H write with no buffer posted: ", it.convert2string()});
      return;
    end
    chk(it.addr == 32'(wc_addr[0] + wc_off), "DMA_WIRE",
        $sformatf("C2H data write at %08h, expected %08h (buffer %08h + %0d)", it.addr, wc_addr[0] + wc_off, wc_addr[0], wc_off));
    chk(wc_off + 8 * it.data.size() <= wc_len[0], "DMA_WIRE",
        $sformatf("C2H wrote past a %0d-byte buffer", wc_len[0]));
    foreach (it.data[i]) begin
      if (wc_w.size() == 0) begin
        chk(1'b0, "DMA_DATA", "C2H wrote more words than H2C sent");
        break;
      end
      chk((it.data[i] == wc_w[0]) && (it.strb[i] == 8'hFF), "DMA_DATA",
          $sformatf("C2H data write %08h beat %0d: got %016h strb %02h, expected %016h", it.addr, i, it.data[i],
                    it.strb[i], wc_w[0]));
      chk(!eop, "DMA_WIRE", "C2H kept writing a buffer after its packet ended");
      eop = wc_last[0];
      void'(wc_w.pop_front());
      void'(wc_last.pop_front());
    end
    wc_off += 8 * it.data.size();
    if (eop || (wc_off >= wc_len[0])) begin
      wcs_len.push_back(wc_off);
      wcs_eop.push_back(eop);
      void'(wc_addr.pop_front());
      void'(wc_len.pop_front());
      wc_off = 0;
    end
  endfunction

  // ── memory, as ss_dma_tb's reap_h2c and reap_c2h ──
  protected function bit [31:0] status_of(bit c2h, int unsigned idx);
    longint unsigned a = slot(c2h, idx) + 16;
    logic [63:0]     va = mem.rd64(1'b0, a);
    if (mem.twin_on()) begin
      logic [63:0] vb = mem.rd64(1'b1, a);
      if (va !== vb) chk(1'b0, "DMA_TWIN", $sformatf("status at %08h: twin A %016h, twin B %016h", a, va, vb));
    end
    return va[31:0];
  endfunction

  // Each reaped C2H buffer's words, as read from host memory, and whether its status had EOP. Empty
  // here; ss_mlkem_sys_sb rebuilds the engine's answers from it (plan 5.C).
  protected virtual function void c2h_buf(const ref bit [63:0] w[$], input bit eop);
  endfunction

  function void reap();
    while (h_done != h_posted) begin
      bit [31:0] st = status_of(1'b0, h_done);
      bit [31:0] exp;
      if (!st[31]) break;
      exp = ssDmaPkg::ST_DONE | (hq_eop[0] ? ssDmaPkg::ST_EOP : 32'd0) | hq_len[0];
      chk(st == exp, "DMA_STATUS", $sformatf("H2C status of descriptor %0d: got %08h, expected %08h", h_done, st, exp));
      h_bytes_done += hq_len[0];
      void'(hq_len.pop_front());
      void'(hq_eop.pop_front());
      h_done++;
    end
    while (c_done != c_posted) begin
      bit [31:0]   st = status_of(1'b1, c_done);
      int unsigned n;
      bit          last = 1'b0;
      bit [63:0]   bw[$];
      if (!st[31]) break;
      n = st[16:0];
      chk(!st[30], "DMA_STATUS", $sformatf("C2H descriptor %0d has ERR", c_done));
      chk((n > 0) && (n <= cq_len[0]) && (n % 8 == 0), "DMA_STATUS", $sformatf("C2H descriptor %0d: %0d bytes", c_done, n));
      for (int unsigned i = 0; i < n / 8; i++) begin
        logic [63:0] got;
        if (exp_w.size() == 0) begin
          chk(1'b0, "DMA_DATA", "C2H wrote more than H2C sent");
          break;
        end
        got = mem.rd64(1'b0, cq_addr[0] + 8 * i);
        bw.push_back(got);
        chk(got === exp_w[0], "DMA_DATA", $sformatf("C2H descriptor %0d word %0d: got %016h, expected %016h", c_done, i, got, exp_w[0]));
        chk(!last, "DMA_DATA", "a packet ended before the end of its C2H buffer");
        last = exp_last[0];
        void'(exp_w.pop_front());
        void'(exp_last.pop_front());
      end
      chk(st[29] == last, "DMA_STATUS", $sformatf("C2H descriptor %0d EOP", c_done));
      if (!last) chk(n == cq_len[0], "DMA_STATUS", "a C2H buffer without EOP is full");
      c2h_buf(bw, st[29]);
      c_cons += n;
      c_out -= cq_len[0];
      void'(cq_addr.pop_front());
      void'(cq_len.pop_front());
      c_done++;
    end
  endfunction

  // Not counted: a test that did nothing must still end "made no checks".
  virtual function void check_phase(uvm_phase phase);
    if (!wire_on) return;
    if ((exp_w.size() != 0) || (wr_w.size() != 0) || (wc_w.size() != 0) || (ws_len.size() != 0) || (wcs_len.size() != 0)
        || (wh_addr.size() != 0))
      `uvm_error("DMA_LEFT", $sformatf("left over: %0d words unreaped, %0d unread, %0d unwritten; %0d H2C buffers unread, %0d H2C and %0d C2H statuses unwritten",
                                       exp_w.size(), wr_w.size(), wc_w.size(), wh_addr.size(), ws_len.size(), wcs_len.size()))
  endfunction
endclass
