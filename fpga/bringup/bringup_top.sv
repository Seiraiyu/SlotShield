// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// bringup_top: the env 2 bring-up image's top level for the MPF300-SPLASH-KIT
// (design 1537). Ours; the only Microchip part is PF_INIT_MONITOR_C0, which
// Libero generates at build time from components/PF_INIT_MONITOR_C0.tcl.
// Pins and their sources: constraints/bringup.pdc. Logic: rtl/SsBringupCore.sv.
module bringup_top #(
  // The short commit this image is built from, printed on every status line. It must
  // come from the build, never be typed in: until Subaya's generated flow can pass a
  // build-time value (subaya-platform #1097), it stays at the sentinel DEADBEEF,
  // meaning "no build id": hardware prints "build DEADBEEF" until then. Keep it
  // equal to SsBringupCore's default (ss_bringup_tb checks that one).
  parameter logic [31:0] BUILD_ID = 32'hDEAD_BEEF
) (
  input  logic CLK_50MHZ,   // H7: on-board 50 MHz oscillator Y2
  input  logic UART_RX,     // R5: FT4232H channel C TXD
  output logic UART_TX,     // R4: FT4232H channel C RXD
  output logic LED1,        // P7: heartbeat, 1 Hz
  output logic LED2,        // P8: last byte received, bit 0
  output logic LED3,        // N7: bit 1
  output logic LED4,        // N8: bit 2
  output logic LED5,        // N6: bit 3
  output logic LED6,        // N5: bit 4
  output logic LED7,        // M8: bit 5
  output logic LED8         // M9: bit 6
);
  logic       init_done;
  logic [7:0] led;

  // Device initialisation done: the fabric, I/Os and SRAMs are ready (PF_INIT_MONITOR).
  PF_INIT_MONITOR_C0 u_init (
    .DEVICE_INIT_DONE(init_done)
  );

  SsBringupCore #(.BUILD_ID(BUILD_ID)) u_core (
    .i_clk(CLK_50MHZ), .i_init_done(init_done), .i_uart_rx(UART_RX),
    .o_uart_tx(UART_TX), .o_led(led)
  );

  assign {LED8, LED7, LED6, LED5, LED4, LED3, LED2, LED1} = led;
endmodule
