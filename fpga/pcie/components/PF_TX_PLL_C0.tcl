# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# PF_TX_PLL_C0: the transmit PLL for the PCIe lanes, and the 125 MHz TL clock
# (DG0756 §1.3.2.1, read, not copied) (env 2.B, design 1537).
# Microchip's core, created at build time by Subaya's generated flow; only this
# configuration is committed, never its generated output (§10). VLNV and parameter
# names: fpga/pcie/CORES.md (core-probe builds 798, 800, 801). Every parameter not
# listed keeps its default.
#   TxPLL_REF         200 -> 100: the 100 MHz PCIe REFCLK
#   TxPLL_CLK_125_EN  false -> true: brings out CLK_125, the TL clock after init
# Kept: TxPLL_OUT 5000 (5.0 Gbps lanes), TxPLL_SOURCE DEDICATED.
create_and_configure_core -core_vlnv {Actel:SgCore:PF_TX_PLL:2.0.304} -component_name {PF_TX_PLL_C0} -params {\
  "TxPLL_REF:100" \
  "TxPLL_CLK_125_EN:true" \
}
