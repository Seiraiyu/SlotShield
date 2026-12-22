# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# PF_PCIE_C0: the PCIe Gen2 x4 endpoint, BAR0 on the AXI master (env 2.B, design 1537).
# Microchip's core, created at build time by Subaya's generated flow; only this
# configuration is committed, never its generated output (§10). VLNV and parameter
# names: fpga/pcie/CORES.md (core-probe builds 798, 800, 801). Every parameter not
# listed keeps its default.
#   UI_PCIE_0_NUMBER_OF_LANES  x1 -> x4: the card is x4 (Proposal; edge connector, SCH 13)
#   UI_PCIE_0_LANE_RATE        Gen1 -> Gen2 (5.0 Gbps): the proposal's Gen2 x4
#   UI_PCIESS_LANE1..3_IS_USED false -> true: lanes 1-3 carry the x4 link
# Kept at their defaults (CORES.md): End Point, 100 MHz dedicated REFCLK, BAR0 64-bit
# prefetchable 4 KB (SsPcieAxiResp's window), BARs 1-5 and the AXI slave disabled.
create_and_configure_core -core_vlnv {Actel:SgCore:PF_PCIE:2.0.121} -component_name {PF_PCIE_C0} -params {\
  "UI_PCIE_0_NUMBER_OF_LANES:x4" \
  "UI_PCIE_0_LANE_RATE:Gen2 (5.0 Gbps)" \
  "UI_PCIESS_LANE1_IS_USED:true" \
  "UI_PCIESS_LANE2_IS_USED:true" \
  "UI_PCIESS_LANE3_IS_USED:true" \
}
