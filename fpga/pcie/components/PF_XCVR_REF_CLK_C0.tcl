# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# PF_XCVR_REF_CLK_C0: the transceiver reference input for the PCIe edge REFCLK
# (100 MHz, differential; R19/R20 XCVR_0A_REFCLK_P/N, fcg484.ddf; SCH 13) (env 2.B, design 1537).
# Microchip's core, created at build time by Subaya's generated flow; only this
# configuration is committed, never its generated output (§10). VLNV and parameter
# names: fpga/pcie/CORES.md (core-probe builds 798, 800, 801). Every parameter not
# listed keeps its default.
# No parameter changes: REF_CLK_0 enabled and DIFFERENTIAL are the defaults.
create_and_configure_core -core_vlnv {Actel:SgCore:PF_XCVR_REF_CLK:1.0.103} -component_name {PF_XCVR_REF_CLK_C0}
