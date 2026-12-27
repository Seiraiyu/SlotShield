// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsApbProbe: reads a fixed list of registers over two APB3 initiator ports, round and round, and
// reports each one as a text line (ss 4.C, plan 1726 Task 9a, the pcie-diag DRI image). Ours; no
// Microchip RTL. Debug only: nothing here decides anything, and none of it carries secrets.
//
// Why: the kit's PCIe link never leaves Polling (docs/hw/runs/hw-313.md .. hw-317.md). The per-lane
// PIPE and transceiver status that says whether the kit hears the host sits in the PCIESS
// registers. The lane registers are reached through Microchip's PF_DRI core (an APB3 target with
// hardwired links to the lanes, DRI User Guide DS60001711H §3, §3.1); the PCIe controller's
// registers through PF_PCIE's own APB port (DS60001711H §3.3). Port 0 (D) goes to PF_DRI, port 1 (P)
// to PF_PCIE. Which registers, and their addresses, are the top's parameters.
//
// The APB3 side (one read at a time, AMBA APB3: setup cycle with PSEL, then access cycles with
// PSEL and PENABLE until PREADY): entry k's address goes out on o_paddr with o_psel[bus(k)].
// PRDATA and PSLVERR are taken from the cycle PREADY is high. If PREADY doesn't come within
// TIMEOUT access cycles the read is abandoned (PSEL drops; not APB-legal, but a stuck target
// must not stop the other reads) and the entry's e bit 2 is set. Reads are never writes.
//
// Per entry it keeps, since that entry's last line: the last value read (v), the OR (or) and the
// AND (and) of every value read, the error bits seen (e) and how many reads finished (c, which
// stops at FFFF; an abandoned read adds only to e). So a bit that pulsed between two lines shows
// in or (if it went to 1) or in and (if it went to 0): for RXELECIDLE, an and bit of 0 means
// that lane left electrical idle at least once. Every PRINT_TICKS clocks a sweep of lines
// starts: one line per entry, 72 bytes, 8N1:
//   DRI k=KK b=X a=AAAAAAAA v=VVVVVVVV or=OOOOOOOO and=NNNNNNNN e=E c=CCCC\r\n
//   k  entry number   b  D (port 0) or P (port 1)   a  the address read
//   e  bit 0 PSLVERR, bit 1 the D port's PTIMEOUT or BUSERROR at PREADY, bit 2 abandoned (timeout)
// The entry's counters restart when its line starts. Values are upper-case hex.
`default_nettype none
module SsApbProbe #(
  parameter int unsigned        N           = 2,
  parameter bit [N*32-1:0]      ADDRS       = '0,          // entry k: ADDRS[32*k +: 32]
  parameter bit [N-1:0]         BUSES       = '0,          // entry k: 0 = port D, 1 = port P
  parameter int unsigned        PRINT_TICKS = 100_000_000, // 1 s at 100 MHz
  parameter int unsigned        TIMEOUT     = 1024         // access cycles before a read is abandoned
) (
  input  var logic        i_clk,
  input  var logic        i_rst_n,       // active-low asynchronous reset
  // APB3 initiator: shared address and enable, one select per port, reads only
  output var logic [31:0] o_paddr,
  output var logic [1:0]  o_psel,        // [0] port D, [1] port P
  output var logic        o_penable,
  input  var logic [31:0] i_prdata [2],
  input  var logic [1:0]  i_pready,
  input  var logic [1:0]  i_pslverr,
  input  var logic        i_d_fault,     // port D's PTIMEOUT | BUSERROR
  // the lines
  output var logic        o_valid,
  output var logic [7:0]  o_data,
  output var logic        o_last,
  input  var logic        i_ready
);
  localparam int unsigned KW = (N > 1) ? $clog2(N) : 1;
  localparam int unsigned TOW = $clog2(TIMEOUT + 1);
  localparam int unsigned PW = $clog2(PRINT_TICKS);
  localparam int unsigned LINE_LEN = 72;
  // 8'o15 is CR: 1800-2017 Table 5-1 has no \r.
  localparam bit [8*LINE_LEN-1:0] TEMPLATE =
    {"DRI k=## b=# a=######## v=######## or=######## and=######## e=# c=####", 8'o15, 8'o12};

  function automatic logic [7:0] f_hex(input logic [3:0] d);
    f_hex = (d < 4'd10) ? (8'h30 + 8'(d)) : (8'h37 + 8'(d));
  endfunction

  function automatic logic [3:0] nib(input logic [31:0] v, input logic [2:0] k);
    nib = v[31 - 4 * k -: 4];
  endfunction

  // ── the reads ────────────────────────────────────────────────────────────────
  typedef enum logic [1:0] {R_SETUP, R_ACCESS} rstate_e;
  rstate_e        rstate;
  logic [KW-1:0]  rk;          // entry being read
  logic [TOW-1:0] wait_cnt;
  logic           rbus;
  assign rbus = BUSES[rk];

  logic           rdone;       // a read of entry rk finishes this cycle
  logic [31:0]    rdata;
  logic [2:0]     rerr;

  always_comb begin
    o_paddr   = ADDRS[32 * rk +: 32];
    o_psel    = rbus ? 2'b10 : 2'b01;
    o_penable = (rstate == R_ACCESS);
    rdone     = 1'b0;
    rdata     = '0;
    rerr      = '0;
    if (rstate == R_ACCESS) begin
      if (i_pready[rbus]) begin
        rdone = 1'b1;
        rdata = i_prdata[rbus];
        rerr  = {1'b0, (!rbus) && i_d_fault, i_pslverr[rbus]};
      end else if (wait_cnt == TOW'(TIMEOUT)) begin
        rdone = 1'b1;
        rerr  = 3'b100;
      end else begin
        rdone = 1'b0;
      end
    end else begin
      rdone = 1'b0;
    end
  end

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      rstate   <= R_SETUP;
      rk       <= '0;
      wait_cnt <= '0;
    end else if (rstate == R_SETUP) begin
      rstate   <= R_ACCESS;
      wait_cnt <= '0;
    end else if (rdone) begin
      rstate   <= R_SETUP;
      rk       <= (rk == KW'(N - 1)) ? '0 : rk + 1'b1;
      wait_cnt <= '0;
    end else begin
      wait_cnt <= wait_cnt + 1'b1;
    end
  end

  // ── what each entry has shown since its last line ───────────────────────────
  logic [31:0] v_q   [N];
  logic [31:0] or_q  [N];
  logic [31:0] and_q [N];
  logic [2:0]  e_q   [N];
  logic [15:0] c_q   [N];

  logic          snap;        // entry pk's line starts this cycle: copy it out, restart it
  logic [KW-1:0] pk;

  generate
    for (genvar g = 0; g < N; g++) begin: l_entry
      logic mine_rd;     // a read of this entry finishes this cycle
      logic mine_snap;   // this entry's line starts this cycle
      assign mine_rd   = rdone && (KW'(g) == rk);
      assign mine_snap = snap && (KW'(g) == pk);
      always_ff @(posedge i_clk, negedge i_rst_n) begin
        if (!i_rst_n) begin
          v_q[g]   <= '0;
          or_q[g]  <= '0;
          and_q[g] <= '1;
          e_q[g]   <= '0;
          c_q[g]   <= '0;
        end else if (mine_rd && rerr[2]) begin
          // abandoned: no data, only the error (c counts reads that returned data)
          v_q[g]   <= v_q[g];
          or_q[g]  <= mine_snap ? '0 : or_q[g];
          and_q[g] <= mine_snap ? '1 : and_q[g];
          e_q[g]   <= mine_snap ? rerr : (e_q[g] | rerr);
          c_q[g]   <= mine_snap ? '0 : c_q[g];
        end else if (mine_rd) begin
          // on a snap the line takes the old counts; this read starts the new ones
          v_q[g]   <= rdata;
          or_q[g]  <= mine_snap ? rdata : (or_q[g] | rdata);
          and_q[g] <= mine_snap ? rdata : (and_q[g] & rdata);
          e_q[g]   <= mine_snap ? rerr : (e_q[g] | rerr);
          c_q[g]   <= mine_snap ? 16'd1 : ((c_q[g] == 16'hFFFF) ? c_q[g] : c_q[g] + 1'b1);
        end else if (mine_snap) begin
          v_q[g]   <= v_q[g];
          or_q[g]  <= '0;
          and_q[g] <= '1;
          e_q[g]   <= '0;
          c_q[g]   <= '0;
        end else begin
          v_q[g]   <= v_q[g];
          or_q[g]  <= or_q[g];
          and_q[g] <= and_q[g];
          e_q[g]   <= e_q[g];
          c_q[g]   <= c_q[g];
        end
      end
    end
  endgenerate

  // ── the lines ────────────────────────────────────────────────────────────────
  logic [PW-1:0] pcnt;
  logic          sweep;       // a sweep of lines is in progress
  logic          in_line;
  logic [6:0]    idx;
  logic [31:0]   s_v, s_or, s_and;
  logic [2:0]    s_e;
  logic [15:0]   s_c;
  logic [KW-1:0] s_k;

  assign snap = sweep && !in_line;

  function automatic logic [7:0] f_char(input logic [6:0] i);
    logic [7:0] kk;
    kk = 8'(s_k);
    if (i == 7'd6 || i == 7'd7) f_char = f_hex(i == 7'd6 ? kk[7:4] : kk[3:0]);
    else if (i == 7'd11) f_char = BUSES[s_k] ? "P" : "D";
    else if (i >= 7'd15 && i <= 7'd22) f_char = f_hex(nib(ADDRS[32 * s_k +: 32], 3'(i - 7'd15)));
    else if (i >= 7'd26 && i <= 7'd33) f_char = f_hex(nib(s_v, 3'(i - 7'd26)));
    else if (i >= 7'd38 && i <= 7'd45) f_char = f_hex(nib(s_or, 3'(i - 7'd38)));
    else if (i >= 7'd51 && i <= 7'd58) f_char = f_hex(nib(s_and, 3'(i - 7'd51)));
    else if (i == 7'd62) f_char = f_hex({1'b0, s_e});
    else if (i >= 7'd66 && i <= 7'd69) f_char = f_hex(nib({s_c, 16'h0}, 3'(i - 7'd66)));
    else f_char = TEMPLATE[8 * (LINE_LEN - 1 - 32'(i)) +: 8];
  endfunction

  assign o_valid = in_line;
  assign o_data  = f_char(idx);
  assign o_last  = (idx == 7'(LINE_LEN - 1));

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      pcnt    <= '0;
      sweep   <= 1'b0;
      in_line <= 1'b0;
      idx     <= '0;
      pk      <= '0;
      s_k     <= '0;
      s_v     <= '0;
      s_or    <= '0;
      s_and   <= '0;
      s_e     <= '0;
      s_c     <= '0;
    end else begin
      pcnt <= (pcnt == PW'(PRINT_TICKS - 1)) ? '0 : pcnt + 1'b1;
      if (!sweep) begin
        if (pcnt == PW'(PRINT_TICKS - 1)) begin
          sweep <= 1'b1;
          pk    <= '0;
        end else begin
          sweep <= 1'b0;
        end
      end else if (!in_line) begin
        // snap: the line for entry pk starts with what it has shown so far
        in_line <= 1'b1;
        idx     <= '0;
        s_k     <= pk;
        s_v     <= v_q[pk];
        s_or    <= or_q[pk];
        s_and   <= and_q[pk];
        s_e     <= e_q[pk];
        s_c     <= c_q[pk];
      end else if (i_ready) begin
        if (idx == 7'(LINE_LEN - 1)) begin
          in_line <= 1'b0;
          if (pk == KW'(N - 1)) sweep <= 1'b0;
          else pk <= pk + 1'b1;
        end else begin
          idx <= idx + 1'b1;
        end
      end else begin
        idx <= idx;
      end
    end
  end
endmodule
`default_nettype wire
