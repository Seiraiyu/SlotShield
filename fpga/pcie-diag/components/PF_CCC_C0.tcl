# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# PF_CCC_C0: the 100 MHz AXI clock from the board's 50 MHz (H7, SCH 8)
# (env 2.B, design 1537).
# Microchip's core, created at build time by Subaya's generated flow; only this
# configuration is committed, never its generated output (§10). VLNV and parameter
# names: fpga/pcie/CORES.md (core-probe builds 798, 800, 801). Every parameter not
# listed keeps its default.
#   PLL_IN_FREQ_0  100 -> 50: the on-board 50 MHz oscillator Y2
# Kept: GL0_0 used, 100 MHz, fabric clock.
create_and_configure_core -core_vlnv {Actel:SgCore:PF_CCC:2.2.222} -component_name {PF_CCC_C0} -params {\
  "PLL_IN_FREQ_0:50" \
}
