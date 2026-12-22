# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# bringup.sdc: timing for bringup_top (design 1537).
# 50 MHz: oscillator Y2 (ASEMB-50.000MHZ-LC-T, +/-50 ppm) -> R125 0R -> CLK_50MHZ -> H7
# [schematic DVP-100-000496-004 rev 4, sheet 8; UG0786 section 4.8].
create_clock -name {clk_50m} -period 20 [get_ports {CLK_50MHZ}]
# No input or output delays: UART_RX is resynchronised (SsUartRx) and the outputs are
# slow (LEDs, 115200 baud), so their I/O paths stay unconstrained, and no violation.
