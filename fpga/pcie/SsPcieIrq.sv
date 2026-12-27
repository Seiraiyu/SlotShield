// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsPcieIrq: SsDmaTop's o_irq to an MSI through PF_PCIE's bridge (ss 6.B; design 1765, "Completion
// interrupts in the DMA"; plan 6.B Task 8). Ours; no Microchip RTL.
//
// Why it's needed (fpga/pcie/CORES.md, "Interrupts"): a pulse on PCIE_1_INTERRUPT[0] only sets
// ISTATUS_HOST.INT_REQUEST[0] (bit 24) in the bridge. The bridge sends an MSI when
// ISTATUS_HOST & IMASK_HOST becomes non-zero, IMASK_HOST is 0 after Libero's initialisation, and
// a set status bit stays set until written 1. So for each interrupt this block, through PF_PCIE's
// APB link (bridge registers at their fabric addresses: register map V11, page_instances, PCIE1_BRDG
// at 0x3008000):
//   1. writes IMASK_HOST = 1 << 24, every time, since a hot reset may return it to 0;
//   2. writes ISTATUS_HOST = 1 << 24, clearing what the last interrupt left, so this one makes a
//      new rising edge and so a new MSI;
//   3. pulses PCIE_1_INTERRUPT[0] for one TL clock (DS50003188K, PCIESS ports: a pulse, monitored
//      on TL_CLK), through a toggle handshake into the TL domain, and waits for the
//      acknowledgement before the next round.
// An i_irq that comes before step 3 is covered by that round's pulse; a later one gets a round of
// its own. So every rising edge in SsDmaRegs is followed by a pulse that starts after it.
// After PCIE_INIT_DONE (Libero's initialisation writes the bridge until then) it reads BRIDGE_VER
// once: PRODUCT_ID [23:12] = 0x511 says the APB link reaches the bridge at BRIDGE.
// o_status, which the host reads in BAR0 LINK[15:8]:
//   [0] BRIDGE_VER read with PRODUCT_ID 0x511   [1] an APB transfer ended with PSLVERR (sticky)
//   [2] an APB transfer timed out (sticky)        [3] an IMASK_HOST write finished without error
//   [7:4] pulses sent, modulo 16
// APB3 (AMBA APB3): a setup cycle with PSEL, then access cycles with PENABLE until PREADY. A target
// that never raises PREADY is abandoned after TIMEOUT access cycles, as SsApbProbe does: not
// APB-legal, but a stuck link must not stop the pulses. Public signals only; not engine RTL.
`default_nettype none
module SsPcieIrq #(
  parameter bit [25:0]   BRIDGE  = 26'h300_8000,   // PCIE1_BRDG on the APB link
  parameter int unsigned TIMEOUT = 255             // access cycles before a transfer is abandoned
) (
  input  var logic        i_clk,         // the AXI clock, also APB_S_PCLK
  input  var logic        i_rst_n,       // active-low asynchronous reset, AXI domain
  input  var logic        i_init_done,   // PCIE_INIT_DONE, asynchronous: synchronised here
  input  var logic        i_irq,         // SsDmaTop's o_irq, a one-cycle pulse
  output var logic [25:0] o_paddr,
  output var logic        o_psel,
  output var logic        o_penable,
  output var logic        o_pwrite,
  output var logic [31:0] o_pwdata,
  input  var logic [31:0] i_prdata,
  input  var logic        i_pready,
  input  var logic        i_pslverr,
  input  var logic        i_tl_clk,      // PF_PCIE's TL clock (the u_tlmux output)
  output var logic        o_interrupt,   // TL domain: to PCIE_1_INTERRUPT[0]
  output var logic [7:0]  o_status
);
  localparam bit [11:0]   O_VER      = 12'h000;         // BRIDGE_VER
  localparam bit [11:0]   O_IMASK    = 12'h188;         // IMASK_HOST
  localparam bit [11:0]   O_ISTATUS  = 12'h18C;         // ISTATUS_HOST
  localparam bit [31:0]   INT_REQ0   = 32'h0100_0000;   // INT_REQUEST[0]: bit 24 of both
  localparam bit [11:0]   PRODUCT_ID = 12'h511;         // BRIDGE_VER [23:12]
  localparam int unsigned TW         = $clog2(TIMEOUT + 1);

  typedef enum logic [2:0] {S_INIT, S_ID, S_IDLE, S_MASK, S_CLR, S_FIRE, S_ACK} state_e;

  // AXI domain
  state_e        state;
  logic [1:0]    init_s;     // i_init_done, synchronised
  logic          acc_q;      // the access phase of this state's APB transfer
  logic [TW-1:0] wait_q;     // access cycles so far without PREADY
  logic          pend_q;     // an i_irq not yet covered by a pulse
  logic          id_ok_q;
  logic          err_q;
  logic          tmo_q;
  logic          mask_ok_q;
  logic [3:0]    sent_q;
  logic          req_q;      // toggles once per pulse, into the TL domain
  logic [1:0]    ack_s;      // the TL side's acknowledgement toggle, synchronised
  logic          apb;        // this state makes an APB transfer
  logic          tmo;        // ...abandoned this cycle
  logic          done;       // ...which ends this cycle
  logic          ok;         // ...without error
  logic [11:0]   off;
  // TL domain
  logic [1:0]    trst_s;     // reset released on the TL clock
  logic          trst_n;
  logic [2:0]    req_s;      // [1:0] req_q's synchroniser, [2] its last value
  logic          int_q;
  logic          ack_q;

  assign apb  = (state == S_ID) || (state == S_MASK) || (state == S_CLR);
  assign tmo  = apb && acc_q && !i_pready && (wait_q == TW'(TIMEOUT));
  assign done = apb && acc_q && (i_pready || tmo);
  assign ok   = done && i_pready && !i_pslverr;
  assign off  = (state == S_MASK) ? O_IMASK : ((state == S_CLR) ? O_ISTATUS : O_VER);

  assign o_psel      = apb;
  assign o_penable   = apb && acc_q;
  assign o_pwrite    = (state == S_MASK) || (state == S_CLR);
  assign o_paddr     = BRIDGE + {14'd0, off};
  assign o_pwdata    = INT_REQ0;
  assign o_status    = {sent_q, mask_ok_q, tmo_q, err_q, id_ok_q};
  assign o_interrupt = int_q;
  assign trst_n      = trst_s[1];

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      state <= S_INIT;
    end else begin
      case (state)
        S_INIT: begin
          if (init_s[1]) state <= S_ID;
          else state <= S_INIT;
        end
        S_ID: begin
          if (done) state <= S_IDLE;
          else state <= S_ID;
        end
        S_IDLE: begin
          if (pend_q) state <= S_MASK;
          else state <= S_IDLE;
        end
        S_MASK: begin
          if (done) state <= S_CLR;
          else state <= S_MASK;
        end
        S_CLR: begin
          if (done) state <= S_FIRE;
          else state <= S_CLR;
        end
        S_FIRE: state <= S_ACK;
        S_ACK: begin
          if (ack_s[1] == req_q) state <= S_IDLE;
          else state <= S_ACK;
        end
        default: state <= S_INIT;
      endcase
    end
  end

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      init_s    <= 2'b00;
      ack_s     <= 2'b00;
      acc_q     <= 1'b0;
      wait_q    <= '0;
      pend_q    <= 1'b0;
      id_ok_q   <= 1'b0;
      err_q     <= 1'b0;
      tmo_q     <= 1'b0;
      mask_ok_q <= 1'b0;
      sent_q    <= 4'd0;
      req_q     <= 1'b0;
    end else begin
      init_s <= {init_s[0], i_init_done};
      ack_s  <= {ack_s[0], ack_q};
      // An APB transfer: setup in the state's first cycle, access from the next until done.
      if (done) acc_q <= 1'b0;
      else acc_q <= apb;
      if (apb && acc_q && !done) wait_q <= wait_q + TW'(1);
      else wait_q <= '0;
      // S_FIRE's pulse covers every i_irq before it; one in the same cycle gets the next round.
      if (i_irq) pend_q <= 1'b1;
      else if (state == S_FIRE) pend_q <= 1'b0;
      else pend_q <= pend_q;
      if ((state == S_ID) && done) id_ok_q <= ok && (i_prdata[23:12] == PRODUCT_ID);
      else id_ok_q <= id_ok_q;
      err_q     <= err_q || (done && i_pready && i_pslverr);
      tmo_q     <= tmo_q || tmo;
      mask_ok_q <= mask_ok_q || ((state == S_MASK) && ok);
      if (state == S_FIRE) begin
        req_q  <= !req_q;
        sent_q <= sent_q + 4'd1;
      end else begin
        req_q  <= req_q;
        sent_q <= sent_q;
      end
    end
  end

  // ── the TL clock domain ─────────────────────────────────────────────────────────
  // Reset: asserted with i_rst_n, released on the TL clock through two flops. req_q crosses through
  // two flops; each change of the synchronised value gives o_interrupt one TL cycle, and ack_q
  // follows one cycle after the pulse ends. pcie.sdc declares the TL and AXI clocks asynchronous,
  // so both crossings (req_q in, ack_q out) are untimed, as a synchroniser's first flop must be.
  always_ff @(posedge i_tl_clk, negedge i_rst_n) begin
    if (!i_rst_n) trst_s <= 2'b00;
    else trst_s <= {trst_s[0], 1'b1};
  end

  always_ff @(posedge i_tl_clk, negedge trst_n) begin
    if (!trst_n) begin
      req_s <= 3'b000;
      int_q <= 1'b0;
      ack_q <= 1'b0;
    end else begin
      req_s <= {req_s[1:0], req_q};
      int_q <= (req_s[2] != req_s[1]) || (int_q && (ack_q != req_s[2]));
      ack_q <= req_s[2];
    end
  end
endmodule
`default_nettype wire
