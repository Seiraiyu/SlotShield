// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsBringupTop: the env 2 bring-up image's top level for the MPF300-SPLASH-KIT
// (design 1537). Ours; the only Microchip part is PF_INIT_MONITOR_C0, which
// Libero generates at build time from components/PF_INIT_MONITOR_C0.tcl.
// Pins and their sources: constraints/bringup.pdc. Logic: rtl/SsBringupCore.sv.
// No BUILD_ID here on purpose: until Subaya's generated flow can pass the commit in
// (subaya-platform #1097), SsBringupCore's own default, the DEADBEEF sentinel that
// ss_bringup_tb checks on the wire, is the only source. #1097 adds the parameter back.
`default_nettype none
module SsBringupTop (
  input  var logic i_clk_50mhz,   // H7: on-board 50 MHz oscillator Y2
  input  var logic i_uart_rx,     // R5: FT4232H channel C TXD
  output var logic o_uart_tx,     // R4: FT4232H channel C RXD
  output var logic o_led1,        // P7: heartbeat, 1 Hz
  output var logic o_led2,        // P8: last byte received, bit 0
  output var logic o_led3,        // N7: bit 1
  output var logic o_led4,        // N8: bit 2
  output var logic o_led5,        // N6: bit 3
  output var logic o_led6,        // N5: bit 4
  output var logic o_led7,        // M8: bit 5
  output var logic o_led8         // M9: bit 6
);
  logic       init_done;
  logic [7:0] led;

  // Device initialisation done: the fabric, I/Os and SRAMs are ready (PF_INIT_MONITOR).
  PF_INIT_MONITOR_C0 u_init (
    .DEVICE_INIT_DONE(init_done)
  );

  SsBringupCore u_core (
    .i_clk(i_clk_50mhz), .i_init_done(init_done), .i_uart_rx(i_uart_rx),
    .o_uart_tx(o_uart_tx), .o_led(led)
  );

  assign {o_led8, o_led7, o_led6, o_led5, o_led4, o_led3, o_led2, o_led1} = led;
endmodule
`default_nettype wire
