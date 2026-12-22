# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# PF_OSC_C0: the on-die 160 MHz RC oscillator, for the 80 MHz pre-init TL clock
# (env 2.B, design 1537).
# Microchip's core, created at build time by Subaya's generated flow; only this
# configuration is committed, never its generated output (§10). VLNV and parameter
# names: fpga/pcie/CORES.md (core-probe builds 798, 800, 801). Every parameter not
# listed keeps its default.
#   RCOSC_160MHZ_CLK_DIV_EN  false -> true: feed PF_CLK_DIV_C0 (output RCOSC_160MHZ_CLK_DIV)
#   RCOSC_160MHZ_GL_EN       true -> false: the global output is unused
create_and_configure_core -core_vlnv {Actel:SgCore:PF_OSC:1.0.102} -component_name {PF_OSC_C0} -params {\
  "RCOSC_160MHZ_CLK_DIV_EN:true" \
  "RCOSC_160MHZ_GL_EN:false" \
}
