# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# PF_PCIE_C0: the PCIe Gen2 x4 endpoint, BAR0 on the AXI master (env 2.B, design 1537).
# Microchip's core, created at build time by Subaya's generated flow; only this
# configuration is committed, never its generated output (§10). VLNV and parameter
# names: fpga/pcie/CORES.md (core-probe builds 798, 800, 801). Every parameter not
# listed keeps its default.
#   UI_PCIE_0_CONTROLLER_ENABLED  Enabled -> Disabled, UI_PCIE_1_CONTROLLER_ENABLED
#     Disabled -> Enabled: the x4 link is on controller PCIE_1. PCIE_0 at x4 fails to
#     generate in 2.0.121 (core-probe builds 802-806); PCIE_1 at x4 Gen2 generates
#     (build 806), and DG0756's x4 Gen2 endpoint is on PCIE_1 too.
#   UI_PCIE_1_NUMBER_OF_LANES     x1 -> x4: the card is x4 (Proposal; edge connector, SCH 13)
#   UI_PCIE_1_LANE_RATE           Gen1 -> Gen2 (5.0 Gbps): the proposal's Gen2 x4
# Kept at their defaults (CORES.md): End Point, 100 MHz dedicated REFCLK, BAR0 64-bit
# prefetchable 4 KB (SsPcieAxiResp's window), BARs 1-5 and the AXI slave disabled.
create_and_configure_core -core_vlnv {Actel:SgCore:PF_PCIE:2.0.121} -component_name {PF_PCIE_C0} -params {\
  "UI_PCIE_0_CONTROLLER_ENABLED:Disabled" \
  "UI_PCIE_1_CONTROLLER_ENABLED:Enabled" \
  "UI_PCIE_1_NUMBER_OF_LANES:x4" \
  "UI_PCIE_1_LANE_RATE:Gen2 (5.0 Gbps)" \
}
