// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_dma_host_mem: host memory behind PF_PCIE's AXI slave port, for the ss 4 DMA bench (plan 4.A;
// design 1670, "Testing approach"). An AXI4 responder over a WORDS x 64-bit memory at BASE, with:
//   - random READY gaps and R/B gaps (stall_pct, 0-99) and a random first-beat read latency
//     (0..lat_max), from its own xorshift generator so two copies seeded alike behave alike;
//   - reads returned in order, up to 8 bursts accepted ahead;
//   - per-4 KiB-page permissions: any beat outside a page the test allowed is a failure (the
//     simulation twin of bc2's IOMMU), and pages marked err_rd / err_wr answer SLVERR;
//   - port model (ss 7.C, set_port): a fixed read latency that overlapping reads share, and a limit on
//     the reads accepted ahead, as PF_PCIE has. Off (0, 8 reads) unless a test sets it;
//   - DMA rules: a write into a ring region must be a one-beat status write at slot offset 0x10
//     with strobe 0x0F, issued only after every write into that descriptor's own buffer has had its B.
//   - corrupt: flips bit 0 of the third H2C data beat it returns (neg-dma-plain-corrupt).
// Every failure is counted in ss_tb_pkg (CHECK FAILED), so the run goes red.
`include "ss_tb_defs.svh"
module ss_dma_host_mem #(
  parameter int unsigned     ID_W  = 4,
  parameter longint unsigned BASE  = 64'h1000_0000,
  parameter int unsigned     WORDS = 131072              // 1 MiB
) (
  input  logic            clk,
  input  logic            rst_n,
  input  logic            arvalid,
  output logic            arready,
  input  logic [ID_W-1:0] arid,
  input  logic [31:0]     araddr,
  input  logic [7:0]      arlen,
  input  logic [2:0]      arsize,
  input  logic [1:0]      arburst,
  output logic            rvalid,
  input  logic            rready,
  output logic [ID_W-1:0] rid,
  output logic [63:0]     rdata,
  output logic [1:0]      rresp,
  output logic            rlast,
  input  logic            awvalid,
  output logic            awready,
  input  logic [ID_W-1:0] awid,
  input  logic [31:0]     awaddr,
  input  logic [7:0]      awlen,
  input  logic [2:0]      awsize,
  input  logic [1:0]      awburst,
  input  logic            wvalid,
  output logic            wready,
  input  logic [63:0]     wdata,
  input  logic [7:0]      wstrb,
  input  logic            wlast,
  output logic            bvalid,
  input  logic            bready,
  output logic [ID_W-1:0] bid,
  output logic [1:0]      bresp
);
  localparam int unsigned PAGES = WORDS / 512;

  logic [63:0]     mem [WORDS];
  bit              pg_allow [PAGES];
  bit              pg_err_rd [PAGES];
  bit              pg_err_wr [PAGES];
  bit [31:0]       rng = 32'h1;
  int unsigned     stall_pct = 0;
  int unsigned     lat_max = 0;
  bit              corrupt = 1'b0;
  int unsigned     data_beats = 0;
  longint unsigned ring_lo [2];
  longint unsigned ring_hi [2];
  int unsigned     lat_fix = 0;         // set_port: cycles from a read's AR to its first beat, at least
  bit              hold_w = 1'b0;       // set_hold_w
  int unsigned     rd_max = 8;          // set_port: reads accepted and not finished
  longint unsigned now = 0;             // cycles, for lat_fix
  longint unsigned rq_due [$];          // per accepted read: when its first beat may come
  longint unsigned r_due;
  longint unsigned ow_addr [$];         // writes accepted whose B is not yet taken, oldest first
  int unsigned     ow_id [$];

  longint unsigned rq_addr [$];
  int unsigned     rq_len [$];
  int unsigned     rq_id [$];
  bit              r_act = 1'b0;
  longint unsigned r_addr;
  int unsigned     r_len;
  int unsigned     r_beat;
  int unsigned     r_id;
  int unsigned     r_wait;
  longint unsigned wq_addr [$];
  int unsigned     wq_len [$];
  int unsigned     wq_id [$];
  int unsigned     w_beat = 0;
  bit              w_err = 1'b0;
  int unsigned     bq_id [$];
  bit              bq_err [$];
  int unsigned     bq_wait [$];

  function automatic bit [31:0] rnd();
    rng ^= rng << 13;
    rng ^= rng >> 17;
    rng ^= rng << 5;
    return rng;
  endfunction

  function automatic void bad(string what);
    ss_tb_pkg::check(1'b0, what, `__FILE__, `__LINE__);
  endfunction

  // For the test: seed, memory access, permissions, ring regions.
  function automatic void seed(int unsigned s);
    rng = (s == 0) ? 32'h1 : s;
  endfunction
  function automatic bit in_win(longint unsigned a);
    return (a >= BASE) && (a < BASE + 64'(WORDS) * 8);
  endfunction
  function automatic void wr64(longint unsigned a, logic [63:0] d);
    mem[(a - BASE) >> 3] = d;
  endfunction
  function automatic logic [63:0] rd64(longint unsigned a);
    return mem[(a - BASE) >> 3];
  endfunction
  function automatic void allow(longint unsigned lo, longint unsigned bytes);
    for (longint unsigned p = (lo - BASE) >> 12; p < (lo - BASE + bytes + 4095) >> 12; p++) pg_allow[p] = 1'b1;
  endfunction
  function automatic void set_err(longint unsigned a, bit rd, bit wr);
    pg_err_rd[(a - BASE) >> 12] = rd;
    pg_err_wr[(a - BASE) >> 12] = wr;
  endfunction
  function automatic void clear_err();
    for (int unsigned p = 0; p < PAGES; p++) begin
      pg_err_rd[p] = 1'b0;
      pg_err_wr[p] = 1'b0;
    end
  endfunction
  function automatic void set_ring(int unsigned c2h, longint unsigned lo, longint unsigned bytes);
    ring_lo[c2h] = lo;
    ring_hi[c2h] = lo + bytes;
  endfunction
  // For ss_dma_uvm_tb's memory class, which calls functions only (plan 4.A decision 18).
  function automatic void set_timing(int unsigned stall, int unsigned lat);
    stall_pct = stall;
    lat_max   = lat;
  endfunction
  // While on, no W beat is accepted (dma-starve puts C2H's give-up cycle against it).
  function automatic void set_hold_w(bit on);
    hold_w = on;
  endfunction
  function automatic void set_port(int unsigned lat, int unsigned reads);
    lat_fix = lat;
    rd_max  = reads;
  endfunction
  // A status write at a: is a write into that slot's own buffer still without its B?
  function automatic bit early_status(longint unsigned a);
    longint unsigned lo, len;
    lo  = mem[((a & ~64'h1F) - BASE) >> 3];
    len = mem[((a & ~64'h1F) + 8 - BASE) >> 3] & 64'hFFFF_FFFF;
    foreach (ow_addr[i]) if ((ow_addr[i] >= lo) && (ow_addr[i] < lo + len)) return 1'b1;
    return 1'b0;
  endfunction
  function automatic void set_corrupt(bit on);
    corrupt = on;
  endfunction
  function automatic bit page_ok(longint unsigned a);
    return in_win(a) && pg_allow[(a - BASE) >> 12];
  endfunction
  function automatic bit is_ring(longint unsigned a);
    return ((a >= ring_lo[0]) && (a < ring_hi[0])) || ((a >= ring_lo[1]) && (a < ring_hi[1]));
  endfunction
  function automatic bit go();
    return (rnd() % 100) >= stall_pct;
  endfunction

  always @(posedge clk) begin
    now++;
    if (!rst_n) begin
      arready <= 1'b0;
      rvalid  <= 1'b0;
      rid     <= '0;
      rdata   <= '0;
      rresp   <= '0;
      rlast   <= 1'b0;
      awready <= 1'b0;
      wready  <= 1'b0;
      bvalid  <= 1'b0;
      bid     <= '0;
      bresp   <= '0;
      rq_addr.delete();
      rq_len.delete();
      rq_id.delete();
      rq_due.delete();
      wq_addr.delete();
      wq_len.delete();
      wq_id.delete();
      bq_id.delete();
      bq_err.delete();
      bq_wait.delete();
      r_act  = 1'b0;
      w_beat = 0;
      w_err  = 1'b0;
      ow_addr.delete();
      ow_id.delete();
    end else begin
      // ── AR ──
      if (arvalid && arready) begin
        rq_addr.push_back(araddr);
        rq_len.push_back(arlen);
        rq_id.push_back(arid);
        rq_due.push_back(now + 64'(lat_fix));
      end

      // ── R ──
      if (rvalid && rready) begin
        r_beat++;
        r_addr += 8;
        if (r_beat > r_len) r_act = 1'b0;
      end
      arready <= ((rq_addr.size() + (r_act ? 1 : 0)) < rd_max) && go();
      if (!r_act && (rq_addr.size() > 0)) begin
        r_addr = rq_addr.pop_front();
        r_len  = rq_len.pop_front();
        r_id   = rq_id.pop_front();
        r_due  = rq_due.pop_front();
        r_beat = 0;
        r_act  = 1'b1;
        r_wait = (lat_max == 0) ? 0 : (rnd() % (lat_max + 1));
      end
      if (rvalid && !rready) begin
        // Held (AXI4 A3.2.1): nothing changes.
      end else if (r_act && (r_wait == 0) && (now >= r_due) && go()) begin
        logic [63:0] d;
        rvalid <= 1'b1;
        rid    <= ID_W'(r_id);
        rlast  <= (r_beat == r_len);
        if (!page_ok(r_addr)) begin
          bad($sformatf("stray DMA read at %h (id %0d)", r_addr, r_id));
          rresp <= 2'b10;
          rdata <= '0;
        end else if (pg_err_rd[(r_addr - BASE) >> 12]) begin
          rresp <= 2'b10;
          rdata <= '0;
        end else begin
          d = mem[(r_addr - BASE) >> 3];
          if (corrupt && (r_id == 1)) begin
            data_beats++;
            if (data_beats == 3) d[0] = ~d[0];
          end
          rresp <= 2'b00;
          rdata <= d;
        end
      end else begin
        rvalid <= 1'b0;
        if (r_act && (r_wait > 0)) r_wait--;
      end

      // ── AW ──
      if (awvalid && awready) begin
        if (is_ring(awaddr)) begin
          if (early_status(awaddr)) bad($sformatf("status write at %h before its data's B (id %0d)", awaddr, awid));
          if ((awlen != 0) || (awaddr[4:0] != 5'h10)) bad($sformatf("status write shape: %h len %0d", awaddr, awlen));
        end
        ow_addr.push_back(awaddr);
        ow_id.push_back(awid);
        wq_addr.push_back(awaddr);
        wq_len.push_back(awlen);
        wq_id.push_back(awid);
      end
      awready <= (wq_addr.size() < 8) && go();

      // ── W ──
      if (wvalid && wready) begin
        if (wq_addr.size() == 0) begin
          bad("W beat before its AW");
        end else begin
          longint unsigned a;
          a = wq_addr[0] + 8 * w_beat;
          if (!page_ok(a)) begin
            bad($sformatf("stray DMA write at %h", a));
            w_err = 1'b1;
          end else if (pg_err_wr[(a - BASE) >> 12]) begin
            w_err = 1'b1;
          end else begin
            for (int b = 0; b < 8; b++) if (wstrb[b]) mem[(a - BASE) >> 3][8*b +: 8] = wdata[8*b +: 8];
          end
          if (is_ring(a) && (wstrb != 8'h0F)) bad($sformatf("status write strobe %h", wstrb));
          if (wlast) begin
            bq_id.push_back(wq_id[0]);
            bq_err.push_back(w_err);
            bq_wait.push_back((lat_max == 0) ? 0 : (rnd() % (lat_max + 1)));
            void'(wq_addr.pop_front());
            void'(wq_len.pop_front());
            void'(wq_id.pop_front());
            w_beat = 0;
            w_err  = 1'b0;
          end else begin
            w_beat++;
          end
        end
      end
      wready <= (wq_addr.size() > 0) && go() && !hold_w;

      // ── B ──
      if (bvalid && bready) begin
        foreach (ow_id[i]) begin
          if (ow_id[i] == bid) begin
            ow_id.delete(i);
            ow_addr.delete(i);
            break;
          end
        end
        void'(bq_id.pop_front());
        void'(bq_err.pop_front());
        void'(bq_wait.pop_front());
      end
      if (bvalid && !bready) begin
        // Held.
      end else if ((bq_id.size() > 0) && (bq_wait[0] == 0) && go()) begin
        bvalid <= 1'b1;
        bid    <= ID_W'(bq_id[0]);
        bresp  <= bq_err[0] ? 2'b10 : 2'b00;
      end else begin
        bvalid <= 1'b0;
        if ((bq_id.size() > 0) && (bq_wait[0] > 0)) bq_wait[0]--;
      end
    end
  end
endmodule
