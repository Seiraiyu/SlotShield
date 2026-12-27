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
#   TxPLL_OUT         5000 -> 2500: the bit clock PCIESS needs for a Gen2 link. UG0685
#                     (DS50003188K) PCIESS port list, CLKS_FROM_TXPLL_TO_PCIE_#: "Gen1 2.5 G,
#                     Gen2 5 G, and mix of Gen 1 and Gen 2 is 2.5 G". A Gen2 endpoint
#                     trains at Gen1 and changes speed after L0, so it is the mixed case
#                     (ss 4.C Task 9a, docs/hw/runs/hw-318-322.md). Until then we kept the
#                     default 5000, misread as the 5.0 Gbps lane rate, and the link never trained.
# Kept: TxPLL_SOURCE DEDICATED.
create_and_configure_core -core_vlnv {Actel:SgCore:PF_TX_PLL:2.0.304} -component_name {PF_TX_PLL_C0} -params {\
  "TxPLL_REF:100" \
  "TxPLL_CLK_125_EN:true" \
  "TxPLL_OUT:2500" \
}
