// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_bringup_tb: the env 2 bring-up image's plain-SV self-check (design 1537).
// Checks SsBringupCore with shrunken timing: every UART frame's bit timing, the
// banner bytes, the periodic status line (counter + build id), the echo, the LED
// mapping and the 1 Hz heartbeat's half period.
// +test= picks the scenario (one ci job each):
//   banner              the banner once, then three status lines "count <n> build <id>"
//                       with n = 0, 1, 2 and id = BUILD_ID, each starting exactly
//                       BANNER_PERIOD clocks after the last; LED1 heartbeat; LED2-LED8
//                       dark; and an instance left at its defaults prints the banner
//                       then "count 00000000 build DEADBEEF" (what an image built
//                       without a commit prints: SsBringupTop's BUILD_COMMIT default)
//   echo                after the banner, an 8-byte random nonce comes back and the
//                       periodic output stops; LED2-LED8 show the last byte
//   echo_during_banner  bytes sent mid-banner: the banner finishes intact, then the echo
`include "ss_tb_defs.svh"

module ss_bringup_tb;
  import ss_tb_pkg::*;

  localparam int unsigned CPB    = 8;      // clocks per UART bit   (hardware: 434)
  localparam int unsigned PERIOD = 4000;   // banner period, clocks (hardware: 50_000_000)
  localparam int unsigned HB     = 50;     // heartbeat half period (hardware: 25_000_000)
  localparam logic [31:0] BUILD_ID = 32'h1A2B3C4D;  // stands in for the build's short commit
  localparam int unsigned STATUS_LEN = 31;          // "count XXXXXXXX build YYYYYYYY\r\n"

  logic         clk       = 1'b0;
  logic         init_done = 1'b0;
  logic         rx_line   = 1'b1;   // tb -> DUT
  logic         tx_line;            // DUT -> tb
  logic [7:0]   led;
  byte unsigned got[$];             // every byte the DUT sent, in order
  longint unsigned t_got[$];        // the clock count at each byte's start bit
  longint unsigned cyc = 0;
  string        test;
  string        banner = "SLOTSHIELD BRINGUP v1\015\n";  // \015 = CR: 1800-2017 Table 5-1 has no \r

  always #5 clk = ~clk;
  always @(negedge clk) cyc++;

  SsBringupCore #(.CLKS_PER_BIT(CPB), .BANNER_PERIOD(PERIOD), .HEARTBEAT_HALF(HB),
                .BUILD_ID(BUILD_ID)) u_dut (
    .i_clk(clk), .i_init_done(init_done), .i_uart_rx(rx_line), .o_uart_tx(tx_line), .o_led(led)
  );
  // BUILD_ID left at its default: the value an image built without a commit carries
  // (SsBringupTop's BUILD_COMMIT default; Subaya's commit_generic sets it, #1097).
  logic       dflt_tx;
  logic [7:0] dflt_led;
  SsBringupCore #(.CLKS_PER_BIT(CPB), .BANNER_PERIOD(PERIOD), .HEARTBEAT_HALF(HB)) u_dflt (
    .i_clk(clk), .i_init_done(init_done), .i_uart_rx(1'b1), .o_uart_tx(dflt_tx), .o_led(dflt_led)
  );

  ss_tb_watchdog #(.MAX_CYCLES(50_000)) u_wd (.i_clk(clk));

  a_dark_until_init: assert property (@(posedge clk) !init_done |=> led == 8'h00)
    else $error("LEDs lit before DEVICE_INIT_DONE");

  // Receive every frame the DUT sends. A frame starts at the first negedge with the
  // line low; each of its 10 bits must hold one value for CPB clocks: start 0,
  // 8 data bits LSB first, stop 1.
  task automatic recv_loop();
    logic [9:0] frame;
    bit         stable;
    forever begin
      @(negedge clk);
      if (tx_line === 1'b0) begin
        t_got.push_back(cyc);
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

  task automatic send_byte(input byte unsigned b);
    logic [9:0] frame;
    frame = {1'b1, b, 1'b0};
    for (int i = 0; i < 10; i++) begin
      rx_line = frame[i];
      repeat (CPB) @(negedge clk);
    end
  endtask

  task automatic wait_bytes(input int unsigned n);
    while (got.size() < n) @(negedge clk);
  endtask

  task automatic check_banner(input int unsigned at);
    for (int i = 0; i < banner.len(); i++)
      `SS_CHECK_EQ(got[at + i], banner[i], $sformatf("banner byte %0d (sent byte %0d)", i, at + i))
  endtask

  // The status line the DUT must send for counter value n: upper-case hex, 8 digits each.
  function automatic string status_line(input logic [31:0] n, input logic [31:0] id_v = BUILD_ID);
    // %X is %x (1800-2017 Table 21-1) and prints a-f in lower case, so upper-case the
    // digits; "count"/"build" are lower case, so only the hex is built with toupper().
    string cnt = $sformatf("%08x", n), id = $sformatf("%08x", id_v);
    return {"count ", cnt.toupper(), " build ", id.toupper(), "\015\n"};
  endfunction

  task automatic check_status(input int unsigned at, input logic [31:0] n);
    string want = status_line(n);
    `SS_CHECK_EQ(want.len(), STATUS_LEN, "status line length")
    for (int i = 0; i < want.len(); i++)
      `SS_CHECK_EQ(got[at + i], want[i], $sformatf("status line %0d byte %0d (sent byte %0d)", n, i, at + i))
  endtask

  // u_dflt's UART, decoded at mid-bit: what an image built without a commit (BUILD_ID at
  // its default) prints on the wire. Frame timing is checked on u_dut.
  byte unsigned got_dflt[$];
  task automatic recv_dflt_loop();
    logic [7:0] b;
    forever begin
      @(negedge clk);
      if (dflt_tx === 1'b0) begin
        repeat (CPB / 2) @(negedge clk);
        for (int i = 0; i < 8; i++) begin
          repeat (CPB) @(negedge clk);
          b[i] = dflt_tx;
        end
        repeat (CPB) @(negedge clk);   // mid stop bit
        `SS_CHECK_EQ(dflt_tx, 1'b1, $sformatf("default instance byte %0d stop bit", got_dflt.size()))
        got_dflt.push_back(b);
      end
    end
  endtask

  task automatic check_heartbeat();
    int unsigned cyc;
    while (led[0] !== 1'b0) @(negedge clk);
    while (led[0] !== 1'b1) @(negedge clk);
    cyc = 0;
    while (led[0] !== 1'b0) begin @(negedge clk); cyc++; end
    `SS_CHECK_EQ(cyc, HB, "LED1 high for HEARTBEAT_HALF clocks")
    cyc = 0;
    while (led[0] !== 1'b1) begin @(negedge clk); cyc++; end
    `SS_CHECK_EQ(cyc, HB, "LED1 low for HEARTBEAT_HALF clocks")
  endtask

  initial begin
    byte unsigned sent[$];
    int unsigned  n;
    if (!$value$plusargs("test=%s", test)) test = "banner";
    tb_start("ss_bringup_tb", test);
    void'($urandom(tb_seed));
    fork recv_loop(); recv_dflt_loop(); join_none

    repeat (5) @(negedge clk);
    `SS_CHECK_EQ(tx_line, 1'b1, "UART idles high before DEVICE_INIT_DONE")
    `SS_CHECK_EQ(led, 8'h00, "LEDs dark before DEVICE_INIT_DONE")
    init_done = 1'b1;

    case (test)
      "banner": begin
        wait_bytes(banner.len() + 3 * STATUS_LEN);
        check_banner(0);
        for (int k = 0; k < 3; k++) check_status(banner.len() + k * STATUS_LEN, k);
        for (int k = 1; k < 3; k++)
          `SS_CHECK_EQ(t_got[banner.len() + k * STATUS_LEN] - t_got[banner.len() + (k - 1) * STATUS_LEN],
                       longint'(PERIOD), $sformatf("status line %0d starts one BANNER_PERIOD after line %0d", k, k - 1))
        `SS_CHECK_EQ(t_got[banner.len()] - t_got[0], longint'(PERIOD), "status line 0 starts one BANNER_PERIOD after the banner")
        `SS_CHECK_EQ(u_dflt.BUILD_ID, 32'hDEAD_BEEF, "BUILD_ID defaults to the DEADBEEF sentinel")
        // ...and that is what goes on the wire: banner, then "count 00000000 build DEADBEEF".
        while (got_dflt.size() < banner.len() + STATUS_LEN) @(negedge clk);
        begin
          string want = {banner, status_line(0, 32'hDEAD_BEEF)};
          for (int i = 0; i < want.len(); i++)
            `SS_CHECK_EQ(got_dflt[i], want[i], $sformatf("default instance byte %0d", i))
        end
        check_heartbeat();
        `SS_CHECK_EQ(led[7:1], 7'h00, "nothing received: LED2-LED8 dark")
      end
      "echo", "echo_during_banner": begin
        n = (test == "echo") ? 8 : 4;
        wait_bytes(test == "echo" ? banner.len() : 3);
        for (int i = 0; i < n; i++) sent.push_back(byte'($urandom_range(255, 0)));
        foreach (sent[i]) send_byte(sent[i]);
        wait_bytes(banner.len() + n);
        check_banner(0);
        foreach (sent[i])
          `SS_CHECK_EQ(got[banner.len() + i], sent[i], $sformatf("echo of byte %0d", i))
        `SS_CHECK_EQ(led[7:1], sent[n - 1][6:0], "LED2-LED8 show the last byte received")
        repeat (2 * PERIOD) @(negedge clk);
        `SS_CHECK_EQ(got.size(), banner.len() + n, "no banner or status line after the first byte received")
      end
      default: $fatal(1, "unknown +test=%s", test);
    endcase
    tb_done();
  end
endmodule
