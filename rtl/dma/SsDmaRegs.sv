// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsDmaRegs: the BAR0 register block of the ss 4 DMA (design 1670, "Register map"), an AXI4 slave
// behind PF_PCIE's AXI master. It replaces env 2.B's SsPcieAxiResp (in plan 4.B) and keeps that
// responder's behaviour: 64-bit words, byte strobes honoured, INCR and FIXED bursts (WRAP treated
// as INCR), one write and one read burst at a time, every response OKAY, only address bits [11:3]
// decoded so the 4 KiB window aliases across the BAR.
// Rules: read-only registers ignore writes; unlisted offsets read 0 and drop writes; RING_BASE and
// RING_LOG2 writes are dropped while that channel is enabled, as are a RING_LOG2 outside 1..12 and a
// RING_BASE with bits at or above DMA_ADDR_W set (RING_BASE's low 12 bits always read 0). TAIL is
// the doorbell and may be written any time. CTRL[8] asks for a soft reset: the channels start
// nothing new (o_stop) and once both report quiet, o_clr pulses for one cycle, which returns the
// channels and FIFOs to power-on state and clears the enables and the TAILs here. RING_BASE and
// RING_LOG2 survive it. Read data is registered when the address is taken, so it stays stable
// while RVALID waits (AXI4 A3.2.1) even though the counters keep moving.
// No secrets pass through it (not engine RTL).
// v3 (ss 6.B): IRQ_EN (RW, [1:0]) and IRQ_PEND (RW1C, [1:0]) with o_irq, and LINK[15:8] = i_irq_hw.
// v4 (ss 7.D): the ENG_* registers, for SsCluster.
// v4 (ss 7.C): IRQ_HOLD (RW, [9:0]), the least time between two interrupts, in microseconds.
`default_nettype none
module SsDmaRegs #(
  parameter int unsigned ADDR_W     = 32,
  parameter int unsigned ID_W       = 4,
  parameter int unsigned DMA_ADDR_W = 32,
  parameter int unsigned CLK_MHZ    = 100    // i_clk in MHz: IRQ_HOLD counts microseconds
) (
  input  var logic              i_clk,
  input  var logic              i_rst_n,
  // AXI4 slave (PF_PCIE's BAR0 master).
  input  var logic              i_awvalid,
  output var logic              o_awready,
  input  var logic [ID_W-1:0]   i_awid,
  input  var logic [ADDR_W-1:0] i_awaddr,
  input  var logic [7:0]        i_awlen,     // unused: the write burst ends on WLAST
  input  var logic [2:0]        i_awsize,
  input  var logic [1:0]        i_awburst,
  input  var logic              i_wvalid,
  output var logic              o_wready,
  input  var logic [63:0]       i_wdata,
  input  var logic [7:0]        i_wstrb,
  input  var logic              i_wlast,
  output var logic              o_bvalid,
  input  var logic              i_bready,
  output var logic [ID_W-1:0]   o_bid,
  output var logic [1:0]        o_bresp,
  input  var logic              i_arvalid,
  output var logic              o_arready,
  input  var logic [ID_W-1:0]   i_arid,
  input  var logic [ADDR_W-1:0] i_araddr,
  input  var logic [7:0]        i_arlen,
  input  var logic [2:0]        i_arsize,
  input  var logic [1:0]        i_arburst,
  output var logic              o_rvalid,
  input  var logic              i_rready,
  output var logic [ID_W-1:0]   o_rid,
  output var logic [63:0]       o_rdata,
  output var logic [1:0]        o_rresp,
  output var logic              o_rlast,
  // Status in.
  input  var logic [4:0]        i_link,      // LTSSM, already synchronised
  input  var logic [15:0]       i_h_head,
  input  var logic [63:0]       i_h_bytes,
  input  var logic [63:0]       i_h_busy_cycles,
  input  var logic [7:0]        i_h_err,
  input  var logic [15:0]       i_h_err_idx,
  input  var logic              i_h_busy,
  input  var logic              i_h_halted,
  input  var logic              i_h_quiet,
  input  var logic [15:0]       i_c_head,
  input  var logic [63:0]       i_c_bytes,
  input  var logic [63:0]       i_c_busy_cycles,
  input  var logic [7:0]        i_c_err,
  input  var logic [15:0]       i_c_err_idx,
  input  var logic              i_c_busy,
  input  var logic              i_c_halted,
  input  var logic              i_c_quiet,
  input  var logic              i_c_eop_done, // ss 6.B: C2H wrote a status with EOP (IRQ_PEND[0])
  input  var logic [7:0]        i_irq_hw,     // ss 6.B: the shell's interrupt-path status, LINK[15:8]
  input  var ssDmaPkg::eng_t    i_eng,        // ss 7.D: SsCluster's status, or 0
  // Control out.
  output var logic              o_h_enable,
  output var logic [63:0]       o_h_ring_base,
  output var logic [3:0]        o_h_ring_log2,
  output var logic [15:0]       o_h_tail,
  output var logic              o_c_enable,
  output var logic [63:0]       o_c_ring_base,
  output var logic [3:0]        o_c_ring_log2,
  output var logic [15:0]       o_c_tail,
  output var logic              o_stop,
  output var logic              o_clr,
  output var logic [7:0]        o_eng_en,     // ss 7.D: ENG_EN
  output var logic [7:0]        o_eng_rst,    // ss 7.D: ENG_RESET, one cycle for each bit written as 1
  output var logic              o_irq         // ss 6.B: one cycle per interrupt (see "interrupts" below)
);
  import ssDmaPkg::*;

  localparam bit [1:0] RESP_OKAY   = 2'b00;
  localparam bit [1:0] BURST_FIXED = 2'b00;
  localparam bit [1:0] W_ADDR      = 2'd0;
  localparam bit [1:0] W_DATA      = 2'd1;
  localparam bit [1:0] W_RESP      = 2'd2;
  localparam bit       R_ADDR      = 1'b0;
  localparam bit       R_DATA      = 1'b1;

  // The next beat's address: +2^size for INCR (and WRAP), unchanged for FIXED.
  function automatic logic [ADDR_W-1:0] f_next(
    input logic [ADDR_W-1:0] a, input logic [2:0] size, input logic [1:0] burst
  );
    if (burst == BURST_FIXED) f_next = a;
    else f_next = a + (ADDR_W'(1) << size);
  endfunction

  // WSTRB widened to a bit mask.
  function automatic logic [63:0] f_mask(input logic [7:0] strb);
    for (int b = 0; b < 8; b++) f_mask[8*b +: 8] = {8{strb[b]}};
  endfunction

  // A base address is accepted only if no bit at or above DMA_ADDR_W is set.
  function automatic logic f_base_ok(input logic [63:0] v);
    if (DMA_ADDR_W >= 64) f_base_ok = 1'b1;
    else f_base_ok = ((v >> DMA_ADDR_W) == 64'd0);
  endfunction

  logic [63:0] scratch_q;
  logic        h_en_q;
  logic        c_en_q;
  logic [63:0] h_base_q;
  logic [63:0] c_base_q;
  logic [3:0]  h_log2_q;
  logic [3:0]  c_log2_q;
  logic [15:0] h_tail_q;
  logic [15:0] c_tail_q;
  logic        rst_pend_q;
  logic        clr_q;
  logic [63:0] cycles_q;

  assign o_h_enable    = h_en_q;
  assign o_c_enable    = c_en_q;
  assign o_h_ring_base = h_base_q;
  assign o_c_ring_base = c_base_q;
  assign o_h_ring_log2 = h_log2_q;
  assign o_c_ring_log2 = c_log2_q;
  assign o_h_tail      = h_tail_q;
  assign o_c_tail      = c_tail_q;
  assign o_stop        = rst_pend_q;
  assign o_clr         = clr_q;

  // ── write channel ──────────────────────────────────────────────────────────
  logic [1:0]        wstate;
  logic [ADDR_W-1:0] waddr;
  logic [2:0]        wsize;
  logic [1:0]        wburst;
  logic [63:0]       wmask;
  logic              wbeat;
  logic [8:0]        widx;
  // Each writable register's value after this beat's strobes.
  logic [63:0]       nv_scratch;
  logic [63:0]       nv_ctrl;
  logic [63:0]       nv_h_base;
  logic [63:0]       nv_c_base;
  logic [63:0]       nv_h_log2;
  logic [63:0]       nv_c_log2;
  logic [63:0]       nv_h_tail;
  logic [63:0]       nv_c_tail;

  assign o_awready  = (wstate == W_ADDR);
  assign o_wready   = (wstate == W_DATA);
  assign o_bvalid   = (wstate == W_RESP);
  assign o_bresp    = RESP_OKAY;
  assign wmask      = f_mask(i_wstrb);
  assign wbeat      = (wstate == W_DATA) && i_wvalid;
  assign widx       = waddr[11:3];
  assign nv_scratch = (scratch_q & ~wmask) | (i_wdata & wmask);
  assign nv_ctrl    = ({62'd0, c_en_q, h_en_q} & ~wmask) | (i_wdata & wmask);
  assign nv_h_base  = ((h_base_q & ~wmask) | (i_wdata & wmask)) & ~64'hFFF;
  assign nv_c_base  = ((c_base_q & ~wmask) | (i_wdata & wmask)) & ~64'hFFF;
  assign nv_h_log2  = ({60'd0, h_log2_q} & ~wmask) | (i_wdata & wmask);
  assign nv_c_log2  = ({60'd0, c_log2_q} & ~wmask) | (i_wdata & wmask);
  assign nv_h_tail  = ({48'd0, h_tail_q} & ~wmask) | (i_wdata & wmask);
  assign nv_c_tail  = ({48'd0, c_tail_q} & ~wmask) | (i_wdata & wmask);

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      wstate <= W_ADDR;
      waddr  <= '0;
      wsize  <= '0;
      wburst <= '0;
      o_bid  <= '0;
    end else begin
      case (wstate)
        W_ADDR: begin
          if (i_awvalid) begin
            wstate <= W_DATA;
            waddr  <= i_awaddr;
            wsize  <= i_awsize;
            wburst <= i_awburst;
            o_bid  <= i_awid;
          end else begin
            wstate <= W_ADDR;
          end
        end
        W_DATA: begin
          if (i_wvalid) begin
            waddr <= f_next(waddr, wsize, wburst);
            if (i_wlast) wstate <= W_RESP;
            else wstate <= W_DATA;
          end else begin
            wstate <= W_DATA;
          end
        end
        W_RESP: begin
          if (i_bready) wstate <= W_ADDR;
          else wstate <= W_RESP;
        end
        default: wstate <= W_ADDR;
      endcase
    end
  end

  // The registers. o_clr has priority over a write in the same cycle.
  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      scratch_q <= '0;
      h_en_q    <= 1'b0;
      c_en_q    <= 1'b0;
      h_base_q  <= '0;
      c_base_q  <= '0;
      h_log2_q  <= 4'd1;
      c_log2_q  <= 4'd1;
      h_tail_q  <= '0;
      c_tail_q  <= '0;
    end else if (clr_q) begin
      scratch_q <= scratch_q;
      h_en_q    <= 1'b0;
      c_en_q    <= 1'b0;
      h_base_q  <= h_base_q;
      c_base_q  <= c_base_q;
      h_log2_q  <= h_log2_q;
      c_log2_q  <= c_log2_q;
      h_tail_q  <= '0;
      c_tail_q  <= '0;
    end else if (wbeat) begin
      if (widx == R_SCRATCH) scratch_q <= nv_scratch;
      else scratch_q <= scratch_q;
      if (widx == R_CTRL) begin
        h_en_q <= nv_ctrl[0] && !i_h_halted;
        c_en_q <= nv_ctrl[1] && !i_c_halted;
      end else begin
        h_en_q <= h_en_q && !i_h_halted;
        c_en_q <= c_en_q && !i_c_halted;
      end
      if ((widx == {R_H2C_BLK, C_BASE}) && !h_en_q && f_base_ok(nv_h_base)) h_base_q <= nv_h_base;
      else h_base_q <= h_base_q;
      if ((widx == {R_C2H_BLK, C_BASE}) && !c_en_q && f_base_ok(nv_c_base)) c_base_q <= nv_c_base;
      else c_base_q <= c_base_q;
      if ((widx == {R_H2C_BLK, C_LOG2}) && !h_en_q && (nv_h_log2 >= 64'd1) && (nv_h_log2 <= 64'd12)) begin
        h_log2_q <= nv_h_log2[3:0];
      end else begin
        h_log2_q <= h_log2_q;
      end
      if ((widx == {R_C2H_BLK, C_LOG2}) && !c_en_q && (nv_c_log2 >= 64'd1) && (nv_c_log2 <= 64'd12)) begin
        c_log2_q <= nv_c_log2[3:0];
      end else begin
        c_log2_q <= c_log2_q;
      end
      if (widx == {R_H2C_BLK, C_TAIL}) h_tail_q <= nv_h_tail[15:0];
      else h_tail_q <= h_tail_q;
      if (widx == {R_C2H_BLK, C_TAIL}) c_tail_q <= nv_c_tail[15:0];
      else c_tail_q <= c_tail_q;
    end else begin
      scratch_q <= scratch_q;
      h_en_q    <= h_en_q && !i_h_halted;   // a halt clears the enable (design 1670 error table)
      c_en_q    <= c_en_q && !i_c_halted;
      h_base_q  <= h_base_q;
      c_base_q  <= c_base_q;
      h_log2_q  <= h_log2_q;
      c_log2_q  <= c_log2_q;
      h_tail_q  <= h_tail_q;
      c_tail_q  <= c_tail_q;
    end
  end

  // Soft reset: CTRL[8] written as 1 sets the request; o_clr pulses once both channels are quiet.
  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      rst_pend_q <= 1'b0;
      clr_q      <= 1'b0;
      cycles_q   <= '0;
    end else begin
      if (clr_q) rst_pend_q <= 1'b0;
      else rst_pend_q <= rst_pend_q || (wbeat && (widx == R_CTRL) && nv_ctrl[8]);
      clr_q    <= rst_pend_q && !clr_q && i_h_quiet && i_c_quiet;
      cycles_q <= cycles_q + 64'd1;
    end
  end

  // ── interrupts (ss 6.B; design 1765, "Completion interrupts in the DMA") ─────────────────────
  // IRQ_PEND[0] is set by C2H's EOP status write (its B came back OKAY), IRQ_PEND[1] by the rising
  // edge of either channel's halt. Writing 1 clears a bit, and a clear wins over a set in the same
  // cycle: PF_PCIE has that set's status by then, and the driver reaps after its clear (plan
  // 6.B Decision 3). IRQ_EN keeps bits [1:0]. o_irq is one cycle on each rising edge of
  // |(IRQ_PEND & IRQ_EN), including the edge an IRQ_EN write makes while something is pending.
  // IRQ_HOLD (v4, ss 7.C; design 1828) spaces interrupts: after one, the next waits until IRQ_HOLD
  // microseconds have passed. An edge in that time is owed, and goes out when the time is up. If
  // the host clears IRQ_PEND first, nothing is owed: it has seen the completions. So the first
  // answer after a quiet time interrupts at once, and 0 (the reset value) is v3's behaviour.
  // o_clr clears all three. Public inputs only: no _sec net reaches them.
  logic [1:0]  irq_en_q;
  logic [1:0]  irq_pend_q;
  logic        halt_q;      // either channel halted, last cycle
  logic        lvl_q;       // |(IRQ_PEND & IRQ_EN), last cycle
  logic        irq_q;
  logic [1:0]  irq_set;
  logic [1:0]  irq_clr;
  logic [1:0]  pend_nx;
  logic [1:0]  en_nx;
  logic        lvl_nx;
  logic [63:0] nv_irq_en;
  logic [63:0] nv_irq_hold;
  logic [9:0]  irq_hold_q;  // IRQ_HOLD, microseconds
  logic        owed_q;      // an edge that IRQ_HOLD is keeping back
  logic        owe;
  logic        fire;
  logic [9:0]  gap_q;       // microseconds until the next interrupt may go
  logic [7:0]  us_q;        // cycles left in this microsecond

  assign nv_irq_en = ({62'd0, irq_en_q} & ~wmask) | (i_wdata & wmask);
  assign irq_set   = {(i_h_halted || i_c_halted) && !halt_q, i_c_eop_done};
  assign irq_clr   = (wbeat && (widx == R_IRQ_PEND)) ? (i_wdata[1:0] & wmask[1:0]) : 2'b00;
  assign pend_nx   = (irq_pend_q | irq_set) & ~irq_clr;
  assign en_nx     = (wbeat && (widx == R_IRQ_EN)) ? nv_irq_en[1:0] : irq_en_q;
  assign lvl_nx    = |(pend_nx & en_nx);
  assign nv_irq_hold = ({54'd0, irq_hold_q} & ~wmask) | (i_wdata & wmask);
  assign owe       = lvl_nx && (owed_q || !lvl_q);
  assign fire      = owe && (gap_q == 10'd0);
  assign o_irq     = irq_q;

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      irq_en_q   <= 2'b00;
      irq_pend_q <= 2'b00;
      halt_q     <= 1'b0;
      lvl_q      <= 1'b0;
      irq_q      <= 1'b0;
      irq_hold_q <= '0;
      owed_q     <= 1'b0;
      gap_q      <= '0;
      us_q       <= '0;
    end else if (clr_q) begin
      irq_en_q   <= 2'b00;
      irq_pend_q <= 2'b00;
      halt_q     <= i_h_halted || i_c_halted;
      lvl_q      <= 1'b0;
      irq_q      <= 1'b0;
      irq_hold_q <= '0;
      owed_q     <= 1'b0;
      gap_q      <= '0;
      us_q       <= '0;
    end else begin
      irq_en_q   <= en_nx;
      irq_pend_q <= pend_nx;
      halt_q     <= i_h_halted || i_c_halted;
      lvl_q      <= lvl_nx;
      irq_q      <= fire;
      irq_hold_q <= (wbeat && (widx == R_IRQ_HOLD)) ? nv_irq_hold[9:0] : irq_hold_q;
      owed_q     <= owe && !fire;
      if (fire) begin
        gap_q <= irq_hold_q;
        us_q  <= 8'(CLK_MHZ - 1);
      end else if (gap_q != 10'd0) begin
        gap_q <= (us_q == 8'd0) ? (gap_q - 10'd1) : gap_q;
        us_q  <= (us_q == 8'd0) ? 8'(CLK_MHZ - 1) : (us_q - 8'd1);
      end else begin
        gap_q <= gap_q;
        us_q  <= us_q;
      end
    end
  end

  // ── engines (ss 7.D) ───────────────────────────────────────────────────────
  // eng_en_q keeps all eight bits; what reads back is cut to the engines there are, so an image without
  // a cluster shows an unlisted offset. The soft reset leaves it alone, as it does RING_BASE.
  logic [7:0]  eng_en_q;
  logic [7:0]  eng_rst_q;
  logic [7:0]  eng_mask;
  logic [63:0] nv_eng_en;

  assign eng_mask  = ~(8'hFF << i_eng.count);
  assign nv_eng_en = ({56'd0, eng_en_q} & ~wmask) | (i_wdata & wmask);
  assign o_eng_en  = eng_en_q;
  assign o_eng_rst = eng_rst_q;

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      eng_en_q  <= '1;
      eng_rst_q <= '0;
    end else begin
      eng_en_q  <= (wbeat && (widx == R_ENG_EN)) ? nv_eng_en[7:0] : eng_en_q;
      eng_rst_q <= (i_wdata[7:0] & wmask[7:0]) & {8{wbeat && (widx == R_ENG_RESET)}};
    end
  end

  // ── read channel ───────────────────────────────────────────────────────────
  logic              rstate;
  logic [ADDR_W-1:0] raddr;
  logic [2:0]        rsize;
  logic [1:0]        rburst;
  logic [7:0]        rleft;      // beats left after the one on the bus
  logic [ADDR_W-1:0] rnext;
  logic [8:0]        ridx;       // the word the next registered read data comes from
  logic [63:0]       rmux;
  logic [63:0]       rdata_q;

  assign rnext     = f_next(raddr, rsize, rburst);
  assign ridx      = (rstate == R_ADDR) ? i_araddr[11:3] : rnext[11:3];
  assign o_arready = (rstate == R_ADDR);
  assign o_rvalid  = (rstate == R_DATA);
  assign o_rdata   = rdata_q;
  assign o_rresp   = RESP_OKAY;
  assign o_rlast   = (rleft == 8'd0);

  always_comb begin
    case (ridx)
      R_ID:      rmux = ID_VALUE;
      R_SCRATCH: rmux = scratch_q;
      R_LINK:    rmux = {48'd0, i_irq_hw, 3'd0, i_link};
      R_CTRL:    rmux = {55'd0, rst_pend_q, 6'd0, c_en_q, h_en_q};
      R_STATUS:  rmux = {54'd0, i_c_halted, i_h_halted, 6'd0, i_c_busy, i_h_busy};
      R_CYCLES:  rmux = cycles_q;
      R_IRQ_EN:   rmux = {62'd0, irq_en_q};
      R_IRQ_PEND: rmux = {62'd0, irq_pend_q};
      R_IRQ_HOLD: rmux = {54'd0, irq_hold_q};
      {R_H2C_BLK, C_BASE}:  rmux = h_base_q;
      {R_H2C_BLK, C_LOG2}:  rmux = {60'd0, h_log2_q};
      {R_H2C_BLK, C_TAIL}:  rmux = {48'd0, h_tail_q};
      {R_H2C_BLK, C_HEAD}:  rmux = {48'd0, i_h_head};
      {R_H2C_BLK, C_BYTES}: rmux = i_h_bytes;
      {R_H2C_BLK, C_BUSY}:  rmux = i_h_busy_cycles;
      {R_H2C_BLK, C_ERR}:   rmux = {32'd0, i_h_err_idx, 8'd0, i_h_err};
      {R_C2H_BLK, C_BASE}:  rmux = c_base_q;
      {R_C2H_BLK, C_LOG2}:  rmux = {60'd0, c_log2_q};
      {R_C2H_BLK, C_TAIL}:  rmux = {48'd0, c_tail_q};
      {R_C2H_BLK, C_HEAD}:  rmux = {48'd0, i_c_head};
      {R_C2H_BLK, C_BYTES}: rmux = i_c_bytes;
      {R_C2H_BLK, C_BUSY}:  rmux = i_c_busy_cycles;
      {R_C2H_BLK, C_ERR}:   rmux = {32'd0, i_c_err_idx, 8'd0, i_c_err};
      R_ENG_COUNT:  rmux = {60'd0, i_eng.count};
      R_ENG_EN:     rmux = {56'd0, eng_en_q & eng_mask};
      R_ENG_STATUS: rmux = {48'd0, i_eng.off, i_eng.busy};
      R_ENG_FAULTS: rmux = i_eng.faults;
      default:   rmux = {32'd0, i_eng.jobs[ridx[2:0]] & {32{ridx[8:3] == R_ENG_JOBS[8:3]}}};
    endcase
  end

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      rstate  <= R_ADDR;
      raddr   <= '0;
      rsize   <= '0;
      rburst  <= '0;
      rleft   <= '0;
      o_rid   <= '0;
      rdata_q <= '0;
    end else begin
      case (rstate)
        R_ADDR: begin
          if (i_arvalid) begin
            rstate  <= R_DATA;
            raddr   <= i_araddr;
            rsize   <= i_arsize;
            rburst  <= i_arburst;
            rleft   <= i_arlen;
            o_rid   <= i_arid;
            rdata_q <= rmux;
          end else begin
            rstate <= R_ADDR;
          end
        end
        R_DATA: begin
          if (i_rready) begin
            if (rleft == 8'd0) rstate <= R_ADDR;
            else rstate <= R_DATA;
            raddr   <= rnext;
            rleft   <= rleft - 8'd1;
            rdata_q <= rmux;
          end else begin
            rstate <= R_DATA;
          end
        end
        default: rstate <= R_ADDR;
      endcase
    end
  end
endmodule
`default_nettype wire
