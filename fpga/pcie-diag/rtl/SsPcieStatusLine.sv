// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsPcieStatusLine: the pcie-diag image's status line as a byte stream; SsPcieStatus puts it on
// the UART (ss 4.C, plan 1726 Task 9a). Ours; no
// Microchip RTL. It shows how far the PCIe endpoint gets on the kit when the host can't see it:
// whether PERST# is released, whether the transceiver TX PLL locks, whether PCIE_INIT_DONE rises,
// and which LTSSM states the link has been through.
//
// Each line, 80 bytes, 8N1 (fields in upper-case hex):
//   PCIE t=TTTTTTTT build=BBBBBBBB perstn=P txpll=L pinit=I ltssm=SS seen=MMMMMMMM\r\n
//   t       TICK-clock periods since reset (10 ms on the kit), when the line started
//   build   BUILD_ID: the commit the image is built from (DEADBEEF: built without one)
//   perstn  PERST# as the pad reads it: 1 = released by the host
//   txpll   the TX PLL's lock
//   pinit   PCIE_INIT_DONE
//   ltssm   PF_PCIE's LTSSM state (5 bits)
//   seen    bit n is set once the LTSSM has been in state n since reset (sticky)
// A line starts when {perstn, txpll, pinit, ltssm} differs from the last line's, or when
// HEARTBEAT_TICKS ticks have passed since the last line, and always once straight after reset.
// Changes that come and go while a line is being sent show only in seen.
//
// i_perst_n, i_txpll_lock and i_pcie_init_done are asynchronous to i_clk and pass through two
// flops here. i_ltssm is already in i_clk's domain (the top's two flops). This is debug only:
// nothing here decides anything, and none of it carries secrets.
`default_nettype none
module SsPcieStatusLine #(
  parameter int unsigned TICK            = 1_000_000,   // 10 ms at 100 MHz
  parameter int unsigned HEARTBEAT_TICKS = 100,         // a line at least every second
  parameter bit [31:0]   BUILD_ID        = 32'hDEAD_BEEF
) (
  input  var logic       i_clk,
  input  var logic       i_rst_n,             // active-low asynchronous reset
  input  var logic       i_perst_n,           // asynchronous
  input  var logic       i_txpll_lock,        // asynchronous
  input  var logic       i_pcie_init_done,    // asynchronous
  input  var logic [4:0] i_ltssm,             // synchronous to i_clk
  output var logic       o_valid,             // a byte of a line is offered
  output var logic [7:0] o_data,
  output var logic       o_last,              // the byte offered is the line's last
  input  var logic       i_ready              // the byte is taken when o_valid && i_ready
);
  localparam int unsigned LINE_LEN = 80;
  localparam int unsigned TW = $clog2(TICK);
  localparam int unsigned HBW = $clog2(HEARTBEAT_TICKS + 1);
  // The line with its fields as '#'. 8'o15 is CR: 1800-2017 Table 5-1 has no \r.
  localparam bit [8*LINE_LEN-1:0] TEMPLATE =
    {"PCIE t=######## build=######## perstn=# txpll=# pinit=# ltssm=## seen=########", 8'o15, 8'o12};

  function automatic logic [7:0] f_hex(input logic [3:0] d);
    f_hex = (d < 4'd10) ? (8'h30 + 8'(d)) : (8'h37 + 8'(d));   // 0-9, A-F
  endfunction

  // Nibble k (0 = most significant) of v.
  function automatic logic [3:0] nibble(input logic [31:0] v, input logic [2:0] k);
    nibble = v[31 - 4 * k -: 4];
  endfunction

  // Byte i of the line for the snapshot given.
  function automatic logic [7:0] f_char(input logic [6:0] i, input logic [31:0] t, input logic [7:0] st,
                                        input logic [31:0] seen);
    // st: {perstn, txpll, pinit, ltssm[4:0]}
    if (i >= 7'd7 && i <= 7'd14) f_char = f_hex(nibble(t, 3'(i - 7'd7)));
    else if (i >= 7'd22 && i <= 7'd29) f_char = f_hex(nibble(BUILD_ID, 3'(i - 7'd22)));
    else if (i == 7'd38) f_char = f_hex({3'b000, st[7]});
    else if (i == 7'd46) f_char = f_hex({3'b000, st[6]});
    else if (i == 7'd54) f_char = f_hex({3'b000, st[5]});
    else if (i == 7'd62) f_char = f_hex({3'b000, st[4]});
    else if (i == 7'd63) f_char = f_hex(st[3:0]);
    else if (i >= 7'd70 && i <= 7'd77) f_char = f_hex(nibble(seen, 3'(i - 7'd70)));
    else f_char = TEMPLATE[8 * (LINE_LEN - 1 - 32'(i)) +: 8];
  endfunction

  // ── the asynchronous inputs, two flops each ──────────────────────────────────
  logic [2:0] async_meta;
  logic [2:0] async_sync;   // {perstn, txpll, pinit}
  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      async_meta <= '0;
      async_sync <= '0;
    end else begin
      async_meta <= {i_perst_n, i_txpll_lock, i_pcie_init_done};
      async_sync <= async_meta;
    end
  end

  logic [7:0] status;
  assign status = {async_sync, i_ltssm};

  // ── time, and the LTSSM states seen ──────────────────────────────────────────
  logic [TW-1:0]  tick_cnt;
  logic           tick;
  logic [31:0]    t_now;
  logic [31:0]    seen_now;
  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      tick_cnt <= '0;
      tick     <= 1'b0;
      t_now    <= '0;
      seen_now <= '0;
    end else begin
      tick     <= (tick_cnt == TW'(TICK - 1));
      tick_cnt <= (tick_cnt == TW'(TICK - 1)) ? '0 : tick_cnt + 1'b1;
      t_now    <= tick ? t_now + 1'b1 : t_now;
      seen_now <= seen_now | (32'd1 << i_ltssm);
    end
  end

  // ── the UART and the line in progress ────────────────────────────────────────
  logic       tx_ready;
  logic       in_line;
  logic [6:0] idx;
  logic       sent_any;     // a line has been started since reset
  logic [7:0] last_st;      // status of the last line started
  logic [HBW-1:0] hb_ticks; // ticks since the last line started
  logic [31:0] t_snap;
  logic [7:0]  st_snap;
  logic [31:0] seen_snap;

  assign o_valid  = in_line;
  assign o_data   = f_char(idx, t_snap, st_snap, seen_snap);
  assign o_last   = (idx == 7'(LINE_LEN - 1));
  assign tx_ready = i_ready;

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      in_line   <= 1'b0;
      idx       <= '0;
      sent_any  <= 1'b0;
      last_st   <= '0;
      hb_ticks  <= '0;
      t_snap    <= '0;
      st_snap   <= '0;
      seen_snap <= '0;
    end else if (in_line) begin
      hb_ticks <= (tick && hb_ticks != HBW'(HEARTBEAT_TICKS)) ? hb_ticks + 1'b1 : hb_ticks;
      if (tx_ready) begin
        if (idx == 7'(LINE_LEN - 1)) in_line <= 1'b0;
        else idx <= idx + 1'b1;
      end else begin
        idx <= idx;
      end
    end else if (!sent_any || status != last_st || hb_ticks == HBW'(HEARTBEAT_TICKS)) begin
      in_line   <= 1'b1;
      idx       <= '0;
      sent_any  <= 1'b1;
      last_st   <= status;
      hb_ticks  <= '0;
      t_snap    <= t_now;
      st_snap   <= status;
      seen_snap <= seen_now | (32'd1 << i_ltssm);
    end else begin
      hb_ticks <= (tick && hb_ticks != HBW'(HEARTBEAT_TICKS)) ? hb_ticks + 1'b1 : hb_ticks;
    end
  end
endmodule
`default_nettype wire
