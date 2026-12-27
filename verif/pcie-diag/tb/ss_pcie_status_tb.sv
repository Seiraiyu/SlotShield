// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_pcie_status_tb: plain-SV self-check of SsPcieStatus, the pcie-diag image's UART status line
// (ss 4.C, plan 1726 Task 9a), with shrunken timing. Every byte's frame timing is checked, and
// every line is compared byte for byte with the line the inputs at its start call for.
// +test= picks the scenario (one ci job):
//   bringup  the endpoint's power-up as the kit should show it, one input at a time:
//            a line straight after reset (all 0, seen 00000001); one line per change of
//            PERST#, the TX PLL lock, PCIE_INIT_DONE and the LTSSM (0 -> 1 -> 2 -> 3 -> 10h);
//            a 2-clock LTSSM glitch to 1Fh mid-line that shows in seen but starts no line;
//            then heartbeat lines exactly HEARTBEAT_TICKS ticks apart while nothing changes.
`include "ss_tb_defs.svh"

module ss_pcie_status_tb;
  import ss_tb_pkg::*;

  localparam int unsigned CPB  = 4;      // clocks per UART bit (hardware: 868)
  localparam int unsigned TICK = 1000;   // clocks per t tick   (hardware: 1_000_000)
  localparam int unsigned HB   = 10;     // heartbeat, ticks   (hardware: 100)
  localparam logic [31:0] BUILD_ID = 32'h0C0FFEE5;
  localparam int unsigned LINE_LEN = 80;

  logic       clk = 1'b0;
  logic       rst_n = 1'b0;
  logic       perst_n = 1'b0;
  logic       txpll = 1'b0;
  logic       pinit = 1'b0;
  logic [4:0] ltssm = 5'd0;
  logic       tx_line;
  byte unsigned got[$];
  string        test;

  always #5 clk = ~clk;

  SsPcieStatus #(.CLKS_PER_BIT(CPB), .TICK(TICK), .HEARTBEAT_TICKS(HB), .BUILD_ID(BUILD_ID)) u_dut (
    .i_clk(clk), .i_rst_n(rst_n), .i_perst_n(perst_n), .i_txpll_lock(txpll),
    .i_pcie_init_done(pinit), .i_ltssm(ltssm), .o_uart_tx(tx_line)
  );

  ss_tb_watchdog #(.MAX_CYCLES(400_000)) u_wd (.i_clk(clk));

  // Every frame the DUT sends: start 0, 8 data bits LSB first, stop 1, each held CPB clocks.
  task automatic recv_loop();
    logic [9:0] frame;
    bit         stable;
    forever begin
      @(negedge clk);
      if (tx_line === 1'b0) begin
        for (int b = 0; b < 10; b++) begin
          frame[b] = tx_line;
          stable   = 1'b1;
          for (int c = 1; c < CPB; c++) begin
            @(negedge clk);
            if (tx_line !== frame[b]) stable = 1'b0;
          end
          `SS_CHECK(stable, $sformatf("byte %0d bit %0d held for %0d clocks", got.size(), b, CPB))
          if (b < 9) @(negedge clk);
        end
        `SS_CHECK_EQ(frame[0], 1'b0, $sformatf("byte %0d start bit", got.size()))
        `SS_CHECK_EQ(frame[9], 1'b1, $sformatf("byte %0d stop bit", got.size()))
        got.push_back(frame[8:1]);
      end
    end
  endtask

  // Upper-case hex: %x prints a-f in lower case (1800-2017 Table 21-1).
  function automatic string hex(input logic [31:0] v, input int unsigned digits);
    string s = (digits == 8) ? $sformatf("%08x", v) : (digits == 2) ? $sformatf("%02x", v[7:0])
                                                                     : $sformatf("%01x", v[3:0]);
    return s.toupper();
  endfunction

  function automatic string want_line(input logic [31:0] t, input logic p, input logic l, input logic i,
                                      input logic [4:0] s, input logic [31:0] seen);
    return {"PCIE t=", hex(t, 8), " build=", hex(BUILD_ID, 8), " perstn=", hex(32'(p), 1),
            " txpll=", hex(32'(l), 1), " pinit=", hex(32'(i), 1), " ltssm=", hex(32'(s), 2),
            " seen=", hex(seen, 8), "\015\n"};
  endfunction

  int unsigned n_lines = 0;
  logic [31:0] last_t = 0;

  // Wait for line k (0-based) to arrive whole; return its t field.
  task automatic wait_line(input int unsigned k);
    while (got.size() < (k + 1) * LINE_LEN) @(negedge clk);
  endtask

  function automatic logic [31:0] t_of(input int unsigned k);
    logic [31:0] t = 0;
    for (int j = 0; j < 8; j++) begin
      byte unsigned c = got[k * LINE_LEN + 7 + j];
      t = (t << 4) | ((c >= "A") ? (c - "A" + 10) : (c - "0"));
    end
    return t;
  endfunction

  // Line k must be exactly the line for these inputs, with its own t, which must not go back.
  task automatic check_line(input int unsigned k, input logic p, input logic l, input logic i,
                            input logic [4:0] s, input logic [31:0] seen);
    logic [31:0] t;
    string want;
    wait_line(k);
    t = t_of(k);
    want = want_line(t, p, l, i, s, seen);
    `SS_CHECK_EQ(want.len(), LINE_LEN, "line length")
    for (int j = 0; j < LINE_LEN; j++)
      `SS_CHECK_EQ(got[k * LINE_LEN + j], want[j], $sformatf("line %0d byte %0d ('%s')", k, j, want))
    if (k > 0) `SS_CHECK(t >= last_t, $sformatf("line %0d t %0h not before line %0d's %0h", k, t, k - 1, last_t))
    last_t = t;
  endtask

  // Change the inputs only between lines, so each change makes exactly one line.
  task automatic between_lines(input int unsigned k);
    wait_line(k);
    repeat (3) @(negedge clk);
  endtask

  initial begin
    logic [31:0] seen;
    if (!$value$plusargs("test=%s", test)) test = "bringup";
    tb_start("ss_pcie_status_tb", test);
    fork recv_loop(); join_none

    repeat (5) @(negedge clk);
    `SS_CHECK_EQ(tx_line, 1'b1, "UART idles high in reset")
    rst_n = 1'b1;

    case (test)
      "bringup": begin
        seen = 32'h1;
        check_line(0, 0, 0, 0, 5'd0, seen);
        `SS_CHECK_EQ(t_of(0), 32'd0, "the first line starts at t 0")
        between_lines(0); perst_n = 1'b1;
        check_line(1, 1, 0, 0, 5'd0, seen);
        between_lines(1); txpll = 1'b1;
        check_line(2, 1, 1, 0, 5'd0, seen);
        between_lines(2); pinit = 1'b1;
        check_line(3, 1, 1, 1, 5'd0, seen);
        for (int s = 1; s <= 3; s++) begin
          between_lines(3 + s - 1); ltssm = 5'(s); seen |= 32'd1 << s;
          check_line(3 + s, 1, 1, 1, 5'(s), seen);
        end
        between_lines(6); ltssm = 5'h10; seen |= 32'd1 << 16;
        // A glitch to 1Fh while line 7 is being sent: it starts no line, but seen keeps it.
        while (got.size() < 7 * LINE_LEN + 20) @(negedge clk);
        ltssm = 5'h1F; repeat (2) @(negedge clk); ltssm = 5'h10;
        check_line(7, 1, 1, 1, 5'h10, 32'h0001_000F);
        seen |= 32'h8000_0000;
        // Nothing changes from here: the next lines are heartbeats, HB ticks apart.
        check_line(8, 1, 1, 1, 5'h10, seen);
        check_line(9, 1, 1, 1, 5'h10, seen);
        `SS_CHECK_EQ(t_of(9) - t_of(8), 32'(HB), "heartbeat lines HEARTBEAT_TICKS ticks apart")
        repeat (2 * TICK) @(negedge clk);
        `SS_CHECK_EQ(got.size(), 10 * LINE_LEN, "no line between heartbeats")
      end
      default: $fatal(1, "unknown +test=%s", test);
    endcase
    tb_done();
  end
endmodule
