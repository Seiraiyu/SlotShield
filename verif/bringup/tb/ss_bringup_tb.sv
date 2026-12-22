// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_bringup_tb: the env 2 bring-up image's plain-SV self-check (design 1537).
// Checks SsBringupCore with shrunken timing: every UART frame's bit timing, the
// banner bytes, the echo, the LED mapping and the 1 Hz heartbeat's half period.
// +test= picks the scenario (one ci job each):
//   banner              two banners, byte for byte; LED1 heartbeat; LED2-LED8 dark
//   echo                after the first banner, an 8-byte random nonce comes back
//                       and the banner stops; LED2-LED8 show the last byte
//   echo_during_banner  bytes sent mid-banner: the banner finishes intact, then the echo
`include "ss_tb_defs.svh"

module ss_bringup_tb;
  import ss_tb_pkg::*;

  localparam int unsigned CPB    = 8;      // clocks per UART bit   (hardware: 434)
  localparam int unsigned PERIOD = 4000;   // banner period, clocks (hardware: 50_000_000)
  localparam int unsigned HB     = 50;     // heartbeat half period (hardware: 25_000_000)

  logic         clk       = 1'b0;
  logic         init_done = 1'b0;
  logic         rx_line   = 1'b1;   // tb -> DUT
  logic         tx_line;            // DUT -> tb
  logic [7:0]   led;
  byte unsigned got[$];             // every byte the DUT sent, in order
  string        test;
  string        banner = "SLOTSHIELD BRINGUP v1\015\n";  // \015 = CR: 1800-2017 Table 5-1 has no \r

  always #5 clk = ~clk;

  SsBringupCore #(.CLKS_PER_BIT(CPB), .BANNER_PERIOD(PERIOD), .HEARTBEAT_HALF(HB)) u_dut (
    .i_clk(clk), .i_init_done(init_done), .i_uart_rx(rx_line), .o_uart_tx(tx_line), .o_led(led)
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
    fork recv_loop(); join_none

    repeat (5) @(negedge clk);
    `SS_CHECK_EQ(tx_line, 1'b1, "UART idles high before DEVICE_INIT_DONE")
    `SS_CHECK_EQ(led, 8'h00, "LEDs dark before DEVICE_INIT_DONE")
    init_done = 1'b1;

    case (test)
      "banner": begin
        wait_bytes(2 * banner.len());
        check_banner(0);
        check_banner(banner.len());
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
        `SS_CHECK_EQ(got.size(), banner.len() + n, "no banner after the first byte received")
      end
      default: $fatal(1, "unknown +test=%s", test);
    endcase
    tb_done();
  end
endmodule
